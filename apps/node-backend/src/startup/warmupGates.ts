/**
 * The warmup scheduler's pure decision core.
 *
 * Extracted from `warmup.ts` so the plan-parity recorder can import the
 * decisions without importing the warmup module itself (whose Express-bound
 * imports break the recorder's program-wide typing). `warmup.ts` keeps the
 * effects — the fetches, the writes and the timers — and calls these.
 */

import { getKinesisAssetConfig } from "../config/kinesisConfig.ts";
import type { InvestmentRow } from "../types/rows.ts";
import type { ResolvedPrice } from "../services/priceProviderService.ts";

/**
 * The Settings-managed policy slice the warmup gates read (ADR-271): which
 * network sources are allowed and how often prices refresh.
 */
export interface WarmupPolicy {
  sources: { exchangeRates: boolean; marketData: boolean; inflation: boolean };
  priceRefresh: "hourly" | "daily" | "manual";
}

/** True when the investment has a live-price provider worth a fetch. */
export function hasLivePriceRefreshConfig(investment: InvestmentRow): boolean {
  const provider = investment.price_provider;
  if (!provider || provider === "manual") return false;

  if (provider === "custom") {
    return Boolean(
      investment.price_provider_latest_url ||
      investment.price_provider_url ||
      investment.price_provider_history_url,
    );
  }

  if (provider === "yahoo") {
    return Boolean(investment.price_provider_id || investment.symbol);
  }

  if (provider === "kinesis") {
    if (investment.price_provider_id) return true;
    const assetName = (investment.name || investment.symbol || "")
      .toLowerCase()
      .trim();
    return Boolean(assetName && getKinesisAssetConfig(assetName));
  }

  return Boolean(investment.price_provider_id);
}

/** A stored price is usable when it coerces to a finite, strictly-positive number. */
export function isValidStoredPrice(value: unknown): boolean {
  const number = Number(value);
  return Number.isFinite(number) && number > 0;
}

/**
 * The launch-time live refresh splits the configured investments: a Kinesis
 * holding with a usable stored price waits for the deferred refresh (the
 * Dashboard does not block on it); everything else refreshes immediately.
 */
export function splitStartupPriceRefresh(toRefresh: readonly InvestmentRow[]): {
  immediate: InvestmentRow[];
  deferredKinesis: InvestmentRow[];
} {
  const cachedPricesByInvestmentId = Object.fromEntries(
    toRefresh.map((investment) => [
      investment.id,
      Number(investment.current_price),
    ]),
  );
  const deferredKinesis: InvestmentRow[] = [];
  const immediate: InvestmentRow[] = [];
  for (const investment of toRefresh) {
    if (
      investment.price_provider === "kinesis" &&
      isValidStoredPrice(cachedPricesByInvestmentId[investment.id])
    ) {
      deferredKinesis.push(investment);
      continue;
    }
    immediate.push(investment);
  }
  return { immediate, deferredKinesis };
}

/**
 * Which of a live refresh's resolved prices survive the persist filter: a
 * missing, NaN or cached price does not rewrite the investment.
 */
export function selectPersistedPrices(
  prices: Record<number, ResolvedPrice | undefined>,
): { investmentId: number; price: number }[] {
  const updates: { investmentId: number; price: number }[] = [];
  for (const [investmentId, priceData] of Object.entries(prices)) {
    const { price, source } = priceData ?? {};
    if (price == null || Number.isNaN(price) || source === "cached") continue;
    updates.push({ investmentId: parseInt(investmentId, 10), price });
  }
  return updates;
}

/**
 * The startup outbound gates: exchange rates and prices each need the
 * internet, their own source switch, and prices also a non-manual refresh
 * setting. `skipReason` is the logged reason the launch price work is skipped,
 * or null when it runs.
 */
export function startupDataGates(
  online: boolean,
  policy: WarmupPolicy,
): { fxOnline: boolean; pricesOnline: boolean; skipReason: string | null } {
  const fxOnline = online && policy.sources.exchangeRates;
  const pricesOnline =
    online && policy.sources.marketData && policy.priceRefresh !== "manual";
  return {
    fxOnline,
    pricesOnline,
    skipReason: pricesOnline
      ? null
      : !online
        ? "offline"
        : !policy.sources.marketData
          ? "market data switched off"
          : "automatic price refresh off",
  };
}

/**
 * The twelve-hour tick's actions, in run order: the exchange-rate cache (and
 * the inflation cache behind the same interval) refresh only while online and
 * while their source switch allows it.
 */
export function exchangeRateTickActions(
  online: boolean,
  policy: WarmupPolicy,
): ("exchange-rates" | "inflation")[] {
  if (!online) return [];
  const actions: ("exchange-rates" | "inflation")[] = [];
  if (policy.sources.exchangeRates) actions.push("exchange-rates");
  if (policy.sources.inflation) actions.push("inflation");
  return actions;
}

/** The hourly quote tick's one action, with its skip order: policy, then online. */
export function quotesTickAction(
  online: boolean,
  policy: WarmupPolicy,
): "skip-policy" | "skip-offline" | "daily" | "refresh" {
  if (!policy.sources.marketData || policy.priceRefresh === "manual")
    return "skip-policy";
  if (!online) return "skip-offline";
  return policy.priceRefresh === "daily" ? "daily" : "refresh";
}

/**
 * What the delayed launch price work runs: the daily job when the refresh
 * setting is daily (at most once a day), the launch work otherwise, nothing
 * when the gates close it.
 */
export function startupPriceDispatch(
  online: boolean,
  policy: WarmupPolicy,
): "daily" | "now" | null {
  if (!online || !policy.sources.marketData || policy.priceRefresh === "manual")
    return null;
  return policy.priceRefresh === "daily" ? "daily" : "now";
}

/** The daily price job's first gate: the setting must still be `daily`. */
export function dailyPriceRefreshDue(policy: WarmupPolicy): boolean {
  return policy.priceRefresh === "daily" && policy.sources.marketData;
}

/**
 * The daily holding-gap backfill's gate: it is not done (the hourly tick
 * retries) while market data is switched off or price fetching is manual.
 */
export function holdingGapBackfillDue(policy: WarmupPolicy): boolean {
  return policy.sources.marketData && policy.priceRefresh !== "manual";
}
