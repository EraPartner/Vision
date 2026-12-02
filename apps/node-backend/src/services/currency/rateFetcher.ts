/**
 * Rate Fetcher
 *
 * Fetches exchange rates from ECB (primary) and open.er-api.com (supplementary),
 * persists them to the database, and provides historical rate lookup utilities.
 */

import { z } from "zod";
import type { Kysely } from "kysely";
import { sql } from "kysely";
import { withTransaction } from "../../database/connection.ts";
import { checkedRow, db } from "../../database/db.ts";
import { checkRows } from "../../database/rowContracts.ts";
import {
  fxRateRowSchema,
  rateToEurRowSchema,
} from "../../database/rows/portfolio.ts";
import { logger } from "../../config/logger.ts";
import { parseOr } from "../../lib/looseJson.ts";
import { toDecimal, toNumber } from "../../lib/money.ts";
import { todayAppDateString } from "../../lib/timezone.ts";
import { formatDateToYmd, epochMsToUtcYmd } from "../../lib/dateFormat.ts";
import type {
  ExchangeRateRow,
  HistoricalRatePoint,
  HistoricalRateIndex,
  RateTable,
} from "../../types/rows.ts";
import { policyFetch } from "../../lib/networkPolicy.ts";
import type { DB } from "../../database/schema.generated.ts";
import type { QueryRunner } from "../../types/rows.ts";

/** A parsed ECB history feed: 'YYYY-MM-DD' → that day's rate table. */
export type RatesByDate = Map<string, RateTable>;

/** Message of a caught value, for log metadata. */
function errorMessage(err: unknown) {
  return err instanceof Error ? err.message : String(err);
}

const ECB_LATEST_URL =
  "https://www.ecb.europa.eu/stats/eurofxref/eurofxref-daily.xml";
const ERAR_LATEST_URL = "https://open.er-api.com/v6/latest/EUR";
const ECB_HISTORY_90D_URL =
  "https://www.ecb.europa.eu/stats/eurofxref/eurofxref-hist-90d.xml";
// Full ECB reference-rate history (one ~6 MB XML, daily back to 1999). Only
// fetched when a rate older than the 90-day window is actually needed.
const ECB_HISTORY_FULL_URL =
  "https://www.ecb.europa.eu/stats/eurofxref/eurofxref-hist.xml";

export const CACHE_LIFETIME_MS = 24 * 60 * 60 * 1000; // 24 hours

// Idle window after which the full-history cache (~6 MB parsed) is dropped so a
// single old-date lookup doesn't pin it in memory for the process lifetime. The
// timer is reset on every access, so an actively-used cache is retained.
const HISTORICAL_FULL_CACHE_IDLE_MS = 60 * 60 * 1000; // 1 hour

// { byDate: Map<YYYY-MM-DD, ratesMap>, timestamp }
let historicalEcb90dCache: { byDate: RatesByDate; timestamp: number } | null =
  null;
let historicalEcbFullCache: { byDate: RatesByDate; timestamp: number } | null =
  null;
let historicalEcbFullEvictTimer: ReturnType<typeof setTimeout> | null = null;

/**
 * (Re)arm the idle-eviction timer for the full-history cache. Called on populate
 * and on every cache hit so the cache lives as long as it's being used, then is
 * nulled once idle for HISTORICAL_FULL_CACHE_IDLE_MS. The timer is unref'd so it
 * never keeps the process (or a test runner) alive. Guards on typeof so the
 * module stays safe in environments without timers.
 */
function scheduleHistoricalFullEviction() {
  if (typeof setTimeout !== "function") return;
  if (historicalEcbFullEvictTimer && typeof clearTimeout === "function") {
    clearTimeout(historicalEcbFullEvictTimer);
  }
  historicalEcbFullEvictTimer = setTimeout(() => {
    historicalEcbFullCache = null;
    historicalEcbFullEvictTimer = null;
  }, HISTORICAL_FULL_CACHE_IDLE_MS);
  if (typeof historicalEcbFullEvictTimer.unref === "function") {
    historicalEcbFullEvictTimer.unref();
  }
}

// ─── Date helpers ─────────────────────────────────────────────────────────────

/**
 * Coerce whatever a caller has for a date into a 'YYYY-MM-DD' calendar day.
 *
 * Accepts the two shapes that actually reach it: a pg DATE/TIMESTAMPTZ value
 * (a `Date`) and an already-stringy day (`to_char` projections, request query
 * params). Anything else is stringified and matched against the leading
 * YYYY-MM-DD, so unparseable input yields `null` rather than throwing.
 *
 * @returns 'YYYY-MM-DD', or null when the input is empty/unparseable
 */
export function normalizeDateInput(
  dateValue: string | Date | null | undefined,
): string | null {
  if (dateValue == null || dateValue === "") return null;
  // pg returns DATE columns as a local-midnight JS Date, whose String() form is
  // "Sun Jun 01 2025 …" — the regex below never matched it, so historical-FX
  // conversion silently fell back to today's rate at every DB-row call site.
  // Recover the local calendar day (mirrors services/calculations/portfolioMath.js).
  if (dateValue instanceof Date) {
    if (isNaN(dateValue.getTime())) return null;
    return formatDateToYmd(dateValue);
  }
  const str = dateValue;
  const m = str.match(/^\d{4}-\d{2}-\d{2}/);
  return m ? m[0] : null;
}

// ─── XML parsing ──────────────────────────────────────────────────────────────

/**
 * Parse ECB daily/historical XML into a { EUR: 1, USD: x, ... } rates map.
 * ECB publishes EUR->X rates; we store X->EUR (1 / eurToX).
 * Handles both single-quoted and double-quoted attributes.
 *
 * @returns null when the document contained no usable rates
 */
function parseEcbXml(xmlText: string): RateTable | null {
  const rates: RateTable = { EUR: 1.0 };
  const q = `['"]`;
  const currencyPattern = new RegExp(
    `<Cube\\s+currency=${q}([A-Z]{3})${q}\\s+rate=${q}([0-9.]+)${q}\\s*\\/>`,
    "g",
  );
  let match: RegExpExecArray | null;
  while ((match = currencyPattern.exec(xmlText)) !== null) {
    const [, currency, rateStr] = match;
    // Both groups are mandatory in the pattern; the guard only narrows.
    if (currency === undefined || rateStr === undefined) continue;
    const eurToX = parseFloat(rateStr);
    if (Number.isFinite(eurToX) && eurToX > 0.0001 && eurToX < 100000) {
      rates[currency] = 1.0 / eurToX;
    }
  }
  return Object.keys(rates).length > 1 ? rates : null;
}

/**
 * Split an ECB history document into per-day rate tables.
 */
export function parseEcbHistoricalXml(xmlText: string): RatesByDate {
  const byDate: RatesByDate = new Map();
  const dayBlocks =
    xmlText.match(
      /<Cube\s+time=['"][0-9]{4}-[0-9]{2}-[0-9]{2}['"][\s\S]*?<\/Cube>/g,
    ) ?? [];
  for (const block of dayBlocks) {
    const timeMatch = block.match(/time=['"]([0-9]{4}-[0-9]{2}-[0-9]{2})['"]/);
    const date = timeMatch?.[1];
    if (date === undefined) continue;
    const rates = parseEcbXml(block);
    if (rates) byDate.set(date, rates);
  }
  return byDate;
}

/** open.er-api.com latest response; anything but an object reads as unexpected. */
const erApiResponseSchema = z.looseObject({
  result: z.unknown().optional(),
  rates: z.record(z.string(), z.unknown()).optional().catch(undefined),
});

// ─── API fetchers ─────────────────────────────────────────────────────────────

/**
 * Fetch the latest rates from the ECB daily feed.
 * Returns a { EUR: 1, USD: x, ... } map (X->EUR), or null on failure.
 */
export async function fetchFromEcb(): Promise<RateTable | null> {
  try {
    const response = await policyFetch("exchangeRates", ECB_LATEST_URL, {
      signal: AbortSignal.timeout(5000),
    });
    if (!response.ok) {
      logger.error(`ECB API returned ${response.status}`);
      return null;
    }
    const xmlText = await response.text();
    const rates = parseEcbXml(xmlText);
    if (rates) {
      logger.debug(
        `Fetched ${Object.keys(rates).length - 1} exchange rates from ECB`,
      );
    }
    return rates;
  } catch (err) {
    logger.error("Failed to fetch exchange rates from ECB", {
      error: errorMessage(err),
    });
    return null;
  }
}

/**
 * Fetch the latest rates from open.er-api.com (supplementary source).
 * Returns a { EUR: 1, USD: x, ... } map (X->EUR), or null on failure.
 */
export async function fetchFromErApi(): Promise<RateTable | null> {
  try {
    const response = await policyFetch("exchangeRates", ERAR_LATEST_URL, {
      signal: AbortSignal.timeout(5000),
    });
    if (!response.ok) {
      logger.error(`open.er-api returned ${response.status}`);
      return null;
    }
    const data = parseOr(erApiResponseSchema, await response.json(), null);
    if (data?.result !== "success" || !data.rates) {
      logger.error("Unexpected response from open.er-api", {
        result: data?.result,
      });
      return null;
    }
    const rates: RateTable = { EUR: 1.0 };
    for (const [currency, eurToX] of Object.entries(data.rates)) {
      if (
        currency !== "EUR" &&
        typeof eurToX === "number" &&
        Number.isFinite(eurToX) &&
        eurToX > 0.0001 &&
        eurToX < 100000
      ) {
        rates[currency] = 1.0 / eurToX;
      }
    }
    logger.debug(
      `Fetched ${Object.keys(rates).length - 1} exchange rates from open.er-api`,
    );
    return rates;
  } catch (err) {
    logger.error("Failed to fetch exchange rates from open.er-api", {
      error: errorMessage(err),
    });
    return null;
  }
}

/**
 * The last ~90 days of ECB reference rates, memoised for CACHE_LIFETIME_MS.
 *
 * @returns empty map when the feed is unreachable
 */
async function fetchHistoricalFromEcb90d(): Promise<RatesByDate> {
  if (
    historicalEcb90dCache &&
    Date.now() - historicalEcb90dCache.timestamp < CACHE_LIFETIME_MS
  ) {
    return historicalEcb90dCache.byDate;
  }
  try {
    const response = await policyFetch("exchangeRates", ECB_HISTORY_90D_URL, {
      signal: AbortSignal.timeout(8000),
    });
    if (!response.ok) return new Map();
    const xmlText = await response.text();
    const byDate = parseEcbHistoricalXml(xmlText);
    historicalEcb90dCache = { byDate, timestamp: Date.now() };
    return byDate;
  } catch {
    return new Map();
  }
}

/**
 * The full ECB reference-rate history (daily, back to 1999), memoised for
 * CACHE_LIFETIME_MS and idle-evicted by {@link scheduleHistoricalFullEviction}.
 *
 * @returns empty map when the feed is unreachable
 */
export async function fetchHistoricalFromEcbFull(): Promise<RatesByDate> {
  if (
    historicalEcbFullCache &&
    Date.now() - historicalEcbFullCache.timestamp < CACHE_LIFETIME_MS
  ) {
    scheduleHistoricalFullEviction(); // touch: keep a live cache from being evicted
    return historicalEcbFullCache.byDate;
  }
  try {
    const response = await policyFetch("exchangeRates", ECB_HISTORY_FULL_URL, {
      signal: AbortSignal.timeout(30000),
    });
    if (!response.ok) return new Map();
    const xmlText = await response.text();
    const byDate = parseEcbHistoricalXml(xmlText);
    if (byDate.size > 0) {
      historicalEcbFullCache = { byDate, timestamp: Date.now() };
      scheduleHistoricalFullEviction();
      logger.info(`Fetched full ECB rate history: ${byDate.size} days`);
    }
    return byDate;
  } catch (err) {
    logger.warn("Failed to fetch full ECB rate history", {
      error: errorMessage(err),
    });
    return new Map();
  }
}

export function clearHistoricalCache() {
  historicalEcb90dCache = null;
  historicalEcbFullCache = null;
  if (historicalEcbFullEvictTimer && typeof clearTimeout === "function") {
    clearTimeout(historicalEcbFullEvictTimer);
  }
  historicalEcbFullEvictTimer = null;
}

/**
 * Resolve a rate from an ECB by-date map using the standard FX convention for
 * non-business days: the most recent published rate ON or BEFORE the date,
 * looking back at most `maxLookbackDays`.
 *
 * @param dateStr YYYY-MM-DD
 */
export function rateOnOrBeforeFromMap(
  byDate: Map<string, Record<string, number>>,
  currencyCode: string,
  dateStr: string,
  maxLookbackDays = 7,
): number | undefined {
  if (byDate.size === 0) return undefined;
  // A missing part stays NaN, as it was when read past the end of the split.
  const [y = NaN, m = NaN, d = NaN] = dateStr.split("-").map(Number);
  let ts = Date.UTC(y, m - 1, d);
  for (let back = 0; back <= maxLookbackDays; back += 1) {
    const day = epochMsToUtcYmd(ts);
    const rates = byDate.get(day);
    if (rates && rates[currencyCode] !== undefined) return rates[currencyCode];
    ts -= 86_400_000;
  }
  return undefined;
}

// ─── Database ─────────────────────────────────────────────────────────────────

/**
 * Load the stored latest rates from the database.
 * Returns null if no rows exist.
 *
 * @returns null when nothing is stored or the query failed
 */
export async function loadFromDatabase(): Promise<RateTable | null> {
  let rawRows: unknown[];
  try {
    rawRows = await db
      .selectFrom("exchange_rates")
      .select(["currency_code", "rate_to_eur"])
      .where("is_latest", "=", true)
      .execute();
  } catch (err) {
    logger.error("Failed to load exchange rates from database", {
      error: errorMessage(err),
    });
    return null;
  }
  // Checked outside the try: a database failure degrades to no stored
  // rates, but a row that breaks its contract is a bug that must surface.
  const rows = checkRows(fxRateRowSchema, rawRows);
  if (rows.length === 0) return null;

  const rates: RateTable = { EUR: 1.0 };
  for (const row of rows) {
    rates[row.currency_code] = toNumber(toDecimal(row.rate_to_eur));
  }
  logger.debug(`Loaded ${rows.length} exchange rates from database`);
  return rates;
}

/**
 * Replace stored rates with the freshly-fetched set.
 * Single transaction: clear latest markers, then upsert new rates.
 */
export async function saveToDatabase(rates: RateTable): Promise<void> {
  try {
    // rate_date is compared against APP_TIMEZONE calendar days throughout the
    // calc layer (historical lookups, snapshot day-walk) — stamp in the same zone.
    const today = todayAppDateString();
    const entries = Object.entries(rates).filter(([c]) => c !== "EUR");
    if (entries.length === 0) return;

    await withTransaction(async () => {
      await db
        .updateTable("exchange_rates")
        .set({ is_latest: false, updated_at: sql<Date>`NOW()` })
        .where(
          "currency_code",
          "in",
          sql<string>`(SELECT value FROM json_each(${JSON.stringify(entries.map(([currency]) => currency))}))`,
        )
        .where("is_latest", "=", true)
        .execute();

      for (const [currency, rate] of entries) {
        await db
          .insertInto("exchange_rates")
          .values({
            currency_code: currency,
            rate_to_eur: rate,
            rate_date: today,
            is_latest: true,
          })
          .onConflict((oc) =>
            oc.columns(["currency_code", "rate_date"]).doUpdateSet((eb) => ({
              rate_to_eur: eb.ref("excluded.rate_to_eur"),
              is_latest: true,
              fetched_at: sql<Date>`NOW()`,
              updated_at: sql<Date>`NOW()`,
            })),
          )
          .execute();
      }
    });
    logger.debug(
      `Saved ${Object.keys(rates).length - 1} latest exchange rates to database`,
    );
  } catch (err) {
    logger.error("Failed to save exchange rates to database", {
      error: errorMessage(err),
    });
  }
}

/**
 * Upsert one historical (non-latest) rate row.
 *
 * @param dateStr 'YYYY-MM-DD'
 */
export async function saveHistoricalRate(
  currencyCode: string,
  dateStr: string,
  rateToEur: number,
  executor: Kysely<DB> = db,
): Promise<void> {
  await executor
    .insertInto("exchange_rates")
    .values({
      currency_code: currencyCode,
      rate_to_eur: rateToEur,
      rate_date: dateStr,
      is_latest: false,
    })
    .onConflict((oc) =>
      oc.columns(["currency_code", "rate_date"]).doUpdateSet((eb) => ({
        rate_to_eur: eb.ref("excluded.rate_to_eur"),
        updated_at: sql<Date>`NOW()`,
      })),
    )
    .execute();
}

/**
 * Resolve currency/date pairs with no prior stored quote from ECB feeds.
 *
 * The caller has already proved that these pairs have no stored quote on or
 * before the date. Both ECB feeds are loaded at most once, all dates are resolved in
 * memory, and successful points are persisted with one set-based statement.
 *
 * @param datesByCurrency normalized currency → YYYY-MM-DD dates
 * @returns `${currency}:${date}` → rate
 */
export async function getUnindexedRatesToEurForDates(
  datesByCurrency: Map<string, string[]>,
  {
    saveFetchedHistoricalRates = true,
    executor,
  }: {
    saveFetchedHistoricalRates?: boolean;
    executor?: Kysely<DB>;
  } = {},
): Promise<Map<string, number>> {
  const pairs: Array<{ currency: string; date: string }> = [];
  for (const [rawCurrency, rawDates] of datesByCurrency) {
    const currency = (rawCurrency || "")
      .toUpperCase()
      .trim();
    if (!currency || currency === "EUR") continue;
    for (const rawDate of new Set(rawDates)) {
      const date = normalizeDateInput(rawDate);
      if (date) pairs.push({ currency, date });
    }
  }
  if (pairs.length === 0) return new Map();

  const resolved = new Map<string, number>();
  const recentByDate = await fetchHistoricalFromEcb90d();
  const unresolved: Array<{ currency: string; date: string }> = [];
  for (const pair of pairs) {
    const rate = rateOnOrBeforeFromMap(recentByDate, pair.currency, pair.date);
    if (rate === undefined) unresolved.push(pair);
    else resolved.set(`${pair.currency}:${pair.date}`, rate);
  }

  if (unresolved.length > 0) {
    const fullByDate = await fetchHistoricalFromEcbFull();
    for (const pair of unresolved) {
      const rate = rateOnOrBeforeFromMap(fullByDate, pair.currency, pair.date);
      if (rate !== undefined)
        resolved.set(`${pair.currency}:${pair.date}`, rate);
    }
  }

  if (saveFetchedHistoricalRates && resolved.size > 0) {
    // One JSON array of [currency, rate, date] triples. The rate travels as
    // its JavaScript text (what node-postgres sent) and is stored through
    // vision_numeric() at the column's NUMERIC(20,10); `WHERE true` keeps
    // SQLite from reading ON CONFLICT as a join constraint of the SELECT.
    const fetched: Array<[string, string, string]> = [];
    for (const [key, rate] of resolved) {
      const separator = key.indexOf(":");
      fetched.push([key.slice(0, separator), String(rate), key.slice(separator + 1)]);
    }
    await sql`
      INSERT INTO exchange_rates (currency_code, rate_to_eur, rate_date, is_latest)
      SELECT f.value ->> 0, vision_numeric(f.value ->> 1, 20, 10), ts_date(f.value ->> 2), 0
      FROM json_each(${JSON.stringify(fetched)}) AS f
      WHERE true
      ON CONFLICT (currency_code, rate_date)
      DO UPDATE SET
        rate_to_eur = excluded.rate_to_eur,
        updated_at = now()`.execute(executor ?? db);
  }

  return resolved;
}

/**
 * Most recent stored rate on or before the date — the last
 * resort of {@link getRateToEurForDate}.
 *
 * @param dateStr 'YYYY-MM-DD'
 * @returns undefined when nothing is stored for the currency
 */
function selectRateToEur(currencyCode: string) {
  return db
    .selectFrom("exchange_rates")
    .select("rate_to_eur")
    .where("currency_code", "=", currencyCode);
}

async function getPriorRateFromDatabase(
  currencyCode: string,
  dateStr: string,
  client?: QueryRunner,
): Promise<number | undefined> {
  const row = await checkedRow(
    rateToEurRowSchema,
    selectRateToEur(currencyCode)
      .where("rate_date", "<=", sql<Date>`ts_date(${dateStr})`)
      .orderBy("rate_date", "desc")
      .limit(1),
    client,
  );
  if (!row) return undefined;
  return toNumber(toDecimal(row.rate_to_eur));
}

/**
 * DB-only lookup of the most recent stored rate ON or BEFORE a date, looking
 * back at most `maxLookbackDays`. Cheap and offline-safe — used on transaction
 * write paths to stamp `fx_rate_to_eur` without ever blocking on HTTP.
 */
export async function getStoredRateToEurOnOrBefore(
  currencyCode: string,
  dateValue: string | Date | null | undefined,
  maxLookbackDays = 7,
): Promise<number | undefined> {
  const code = (currencyCode || "")
    .toUpperCase()
    .trim();
  if (!code) return undefined;
  if (code === "EUR") return 1.0;
  const dateStr = normalizeDateInput(dateValue);
  if (!dateStr) return undefined;
  const row = await checkedRow(
    rateToEurRowSchema,
    selectRateToEur(code)
      .where("rate_date", "<=", sql<Date>`ts_date(${dateStr})`)
      .where(
        "rate_date",
        ">=",
        sql<Date>`add_days(ts_date(${dateStr}), ${-maxLookbackDays})`,
      )
      .orderBy("rate_date", "desc")
      .limit(1),
  );
  if (!row) return undefined;
  return toNumber(toDecimal(row.rate_to_eur));
}

// ─── Historical rate index (in-memory binary search) ─────────────────────────

/**
 * Group stored `exchange_rates` rows into a per-currency, date-ascending index
 * for binary search.
 *
 * `rate_date` is typed loosely on purpose: both call sites (`getHistoricalRateIndex`
 * and `loadHistoricalRateIndex` in portfolioSummaryService) now project
 * `to_char(rate_date, 'YYYY-MM-DD')` (a wire string) rather than the raw DATE
 * column, avoiding the local-midnight `Date` → UTC-extraction day-shift that a
 * naive read of that column would reintroduce. `normalizeDateInput` still
 * accepts a `Date` too, so a future caller that selects the raw column stays
 * correct rather than silently wrong.
 */
export function buildHistoricalRateIndex(
  rows: Array<
    Pick<ExchangeRateRow, "currency_code" | "rate_to_eur"> & {
      rate_date: Date | string;
    }
  >,
): HistoricalRateIndex {
  const byCurrency: HistoricalRateIndex = new Map();
  for (const row of rows) {
    const currency = (row.currency_code || "")
      .toUpperCase()
      .trim();
    const date = normalizeDateInput(row.rate_date);
    const rate = toNumber(toDecimal(row.rate_to_eur));
    if (!currency || !date || !Number.isFinite(rate)) continue;
    const entries = byCurrency.get(currency);
    if (entries) entries.push({ date, rate });
    else byCurrency.set(currency, [{ date, rate }]);
  }
  for (const entries of byCurrency.values()) {
    entries.sort((a, b) => a.date.localeCompare(b.date));
  }
  return byCurrency;
}

/**
 * Shared skeleton for the index searchers: EUR shortcut, then binary search
 * of the per-currency date-sorted entries. On an exact date hit the rate is
 * returned directly; otherwise `resolve(prev, next)` — called with the
 * nearest entry on each side (null when absent) — decides the boundary
 * semantics (nearest vs on-or-before).
 */
function searchRateIndex(
  index: HistoricalRateIndex,
  currencyCode: string,
  dateStr: string,
  resolve: (
    prev: HistoricalRatePoint | null,
    next: HistoricalRatePoint | null,
  ) => number | undefined,
): number | undefined {
  if (currencyCode === "EUR") return 1.0;
  const entries = index.get(currencyCode);
  if (!entries || entries.length === 0) return undefined;

  let lo = 0;
  let hi = entries.length - 1;
  while (lo <= hi) {
    const mid = (lo + hi) >> 1;
    const midEntry = entries[mid];
    // lo <= mid <= hi stay inside the list; the guard only narrows the type.
    if (midEntry === undefined) break;
    if (midEntry.date === dateStr) return midEntry.rate;
    if (midEntry.date < dateStr) lo = mid + 1;
    else hi = mid - 1;
  }

  // Out-of-range neighbours (hi = -1, lo = length) are absent: null.
  return resolve(entries[hi] ?? null, entries[lo] ?? null);
}

/**
 * Most recent rate strictly ON-or-BEFORE the date.
 * Returns undefined when no rate exists on or before the date.
 *
 * @param dateStr 'YYYY-MM-DD'
 */
export function findRateOnOrBeforeInIndex(
  index: HistoricalRateIndex,
  currencyCode: string,
  dateStr: string,
): number | undefined {
  return searchRateIndex(index, currencyCode, dateStr, (prev) =>
    prev ? prev.rate : undefined,
  );
}

// ─── Historical rate point lookup ─────────────────────────────────────────────

/**
 * Point lookup of a currency's rate on a specific day, walking the tiers:
 * exact stored row → 90-day ECB feed → full ECB history → prior stored row.
 *
 * `saveFetchedHistoricalRate` persists rates sourced from ECB (default true).
 *
 * @returns undefined when the date is unparseable or nothing resolves
 */
export async function getRateToEurForDate(
  currencyCode: string,
  dateValue: string | Date | null | undefined,
  {
    saveFetchedHistoricalRate = true,
    executor,
    client,
  }: {
    saveFetchedHistoricalRate?: boolean;
    executor?: Kysely<DB>;
    client?: QueryRunner;
  } = {},
): Promise<number | undefined> {
  if (!currencyCode || currencyCode === "EUR") return 1.0;
  const dateStr = normalizeDateInput(dateValue);
  if (!dateStr) return undefined;

  const exact = await checkedRow(
    rateToEurRowSchema,
    selectRateToEur(currencyCode)
      .where("rate_date", "=", sql<Date>`ts_date(${dateStr})`)
      .limit(1),
    client,
  );
  if (exact) {
    return toNumber(toDecimal(exact.rate_to_eur));
  }

  // Recent dates: 90-day ECB feed (small download), on-or-before for weekends.
  const ecbByDate = await fetchHistoricalFromEcb90d();
  const recentRate = rateOnOrBeforeFromMap(ecbByDate, currencyCode, dateStr);
  if (recentRate !== undefined) {
    if (saveFetchedHistoricalRate) {
      await saveHistoricalRate(currencyCode, dateStr, recentRate, executor);
    }
    return recentRate;
  }

  // Older dates: full ECB history (back to 1999). Cached for 24h, and every
  // resolved rate is persisted, so the big download happens at most rarely.
  const fullByDate = await fetchHistoricalFromEcbFull();
  const historicalRate = rateOnOrBeforeFromMap(
    fullByDate,
    currencyCode,
    dateStr,
  );
  if (historicalRate !== undefined) {
    if (saveFetchedHistoricalRate) {
      await saveHistoricalRate(currencyCode, dateStr, historicalRate, executor);
    }
    return historicalRate;
  }

  // Last resort (e.g. non-ECB currencies): last stored quote on or before the date.
  return getPriorRateFromDatabase(currencyCode, dateStr, client);
}

export {
  HISTORICAL_FULL_CACHE_IDLE_MS as __HISTORICAL_FULL_CACHE_IDLE_MS,
  fetchHistoricalFromEcb90d as __fetchHistoricalFromEcb90d,
  getPriorRateFromDatabase as __getPriorRateFromDatabase,
};
