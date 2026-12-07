#!/usr/bin/env bun
/**
 * Records the parity corpus of the Swift backend (ADR-270 decision 5): for each
 * area, a fixed sequence of requests sent to the TypeScript backend's real
 * routers on a freshly migrated database with a small seed, and the status and
 * JSON body each one answered.
 *
 *   bun run native:parity            # rewrite apps/native/parity/*.json
 *   bun run native:parity -- tags    # one area
 *
 * The Swift tests (VisionBackendTests/ParityTests.swift) build the same
 * database from db/migrations and the seed, replay the steps in order through
 * RoutingAPITransport and compare the JSON semantically. `meta.requestId` is
 * left out, and timestamps the run created (any not written in the seed) are
 * compared by form only.
 *
 * Requests stay within what the generated client can send: a JSON object body
 * (or none), never a JSON scalar, whose body-parser message is the JavaScript
 * engine's own.
 *
 * The routers run behind the middleware main.ts mounts on the data plane
 * (request id, JSON body parser, CSRF guard, envelope, 404 and the error
 * handler in production mode); rate limiters and security headers are left
 * out, as tests/helpers/routeApp.ts explains.
 */
import { spawnSync } from "node:child_process";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { createRequire } from "node:module";
import { fileURLToPath } from "node:url";
import { isEntrypoint } from "./lib/isEntrypoint.ts";
import { REPO_ROOT, repoPath } from "./lib/nativeCodegen.ts";
import {
  Random,
  mutate,
  mutatedSteps,
  randomEcbXml,
  randomErApi,
  randomQuery,
  randomText,
  randomValue,
} from "./lib/nativeParityMutations.ts";

export const PARITY_DIR = repoPath("apps/native/parity");

/** One file part of a multipart upload, as the recorded web client sent it. */
interface MultipartFilePart {
  /** The form field the file travels under (`file` for the upload routes). */
  name: string;
  /** What the part's `filename=` carries: `originalname` to multer. */
  filename: string;
  /** The part's own `Content-Type`; absent parts are sent by busboy's default. */
  contentType?: string;
  /** The file's bytes (`octet-stream`-safe encoding, as the corpus holds them). */
  base64: string;
}

interface ParityStep {
  /** The generated client's operationId the request belongs to. */
  operationId: string;
  method: "GET" | "POST" | "PUT" | "PATCH" | "DELETE";
  /** Path and query, as the client sends them. */
  path: string;
  /** JSON body; absent for none. Never combined with `multipart`. */
  body?: unknown;
  /**
   * A multipart/form-data body instead of a JSON one: the hand-written upload routes'
   * file parts and text fields (the frozen wire form the corpus replays through the
   * route-side `MultipartParts` codec). Absent for the JSON bodies the generated client sends.
   */
  multipart?: {
    fields?: Record<string, string>;
    files: MultipartFilePart[];
  };
  /** Provider answers from this step on, replacing the area's `fetch`. */
  fetch?: Record<string, { status: number; body: string }>;
  /** Headers the route set itself (such as `Idempotent-Replay`). */
  headers?: Record<string, string>;
}

interface ParityArea {
  /** The router module (relative to apps/node-backend/src/routes) and its mount path. */
  router: { module: string; mountPath: string };
  /** SQL run after the migrations, before the first step. */
  seed: string[];
  steps: ParityStep[];
  /**
   * Answers to the backend's outbound `fetch` by URL (providers such as ECB); any other URL
   * fails like an unreachable host. The Swift replay serves the same answers.
   */
  fetch?: Record<string, { status: number; body: string }>;
  /**
   * The fixed clock the whole area records under, as an ISO instant: today-dependent
   * answers stay the same on every replay day. Set before any backend module loads, via
   * `setSystemTime`; the Swift replay passes it to `BackendDatabase` as its wall clock.
   */
  now?: string;
  /**
   * Environment variables set before any backend module loads (the AI areas point
   * `OLLAMA_URL` at the corpus's stubbed Ollama, the way a deployment points it at the real
   * one).
   */
  env?: Record<string, string>;
}

/** Recorded in place of today's date (APP_TIMEZONE Europe/Brussels): the replay substitutes its own. */
export const TODAY_TOKEN = "{{today}}";

/**
 * Recorded in place of the random UUID an upload's `stored_path` carries: the replay checks
 * the recorded value has the UUID form, as it checks a written timestamp's form only.
 */
export const UUID_TOKEN = "{{uuid}}";

/** Bytes of a text payload, for a file part whose content is plain text. */
const textBytes = (text: string): number[] =>
  Array.from(text, (char) => char.charCodeAt(0));

/** One multipart `file` part carrying `contentType` and `filename`. */
function filePart(
  bytes: number[],
  filename: string,
  contentType: string,
): MultipartFilePart {
  return {
    name: "file",
    filename,
    contentType,
    base64: Buffer.from(bytes).toString("base64"),
  };
}

/** The `file` part of an `uploadAttachment` to `path`. */
function upload(
  path: string,
  [bytes, filename, contentType]: [number[], string, string],
): ParityStep {
  return {
    operationId: "uploadAttachment",
    method: "POST",
    path,
    multipart: { files: [filePart(bytes, filename, contentType)] },
  };
}

const UUID_RE =
  /[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}/gi;

// The yahoo chart payloads of the prices corpus: schema-valid for yahoo-finance2's
// runtime validation (chart.schema), so the per-symbol close fallback and the
// price-history backfill succeed against the stubbed endpoints.
const CHART_ACME_RECENT = {
  chart: {
    result: [
      {
        meta: {
          currency: "USD",
          symbol: "ACME",
          exchangeName: "NMS",
          instrumentType: "EQUITY",
          firstTradeDate: 1637971200,
          regularMarketTime: 1795435200,
          gmtoffset: 3600,
          timezone: "CET",
          exchangeTimezoneName: "Europe/Brussels",
          regularMarketPrice: 151.4,
          priceHint: 2,
          currentTradingPeriod: {
            pre: {
              timezone: "CET",
              start: 1795262400,
              end: 1795298400,
              gmtoffset: 3600,
            },
            regular: {
              timezone: "CET",
              start: 1795348800,
              end: 1795384800,
              gmtoffset: 3600,
            },
            post: {
              timezone: "CET",
              start: 1795435200,
              end: 1795471200,
              gmtoffset: 3600,
            },
          },
          dataGranularity: "1d",
          range: "5d",
          validRanges: [
            "1d",
            "5d",
            "1mo",
            "3mo",
            "6mo",
            "1y",
            "2y",
            "5y",
            "10y",
            "ytd",
            "max",
          ],
        },
        timestamp: [1795262400, 1795348800, 1795435200],
        indicators: {
          quote: [
            {
              high: [151.25, 151.6, 151.9],
              low: [150.25, 150.6, 150.9],
              open: [150.5, 150.85, 151.15],
              close: [150.75, 151.1, 151.4],
              volume: [1000, 1100, 900],
            },
          ],
        },
      },
    ],
    error: null,
  },
};
const CHART_ACME_WINDOW = {
  chart: {
    result: [
      {
        meta: {
          currency: "USD",
          symbol: "ACME",
          exchangeName: "NMS",
          instrumentType: "EQUITY",
          firstTradeDate: 1637971200,
          regularMarketTime: 1638662400,
          gmtoffset: 3600,
          timezone: "CET",
          exchangeTimezoneName: "Europe/Brussels",
          regularMarketPrice: 121.25,
          priceHint: 2,
          currentTradingPeriod: {
            pre: {
              timezone: "CET",
              start: 1637971200,
              end: 1638007200,
              gmtoffset: 3600,
            },
            regular: {
              timezone: "CET",
              start: 1638316800,
              end: 1638352800,
              gmtoffset: 3600,
            },
            post: {
              timezone: "CET",
              start: 1638662400,
              end: 1638698400,
              gmtoffset: 3600,
            },
          },
          dataGranularity: "1d",
          range: "5d",
          validRanges: [
            "1d",
            "5d",
            "1mo",
            "3mo",
            "6mo",
            "1y",
            "2y",
            "5y",
            "10y",
            "ytd",
            "max",
          ],
        },
        timestamp: [1637971200, 1638316800, 1638662400],
        indicators: {
          quote: [
            {
              high: [121.0, 122.5, 121.75],
              low: [120.0, 121.5, 120.75],
              open: [120.25, 121.75, 121.0],
              close: [120.5, 122, 121.25],
              volume: [1000, 1100, 900],
            },
          ],
        },
      },
    ],
    error: null,
  },
};

/**
 * A `fundHoldingsDocumentSchema`-valid document (ADR-267): a partial coverage fund whose
 * equity constituent maps to the bundle's ticker classification, plus cash, an unsupported
 * derivative row and 5% missing weight. The bundle upsert and the look-through reads of the
 * exposure corpus record against it.
 */
const EXPOSURE_FUND_DOCUMENT = {
  contractVersion: 1,
  fund: {
    name: "Euro Fund",
    identifiers: [
      { type: "isin", value: "IE00B4Y7J823" },
      { type: "ticker", value: "EFUND", exchange: "XBRU" },
    ],
  },
  shareClass: {
    name: "Euro Fund Class A",
    identifiers: [{ type: "ticker", value: "EFUND", exchange: "XBRU" }],
    currency: "EUR",
  },
  source: {
    kind: "user-supplied-file",
    fileName: "euro-fund.csv",
    asOfDate: "2026-11-10",
    retrievedAt: "2026-11-11T09:00:00.000Z",
    license: { status: "permission-confirmed", redistribution: "allowed" },
  },
  holdings: [
    {
      provenance: { rowNumber: 1 },
      name: "ACME Inc",
      identifiers: [{ type: "ticker", value: "acme" }],
      instrumentType: "equity",
      exposureKind: "direct",
      exposureStatus: "supported",
      weightPercent: "80",
    },
    {
      provenance: { rowNumber: 2 },
      name: "Cash",
      identifiers: [],
      instrumentType: "cash",
      exposureKind: "cash",
      exposureStatus: "supported",
      weightPercent: "10",
    },
    {
      provenance: { rowNumber: 3 },
      name: "Mystery Derivative",
      identifiers: [{ type: "proprietary", value: "X123" }],
      instrumentType: "derivative",
      exposureKind: "derivative",
      exposureStatus: "unsupported",
      unsupportedReason: "derivatives carry no equity exposure",
      weightPercent: "5",
    },
  ],
  coverage: {
    status: "partial",
    reportedWeightPercent: "95",
    supportedWeightPercent: "90",
    unsupportedWeightPercent: "5",
    missingWeightPercent: "5",
  },
  staleness: {
    evaluatedAt: "2026-11-10",
    maximumAgeDays: 365,
    ageDays: 0,
    status: "current",
  },
};

const EXPOSURE_BUNDLE_A = {
  classifications: [
    {
      investmentId: 1,
      issuerId: "issuer-acme",
      issuerName: "ACME Inc",
      sector: "Industrials",
      issuerCountryCode: "US",
      sourceLabel: "manual entry 2026",
    },
    {
      identifier: { type: "ticker", value: "acme" },
      issuerId: "issuer-acme",
      issuerName: "ACME Inc",
      sector: "Industrials",
      issuerCountryCode: "US",
      sourceLabel: "fund look-through map",
    },
    {
      identifier: { type: "ticker", value: "NOBODY", exchange: "XBRU" },
      issuerId: "issuer-nobody",
      issuerName: "Nobody AG",
      sourceLabel: "never matched fund constituent",
    },
  ],
  fundDocuments: [
    {
      investmentId: 2,
      shareClassIdentifier: {
        type: "ticker",
        value: "EFUND",
        exchange: "XBRU",
      },
      document: EXPOSURE_FUND_DOCUMENT,
    },
  ],
};

/** Bundle B imports investment 3 the hard way: its manual classification wins (ADR-267). */
const EXPOSURE_BUNDLE_B = {
  classifications: [
    {
      investmentId: 3,
      issuerId: "issuer-other",
      issuerName: "Other Works NV",
      sourceLabel: "second import",
    },
  ],
  fundDocuments: [],
};

const SEED_TIME = "2025-03-01T09:00:00.000000Z";

/** A complete, valid Belgian tax household (ADR-200) for the settings corpus. */
function household(
  taxYear: number,
  overrides: Record<string, unknown> = {},
): Record<string, unknown> {
  const reductions = {
    personalPensionContributions: 0,
    lifeInsurancePremiums: 0,
    charitableDonations: 0,
    childcareCosts: 0,
    medicalExpenses: 0,
  };
  return {
    version: 2,
    taxYear,
    profileConfigured: true,
    region: "flanders",
    communalSurchargePercent: 7,
    partners: [
      {
        id: "A",
        isDisabled: false,
        activities: [
          {
            id: "act_main",
            kind: "employee",
            grossIncome: 52000,
            startDate: "2024-02-29",
          },
        ],
        professionalExpenses: {
          remuneration: { method: "lump_sum", actualAmount: 0 },
        },
        unionDues: 0,
        otherTaxableIncome: 0,
        alimonyPaid: 0,
        reductions,
      },
    ],
    relationship: { events: [] },
    dependents: { children: 0, otherPersons: 0 },
    home: { cadastralIncome: 0, mortgageInterestPaid: 0 },
    ...overrides,
  };
}

/** A fixture's JSON as a SQL string literal (single quotes doubled). */
const householdJson = (value: unknown): string =>
  JSON.stringify(value).replaceAll("'", "''");

/** A partner of `household` with the given id and activities. */
function partner(
  id: string,
  activities: unknown[],
  extra: Record<string, unknown> = {},
): Record<string, unknown> {
  const base = (household(2024).partners as Record<string, unknown>[])[0] ?? {};
  return { ...base, id, activities, ...extra };
}

const NEW = { exists: false };
/** A single-key save of `value` against an absent baseline (validation runs first). */
const save = (
  key: string,
  value: unknown,
  expected: unknown = NEW,
): ParityStep => ({
  operationId: "saveSetting",
  method: "PUT",
  path: `/api/settings/${key}`,
  body: { value, expected },
});
const bulk = (body: unknown): ParityStep => ({
  operationId: "saveSettings",
  method: "PUT",
  path: "/api/settings",
  body,
});
const read = (key: string): ParityStep => ({
  operationId: "getSetting",
  method: "GET",
  path: `/api/settings/${key}`,
});
const list = (query = ""): ParityStep => ({
  operationId: "getSettings",
  method: "GET",
  path: `/api/settings${query}`,
});
const LONG_KEY = "k".repeat(101);
const jsonText = (text: string): unknown => JSON.parse(text);

const ECB_DAILY =
  "https://www.ecb.europa.eu/stats/eurofxref/eurofxref-daily.xml";
const ER_API_LATEST = "https://open.er-api.com/v6/latest/EUR";
const RATE_ROW = (
  code: string,
  rate: string,
  date: string,
  latest: number,
  fetched = SEED_TIME,
) =>
  `('${code}', vision_numeric('${rate}', 20, 10), '${date}', ${latest}, '${fetched}', '${SEED_TIME}')`;
const ratesList = (query = ""): ParityStep => ({
  operationId: "getExchangeRates",
  method: "GET",
  path: `/api/info/exchange-rates${query}`,
});
const accounts = (query = ""): ParityStep => ({
  operationId: "getAccounts",
  method: "GET",
  path: `/api/accounts${query}`,
});
const accountCreate = (body: unknown): ParityStep => ({
  operationId: "createAccount",
  method: "POST",
  path: "/api/accounts",
  body,
});
const accountUpdate = (id: string, body: unknown): ParityStep => ({
  operationId: "updateAccount",
  method: "PATCH",
  path: `/api/accounts/${id}`,
  body,
});
const statementPut = (
  id: string,
  currency: string,
  body?: unknown,
): ParityStep => ({
  operationId: "setAccountStatementBalance",
  method: "PUT",
  path: `/api/accounts/${id}/statement-balances/${currency}`,
  ...(body === undefined ? {} : { body }),
});
const categories = (query = ""): ParityStep => ({
  operationId: "getCategories",
  method: "GET",
  path: `/api/categories${query}`,
});
const categoryCreate = (body?: unknown): ParityStep => ({
  operationId: "createCategory",
  method: "POST",
  path: "/api/categories",
  ...(body === undefined ? {} : { body }),
});
const categoryTree: ParityStep = {
  operationId: "getCategoryTree",
  method: "GET",
  path: "/api/categories/tree",
};
const nodeCreate = (body: unknown): ParityStep => ({
  operationId: "createCategoryNode",
  method: "POST",
  path: "/api/categories/tree",
  body,
});
const nodeUpdate = (id: string, body: unknown): ParityStep => ({
  operationId: "updateCategoryNode",
  method: "PATCH",
  path: `/api/categories/tree/${id}`,
  body,
});
const nodeDelete = (id: string): ParityStep => ({
  operationId: "deleteCategoryNode",
  method: "DELETE",
  path: `/api/categories/tree/${id}`,
});
const nodeMerge = (id: string, body: unknown): ParityStep => ({
  operationId: "mergeCategoryNode",
  method: "POST",
  path: `/api/categories/tree/${id}/merge`,
  body,
});
const recipients = (query = ""): ParityStep => ({
  operationId: "getRecipients",
  method: "GET",
  path: `/api/recipients${query}`,
});
const recipientRead = (id: string): ParityStep => ({
  operationId: "getRecipient",
  method: "GET",
  path: `/api/recipients/${id}`,
});
const recipientCreate = (body?: unknown): ParityStep => ({
  operationId: "createRecipient",
  method: "POST",
  path: "/api/recipients",
  ...(body === undefined ? {} : { body }),
});
const recipientUpdate = (id: string, body: unknown): ParityStep => ({
  operationId: "updateRecipient",
  method: "PATCH",
  path: `/api/recipients/${id}`,
  body,
});
const recipientDelete = (id: string): ParityStep => ({
  operationId: "deleteRecipient",
  method: "DELETE",
  path: `/api/recipients/${id}`,
});
const recipientMerge = (id: string, body: unknown): ParityStep => ({
  operationId: "mergeRecipient",
  method: "POST",
  path: `/api/recipients/${id}/merge`,
  body,
});
const recipientUnmerge = (id: string): ParityStep => ({
  operationId: "unmergeRecipient",
  method: "POST",
  path: `/api/recipients/${id}/unmerge`,
});
const patternList = (id: string): ParityStep => ({
  operationId: "getRecipientPatterns",
  method: "GET",
  path: `/api/recipients/${id}/patterns`,
});
const patternCreate = (id: string, body: unknown): ParityStep => ({
  operationId: "createRecipientPattern",
  method: "POST",
  path: `/api/recipients/${id}/patterns`,
  body,
});
const patternPreview = (id: string, body: unknown): ParityStep => ({
  operationId: "previewRecipientPattern",
  method: "POST",
  path: `/api/recipients/${id}/patterns/preview`,
  body,
});
const patternUpdate = (
  id: string,
  patternId: string,
  body: unknown,
): ParityStep => ({
  operationId: "updateRecipientPattern",
  method: "PATCH",
  path: `/api/recipients/${id}/patterns/${patternId}`,
  body,
});
const patternDelete = (id: string, patternId: string): ParityStep => ({
  operationId: "deleteRecipientPattern",
  method: "DELETE",
  path: `/api/recipients/${id}/patterns/${patternId}`,
});
const accountDelete = (id: string): ParityStep => ({
  operationId: "deleteAccount",
  method: "DELETE",
  path: `/api/accounts/${id}`,
});
const accountLotPreview = (id: string): ParityStep => ({
  operationId: "previewAccountPortfolioLots",
  method: "GET",
  path: `/api/accounts/${id}/portfolio-lot-retag-preview`,
});
const accountClose = (id: string, body: unknown): ParityStep => ({
  operationId: "closeAccount",
  method: "POST",
  path: `/api/accounts/${id}/close`,
  body,
});
const accountMergePreview = (id: string, query = ""): ParityStep => ({
  operationId: "previewAccountMerge",
  method: "GET",
  path: `/api/accounts/${id}/merge-preview${query}`,
});
const accountMerge = (id: string, body: unknown): ParityStep => ({
  operationId: "mergeAccounts",
  method: "POST",
  path: `/api/accounts/${id}/merge`,
  body,
});
const accountOpeningBalance = (id: string, body: unknown): ParityStep => ({
  operationId: "setAccountOpeningBalance",
  method: "POST",
  path: `/api/accounts/${id}/opening-balance`,
  body,
});
const accountReconcile = (id: string, body: unknown): ParityStep => ({
  operationId: "reconcileAccount",
  method: "POST",
  path: `/api/accounts/${id}/reconcile`,
  body,
});
const splitsOwed = (query = ""): ParityStep => ({
  operationId: "getSplitsOwed",
  method: "GET",
  path: `/api/splits/owed${query}`,
});
const splitsOwedBy = (id: string, query = ""): ParityStep => ({
  operationId: "getSplitOwedByRecipient",
  method: "GET",
  path: `/api/splits/owed/${id}${query}`,
});
const splitsOwedExport = (id: string): ParityStep => ({
  operationId: "exportSplitsOwedCsv",
  method: "GET",
  path: `/api/splits/owed/${id}/export/csv`,
});
const splitsOfTransaction = (id: string, query = ""): ParityStep => ({
  operationId: "getSplitsByTransaction",
  method: "GET",
  path: `/api/splits/transaction/${id}${query}`,
});
const splitCreate = (body: unknown): ParityStep => ({
  operationId: "createSplit",
  method: "POST",
  path: "/api/splits",
  body,
});
const splitBatch = (body: unknown): ParityStep => ({
  operationId: "createSplitBatch",
  method: "POST",
  path: "/api/splits/batch",
  body,
});
const splitBulk = (body: unknown): ParityStep => ({
  operationId: "createBulkSplits",
  method: "POST",
  path: "/api/splits/bulk",
  body,
});
const splitPay = (id: string, body: unknown): ParityStep => ({
  operationId: "paySplit",
  method: "POST",
  path: `/api/splits/${id}/pay`,
  body,
});
const splitPayments = (id: string, query = ""): ParityStep => ({
  operationId: "getSplitPayments",
  method: "GET",
  path: `/api/splits/${id}/payments${query}`,
});
const splitSettle = (id: string): ParityStep => ({
  operationId: "settleSplit",
  method: "POST",
  path: `/api/splits/${id}/settle`,
});
const splitSettleAll = (id: string): ParityStep => ({
  operationId: "settleAllSplitsForRecipient",
  method: "POST",
  path: `/api/splits/owed/${id}/settle-all`,
});
const splitDelete = (id: string): ParityStep => ({
  operationId: "deleteSplit",
  method: "DELETE",
  path: `/api/splits/${id}`,
});
const parserList = (): ParityStep => ({
  operationId: "getCustomParsers",
  method: "GET",
  path: "/api/import/parsers",
});
const parserCreate = (body: unknown): ParityStep => ({
  operationId: "createCustomParser",
  method: "POST",
  path: "/api/import/parsers",
  body,
});
const parserUpdate = (id: string, body: unknown): ParityStep => ({
  operationId: "updateCustomParser",
  method: "PATCH",
  path: `/api/import/parsers/${id}`,
  body,
});
const batches = (query = ""): ParityStep => ({
  operationId: "getImportBatches",
  method: "GET",
  path: `/api/import/batches${query}`,
});
const batchDelete = (id: string): ParityStep => ({
  operationId: "deleteImportBatch",
  method: "DELETE",
  path: `/api/import/batches/${id}`,
});
const batchPreview = (id: string): ParityStep => ({
  operationId: "previewImportBatch",
  method: "GET",
  path: `/api/import/batches/${id}/preview`,
});
const batchCommit = (id: string): ParityStep => ({
  operationId: "commitImportBatch",
  method: "POST",
  path: `/api/import/batches/${id}/commit`,
});
const csvUploadStep = (
  operationId: string,
  path: string,
  {
    filename,
    contentType,
    content,
    fields,
  }: {
    filename: string;
    contentType?: string;
    content: string;
    fields?: Record<string, string>;
  },
): ParityStep => ({
  operationId,
  method: "POST",
  path,
  multipart: {
    ...(fields !== undefined ? { fields } : {}),
    files:
      filename === ""
        ? []
        : [
            {
              name: "file",
              filename,
              contentType: contentType ?? "text/csv",
              base64: Buffer.from(content).toString("base64"),
            },
          ],
  },
});
const kbcLine = (
  date: string,
  amount: string,
  balance: string,
  credit: string,
  debit: string,
  counterparty: string,
): string =>
  `BE31001122334455;KBCAUTOTEST;BE;EUR;STMT01;${date};OPN;${date};${amount};${balance};${credit};${debit};BE99123456789012;BICBEB22XXX;${counterparty};Importerslaan 1;+++123/4567/89012;;;`;
const batchOverrideRecipient = (
  id: string,
  rowId: string,
  body?: unknown,
): ParityStep =>
  body === undefined
    ? {
        operationId: "overrideImportRow",
        method: "POST",
        path: `/api/import/batches/${id}/rows/${rowId}/override`,
      }
    : {
        operationId: "overrideImportRow",
        method: "POST",
        path: `/api/import/batches/${id}/rows/${rowId}/override`,
        body,
      };
const batchOverrideCategory = (
  id: string,
  rowId: string,
  body?: unknown,
): ParityStep =>
  body === undefined
    ? {
        operationId: "overrideImportRowCategory",
        method: "POST",
        path: `/api/import/batches/${id}/rows/${rowId}/category-override`,
      }
    : {
        operationId: "overrideImportRowCategory",
        method: "POST",
        path: `/api/import/batches/${id}/rows/${rowId}/category-override`,
        body,
      };
const parserDelete = (id: string): ParityStep => ({
  operationId: "deleteCustomParser",
  method: "DELETE",
  path: `/api/import/parsers/${id}`,
});
// The portfolio import router serves the same saved-config CRUD under
// /api/portfolio/import/parsers, with the portfolio config schema (P18).
const portfolioParserList = (): ParityStep => ({
  operationId: "getPortfolioParsers",
  method: "GET",
  path: "/api/portfolio/import/parsers",
});
const portfolioParserCreate = (body: unknown): ParityStep => ({
  operationId: "createPortfolioParser",
  method: "POST",
  path: "/api/portfolio/import/parsers",
  body,
});
const portfolioParserUpdate = (id: string, body: unknown): ParityStep => ({
  operationId: "updatePortfolioParser",
  method: "PATCH",
  path: `/api/portfolio/import/parsers/${id}`,
  body,
});
const portfolioParserDelete = (id: string): ParityStep => ({
  operationId: "deletePortfolioParser",
  method: "DELETE",
  path: `/api/portfolio/import/parsers/${id}`,
});
// P18 batch history and rollback, over the shared `registerImportBatchRoutes`.
const portfolioBatches = (query = ""): ParityStep => ({
  operationId: "getPortfolioImportBatches",
  method: "GET",
  path: `/api/portfolio/import/batches${query}`,
});
const portfolioBatch = (id: string): ParityStep => ({
  operationId: "getPortfolioImportBatch",
  method: "GET",
  path: `/api/portfolio/import/batches/${id}`,
});
const portfolioBatchesPreview = (id: string): ParityStep => ({
  operationId: "previewPortfolioImportBatch",
  method: "GET",
  path: `/api/portfolio/import/batches/${id}/preview`,
});
const portfolioBatchesDelete = (id: string): ParityStep => ({
  operationId: "deletePortfolioImportBatch",
  method: "DELETE",
  path: `/api/portfolio/import/batches/${id}`,
});
// P18 review resolution: the single-row and bulk investment overrides.
const portfolioOverrideRow = (
  id: string,
  rowId: string,
  body?: unknown,
): ParityStep => ({
  operationId: "portfolioImportRowInvestmentOverride",
  method: "POST",
  path: `/api/portfolio/import/batches/${id}/rows/${rowId}/investment-override`,
  ...(body === undefined ? {} : { body }),
});
const portfolioOverrideRows = (id: string, body?: unknown): ParityStep => ({
  operationId: "portfolioImportRowsInvestmentOverride",
  method: "POST",
  path: `/api/portfolio/import/batches/${id}/rows/investment-override`,
  ...(body === undefined ? {} : { body }),
});
// P18 reconciliation: the reviewed-scope preview.
const portfolioReconciliationPreview = (body?: unknown): ParityStep => ({
  operationId: "previewPortfolioImportReconciliation",
  method: "POST",
  path: "/api/portfolio/import/reconciliation/preview",
  ...(body === undefined ? {} : { body }),
});
// P18 commit: the reviewed batch commit and the reviewed-scope commit.
const portfolioBatchCommit = (id: string, body?: unknown): ParityStep => ({
  operationId: "commitPortfolioImportBatch",
  method: "POST",
  path: `/api/portfolio/import/batches/${id}/commit`,
  ...(body === undefined ? {} : { body }),
});
const portfolioReconciliationCommit = (body?: unknown): ParityStep => ({
  operationId: "commitReviewedPortfolioImports",
  method: "POST",
  path: "/api/portfolio/import/reconciliation/commit",
  ...(body === undefined ? {} : { body }),
});
const PARSER_CONFIG = {
  dateColumn: "Date",
  recipientColumn: "Name",
  amountColumn: "Amount",
  memoColumn: " memo ",
  dateFormat: "%d/%m/%Y",
  separator: ";",
  encoding: "utf-8",
  number_format: "decimal_comma",
  skipRows: 2,
};
const PORTFOLIO_PARSER_CONFIG = {
  dateColumn: "Date",
  symbolColumn: "Symbol",
  nameColumn: "Name",
  typeColumn: "Type",
  unitsColumn: "Units",
  amountColumn: "Amount",
  feesColumn: "Fees",
  currencyColumn: "Currency",
  defaultAssetClass: "stock",
  number_format: "auto",
  encoding: "utf-8",
  skipRows: 1,
};
const UPLOAD_FIELDS = {
  date_column: "Date",
  symbol_column: "Symbol",
  name_column: "Name",
  units_column: "Units",
  price_column: "Price",
  amount_column: "Amount",
  fees_column: "Fees",
  currency_column: "Currency",
  default_asset_class: "stock",
  date_format: "%Y-%m-%d",
};
const UPLOAD_CSV =
  "Date,Symbol,Name,Units,Price,Amount,Fees,Currency\n" +
  "2024-01-02,TSTK,Test Stock,10,100,1000,1.50,EUR\n";
const UNKNOWN_SYMBOL_CSV =
  "Date,Symbol,Name,Units,Price,Amount,Fees,Currency\n" +
  "2024-01-03,MYST,Unknown Asset,2,50,100,0,EUR\n";
const NAME_EXACT_CSV =
  "Date,Symbol,Name,Units,Price,Amount,Fees,Currency\n" +
  "2024-01-04,,Second Fund,4,50,200,0,EUR\n";
const UNDERDETERMINED_CSV =
  "Date,Symbol,Name,Units,Price,Amount,Fees,Currency\n" +
  "2024-01-05,TSTK,Test Stock,5,,,0,EUR\n";
const TWO_SYMBOL_CSV =
  "Date,Symbol,Name,Units,Price,Amount,Fees,Currency\n" +
  "2024-01-06,TSTK,Test Stock,1,100,100,0,EUR\n" +
  "2024-01-07,FUND,Second Fund,2,50,100,0,EUR\n";
const SEMICOLON_CSV =
  "junk row to skip\n" +
  "Date;Symbol;Name;Units;Price;Amount;Fees;Currency\n" +
  "2024-01-08;TSTK;Test Stock;3;100;300;0;EUR\n";
const transactions = (query = ""): ParityStep => ({
  operationId: "getTransactions",
  method: "GET",
  path: `/api/transactions${query}`,
});
const transactionRead = (id: string): ParityStep => ({
  operationId: "getTransaction",
  method: "GET",
  path: `/api/transactions/${id}`,
});
const TRANSACTION_QUERY_KEYS = [
  "transaction_id",
  "start_date",
  "end_date",
  "account_id",
  "bank_account",
  "category_id",
  "category_ids",
  "recipient_id",
  "recipient_group_id",
  "recipient_name",
  "search",
  "active",
  "sort_by",
  "sort_dir",
  "include_balance",
  "transaction_type",
  "amount_min",
  "amount_max",
  "amount_exact",
  "amount_signed",
  "tags",
  "uncategorised",
  "normalize_to_eur",
  "target_currency",
  "limit",
  "offset",
] as const;
const ratesRefresh: ParityStep = {
  operationId: "refreshExchangeRates",
  method: "POST",
  path: "/api/info/exchange-rates/refresh",
};

// The cross-workspace corpus (ADR-098): both routes are pure computes, so the
// steps are the hand-written branches of the body schemas and the target
// resolution, then a seeded fuzz loop over hostile bodies (the area has no write
// to mutate, so there is no mutations twin).
const crossWorkspaceSteps: ParityStep[] = [
  {
    operationId: "computeRebalance",
    method: "POST",
    path: "/api/cross-workspace/rebalance",
    body: {},
  },
  {
    operationId: "computeRebalance",
    method: "POST",
    path: "/api/cross-workspace/rebalance",
    body: { model: "sixty_forty" },
  },
  {
    operationId: "computeRebalance",
    method: "POST",
    path: "/api/cross-workspace/rebalance",
    body: { model: "all_weather" },
  },
  {
    operationId: "computeRebalance",
    method: "POST",
    path: "/api/cross-workspace/rebalance",
    body: { model: "three_fund" },
  },
  {
    operationId: "computeRebalance",
    method: "POST",
    path: "/api/cross-workspace/rebalance",
    body: { model: "awesome" },
  },
  {
    operationId: "computeRebalance",
    method: "POST",
    path: "/api/cross-workspace/rebalance",
    body: { model: "sixty_forty", currency: "usd" },
  },
  {
    operationId: "computeRebalance",
    method: "POST",
    path: "/api/cross-workspace/rebalance",
    body: { targetWeights: { stocks: 60, bonds: 40 } },
  },
  {
    operationId: "computeRebalance",
    method: "POST",
    path: "/api/cross-workspace/rebalance",
    body: { targetWeights: { stocks: -1 } },
  },
  {
    operationId: "computeRebalance",
    method: "POST",
    path: "/api/cross-workspace/rebalance",
    body: { targetWeights: {} },
  },
  {
    operationId: "computeRebalance",
    method: "POST",
    path: "/api/cross-workspace/rebalance",
    body: { model: "growth" },
  },
  {
    operationId: "computeRebalance",
    method: "POST",
    path: "/api/cross-workspace/rebalance",
    body: { model: "toString" },
  },
  {
    operationId: "computeRebalance",
    method: "POST",
    path: "/api/cross-workspace/rebalance",
    body: { targetWeights: "hi", model: "sixty_forty" },
  },
  {
    operationId: "computeRebalance",
    method: "POST",
    path: "/api/cross-workspace/rebalance",
    body: { targetWeights: 0, model: "sixty_forty" },
  },
  {
    operationId: "computeRebalance",
    method: "POST",
    path: "/api/cross-workspace/rebalance",
    body: { targetWeights: { stocks: 60, bonds: 40 }, model: "awesome" },
  },
  {
    operationId: "computeRebalance",
    method: "POST",
    path: "/api/cross-workspace/rebalance",
    body: { model: "sixty_forty", availableCash: 50 },
  },
  {
    operationId: "computeRebalance",
    method: "POST",
    path: "/api/cross-workspace/rebalance",
    body: { model: "sixty_forty", availableCash: "abc" },
  },
  {
    operationId: "computeRebalance",
    method: "POST",
    path: "/api/cross-workspace/rebalance",
    body: { model: "sixty_forty", availableCash: -5 },
  },
  {
    operationId: "computeRebalance",
    method: "POST",
    path: "/api/cross-workspace/rebalance",
    body: { currency: 5, model: "sixty_forty" },
  },
  {
    operationId: "computeRebalance",
    method: "POST",
    path: "/api/cross-workspace/rebalance",
    body: { currency: "USD", model: "sixty_forty" },
  },
  {
    operationId: "computeRebalance",
    method: "POST",
    path: "/api/cross-workspace/rebalance",
    body: { currency: "CHF", model: "sixty_forty" },
  },
  {
    operationId: "computeRebalance",
    method: "POST",
    path: "/api/cross-workspace/rebalance",
    body: { targetWeights: { stocks: "50", bonds: "50" } },
  },
  {
    operationId: "computeRebalance",
    method: "POST",
    path: "/api/cross-workspace/rebalance",
    body: { targetWeights: { stocks: "abc" } },
  },
  {
    operationId: "computeRebalance",
    method: "POST",
    path: "/api/cross-workspace/rebalance",
    body: { targetWeights: { commodities: 1 } },
  },
  {
    operationId: "computeRebalance",
    method: "POST",
    path: "/api/cross-workspace/rebalance",
    body: { targetWeights: { stocks: 1, bonds: 1, gold: "x" } },
  },
  {
    operationId: "computeRebalance",
    method: "POST",
    path: "/api/cross-workspace/rebalance",
    body: { model: "sixty_forty", currency: null },
  },
  {
    operationId: "computeRebalance",
    method: "POST",
    path: "/api/cross-workspace/rebalance",
    body: { model: "sixty_forty", currency: "" },
  },
  {
    operationId: "computeRebalance",
    method: "POST",
    path: "/api/cross-workspace/rebalance",
    body: { targetWeights: { stocks: 0.1, bonds: 0.2, savings: 0.7 } },
  },
  {
    operationId: "computeCommitmentAwareCash",
    method: "POST",
    path: "/api/cross-workspace/commitment-aware-cash",
    body: {},
  },
  {
    operationId: "computeCommitmentAwareCash",
    method: "POST",
    path: "/api/cross-workspace/commitment-aware-cash",
    body: { reserveFloor: 100 },
  },
  {
    operationId: "computeCommitmentAwareCash",
    method: "POST",
    path: "/api/cross-workspace/commitment-aware-cash",
    body: { currency: "usd" },
  },
  {
    operationId: "computeCommitmentAwareCash",
    method: "POST",
    path: "/api/cross-workspace/commitment-aware-cash",
    body: { currency: null },
  },
  {
    operationId: "computeCommitmentAwareCash",
    method: "POST",
    path: "/api/cross-workspace/commitment-aware-cash",
    body: { reserveFloor: null },
  },
  {
    operationId: "computeCommitmentAwareCash",
    method: "POST",
    path: "/api/cross-workspace/commitment-aware-cash",
    body: { reserveFloor: "50" },
  },
  {
    operationId: "computeCommitmentAwareCash",
    method: "POST",
    path: "/api/cross-workspace/commitment-aware-cash",
    body: { reserveFloor: -5 },
  },
  {
    operationId: "computeCommitmentAwareCash",
    method: "POST",
    path: "/api/cross-workspace/commitment-aware-cash",
    body: { currency: "US" },
  },
  {
    operationId: "computeCommitmentAwareCash",
    method: "POST",
    path: "/api/cross-workspace/commitment-aware-cash",
    body: { currency: 12 },
  },
  {
    operationId: "computeCommitmentAwareCash",
    method: "POST",
    path: "/api/cross-workspace/commitment-aware-cash",
    body: { currency: "GBP" },
  },
  {
    operationId: "computeCommitmentAwareCash",
    method: "POST",
    path: "/api/cross-workspace/commitment-aware-cash",
    body: { currency: "CHF" },
  },
  {
    operationId: "computeCommitmentAwareCash",
    method: "POST",
    path: "/api/cross-workspace/commitment-aware-cash",
    body: { currency: "JPY" },
  },
  {
    operationId: "computeRebalance",
    method: "POST",
    path: "/api/cross-workspace/rebalance",
    body: { currency: "JPY", model: "sixty_forty" },
  },
  {
    operationId: "computeCommitmentAwareCash",
    method: "POST",
    path: "/api/cross-workspace/commitment-aware-cash",
    body: { currency: "USD", reserveFloor: 25.5 },
  },
  {
    operationId: "computeCommitmentAwareCash",
    method: "POST",
    path: "/api/cross-workspace/commitment-aware-cash",
    body: [],
  },
  {
    operationId: "computeCommitmentAwareCash",
    method: "POST",
    path: "/api/cross-workspace/commitment-aware-cash",
    body: { reserveFloor: 0.005 },
  },
  {
    operationId: "computeCommitmentAwareCash",
    method: "POST",
    path: "/api/cross-workspace/commitment-aware-cash",
    body: { zzz: 1 },
  },
];
const crossWorkspaceRandom = new Random(0x98a7);
const CROSS_MODELS = [
  "sixty_forty",
  "all_weather",
  "three_fund",
  "awesome",
  "growth",
  "toString",
  "SIXTY_FORTY",
  "",
  "sixty_fort y",
];
const CROSS_CURRENCIES = [
  "EUR",
  "usd",
  "USD",
  "GBP",
  "CHF",
  "JPY",
  "zzz",
  "12",
  "eU r",
  "",
  "USDT",
];
const CROSS_SLEEVES = [
  "stocks",
  "bonds",
  "gold",
  "commodities",
  "intl_stocks",
  "savings",
  "crypto",
  "real_estate",
];
const CROSS_WEIGHTS = [0.5, 60, -1, 0, "50", "abc", null, 0.25, 1e6];
while (crossWorkspaceSteps.length < 240) {
  if (crossWorkspaceRandom.chance(0.5)) {
    const body: Record<string, unknown> = {};
    if (crossWorkspaceRandom.chance(0.6))
      body.currency = crossWorkspaceRandom.pick(CROSS_CURRENCIES);
    const branch = crossWorkspaceRandom.pick([0, 1, 2, 3]);
    if (branch === 0) body.model = crossWorkspaceRandom.pick(CROSS_MODELS);
    else if (branch <= 2) {
      const weights: Record<string, unknown> = {};
      for (
        let sleeve = 0;
        sleeve <= crossWorkspaceRandom.pick([1, 2, 3]);
        sleeve++
      ) {
        weights[crossWorkspaceRandom.pick(CROSS_SLEEVES)] =
          crossWorkspaceRandom.pick(CROSS_WEIGHTS);
      }
      body.targetWeights = weights;
    }
    if (crossWorkspaceRandom.chance(0.4))
      body.availableCash = crossWorkspaceRandom.pick([
        100,
        -5,
        0,
        1e9,
        "1",
        "abc",
        null,
      ]);
    crossWorkspaceSteps.push({
      operationId: "computeRebalance",
      method: "POST",
      path: "/api/cross-workspace/rebalance",
      body,
    });
  } else {
    const body: Record<string, unknown> = {};
    if (crossWorkspaceRandom.chance(0.7))
      body.reserveFloor = crossWorkspaceRandom.pick([
        0,
        100,
        12.345,
        -1,
        "50",
        "abc",
        null,
        1e-4,
      ]);
    if (crossWorkspaceRandom.chance(0.5))
      body.currency = crossWorkspaceRandom.pick(CROSS_CURRENCIES);
    crossWorkspaceSteps.push({
      operationId: "computeCommitmentAwareCash",
      method: "POST",
      path: "/api/cross-workspace/commitment-aware-cash",
      body,
    });
  }
}

/** Columns and rows shared by the `analysisExtensions` parity area: money and quantity
 * units, and a month series whose April row carries missing cells. */
const analysisExtensionColumns = [
  { id: "month", label: "Month", type: "date" },
  { id: "currency", label: "Currency", type: "currency" },
  { id: "account", label: "Account", type: "string" },
  {
    id: "amount",
    label: "Amount",
    type: "decimal",
    unit: { kind: "money", currency: "EUR" },
  },
  {
    id: "units",
    label: "Units",
    type: "decimal",
    unit: { kind: "quantity", instrumentId: "inv-1" },
  },
];
const analysisExtensionRows = [
  {
    month: "2024-01-31",
    currency: "EUR",
    account: "checking",
    amount: "100.5",
    units: "2",
  },
  {
    month: "2024-02-29",
    currency: "EUR",
    account: "checking",
    amount: "50.25",
    units: "1",
  },
  {
    month: "2024-03-31",
    currency: "EUR",
    account: "savings",
    amount: "200",
    units: "4",
  },
  {
    month: "2024-04-30",
    currency: "EUR",
    account: "savings",
    amount: null,
    units: null,
  },
  {
    month: "2024-05-31",
    currency: "USD",
    account: "checking",
    amount: "75",
    units: "3",
  },
  {
    month: "2024-06-30",
    currency: "USD",
    account: "checking",
    amount: "25",
    units: "5",
  },
];
/** The same shape without missing cells, for the formula-model operations. */
const analysisExtensionCleanRows = analysisExtensionRows.slice(0, 3);
const analysisExtensionCleanColumns = analysisExtensionColumns.slice(0, 4);

// The admin corpus's pagination cursors: base64url of the cursor context over the
// seeded rows, deterministic on every re-record (the context's `filters` digest is
// sha256 of `JSON.stringify([])`).
const TAGS_CURSOR =
  "eyJ2IjoyLCJ0YWJsZSI6InRhZ3MiLCJvcmRlckNvbHVtbnMiOlsiaWQiXSwiZGlyIjoiQVNDIiwiZmlsdGVycyI6IjRmNTNjZGExOGMyYmFhMGMwMzU0YmI1ZjlhM2VjYmU1ZWQxMmFiNGQ4ZTExYmE4NzNjMmYxMTE2MTIwMmI5NDUiLCJ2YWx1ZXMiOlsiMSJdfQ";
const MV_CURSOR =
  "eyJ2IjoyLCJ0YWJsZSI6Im12X21vbnRobHlfc3VtbWFyeSIsIm9yZGVyQ29sdW1ucyI6WyJfX3N5c3RlbV9yb3dpZCJdLCJkaXIiOiJBU0MiLCJmaWx0ZXJzIjoiNGY1M2NkYTE4YzJiYWEwYzAzNTRiYjVmOWEzZWNiZTVlZDEyYWI0ZDhlMTFiYTg3M2MyZjExMTYxMjAyYjk0NSIsInZhbHVlcyI6WyIxIl19";

export const AREAS: Record<string, ParityArea> = {
  tags: {
    router: { module: "tags.ts", mountPath: "/api/tags" },
    seed: [
      `INSERT INTO tags (slug, color, is_active, created_at, updated_at) VALUES
        ('holiday', '#00aaff', 1, '${SEED_TIME}', '${SEED_TIME}'),
        ('rome-2020', NULL, 1, '${SEED_TIME}', '${SEED_TIME}'),
        ('archived', '#999999', 0, '${SEED_TIME}', '${SEED_TIME}'),
        ('business', NULL, 1, '${SEED_TIME}', '${SEED_TIME}')`,
    ],
    steps: [
      { operationId: "getTags", method: "GET", path: "/api/tags" },
      { operationId: "getTags", method: "GET", path: "/api/tags?active=all" },
      { operationId: "getTags", method: "GET", path: "/api/tags?active=false" },
      { operationId: "getTags", method: "GET", path: "/api/tags?active=0" },
      { operationId: "getTags", method: "GET", path: "/api/tags?active=bogus" },
      {
        operationId: "getTags",
        method: "GET",
        path: "/api/tags?active=all&limit=2&offset=1",
      },
      { operationId: "getTags", method: "GET", path: "/api/tags?limit=2" },
      { operationId: "getTags", method: "GET", path: "/api/tags?offset=1" },
      {
        operationId: "getTags",
        method: "GET",
        path: "/api/tags?limit=abc&offset=-3",
      },
      { operationId: "getTags", method: "GET", path: "/api/tags?limit=5000" },
      { operationId: "getTags", method: "GET", path: "/api/tags?limit=" },
      {
        operationId: "createTag",
        method: "POST",
        path: "/api/tags",
        body: { slug: "  Groceries   Weekly!! ", color: "#ff0000" },
      },
      {
        operationId: "createTag",
        method: "POST",
        path: "/api/tags",
        body: { slug: "groceries-weekly", color: "#00ff00" },
      },
      {
        operationId: "createTag",
        method: "POST",
        path: "/api/tags",
        body: { slug: "Archived" },
      },
      {
        operationId: "createTag",
        method: "POST",
        path: "/api/tags",
        body: { slug: "rome 2020", color: "#123456" },
      },
      {
        operationId: "createTag",
        method: "POST",
        path: "/api/tags",
        body: { slug: "Café İstanbul", color: null },
      },
      { operationId: "createTag", method: "POST", path: "/api/tags", body: {} },
      {
        operationId: "createTag",
        method: "POST",
        path: "/api/tags",
        body: { slug: "" },
      },
      {
        operationId: "createTag",
        method: "POST",
        path: "/api/tags",
        body: { slug: "!!!" },
      },
      {
        operationId: "createTag",
        method: "POST",
        path: "/api/tags",
        body: { slug: 5 },
      },
      {
        operationId: "createTag",
        method: "POST",
        path: "/api/tags",
        body: { slug: "x", color: 5 },
      },
      {
        operationId: "createTag",
        method: "POST",
        path: "/api/tags",
        body: { slug: true, color: [] },
      },
      { operationId: "createTag", method: "POST", path: "/api/tags", body: [] },
      { operationId: "createTag", method: "POST", path: "/api/tags" },
      {
        operationId: "createTag",
        method: "POST",
        path: "/api/tags",
        body: { slug: "extra", unknown: 1 },
      },
      { operationId: "getTags", method: "GET", path: "/api/tags?active=all" },
    ],
  },
  settings: {
    router: { module: "settings.ts", mountPath: "/api/settings" },
    seed: [
      `INSERT INTO user_settings (key, value, updated_at) VALUES
        ('app_settings', vision_jsonb('{"defaultCurrency":"USD","defaultPageSize":25,"adminMode":true}'), '${SEED_TIME}'),
        ('theme_settings', vision_jsonb('{"mode":"light"}'), '${SEED_TIME}'),
        ('cost_basis_method', vision_jsonb('"fifo"'), '${SEED_TIME}'),
        ('onboarding_complete', vision_jsonb('"true"'), '${SEED_TIME}'),
        ('legacy_blob', vision_jsonb('"{\\"a\\":[1,2.5,null]}"'), '${SEED_TIME}'),
        ('legacy_text', vision_jsonb('"not json {"'), '${SEED_TIME}'),
        ('widget_visibility', vision_jsonb('{"a":true,"b":false}'), '${SEED_TIME}'),
        ('10', vision_jsonb('1.50'), '${SEED_TIME}'),
        ('9', vision_jsonb('[{"z":1,"a":{"y":null}}]'), '${SEED_TIME}')`,
    ],
    steps: [
      list(),
      list("?withBaselines=true"),
      list("?withBaselines=false"),
      list("?withBaselines=yes"),
      list("?withBaselines=TRUE"),
      list("?withBaselines="),
      list("?withBaselines=true&withBaselines=false"),
      read("app_settings"),
      read("onboarding_complete"),
      read("cost_basis_method"),
      read("legacy_blob"),
      read("legacy_text"),
      read("10"),
      read("includeTransfers"),
      read("dashboard_settings"),
      read("brokerage_cash_category_ids"),
      read("nope"),
      read("constructor"),
      read("a%20b"),
      // Conditional single-key saves.
      save("includeTransfers", true),
      save("includeTransfers", true),
      save("includeTransfers", false, { exists: true, value: true }),
      save("includeTransfers", true, { exists: true, value: true }),
      save(
        "app_settings",
        { defaultCurrency: "EUR", nested: { b: 1, a: [2, { c: 3 }] } },
        {
          exists: true,
          value: {
            adminMode: true,
            defaultPageSize: 25.0,
            defaultCurrency: "USD",
          },
        },
      ),
      read("app_settings"),
      save("onboarding_complete", true, { exists: true, value: "true" }),
      read("onboarding_complete"),
      save("cost_basis_method", "lifo", { exists: true, value: "fifo" }),
      save(
        "widget_visibility",
        jsonText('{"__proto__":{"x":1},"c":true,"2":false}'),
        {
          exists: true,
          value: { b: false, a: true },
        },
      ),
      read("widget_visibility"),
      save(
        "portfolio_tax_adjustments_v1",
        jsonText('{"__proto__":{},"2024:1":{"amount":5},"7":{}}'),
      ),
      read("portfolio_tax_adjustments_v1"),
      // Key and body guards.
      save("bogus_key", 1),
      save("constructor", 1),
      save("prototype", 1),
      save(LONG_KEY, 1),
      {
        operationId: "saveSetting",
        method: "PUT",
        path: "/api/settings/includeTransfers",
        body: { expected: NEW },
      },
      {
        operationId: "saveSetting",
        method: "PUT",
        path: "/api/settings/includeTransfers",
        body: {},
      },
      {
        operationId: "saveSetting",
        method: "PUT",
        path: "/api/settings/includeTransfers",
        body: [],
      },
      {
        operationId: "saveSetting",
        method: "PUT",
        path: "/api/settings/includeTransfers",
      },
      {
        operationId: "saveSetting",
        method: "PUT",
        path: "/api/settings/bogus",
        body: {},
      },
      save("includeTransfers", true, { exists: true }),
      save("includeTransfers", true, { exists: false, value: true }),
      save("includeTransfers", true, { exists: "yes" }),
      save("includeTransfers", true, { exists: false, extra: 1 }),
      save("includeTransfers", true, null),
      save("includeTransfers", true, [NEW]),
      save("includeTransfers", null),
      // Value schemas.
      save("dashboard_settings", { excludedCategoryIds: "1" }),
      save("dashboard_settings", { excludedCategoryIds: [1, "2", "x"] }),
      save("dashboard_settings", { excludedCategoryIds: [1, [2, [3, null]]] }),
      save("dashboard_settings", { excludedCategoryIds: [{}] }),
      save("dashboard_settings", { excludedCategoryIds: [null] }),
      save("dashboard_settings", { excludedCategoryIds: [0] }),
      save("dashboard_settings", { excludedCategoryIds: [2147483648] }),
      save("dashboard_settings", { excludedCategoryIds: [1.5] }),
      save("dashboard_settings", { excludedCategoryIds: ["1e3"] }),
      save("dashboard_settings", { excludedCategoryIds: [true] }),
      save("dashboard_settings", {
        excludedRecipientIds: 7,
        excludeHiddenCategories: "yes",
        exclusionScope: "x",
      }),
      save("dashboard_settings", []),
      save("dashboard_settings", {
        excludedCategoryIds: ["03", 4, "2147483647"],
        extra: { keep: [true] },
      }),
      read("dashboard_settings"),
      save("theme_settings", {
        mode: "dim",
        schedule: { lightFrom: "7:00", darkFrom: "24:00" },
        variant: 5,
      }),
      save("theme_settings", { schedule: null }),
      save("theme_settings", {
        schedule: { lightFrom: "23:59", darkFrom: "19:60" },
      }),
      save("theme_settings", "dark"),
      save("cost_basis_method", "avg"),
      save("cost_basis_method", 5),
      save("includeTransfers", "true"),
      save("onboarding_complete", 1),
      save("fx_full_history_repair_done", []),
      save("app_settings", []),
      save("backup_settings", null),
      save("services_settings", "x"),
      save("dismissed_recurring_patterns", {}),
      save("dismissed_recurring_patterns", [1, "a", null, { b: 2 }]),
      save("brokerage_cash_category_ids", {
        dividend: 1.5,
        interest: 0,
        fee: null,
        tax: 2147483648,
        extra: 1,
      }),
      save("brokerage_cash_category_ids", { dividend: null }),
      save("brokerage_cash_category_ids", {
        dividend: 9007199254740993,
        interest: -9007199254740993,
        fee: "1",
        tax: true,
      }),
      save(
        "brokerage_cash_category_ids",
        jsonText(
          '{"dividend":1,"interest":2,"fee":3,"tax":4,"__proto__":5,"z":6}',
        ),
      ),
      save("brokerage_cash_category_ids", {
        dividend: 1,
        interest: null,
        fee: 3,
        tax: null,
      }),
      save("rebalance_plans", [
        { id: "", name: "   ", targetWeights: {}, cashCap: -1 },
      ]),
      save("rebalance_plans", [
        { id: "p1", name: "x".repeat(81), targetWeights: { a: "abc", b: 1 } },
      ]),
      save("rebalance_plans", [
        { id: "p1", name: "ok", targetWeights: { a: 0, b: "0", c: null } },
      ]),
      save("rebalance_plans", [{ id: "p1", name: "ok", targetWeights: [1] }]),
      save("rebalance_plans", [
        { id: "p1", name: "  ﻿", targetWeights: { a: [2] }, cashCap: "x" },
      ]),
      save("rebalance_plans", [{ id: 1, name: null }]),
      save("rebalance_plans", [
        { name: "n", targetWeights: { a: "Infinity" } },
      ]),
      save("rebalance_plans", [
        { id: "p", name: "n", targetWeights: { a: "-0x10", b: "0x10" } },
      ]),
      save(
        "rebalance_plans",
        Array.from({ length: 51 }, () => ({ id: "" })),
      ),
      save("rebalance_plans", [
        {
          id: "p1",
          name: "Core 🚀",
          targetWeights: { "2": "0.5", "10": 0.5, eq: [1], bond: " 1e-1 " },
          cashCap: "100",
          note: { keep: true },
        },
      ]),
      read("rebalance_plans"),
      save("belgian_tax_profile", {
        communalSurchargePercent: 70,
        grossAnnualIncome: -1,
        unionDues: 1e13,
        dependentChildren: 1.5,
        serviceVoucherCount: 1001,
        taxYear: 1800,
        cadastralCentimesOverride: 100001,
        selfEmployedIncomeKind: "wages",
        additionalResidences: [
          { cadastralIncome: "x", centimesOverride: null },
          3,
        ],
        unknownField: "kept",
      }),
      save("belgian_tax_profile", {
        grossAnnualIncome: null,
        taxYear: 2024,
        selfEmployedIncomeKind: "fees",
        extra: "keep",
      }),
      save("belgian_tax_profile", null),
      save("belgian_tax_profile_snapshots_v1", {
        "2024": { taxYear: "x" },
        abc: 5,
        "1": { mortgageStartYear: 2201 },
      }),
      save("belgian_tax_profile_snapshots_v1", []),
      save("belgian_tax_profile_snapshot_meta_v1", {
        "2024": { frozenCalculation: { federalPITTotal: 1 } },
        "2023": { frozenCalculation: 5 },
        x: { frozenHouseholdResult: null },
        y: [],
      }),
      save("belgian_tax_profile_snapshot_meta_v1", {
        "2024": { frozenCalculation: { federalPITBeforeExemption: 1 } },
      }),
      save("portfolio_tax_classifications_v1", { "12": 5, "13": {} }),
      // Household (ADR-200).
      save("belgian_tax_household_v2", household(2024)),
      read("belgian_tax_household_v2"),
      save("belgian_tax_household_v2", {}),
      save("belgian_tax_household_v2", []),
      save(
        "belgian_tax_household_v2",
        household(2024.5, {
          version: 3,
          region: "x",
          communalSurchargePercent: 10,
        }),
      ),
      save("belgian_tax_household_v2", household(2024, { partners: [] })),
      save(
        "belgian_tax_household_v2",
        household(2024, {
          partners: [partner("A", []), partner("B", []), partner("B", [])],
        }),
      ),
      save(
        "belgian_tax_household_v2",
        household(2024, {
          partners: [
            partner("B", [
              {
                id: "act_x",
                kind: "employee",
                grossIncome: 1,
                netProfessionalIncome: 5,
                pensionKind: "other",
              },
              {
                id: "act_x",
                kind: "pension",
                grossIncome: 1,
                pensionKind: "other",
              },
            ]),
            partner("B", [
              {
                id: "act_y",
                kind: "net_professional_amount",
                grossIncome: 1,
                netProfessionalIncome: 1,
              },
            ]),
          ],
          relationship: {
            events: [
              { id: "e1", kind: "death", date: "2024-01-01" },
              {
                id: "e2",
                kind: "marriage",
                date: "2024-01-02",
                partnerId: "A",
              },
            ],
          },
          dependents: { children: 1, otherPersons: 0, claimantPartnerId: "A" },
          home: {
            cadastralIncome: 0,
            mortgageInterestPaid: 0,
            mortgageCreditPartnerId: "A",
          },
        }),
      ),
      save(
        "belgian_tax_household_v2",
        household(2024, {
          partners: [
            partner(
              "A",
              [
                {
                  id: "bad",
                  kind: "employee",
                  grossIncome: 1,
                  startDate: "2024-02-30",
                  endDate: "2023-02-29",
                  label: "é".repeat(201),
                  sourceRefs: Array.from({ length: 101 }, () => 5),
                },
                {
                  id: `act_${"a".repeat(65)}`,
                  kind: "wizard",
                  grossIncome: -1,
                  startDate: "2000-02-29",
                },
              ],
              {
                professionalExpenses: {
                  remuneration: { method: "actual", actualAmount: 5 },
                  bogus: {},
                  fees: { method: "x" },
                },
                reductions: {
                  personalPensionContributions: 1,
                  pensionScheme: "1000",
                },
                displayName: "n".repeat(81),
                birthYear: 1899,
              },
            ),
          ],
          relationship: {
            events: Array.from({ length: 51 }, () => 1),
            deathYearElection: "x",
          },
          dependents: { children: -1 },
          home: {
            cadastralIncome: 0,
            mortgageInterestPaid: 0,
            additionalResidences: [
              { cadastralIncome: 1, region: "mars", label: 5 },
            ],
            mortgageSharePartnerB: 101,
          },
          taxIncomeCategoryIds: [1, 0, 2.5],
          migratedFrom: {
            fromVersion: 2,
            unmappedFields: [
              { field: "x" },
              { field: "y", note: "n", value: { any: 1 } },
            ],
          },
        }),
      ),
      save(
        "belgian_tax_household_v2",
        household(2024, { partners: Array.from({ length: 3 }, () => 1) }),
      ),
      save("belgian_tax_household_snapshots_v2", {
        "2024": household(2025),
        "24": household(24),
      }),
      save("belgian_tax_household_snapshots_v2", {
        "2024": household(2025),
        "2023": household(2023),
      }),
      save("belgian_tax_household_snapshots_v2", {
        "2025": household(2025, { partners: [] }),
        "2026": household(2027),
      }),
      save("belgian_tax_household_snapshots_v2", { "2024": household(2024) }),
      // Bulk saves.
      bulk({}),
      { operationId: "saveSettings", method: "PUT", path: "/api/settings" },
      bulk([]),
      bulk({ settings: [], expected: [] }),
      bulk({ settings: { nope: 1, includeTransfers: true }, expected: {} }),
      bulk(jsonText('{"settings":{"__proto__":1}}')),
      bulk({
        settings: { includeTransfers: true, constructor: 1 },
        expected: {},
      }),
      bulk({ settings: { [LONG_KEY]: 1 }, expected: {} }),
      bulk({ settings: { includeTransfers: true }, expected: {} }),
      bulk({
        settings: { includeTransfers: true },
        expected: { includeTransfers: { exists: true } },
      }),
      bulk({
        settings: { onboarding_complete: 1, includeTransfers: "x" },
        expected: { includeTransfers: NEW, onboarding_complete: NEW },
      }),
      bulk({ settings: {}, expected: {} }),
      bulk({
        settings: {
          widget_visibility: { d: 1 },
          services_settings: { keepServicesOnQuit: true },
        },
        expected: {
          services_settings: NEW,
          widget_visibility: { exists: true, value: { c: true, "2": false } },
          extra: 1,
        },
      }),
      bulk({
        settings: {
          theme_settings: { mode: "dark" },
          backup_settings: { backupDir: "/x" },
        },
        expected: {
          backup_settings: NEW,
          theme_settings: { exists: true, value: { mode: "dark" } },
        },
      }),
      read("backup_settings"),
      read("services_settings"),
      list("?withBaselines=true"),
    ],
  },
  "exchange-rates": {
    router: { module: "info/rates.ts", mountPath: "/api/info" },
    // Every latest rate is dated after any replay day: the Swift backend reports is_stale when
    // any latest rate predates today (Astra report 4, finding 13), Bun only for the first
    // currency, so only an all-fresh seed records the same is_stale and no background refresh.
    seed: [
      `INSERT INTO exchange_rates (currency_code, rate_to_eur, rate_date, is_latest, fetched_at, updated_at) VALUES
        ${RATE_ROW("AUD", "0.61", "2099-01-01", 1, "2025-03-02T10:00:00.123456Z")},
        ${RATE_ROW("USD", "0.9123456789", "2099-01-02", 1)},
        ${RATE_ROW("USD", "0.95", "2024-12-31", 0)},
        ${RATE_ROW("GBP", "1.18", "2099-01-02", 1)},
        ${RATE_ROW("XYZ", "123.4567", "2099-01-02", 1)}`,
    ],
    fetch: {
      [ECB_DAILY]: {
        status: 200,
        body: [
          `<?xml version="1.0" encoding="UTF-8"?>`,
          `<gesmes:Envelope><Cube><Cube time='2025-03-03'>`,
          `<Cube currency='USD' rate='1.0812'/>`,
          `<Cube currency="GBP" rate="0.83465" />`,
          `<Cube\tcurrency='JPY'\nrate="162.2.5"/>`,
          `<Cube currency='CHF' rate='0.00001'/>`,
          `<Cube currency='SEK' rate='.'/>`,
          `<Cube currency='usd' rate='1'/>`,
          `<Cube currency='NOK' rate='11.5'/><Cube currency='NOK' rate='11.75'/>`,
          `</Cube></Cube></gesmes:Envelope>`,
        ].join("\n"),
      },
      [ER_API_LATEST]: {
        status: 200,
        body: JSON.stringify({
          result: "success",
          rates: {
            EUR: 1,
            USD: 1.09,
            AED: 3.97,
            "123": 2,
            KWD: "0.33",
            ZWL: 1e6,
            XAU: 0.00005,
            QAR: 3.93,
          },
        }),
      },
    },
    steps: [
      ratesList(),
      ratesList("?db_only=true"),
      ratesList("?db_only=1"),
      ratesList("?db_only=yes"),
      ratesList("?db_only=FALSE"),
      ratesList("?db_only=true&db_only=false"),
      ratesRefresh,
      ratesList("?db_only=true"),
    ],
  },
  accounts: {
    router: { module: "accounts.ts", mountPath: "/api/accounts" },
    seed: [
      `INSERT INTO recipients (id, name, normalized_name, created_at, updated_at) VALUES
        (1, 'Shop', 'shop', '${SEED_TIME}', '${SEED_TIME}')`,
      `INSERT INTO accounts (id, name, display_name, institution, currency, type, liquidity_class, spendable,
         in_net_worth, tax_wrapper, owner, multi_currency_cash, has_cash_sleeve, funding_account_id, is_active,
         closed_at, created_at, updated_at, import_identity) VALUES
        (1, 'Main', 'Main account', 'KBC', 'EUR', 'checking', 'liquid', 1, 1, 'none', 'me', 0, 1, NULL, 1, NULL,
         '${SEED_TIME}', '${SEED_TIME}', '00000000-0000-4000-8000-000000000001'),
        (2, 'Travel', NULL, NULL, 'USD', 'savings', 'semi_liquid', 0, 1, 'none', 'joint', 1, 1, NULL, 1, NULL,
         '${SEED_TIME}', '${SEED_TIME}', '00000000-0000-4000-8000-000000000002'),
        (3, 'Old', NULL, NULL, 'EUR', 'checking', 'liquid', 1, 0, 'none', 'partner', 0, 1, NULL, 0,
         '2025-02-01T08:00:00.000000Z', '${SEED_TIME}', '${SEED_TIME}', '00000000-0000-4000-8000-000000000003'),
        (4, 'Broker', NULL, 'Bolero', 'EUR', 'brokerage', 'liquid', 1, 1, 'tax_advantaged', 'me', 0, 1, 1, 1, NULL,
         '${SEED_TIME}', '${SEED_TIME}', '00000000-0000-4000-8000-000000000004'),
        (5, 'Empty', NULL, NULL, 'GBP', 'wallet', 'illiquid', 0, 1, 'none', 'me', 0, 0, 4, 1, NULL,
         '${SEED_TIME}', '${SEED_TIME}', '00000000-0000-4000-8000-000000000005'),
        (6, 'Loan', NULL, NULL, 'EUR', 'liability', 'illiquid', 0, 1, 'pension', 'me', 0, 1, NULL, 1, NULL,
         '${SEED_TIME}', '${SEED_TIME}', '00000000-0000-4000-8000-000000000006')`,
      `INSERT INTO exchange_rates (currency_code, rate_to_eur, rate_date, is_latest, fetched_at, updated_at) VALUES
        ${RATE_ROW("USD", "0.9", "2025-01-02", 1)},
        ${RATE_ROW("GBP", "1.15", "2025-01-02", 1)},
        ${RATE_ROW("JPY", "0", "2025-01-02", 1)}`,
      `INSERT INTO transactions (id, date, amount, currency, balance, recipient_id, account_id, is_active, bank_sequence,
         created_at, updated_at) VALUES
        (1, '2024-01-05', vision_numeric('100', 18, 4), 'EUR', NULL, 1, 1, 1, NULL, '${SEED_TIME}', '${SEED_TIME}'),
        (2, '2024-01-10', vision_numeric('-20.125', 18, 4), 'EUR', vision_numeric('1000', 18, 4), 1, 1, 1, NULL,
         '${SEED_TIME}', '${SEED_TIME}'),
        (3, '2024-01-10', vision_numeric('5.005', 18, 4), 'EUR', NULL, 1, 1, 1, vision_numeric('7', 18, 0),
         '${SEED_TIME}', '${SEED_TIME}'),
        (4, '2024-02-01', vision_numeric('-0.015', 18, 4), 'EUR', NULL, 1, 1, 1, NULL, '${SEED_TIME}', '${SEED_TIME}'),
        (5, '2024-02-02', vision_numeric('999', 18, 4), 'EUR', NULL, 1, 1, 0, NULL, '${SEED_TIME}', '${SEED_TIME}'),
        (6, '2099-01-01', vision_numeric('50', 18, 4), 'EUR', NULL, 1, 1, 1, NULL, '${SEED_TIME}', '${SEED_TIME}'),
        (7, '2024-03-01', vision_numeric('250.5', 18, 4), 'USD', NULL, 1, 2, 1, NULL, '${SEED_TIME}', '${SEED_TIME}'),
        (8, '2024-03-02', vision_numeric('40', 18, 4), 'EUR', NULL, 1, 2, 1, NULL, '${SEED_TIME}', '${SEED_TIME}'),
        (9, '2024-03-03', vision_numeric('12', 18, 4), 'CHF', NULL, 1, 2, 1, NULL, '${SEED_TIME}', '${SEED_TIME}'),
        (10, '2024-03-04', vision_numeric('-3.3333', 18, 4), 'GBP', vision_numeric('77.7777', 18, 4), 1, 2, 1, NULL,
         '${SEED_TIME}', '${SEED_TIME}'),
        (11, '2024-03-05', vision_numeric('8', 18, 4), 'JPY', NULL, 1, 2, 1, NULL, '${SEED_TIME}', '${SEED_TIME}'),
        (12, '2024-04-01', vision_numeric('-1500', 18, 4), 'EUR', NULL, 1, 6, 1, NULL, '${SEED_TIME}', '${SEED_TIME}'),
        (13, '2024-05-01', vision_numeric('0', 18, 4), 'EUR', NULL, 1, 3, 1, NULL, '${SEED_TIME}', '${SEED_TIME}'),
        (14, '2024-05-02', vision_numeric('0.004', 18, 4), 'USD', NULL, 1, 4, 1, NULL, '${SEED_TIME}', '${SEED_TIME}')`,
      `INSERT INTO account_statement_balances (account_id, currency, balance, balance_date) VALUES
        (1, 'EUR', vision_numeric('1100.5', 18, 4), '2024-03-31'),
        (1, 'USD', vision_numeric('3', 18, 4), '2024-03-30'),
        (6, 'USD', vision_numeric('-10', 18, 4), '2024-04-30')`,
    ],
    steps: [
      accounts(),
      accounts("?active=all"),
      accounts("?active=false"),
      accounts("?active=all&limit=2&offset=1"),
      accounts("?offset=4"),
      accounts("?limit=0"),
      accountCreate({
        name: "  Savings Two  ",
        currency: "usd",
        type: "savings",
        owner: "partner",
        spendable: false,
      }),
      accountCreate({ name: "main" }),
      accountCreate({ name: " MAIN " }),
      accountCreate({}),
      accountCreate({ name: "   " }),
      accountCreate({ name: 5 }),
      accountCreate({
        name: "Bad",
        type: "stock",
        owner: "kids",
        liquidity_class: 1,
        tax_wrapper: null,
      }),
      accountCreate({ name: "Cur", currency: null }),
      accountCreate({ name: "Cur", currency: "EURO" }),
      accountCreate({ name: "Cur", currency: "" }),
      accountCreate({ name: "Fund", funding_account_id: "1e3" }),
      accountCreate({ name: "Fund", funding_account_id: true }),
      accountCreate({ name: "Fund", funding_account_id: 999 }),
      accountCreate({
        name: "Fund",
        funding_account_id: "4",
        display_name: null,
        institution: "  ING ",
      }),
      accountCreate({
        name: "Stmt",
        statement_balance: 1,
        statement_balance_date: "2024-01-01",
      }),
      accountCreate({
        name: "Flags",
        spendable: "yes",
        in_net_worth: 1,
        is_active: false,
        extra: { a: 1 },
      }),
      accountCreate({ name: "Clear", display_name: 5, institution: [] }),
      accountCreate([]),
      { operationId: "createAccount", method: "POST", path: "/api/accounts" },
      accountUpdate("2", {
        name: "Travel USD",
        display_name: "  ",
        institution: null,
      }),
      accountUpdate("2", { is_active: false }),
      accountUpdate("2", { is_active: false, in_net_worth: true }),
      accountUpdate("2", { is_active: true }),
      accountUpdate("1", { funding_account_id: 5 }),
      accountUpdate("1", { funding_account_id: 1 }),
      accountUpdate("1", { funding_account_id: "abc" }),
      accountUpdate("5", { funding_account_id: null, owner: "joint" }),
      accountUpdate("4", { name: "travel usd" }),
      accountUpdate("4", {}),
      accountUpdate("999", { name: "Nobody" }),
      accountUpdate("999", {}),
      accountUpdate("999", { is_active: true }),
      accountUpdate("abc", { name: "x" }),
      accountUpdate("0", { name: "x" }),
      accountUpdate("6", { statement_balance: 5 }),
      accountUpdate("6", {
        type: "checking",
        currency: "gbp",
        has_cash_sleeve: false,
        multi_currency_cash: true,
      }),
      accountDelete("1"),
      accountDelete("3"),
      accountDelete("5"),
      accountDelete("5"),
      accountDelete("abc"),
      accountDelete("1.5"),
      statementPut("1", "EUR", { balance: 1200.25, date: "2024-04-30" }),
      statementPut("1", "usd", { balance: "-3.33335", date: "2024-02-29" }),
      statementPut("1", "gbp%20", {
        balance: 0,
        date: "2024-01-01",
        extra: true,
      }),
      statementPut("2", "JPY", { balance: "1e3", date: ["2024-05-01"] }),
      statementPut("2", "CHF", { balance: true, date: "2024-05-01" }),
      statementPut("2", "CHF", { balance: "", date: "2024-05-01" }),
      statementPut("2", "CHF", { balance: [7], date: "2024-05-01" }),
      statementPut("2", "CHF", { balance: 1e-7, date: "2024-05-01" }),
      statementPut("2", "CHF", { balance: 123456.78905, date: "2024-05-01" }),
      statementPut("6", "EUR", { balance: null, date: "2024-05-01" }),
      statementPut("6", "EUR", { balance: 5, date: null }),
      statementPut("6", "EUR", { balance: 5 }),
      statementPut("6", "EUR", { date: "2024-05-01" }),
      statementPut("6", "EUR", {}),
      statementPut("6", "EUR", []),
      statementPut("6", "EUR"),
      statementPut("6", "EUR", { balance: "abc", date: "2024-02-30" }),
      statementPut("6", "EUR", { balance: 1e12, date: "0050-01-01" }),
      statementPut("6", "EUR", { balance: 1e12 + 1, date: "2024-13-01" }),
      statementPut("6", "EUR", { balance: -1e12, date: " 2024-01-01" }),
      statementPut("6", "EUR", { balance: "Infinity", date: 20240101 }),
      statementPut("6", "EURO", { balance: 1, date: "2024-01-01" }),
      statementPut("6", "E1R", { balance: 1, date: "2024-01-01" }),
      statementPut("999", "EUR", { balance: 1, date: "2024-01-01" }),
      statementPut("999", "EURO", { balance: 1, date: "2024-01-01" }),
      statementPut("abc", "EUR", { balance: 1, date: "2024-01-01" }),
      statementPut("6", "%C3%A9ur", { balance: 1, date: "2024-01-01" }),

      // P14 — the remaining account operations: portfolio-lot preview, close,
      // merge preview/merge, opening-balance anchors and reconcile. The steps
      // run on the state the earlier steps left: accounts 1, 2, 3, 4 and 6
      // exist (5 was deleted), 3 is inactive, and the statement puts above
      // rewrote the seeded readings.
      accountLotPreview("4"),
      accountLotPreview("999"),
      accountClose("3", {}),
      accountClose("3", { balance_handling: "closer" }),
      accountClose("3", { balance_handling: "preserve" }),
      accountMergePreview("2"),
      accountMergePreview("2", "?into=2"),
      accountMergePreview("2", "?into=1e3"),
      accountMergePreview("2", "?into=999"),
      accountMergePreview("999", "?into=1"),
      accountMergePreview("2", "?into=1"),
      accountOpeningBalance("4", {
        balance: "800.125",
        date: "2024-06-01",
      }),
      accountOpeningBalance("4", {
        balance: 850,
        date: "2024-01-01",
      }),
      accountOpeningBalance("6", {
        balance: 5,
        date: "2024-04-01",
        currency: "eur",
      }),
      accountOpeningBalance("1", {}),
      accountOpeningBalance("1", { balance: "abc", date: "2024-13-01" }),
      accountOpeningBalance("1", {
        balance: 5,
        date: "2024-01-01",
        currency: "EURO",
      }),
      accountOpeningBalance("999", { balance: 5, date: "2024-01-01" }),
      accountMerge("1", { source_ids: [1] }),
      accountMerge("1", {}),
      accountMerge("1", []),
      accountMerge("1", { source_ids: ["abc"] }),
      accountMerge("1", { source_ids: [3] }),
      accountMerge("4", { source_ids: [1] }),
      accountMerge("4", { source_ids: [6] }),
      accountCreate({ name: "Depend", funding_account_id: 4 }),
      accountMerge("1", { source_ids: [4] }),
      accountReconcile("999", { mode: "accept" }),
      accountReconcile("2", {}),
      accountReconcile("2", { mode: "accept" }),
      accountReconcile("2", { mode: "accept", currency: "CHF" }),
      accountReconcile("1", { mode: "bogus", currency: "EURO" }),
      accountReconcile("1", { mode: "adjustment" }),
      accountReconcile("1", { mode: "accept" }),
      accountReconcile("6", { mode: "adjustment", currency: "usd" }),
      accountClose("2", { balance_handling: "adjustment" }),
      accountClose("2", { balance_handling: "adjustment" }),
      accounts("?active=all"),
    ],
  },
  splits: {
    router: { module: "splits.ts", mountPath: "/api/splits" },
    seed: [
      `INSERT INTO recipients (id, name, normalized_name, primary_recipient_id, notes, is_active, created_at, updated_at) VALUES
        (1, 'Alice', 'alice', NULL, NULL, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (2, 'Alicia', 'alicia', 1, 'alias', 1, '${SEED_TIME}', '${SEED_TIME}'),
        (3, 'Bob', 'bob', NULL, NULL, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (4, 'Carol', 'carol', 3, NULL, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (5, 'Dora', 'dora', NULL, NULL, 1, '${SEED_TIME}', '${SEED_TIME}')`,
      `INSERT INTO accounts (id, name, display_name, institution, currency, type, liquidity_class, spendable,
         in_net_worth, tax_wrapper, owner, multi_currency_cash, has_cash_sleeve, funding_account_id, is_active,
         closed_at, created_at, updated_at, import_identity) VALUES
        (1, 'Main', 'Main account', 'KBC', 'EUR', 'checking', 'liquid', 1, 1, 'none', 'me', 0, 1, NULL, 1, NULL,
         '${SEED_TIME}', '${SEED_TIME}', '00000000-0000-4000-8000-000000000011'),
        (2, 'Travel', NULL, NULL, 'USD', 'savings', 'semi_liquid', 0, 1, 'none', 'joint', 1, 1, NULL, 1, NULL,
         '${SEED_TIME}', '${SEED_TIME}', '00000000-0000-4000-8000-000000000012')`,
      `INSERT INTO exchange_rates (currency_code, rate_to_eur, rate_date, is_latest, fetched_at, updated_at) VALUES
        ${RATE_ROW("USD", "0.9", "2025-01-02", 1)},
        ${RATE_ROW("GBP", "1.15", "2025-01-02", 1)}`,
      `INSERT INTO transactions (id, date, amount, currency, memo, recipient_id, account_id, is_active, created_at,
         updated_at) VALUES
        (1, '2024-01-05', vision_numeric('100', 18, 4), 'EUR', 'Groceries', 1, 1, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (2, '2024-01-20', vision_numeric('-60', 18, 4), 'EUR', 'Concert', 3, 1, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (3, '2024-01-25', vision_numeric('250.5', 18, 4), 'USD', 'Hotel', 4, 2, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (4, '2024-02-01', vision_numeric('30', 18, 4), 'CHF', 'Ski pass', 3, 2, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (5, '2024-02-10', vision_numeric('0', 18, 4), 'EUR', 'Free', 5, 1, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (6, '2024-02-15', vision_numeric('80', 18, 4), 'EUR', 'Dinner', 1, 1, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (7, '2024-02-20', vision_numeric('100', 18, 4), 'EUR', 'Tickets', 5, 1, 1, '${SEED_TIME}', '${SEED_TIME}')`,
      `INSERT INTO transaction_splits (id, transaction_id, recipient_id, amount, note, is_settled, created_at, updated_at) VALUES
        (1, 1, 1, vision_numeric('40', 18, 4), NULL, 0, '${SEED_TIME}', '${SEED_TIME}'),
        (2, 2, 3, vision_numeric('60', 18, 4), 'full share', 0, '${SEED_TIME}', '${SEED_TIME}'),
        (3, 3, 4, vision_numeric('100', 18, 4), NULL, 0, '${SEED_TIME}', '${SEED_TIME}'),
        (4, 4, 3, vision_numeric('20', 18, 4), NULL, 0, '${SEED_TIME}', '${SEED_TIME}'),
        (5, 1, 2, vision_numeric('10', 18, 4), 'part', 0, '${SEED_TIME}', '${SEED_TIME}'),
        (6, 3, 3, vision_numeric('50', 18, 4), NULL, 0, '${SEED_TIME}', '${SEED_TIME}'),
        (7, 6, 5, vision_numeric('80', 18, 4), 'already settled', 1, '${SEED_TIME}', '${SEED_TIME}')`,
      `INSERT INTO split_payments (id, split_id, amount, paid_at, note, created_at) VALUES
        (1, 3, vision_numeric('40', 18, 4), '2024-01-26', 'first', '${SEED_TIME}'),
        (2, 4, vision_numeric('5', 18, 4), '2024-02-02', NULL, '${SEED_TIME}')`,
    ],
    steps: [
      splitsOwed(),
      splitsOwed("?currency=usd"),
      splitsOwed("?currency=EURO"),
      splitsOwed("?limit=1&offset=1"),
      splitsOwedBy("1"),
      splitsOwedBy("1", "?limit=1"),
      splitsOwedBy("abc"),
      splitsOwedBy("999", "?currency=USD"),
      splitsOwedExport("3"),
      splitsOwedExport("5"),
      splitsOwedExport("999"),
      splitsOfTransaction("1"),
      splitsOfTransaction("1", "?limit=1&offset=1"),
      splitsOfTransaction("999"),
      splitsOfTransaction("abc"),
      splitCreate({
        transaction_id: 6,
        recipient_id: 5,
        amount: 25,
        note: "half",
      }),
      // A split that fits the remaining total: the success path of createSplit.
      splitCreate({
        transaction_id: 3,
        recipient_id: 2,
        amount: "25.5",
        note: "fits",
      }),
      splitCreate({ transaction_id: 6, recipient_id: 5, amount: 100 }),
      splitCreate({ transaction_id: 6, recipient_id: 5, amount: 0 }),
      splitCreate({}),
      splitCreate({ transaction_id: "abc", recipient_id: 1, amount: 5 }),
      splitCreate({ transaction_id: 1, recipient_id: 1, amount: "abc" }),
      splitCreate({ transaction_id: 0, recipient_id: 1, amount: 5 }),
      splitCreate({ transaction_id: 999, recipient_id: 1, amount: 5 }),
      splitCreate([]),
      splitBatch({
        transaction_id: 1,
        splits: [
          { recipient_id: 5, amount: 20 },
          { recipient_id: 2, amount: "12.5", note: "batch part" },
        ],
      }),
      splitBatch({ transaction_id: 6, splits: [] }),
      splitBatch({
        transaction_id: "abc",
        splits: [{ recipient_id: 5, amount: 1 }],
      }),
      splitBatch({
        transaction_id: 1,
        splits: [{ recipient_id: 1, amount: "x" }],
      }),
      splitBatch({
        transaction_id: 1,
        splits: [
          { recipient_id: 1, amount: 1 },
          { recipient_id: 4, amount: "zz" },
        ],
      }),
      splitBatch({
        transaction_id: 1,
        splits: [{ recipient_id: 5, amount: 999999 }],
      }),
      splitBatch({
        transaction_id: 999,
        splits: [{ recipient_id: 5, amount: 1 }],
      }),
      splitBulk({
        transaction_ids: [7, 6, 5, 999],
        recipient_id: 5,
        mode: "equal",
        note: "bulk",
      }),
      splitBulk({ transaction_ids: [7], recipient_id: 999, mode: "full" }),
      splitBulk({ transaction_ids: [], recipient_id: 5, mode: "full" }),
      splitBulk({ transaction_ids: "123", recipient_id: 5, mode: "full" }),
      splitBulk({ transaction_ids: [999], recipient_id: 5, mode: "half" }),
      splitBulk({
        transaction_ids: ["abc", "1.5"],
        recipient_id: 5,
        mode: "equal",
      }),
      splitBulk({ transaction_ids: [7], recipient_id: "x", mode: "equal" }),
      splitBulk({
        transaction_ids: [7],
        recipient_id: 5,
        mode: "equal",
        note: "x".repeat(501),
      }),
      splitPay("1", { amount: 10, note: "cash" }),
      splitPay("1", { amount: 100 }),
      splitPay("2", { amount: 60, paid_at: "2024-03-01" }),
      splitPay("2", { amount: 1 }),
      splitPay("1", { amount: 0 }),
      splitPay("999", { amount: 1 }),
      splitPayments("1"),
      splitPayments("1", "?limit=1&offset=1"),
      splitPayments("999"),
      splitSettle("6"),
      splitSettle("999"),
      splitSettleAll("3"),
      splitDelete("4"),
      splitDelete("4"),
      splitsOwed(),
      splitsOwedBy("1"),
    ],
  },
  importParsers: {
    router: { module: "importRoutes.ts", mountPath: "/api/import" },
    seed: [
      `INSERT INTO custom_parser_configs (id, name, kind, config_json, created_at, updated_at) VALUES
        (1, 'KBC main', 'transaction', vision_jsonb('{"dateColumn":"Datum","recipientColumn":"Naam","amountColumn":"Bedrag","memoColumn":"","dateFormat":"%d/%m/%Y","separator":";","encoding":"latin1","number_format":"decimal_comma","skipRows":1}'), '${SEED_TIME}', '${SEED_TIME}'),
        (2, 'Betaalloverzicht', 'transaction', vision_jsonb('{"dateColumn":"Date","recipientColumn":"Name","amountColumn":"Amount","dateFormat":"%Y-%m-%d","separator":",","encoding":"utf-8","number_format":"auto","skipRows":0}'), '${SEED_TIME}', '${SEED_TIME}')`,
    ],
    steps: [
      parserList(),
      parserCreate({ name: "  Key trade  ", config: PARSER_CONFIG }),
      parserCreate({ name: "KBC main", config: PARSER_CONFIG }),
      parserCreate({ name: "Empty", config: {} }),
      parserCreate({ name: "No config" }),
      parserCreate({ name: 7, config: PARSER_CONFIG }),
      parserCreate({ name: "", config: PARSER_CONFIG }),
      parserCreate({ config: PARSER_CONFIG }),
      parserCreate({ name: "   ", config: PARSER_CONFIG }),
      parserCreate({ name: "Array", config: [] }),
      parserCreate({
        name: "Bare minimum",
        config: { dateColumn: "D", recipientColumn: "R", amountColumn: "A" },
      }),
      parserCreate({
        name: "Zeroes",
        config: { ...PARSER_CONFIG, skipRows: "0", memoColumn: "" },
      }),
      // `parserCreate("text")` (a scalar JSON body) is not recorded: the answer is
      // body-parser strict mode's own, which the Swift side cannot model.
      parserCreate([]),
      parserList(),
      parserUpdate("1", { name: "KBC renamed" }),
      parserUpdate("1", {
        config: { ...PARSER_CONFIG, encoding: "utf8" },
      }),
      parserUpdate("1", {}),
      parserUpdate("999", { name: "Ghost" }),
      parserUpdate("abc", { name: "Bad id" }),
      parserUpdate("1.5", { name: "Bad id" }),
      parserUpdate("1e3", { name: "Bad id" }),
      parserUpdate("-1", { name: "Bad id" }),
      parserUpdate("0", { name: "Bad id" }),
      parserUpdate("1", { name: "Betaalloverzicht" }),
      parserUpdate("1", { name: 5 }),
      parserUpdate("1", { name: "  ", config: [] }),
      parserUpdate("1", { config: { dateColumn: "D", memoColumn: "m" } }),
      parserUpdate("1", { config: { ...PARSER_CONFIG, number_format: "dot" } }),
      parserUpdate("1", { config: { ...PARSER_CONFIG, encoding: "bogus" } }),
      parserUpdate("1", { config: { ...PARSER_CONFIG, skipRows: "abc" } }),
      parserList(),
      parserDelete("1"),
      parserDelete("1"),
      parserDelete("999"),
      parserDelete("abc"),
      parserDelete("2.5"),
      parserDelete("bogus"),
      parserList(),
    ],
  },
  importBatches: {
    router: { module: "importRoutes.ts", mountPath: "/api/import" },
    seed: [
      `INSERT INTO accounts (id, name, display_name, institution, currency, type, liquidity_class, spendable,
         in_net_worth, tax_wrapper, owner, multi_currency_cash, has_cash_sleeve, funding_account_id, is_active,
         closed_at, created_at, updated_at, import_identity) VALUES
        (1, 'Main', 'Main account', 'KBC', 'EUR', 'checking', 'liquid', 1, 1, 'none', 'me', 0, 1, NULL, 1, NULL,
         '${SEED_TIME}', '${SEED_TIME}', '00000000-0000-4000-8000-000000000021')`,
      `INSERT INTO recipients (id, name, normalized_name, is_active, notes, created_at, updated_at) VALUES
        (10, 'ImportedOne', 'importedone', 1, 'auto-created during the import',
         '2024-06-01T10:00:01.000000Z', '2024-06-01T10:00:01.000000Z'),
        (11, 'KeptOldRef', 'keptoldref', 1, NULL, '2024-05-01T09:00:00.000000Z', '2024-05-01T09:00:00.000000Z')`,
      `INSERT INTO import_batches (id, adapter_name, source_filename, source_size_bytes, status, rows_total,
         rows_imported, rows_duplicate, rows_error, error_summary, started_at, completed_at) VALUES
        (1, 'KBC adapter', 'kbc.csv', 312, 'complete', 3, 2, 1, 0, NULL,
         '2024-06-01T10:00:00.000000Z', '2024-06-01T10:00:05.000000Z'),
        (2, 'BeKey', 'bekey.xlsx', NULL, 'aborted', 2, 1, 0, 1, 'boom',
         '2024-06-02T10:00:00.000000Z', '2024-06-02T10:00:02.000000Z'),
        (3, 'ING', 'ing.csv', 10, 'staging', 10, 0, 0, 0, NULL,
         '2024-06-03T09:00:00.000000Z', NULL),
        (4, 'KBC adapter', 'kbc2.csv', 8, 'awaiting_review', 8, 6, 2, 0, NULL,
         '2024-06-04T09:00:00.000000Z', NULL),
        (5, 'Belfius', NULL, NULL, 'failed', 4, 0, 0, 4, 'could not parse the header',
         '2024-06-05T09:00:00.000000Z', '2024-06-05T09:00:01.000000Z'),
        (6, 'PlannedLinked', 'linked.csv', NULL, 'complete', 1, 1, 0, 0, NULL,
         '2024-06-06T09:00:00.000000Z', '2024-06-06T09:00:03.000000Z')`,
      `INSERT INTO import_staging_rows (id, batch_id, row_index, status, tx_date, bank_account, recipient_raw,
         memo, amount, currency, resolved_recipient_id, created_at, updated_at, match_source) VALUES
        (1, 1, 1, 'matched', '2024-06-01', 'Main', 'ImportedOne', 'Coffee', vision_numeric('4.5', 20, 4), 'EUR',
         10, '2024-06-01T10:00:01.000000Z', '2024-06-01T10:00:01.000000Z', 'new')`,
      `INSERT INTO transactions (id, date, amount, currency, memo, recipient_id, account_id, is_active,
         created_at, updated_at, import_batch_id) VALUES
        (100, '2024-06-01', vision_numeric('4.5', 18, 4), 'EUR', 'Coffee', 10, 1, 1,
         '${SEED_TIME}', '${SEED_TIME}', 1),
        (101, '2024-06-01', vision_numeric('-10', 18, 4), 'EUR', 'Bread', 11, 1, 1,
         '${SEED_TIME}', '${SEED_TIME}', 1),
        (102, '2024-05-20', vision_numeric('-3', 18, 4), 'EUR', 'Old bread', 11, 1, 1,
         '${SEED_TIME}', '${SEED_TIME}', NULL),
        (103, '2024-06-06', vision_numeric('5', 18, 4), 'EUR', 'Quarterly', 11, 1, 1,
         '${SEED_TIME}', '${SEED_TIME}', 6)`,
      `INSERT INTO planned_transactions (id, planned_date, amount, currency, memo, is_recurring) VALUES
        (7, '2024-06-06', vision_numeric('5', 18, 4), 'EUR', 'Quarterly', 0)`,
      `INSERT INTO planned_transaction_executions (planned_transaction_id, executed_transaction_id,
         execution_date, created_at) VALUES
        (7, 103, '2024-06-06', '${SEED_TIME}')`,
    ],
    steps: [
      batches(),
      batches("?limit=2&offset=1"),
      batches("?limit=abc&offset=-5"),
      batches("?limit=500"),
      batches("?limit=1&offset=999"),
      batchDelete("abc"),
      batchDelete("0"),
      batchDelete("1e3"),
      batchDelete("2.5"),
      batchDelete("999"),
      batchDelete("3"),
      batchDelete("2"),
      batchDelete("1"),
      batchDelete("1"),
      batchDelete("4"),
      batchDelete("6"),
      batches(),
    ],
  },
  importReview: {
    router: { module: "importRoutes.ts", mountPath: "/api/import" },
    seed: [
      `INSERT INTO categories (id, general, detail, path_name, name, legacy_compatible, is_active, created_at, updated_at) VALUES
        (3, 'FOOD', 'GROCERIES', 'FOOD:GROCERIES', 'Food: Groceries', 0, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (4, 'FOOD', 'RESTAURANTS', 'FOOD:RESTAURANTS', 'FOOD:RESTAURANTS', 1, 1, '${SEED_TIME}', '${SEED_TIME}')`,
      `INSERT INTO recipients (id, name, normalized_name, default_category_id, is_active, created_at, updated_at) VALUES
        (10, 'GroceryA', 'grocerya', 3, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (11, 'RestoB', 'restob', 4, 1, '${SEED_TIME}', '${SEED_TIME}')`,
      `INSERT INTO recipient_match_patterns (id, recipient_id, pattern, pattern_kind, priority, is_active, source, created_at, updated_at) VALUES
        (2, 10, 'GroceryA%', 'literal_prefix', 100, 1, 'user', '${SEED_TIME}', '${SEED_TIME}')`,
      `INSERT INTO import_batches (id, adapter_name, source_filename, status, rows_total, rows_imported, started_at, completed_at) VALUES
        (20, 'KBC adapter', 'kbc.csv', 'awaiting_review', 5, 0, '2024-06-01T10:00:00.000000Z', NULL),
        (21, 'ING', 'ing.csv', 'complete', 1, 1, '2024-06-02T10:00:00.000000Z', '2024-06-02T10:00:03.000000Z')`,
      `INSERT INTO import_staging_rows (id, batch_id, row_index, status, tx_date, bank_account, recipient_raw, memo, amount,
         currency, resolved_recipient_id, match_source, match_similarity, matched_pattern_id, dedup_fingerprint,
         dedup_fingerprint_version, created_at, updated_at, override_category_id, user_override_recipient_id) VALUES
        (1, 20, 0, 'matched', '2024-06-01', 'Main', 'GroceryA', 'Coffee', vision_numeric('4.5', 20, 4), 'EUR',
         10, 'exact', 1.0, NULL, 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa', 1, '${SEED_TIME}', '${SEED_TIME}', NULL, NULL),
        (2, 20, 1, 'matched', '2024-06-01', 'Main', 'GroceryA market', 'Market', vision_numeric('-2.25', 20, 4), 'EUR',
         10, 'pattern', 0.85, 2, NULL, NULL, '${SEED_TIME}', '${SEED_TIME}', NULL, NULL),
        (3, 20, 2, 'matched', '2024-06-02', 'Main', 'UnknownCafe', 'Lunch', vision_numeric('12', 20, 4), 'EUR',
         NULL, 'new', NULL, NULL, NULL, NULL, '${SEED_TIME}', '${SEED_TIME}', NULL, NULL),
        (4, 20, 3, 'matched', '2024-06-03', 'Main', 'RestoB', 'Dinner', vision_numeric('58', 20, 4), 'EUR',
         11, 'fuzzy', 0.9, NULL, 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb', 1, '${SEED_TIME}', '${SEED_TIME}', 4, NULL),
        (5, 20, 4, 'validated', '2024-06-04', 'Main', 'Later', NULL, vision_numeric('1', 20, 4), 'EUR',
         NULL, NULL, NULL, NULL, NULL, NULL, '${SEED_TIME}', '${SEED_TIME}', NULL, NULL),
        (6, 21, 0, 'matched', '2024-06-02', 'Main', 'GroceryA', 'Old', vision_numeric('3', 20, 4), 'EUR',
         10, 'exact', 1.0, NULL, NULL, NULL, '${SEED_TIME}', '${SEED_TIME}', NULL, NULL)`,
      `INSERT INTO transactions (id, date, amount, currency, memo, recipient_id, account_id, is_active, created_at,
         updated_at, dedup_fingerprint, dedup_fingerprint_version) VALUES
        (200, '2024-05-01', vision_numeric('4.5', 18, 4), 'EUR', 'Coffee before', 10, NULL, 1,
         '${SEED_TIME}', '${SEED_TIME}', 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa', 1),
        (201, '2024-05-02', vision_numeric('58', 18, 4), 'EUR', 'Dinner before', 11, NULL, 1,
         '${SEED_TIME}', '${SEED_TIME}', 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb', 1)`,
    ],
    steps: [
      batchPreview("abc"),
      batchPreview("999"),
      batchPreview("20"),
      batchOverrideRecipient("20", "abc", { recipient_id: 11 }),
      batchOverrideRecipient("20", "1", { recipient_id: 11 }),
      batchPreview("20"),
      batchOverrideRecipient("20", "1", { recipient_id: null }),
      batchOverrideRecipient("20", "3", { recipient_id: 10 }),
      batchOverrideRecipient("20", "5", { recipient_id: 10 }),
      batchOverrideRecipient("20", "999", { recipient_id: 10 }),
      batchOverrideRecipient("999", "1", { recipient_id: 10 }),
      batchOverrideRecipient("21", "1", { recipient_id: 10 }),
      batchOverrideRecipient("20", "1", { recipient_id: "abc" }),
      batchOverrideRecipient("20", "1", { recipient_id: 0 }),
      batchOverrideRecipient("20", "1", { recipient_id: [] }),
      batchOverrideRecipient("20", "1", {}),
      batchOverrideRecipient("20", "1"),
      batchOverrideCategory("20", "4", { category_id: 3 }),
      batchOverrideCategory("20", "4", {}),
      batchOverrideCategory("20", "2", { category_id: 999 }),
      batchOverrideCategory("20", "2", { category_id: null }),
      batchOverrideCategory("21", "2", { category_id: 3 }),
      batchOverrideCategory("20", "abc", {}),
      batchOverrideCategory("20", "2", { category_id: "abc" }),
      batchPreview("20"),
    ],
  },
  importUploads: {
    router: { module: "importRoutes.ts", mountPath: "/api/import" },
    seed: [
      `INSERT INTO categories (id, general, detail, path_name, name, legacy_compatible, is_active, created_at, updated_at) VALUES
        (3, 'FOOD', 'GROCERIES', 'FOOD:GROCERIES', 'Food: Groceries', 0, 1, '${SEED_TIME}', '${SEED_TIME}')`,
      `INSERT INTO recipients (id, name, normalized_name, default_category_id, is_active, created_at, updated_at) VALUES
        (10, 'DupCoffee', 'dupcoffee', 3, 1, '${SEED_TIME}', '${SEED_TIME}')`,
    ],
    steps: [
      csvUploadStep("importCsv", "/api/import/csv", {
        filename: "",
        content: "",
        fields: { bank_name: "kbc" },
      }),
      csvUploadStep("importCsv", "/api/import/csv", {
        filename: "x.txt",
        contentType: "text/plain",
        content: "a;b\nc;d",
        fields: { bank_name: "kbc" },
      }),
      csvUploadStep("importCsv", "/api/import/csv", {
        filename: "kbc.csv",
        content: kbcLine(
          "01/06/2024",
          "-12,34",
          "100,00",
          "",
          "12,34",
          "DupCoffee",
        ),
        fields: { bank_name: "kbc" },
      }),
      csvUploadStep("importCsv", "/api/import/csv", {
        filename: "kbc-new.csv",
        content: kbcLine(
          "02/06/2024",
          "-5,00",
          "95,00",
          "",
          "5,00",
          "FreshNewPlace",
        ),
        fields: { bank_name: "kbc" },
      }),
      csvUploadStep("importCsv", "/api/import/csv", {
        filename: "kbc-nobank.csv",
        content: kbcLine(
          "03/06/2024",
          "-6,00",
          "89,00",
          "",
          "6,00",
          "FreshNoBankName",
        ),
      }),
      csvUploadStep("importCsvCustom", "/api/import/csv/custom", {
        filename: "custom.csv",
        content:
          "Date,Name,Amount,Memo\n2024-07-01,FreshCustom,10.50,Custom memo\n",
        fields: {
          bank_name: "MyBank",
          date_format: "%Y-%m-%d",
          date_column: "Date",
          recipient_column: "Name",
          amount_column: "Amount",
          memo_column: "Memo",
        },
      }),
      {
        operationId: "importCsvStream",
        method: "POST",
        path: "/api/import/csv/stream",
        multipart: {
          fields: { bank_name: "kbc" },
          files: [
            {
              name: "file",
              filename: "kbc-stream.csv",
              contentType: "text/csv",
              base64: Buffer.from(
                kbcLine(
                  "04/06/2024",
                  "-7,00",
                  "82,00",
                  "",
                  "7,00",
                  "FreshStream",
                ),
              ).toString("base64"),
            },
          ],
        },
      },
      csvUploadStep("importRecipients", "/api/import/recipients", {
        filename: "recipients.csv",
        content:
          "name,category\nImported One,FOOD:GROCERIES\nImported Two,\n,worthless row",
      }),
      csvUploadStep("importCategories", "/api/import/categories", {
        filename: "categories.csv",
        content: "category,description\nIMPORT:FIRST,first test description\n",
      }),
      csvUploadStep("importRecipients", "/api/import/recipients", {
        filename: "recipients-sep.csv",
        content: "name;category\nSemicolon Rcpt;IMPORT:FIRST\n",
        fields: { separator: ";" },
      }),
    ],
  },
  investments: {
    router: { module: "investments.ts", mountPath: "/api/investments" },
    seed: [
      `INSERT INTO investments (id, name, symbol, asset_class, currency, current_price, interest_rate,
         is_active, price_provider, notes, created_at, updated_at) VALUES
        (1, 'ACME Corp', 'ACME', 'stock', 'EUR', vision_numeric('150.50', 18, 6), NULL,
         1, 'manual', 'growth stock', '${SEED_TIME}', '${SEED_TIME}'),
        (2, 'City Loft', NULL, 'real_estate', 'EUR', vision_numeric('250000', 18, 6), NULL,
         1, 'manual', NULL, '${SEED_TIME}', '${SEED_TIME}'),
        (3, 'Old Fund', 'OLDF', 'etf', 'EUR', vision_numeric('42', 18, 6), NULL,
         0, 'manual', 'closed', '${SEED_TIME}', '${SEED_TIME}')`,
      `INSERT INTO portfolio_transactions (id, investment_id, type, date, amount, units, price_per_unit,
         fees, taxes, currency, note, created_at, updated_at) VALUES
        (1, 1, 'buy', '2024-01-10', vision_numeric('1000', 18, 4), vision_numeric('10', 18, 8),
         vision_numeric('100', 18, 6), vision_numeric('1.5', 18, 4), vision_numeric('0', 18, 4), 'EUR',
         'initial buy', '${SEED_TIME}', '${SEED_TIME}'),
        (2, 1, 'dividend', '2024-03-01', vision_numeric('12.25', 18, 4), NULL, NULL,
         vision_numeric('0', 18, 4), vision_numeric('0', 18, 4), 'EUR', NULL, '${SEED_TIME}', '${SEED_TIME}'),
        (3, 2, 'rent_income', '2024-02-01', vision_numeric('950.40', 18, 4), NULL, NULL,
         vision_numeric('0', 18, 4), vision_numeric('0', 18, 4), 'EUR', 'february rent',
         '${SEED_TIME}', '${SEED_TIME}')`,
    ],
    steps: [
      {
        operationId: "getInvestments",
        method: "GET",
        path: "/api/investments",
      },
      {
        operationId: "getInvestment",
        method: "GET",
        path: "/api/investments/1",
      },
      {
        operationId: "getInvestment",
        method: "GET",
        path: "/api/investments/abc",
      },
      {
        operationId: "getInvestment",
        method: "GET",
        path: "/api/investments/999",
      },
      {
        operationId: "getInvestment",
        method: "GET",
        path: "/api/investments/3",
      },
      {
        operationId: "getInvestmentSummary",
        method: "GET",
        path: "/api/investments/1/summary",
      },
      {
        operationId: "getInvestmentSummary",
        method: "GET",
        path: "/api/investments/999/summary",
      },
      {
        operationId: "getInvestmentTransactions",
        method: "GET",
        path: "/api/investments/1/transactions",
      },
      {
        operationId: "getBulkPortfolioTransactions",
        method: "GET",
        path: "/api/investments/transactions",
      },
      {
        operationId: "getBulkPortfolioTransactions",
        method: "GET",
        path: "/api/investments/transactions?investment_ids=1,2&investment_ids=abc",
      },
      {
        operationId: "getBulkPortfolioTransactions",
        method: "GET",
        path: "/api/investments/transactions?investment_ids=1,2",
      },
      {
        operationId: "getPortfolioExposure",
        method: "GET",
        path: "/api/investments/exposure",
      },
      {
        operationId: "getPortfolioExposureClassifications",
        method: "GET",
        path: "/api/investments/exposure/classifications",
      },
      {
        operationId: "listInvestmentProviders",
        method: "GET",
        path: "/api/investments/providers",
      },
    ],
  },
  // P29: the investment writes (`createInvestment`, `updateInvestment`, `deleteInvestment`),
  // the last client operations on the investments router. The seed is the read area's plus a
  // ticker preference, so the joined `show_in_ticker` and the RETURNING rows without it both
  // show; investment 1 owns portfolio transactions (the delete cascades them).
  investmentWrites: {
    router: { module: "investments.ts", mountPath: "/api/investments" },
    seed: [
      `INSERT INTO investments (id, name, symbol, asset_class, currency, current_price, interest_rate,
         is_active, price_provider, notes, created_at, updated_at) VALUES
        (1, 'ACME Corp', 'ACME', 'stock', 'EUR', vision_numeric('150.50', 18, 6), NULL,
         1, 'manual', 'growth stock', '${SEED_TIME}', '${SEED_TIME}'),
        (2, 'City Loft', NULL, 'real_estate', 'EUR', vision_numeric('250000', 18, 6), NULL,
         1, 'manual', NULL, '${SEED_TIME}', '${SEED_TIME}'),
        (3, 'Old Fund', 'OLDF', 'etf', 'EUR', vision_numeric('42', 18, 6), NULL,
         0, 'manual', 'closed', '${SEED_TIME}', '${SEED_TIME}')`,
      `INSERT INTO investment_ticker_prefs (investment_id, show_in_ticker, updated_at) VALUES
        (3, 0, '${SEED_TIME}')`,
      `INSERT INTO portfolio_transactions (id, investment_id, type, date, amount, units, price_per_unit,
         fees, taxes, currency, note, created_at, updated_at) VALUES
        (1, 1, 'buy', '2024-01-10', vision_numeric('1000', 18, 4), vision_numeric('10', 18, 8),
         vision_numeric('100', 18, 6), vision_numeric('1.5', 18, 4), vision_numeric('0', 18, 4), 'EUR',
         'initial buy', '${SEED_TIME}', '${SEED_TIME}')`,
    ],
    steps: [
      investmentWriteRead("1"),
      // Create: the happy paths and what the stored row reads back as.
      investmentCreate({
        name: "  Gold Bar  ",
        symbol: " xau ",
        asset_class: "metals",
        currency: "usd",
        current_price: "1999.1234567",
        interest_rate: 0,
        maturity_date: "2030-01-31T23:30:00Z",
        notes: "vault",
        price_provider: "yahoo",
        price_provider_id: "GC=F",
        price_provider_url: "https://example.com/price",
      }),
      investmentWriteRead("4"),
      investmentWriteList(),
      investmentCreate({ name: "Savings", asset_class: "savings" }),
      investmentCreate({
        name: "Bond A",
        asset_class: "bond",
        current_price: 0,
        interest_rate: "",
        cadastral_income: "1234.565",
        municipality_tax_rate: "12.5",
        location: "Ghent",
        municipality: "",
      }),
      investmentCreate({ name: 42, asset_class: "etf", notes: 7, symbol: 5 }),
      investmentCreate({
        name: "Rounded",
        asset_class: "crypto",
        current_price: "0.0000004",
        interest_rate: -0.00005,
      }),
      investmentWriteList("?active=false&limit=50"),
      // Create: the required pair, the repository's own checks, the body schema.
      investmentCreate({ asset_class: "stock" }),
      investmentCreate({ name: "No class" }),
      investmentCreate({ name: "", asset_class: "stock" }),
      investmentCreate({ name: "   ", asset_class: "stock" }),
      investmentCreate({ name: "Deriv", asset_class: "derivative" }),
      investmentCreate({ name: "Arr", asset_class: ["stock"] }),
      investmentCreate({ name: "Dup", symbol: "acme", asset_class: "stock" }),
      investmentCreate({ name: "Dup2", symbol: " Oldf ", asset_class: "etf" }),
      investmentCreate({ name: "Cur", asset_class: "stock", currency: "EURO" }),
      investmentCreate({ name: "Cur", asset_class: "stock", currency: null }),
      investmentCreate({ name: "Cur", asset_class: "stock", currency: "" }),
      investmentCreate({ name: "Cur", asset_class: "stock", currency: 12 }),
      investmentCreate({ name: "Neg", asset_class: "stock", current_price: -1 }),
      investmentCreate({ name: "Txt", asset_class: "stock", current_price: "abc" }),
      investmentCreate({ name: "Big", asset_class: "stock", current_price: 1e13 }),
      investmentCreate({ name: "Rate", asset_class: "savings", interest_rate: 101 }),
      investmentCreate({ name: "Inf", asset_class: "stock", current_price: "Infinity" }),
      investmentCreate({ name: "Cad", asset_class: "real_estate", cadastral_income: -5 }),
      investmentCreate({
        name: "x".repeat(201),
        symbol: "S".repeat(21),
        asset_class: "stock",
        location: "l".repeat(301),
        current_price: "x",
      }),
      investmentCreate({
        name: "Url",
        asset_class: "stock",
        price_provider_url: "http://127.0.0.1/x",
      }),
      investmentCreate({
        name: "Url",
        asset_class: "stock",
        price_provider_latest_url: "ftp://example.com/x",
      }),
      investmentCreate({
        name: "Url",
        asset_class: "stock",
        price_provider_history_url: "not a url",
      }),
      investmentCreate({
        name: "Url",
        asset_class: "stock",
        price_provider_url: "https://user:pw@example.com/",
      }),
      investmentCreate({
        name: "Url",
        asset_class: "stock",
        price_provider_url: "http://[::1]/x",
      }),
      investmentCreate({
        name: "Url",
        asset_class: "stock",
        price_provider_url: "u".repeat(501),
      }),
      investmentCreate({ name: "Prov", asset_class: "stock", price_provider: "bogus" }),
      investmentCreate({ name: "Date", asset_class: "bond", maturity_date: "2026-02-30" }),
      investmentCreate({ name: "Date", asset_class: "bond", maturity_date: "nope" }),
      investmentCreate([]),
      investmentCreate({}),
      investmentWriteList("?active=false&limit=50"),
      // Update: the allow-list, the repository's checks and the ticker preference.
      investmentUpdate("1", { name: "ACME Corporation", current_price: "151.25", notes: null }),
      investmentUpdate("1", { asset_class: "etf" }),
      investmentUpdate("1", { asset_class: "stock", notes: "same class" }),
      investmentUpdate("1", { symbol: "" }),
      investmentUpdate("1", { symbol: "  acme  " }),
      investmentUpdate("2", { symbol: "oldf" }),
      investmentUpdate("2", { symbol: 7 }),
      investmentUpdate("1", { show_in_ticker: false }),
      investmentUpdate("3", { show_in_ticker: true, notes: "reopened" }),
      investmentUpdate("1", { show_in_ticker: "no" }),
      investmentUpdate("1", { show_in_ticker: 5 }),
      investmentUpdate("1", {}),
      investmentUpdate("1", { unknown_column: 1, id: 99 }),
      investmentUpdate("1", { is_active: false }),
      investmentUpdate("1", { is_active: "maybe" }),
      investmentUpdate("1", { price_updated_at: "2025-01-02T03:04:05Z" }),
      investmentUpdate("1", { price_updated_at: "garbage" }),
      investmentUpdate("1", { maturity_date: "2027-12-31" }),
      investmentUpdate("1", { maturity_date: "bad" }),
      investmentUpdate("1", { interest_rate: "3.14159", cadastral_income: null }),
      investmentUpdate("1", { current_price: 1e12 + 1 }),
      investmentUpdate("1", { price_provider: "kinesis", price_provider_id: "KAU_USD" }),
      investmentUpdate("1", { price_provider: "nope" }),
      investmentUpdate("1", { price_provider_url: "http://10.0.0.1/x" }),
      investmentUpdate("1", { currency: "gbp" }),
      investmentUpdate("1", { currency: "" }),
      investmentUpdate("1", []),
      investmentUpdate("999", { name: "Nobody" }),
      investmentUpdate("999", { asset_class: "etf" }),
      investmentUpdate("abc", { name: "x" }),
      investmentUpdate("0", { name: "x" }),
      investmentUpdate("1e3", { name: "x" }),
      investmentWriteRead("1"),
      investmentWriteRead("3"),
      investmentWriteList("?active=false&limit=50"),
      // Delete: 204, then gone; the transactions cascade.
      investmentDelete("2"),
      investmentWriteRead("2"),
      investmentDelete("2"),
      investmentDelete("abc"),
      investmentDelete("0"),
      investmentDelete("-1"),
      investmentDelete("1"),
      {
        operationId: "getInvestmentTransactions",
        method: "GET",
        path: "/api/investments/1/transactions",
      },
      investmentWriteList("?active=false&limit=50"),
    ],
  },
  // P29: the read-only portfolio statement probe (`probePortfolioImport`,
  // routes/portfolioImportProbeRoutes.ts): the multipart boundary, the option schema,
  // statement detection over CSV and XLSX, and the preview of the first PEEK_BYTES.
  // Legacy XLS files and IBKR funding workbooks are left out: SheetJS reads them in
  // TypeScript and the Swift backend has no reader for them (ADR-272's residuals).
  portfolioImportProbe: {
    router: {
      module: "portfolioImportRoutes.ts",
      mountPath: "/api/portfolio/import",
    },
    seed: [],
    // A getter: the fixtures are declared at the end of the module.
    get steps() {
      return portfolioProbeSteps();
    },
  },
  // POST /api/reports/{financial|portfolio|tax} (routes/reports.ts): the body schema, the
  // section selection, every data source of the three report types and the assembled
  // document. The fixed clock pins the default rolling window, next month's planned
  // outlook, the cover's generated time and the PDF filename.
  reports: {
    router: { module: "reports.ts", mountPath: "/api/reports" },
    now: "2026-06-15T09:00:00.000Z",
    seed: [
      `INSERT INTO exchange_rates (currency_code, rate_to_eur, rate_date, is_latest, fetched_at, updated_at) VALUES
        ${RATE_ROW("USD", "0.9", "2026-06-01", 1)},
        ${RATE_ROW("USD", "0.95", "2026-01-02", 0)},
        ${RATE_ROW("USD", "0.92", "2025-09-01", 0)},
        ${RATE_ROW("GBP", "1.15", "2026-06-01", 1)}`,
      `INSERT INTO accounts (id, name, currency, type, created_at, updated_at, import_identity) VALUES
        (1, 'Main', 'EUR', 'checking', '${SEED_TIME}', '${SEED_TIME}', '00000000-0000-4000-8000-0000000000e1'),
        (2, 'Travel', 'USD', 'savings', '${SEED_TIME}', '${SEED_TIME}', '00000000-0000-4000-8000-0000000000e2')`,
      `INSERT INTO categories (id, general, detail, name, path_name, legacy_compatible, created_at, updated_at) VALUES
        (21, 'FOOD', 'GROCERIES', 'GROCERIES', 'FOOD > GROCERIES', 0, '${SEED_TIME}', '${SEED_TIME}'),
        (22, 'HOUSING', 'RENT', 'RENT', 'HOUSING > RENT', 0, '${SEED_TIME}', '${SEED_TIME}'),
        (23, 'INCOME', 'SALARY', 'SALARY', 'INCOME > SALARY', 0, '${SEED_TIME}', '${SEED_TIME}'),
        (24, 'LEISURE', 'TRAVEL', 'TRAVEL', 'LEISURE > TRAVEL', 0, '${SEED_TIME}', '${SEED_TIME}')`,
      `INSERT INTO recipients (id, name, normalized_name, default_category_id, primary_recipient_id, is_active, created_at, updated_at) VALUES
        (1, 'GROCER', 'GROCER', 21, NULL, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (2, 'LANDLORD', 'LANDLORD', 22, NULL, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (3, 'EMPLOYER', 'EMPLOYER', 23, NULL, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (4, 'GROCER NORTH', 'GROCER NORTH', NULL, 1, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (5, 'AIRLINE', 'AIRLINE', NULL, NULL, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (6, 'TOKYO SHOP', 'TOKYO SHOP', NULL, NULL, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (7, 'SAVINGS', 'SAVINGS', NULL, NULL, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (8, 'ATM', 'ATM', NULL, NULL, 1, '${SEED_TIME}', '${SEED_TIME}')`,
      `INSERT INTO transactions (id, date, amount, currency, memo, recipient_id, account_id, category_id, is_transfer, is_active, created_at, updated_at) VALUES
        (101, '2025-08-01', vision_numeric('3000', 18, 4), 'EUR', 'SALARY', 3, 1, NULL, 0, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (102, '2025-08-03', vision_numeric('-950', 18, 4), 'EUR', 'RENT', 2, 1, NULL, 0, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (103, '2025-08-09', vision_numeric('-82.40', 18, 4), 'EUR', 'GROCER', 1, 1, NULL, 0, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (104, '2025-12-20', vision_numeric('-45.15', 18, 4), 'EUR', 'GROCER NORTH', 4, 1, NULL, 0, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (105, '2026-01-02', vision_numeric('3100', 18, 4), 'EUR', 'SALARY', 3, 1, NULL, 0, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (106, '2026-01-04', vision_numeric('-950', 18, 4), 'EUR', 'RENT', 2, 1, NULL, 0, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (107, '2026-02-14', vision_numeric('-420', 18, 4), 'USD', 'FLIGHT', 5, 2, 24, 0, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (108, '2026-03-11', vision_numeric('-12000', 18, 4), 'JPY', 'SOUVENIR', 6, 2, NULL, 0, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (109, '2026-04-02', vision_numeric('-500', 18, 4), 'EUR', 'TO SAVINGS', 7, 1, NULL, 1, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (110, '2026-05-02', vision_numeric('3100', 18, 4), 'EUR', 'SALARY', 3, 1, NULL, 0, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (111, '2026-05-03', vision_numeric('-950', 18, 4), 'EUR', 'RENT', 2, 1, NULL, 0, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (112, '2026-05-18', vision_numeric('-61.35', 18, 4), 'EUR', 'GROCER', 1, 1, NULL, 0, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (113, '2026-06-02', vision_numeric('3100', 18, 4), 'EUR', 'SALARY', 3, 1, NULL, 0, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (114, '2026-06-03', vision_numeric('-950', 18, 4), 'EUR', 'RENT', 2, 1, NULL, 0, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (115, '2026-06-08', vision_numeric('-37.80', 18, 4), 'EUR', 'GROCER', 1, 1, NULL, 0, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (116, '2026-06-10', vision_numeric('-18.25', 18, 4), 'EUR', 'CASH', 8, 1, NULL, 0, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (117, '2026-06-11', vision_numeric('-99', 18, 4), 'EUR', 'VOIDED', 1, 1, NULL, 0, 0, '${SEED_TIME}', '${SEED_TIME}'),
        (118, '2024-11-05', vision_numeric('-70', 18, 4), 'EUR', 'OLD GROCER', 1, 1, NULL, 0, 1, '${SEED_TIME}', '${SEED_TIME}')`,
      `INSERT INTO planned_transactions (id, planned_date, amount, currency, memo, recipient_id, category_id,
         is_recurring, recurrence_pattern, is_executed, is_active, created_at, updated_at) VALUES
        (1, '2026-01-03', vision_numeric('-950', 18, 4), 'EUR', 'Rent', 2, NULL, 1, 'monthly', 0, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (2, '2026-06-05', vision_numeric('-25', 18, 4), 'EUR', 'Weekly box', 1, NULL, 1, 'weekly', 0, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (3, '2026-07-20', vision_numeric('1200', 18, 4), 'EUR', 'Bonus', 3, NULL, 0, NULL, 0, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (4, '2026-08-02', vision_numeric('-300', 18, 4), 'EUR', 'Later', NULL, 24, 0, NULL, 0, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (5, '2026-02-10', vision_numeric('-15', 18, 4), 'USD', 'Streaming', NULL, 24, 1, 'monthly', 0, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (6, '2025-01-01', vision_numeric('-4', 18, 4), 'EUR', 'Stale daily', NULL, NULL, 1, 'every 10 days', 0, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (7, '2026-07-07', vision_numeric('-80', 18, 4), 'EUR', 'Done', NULL, NULL, 0, NULL, 1, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (8, '2026-07-09', vision_numeric('-1000', 18, 4), 'JPY', 'No rate', NULL, NULL, 0, NULL, 0, 1, '${SEED_TIME}', '${SEED_TIME}')`,
      `INSERT INTO investments (id, name, symbol, asset_class, currency, current_price, interest_rate,
         is_active, price_provider, price_updated_at, notes, created_at, updated_at) VALUES
        (1, 'World ETF', 'IWDA', 'etf', 'EUR', vision_numeric('95.5', 18, 6), NULL,
         1, 'yahoo', '2026-06-10T08:00:00.000000Z', NULL, '${SEED_TIME}', '${SEED_TIME}'),
        (2, 'US Tech', 'USTK', 'stock', 'USD', vision_numeric('210', 18, 6), NULL,
         1, 'yahoo', '2026-06-12T16:30:00.000000Z', NULL, '${SEED_TIME}', '${SEED_TIME}'),
        (3, 'Coin', 'CN', 'crypto', 'EUR', vision_numeric('31000', 18, 6), NULL,
         1, 'manual', '2026-06-14T10:00:00.000000Z', NULL, '${SEED_TIME}', '${SEED_TIME}')`,
      `INSERT INTO portfolio_transactions (id, investment_id, type, date, amount, units, price_per_unit,
         fees, taxes, currency, dividend_amount_convention, income_recognition_role, created_at, updated_at) VALUES
        (1, 1, 'buy', '2025-09-15', vision_numeric('4500', 18, 4), vision_numeric('50', 18, 8),
         vision_numeric('90', 18, 6), vision_numeric('2.5', 18, 4), vision_numeric('5.85', 18, 4), 'EUR', 'unknown', 'standard',
         '${SEED_TIME}', '${SEED_TIME}'),
        (2, 2, 'buy', '2025-10-01', vision_numeric('1800', 18, 4), vision_numeric('10', 18, 8),
         vision_numeric('180', 18, 6), vision_numeric('1', 18, 4), vision_numeric('6.3', 18, 4), 'USD', 'unknown', 'standard',
         '${SEED_TIME}', '${SEED_TIME}'),
        (3, 3, 'buy', '2026-01-20', vision_numeric('3000', 18, 4), vision_numeric('0.1', 18, 8),
         vision_numeric('30000', 18, 6), vision_numeric('4', 18, 4), vision_numeric('0', 18, 4), 'EUR', 'unknown', 'standard',
         '${SEED_TIME}', '${SEED_TIME}'),
        (4, 1, 'dividend', '2025-12-15', vision_numeric('40', 18, 4), NULL, NULL,
         vision_numeric('0', 18, 4), vision_numeric('12', 18, 4), 'EUR', 'gross', 'standard', '${SEED_TIME}', '${SEED_TIME}'),
        (5, 2, 'dividend', '2026-03-15', vision_numeric('8.5', 18, 4), NULL, NULL,
         vision_numeric('0', 18, 4), vision_numeric('1.5', 18, 4), 'USD', 'net', 'standard', '${SEED_TIME}', '${SEED_TIME}'),
        (6, 1, 'dividend', '2026-05-15', vision_numeric('10', 18, 4), NULL, NULL,
         vision_numeric('0', 18, 4), vision_numeric('0', 18, 4), 'USD', 'unknown', 'included_in_units', '${SEED_TIME}', '${SEED_TIME}'),
        (7, 2, 'tax', '2026-04-30', vision_numeric('3.2', 18, 4), NULL, NULL,
         vision_numeric('0', 18, 4), vision_numeric('0', 18, 4), 'USD', 'unknown', 'standard', '${SEED_TIME}', '${SEED_TIME}'),
        (8, 1, 'fee', '2026-02-28', vision_numeric('0', 18, 4), NULL, NULL,
         vision_numeric('7.5', 18, 4), vision_numeric('0', 18, 4), 'EUR', 'unknown', 'standard', '${SEED_TIME}', '${SEED_TIME}'),
        (9, 1, 'sell', '2026-05-20', vision_numeric('960', 18, 4), vision_numeric('10', 18, 8),
         vision_numeric('96', 18, 6), vision_numeric('1.25', 18, 4), vision_numeric('1.25', 18, 4), 'EUR', 'unknown', 'standard',
         '${SEED_TIME}', '${SEED_TIME}'),
        (10, 2, 'dividend', '2026-06-01', vision_numeric('5', 18, 4), NULL, NULL,
         vision_numeric('0', 18, 4), vision_numeric('0.75', 18, 4), 'GBP', 'unknown', 'standard', '${SEED_TIME}', '${SEED_TIME}'),
        (11, 1, 'dividend', '2024-12-15', vision_numeric('30', 18, 4), NULL, NULL,
         vision_numeric('0', 18, 4), vision_numeric('9', 18, 4), 'EUR', 'gross', 'standard', '${SEED_TIME}', '${SEED_TIME}')`,
      `INSERT INTO portfolio_performance_snapshots (snapshot_date, currency, value, invested, gain_loss,
         return_pct, stocks_etfs_value, crypto_value, cash_value, inflation_adjusted_value,
         stocks_etfs_invested, crypto_invested, computed_at) VALUES
        ('2025-04-30', 'EUR', vision_numeric('100', 18, 6), vision_numeric('100', 18, 6), vision_numeric('0', 18, 6),
         vision_numeric('0', 10, 4), vision_numeric('100', 18, 6), vision_numeric('0', 18, 6), vision_numeric('0', 18, 6),
         vision_numeric('100', 18, 6), vision_numeric('100', 18, 6), vision_numeric('0', 18, 6), '${SEED_TIME}'),
        ('2025-10-31', 'EUR', vision_numeric('6350.4', 18, 6), vision_numeric('6170.95', 18, 6), vision_numeric('179.45', 18, 6),
         vision_numeric('2.908', 10, 4), vision_numeric('6350.4', 18, 6), vision_numeric('0', 18, 6), vision_numeric('0', 18, 6),
         vision_numeric('6290.12', 18, 6), vision_numeric('6170.95', 18, 6), vision_numeric('0', 18, 6), '${SEED_TIME}'),
        ('2026-01-15', 'EUR', vision_numeric('9500', 18, 6), vision_numeric('9174.95', 18, 6), vision_numeric('325.05', 18, 6),
         vision_numeric('3.5428', 10, 4), vision_numeric('6600', 18, 6), vision_numeric('2900', 18, 6), vision_numeric('0', 18, 6),
         vision_numeric('9401.5', 18, 6), vision_numeric('6174.95', 18, 6), vision_numeric('3000', 18, 6), '${SEED_TIME}'),
        ('2026-01-31', 'EUR', vision_numeric('9801.33', 18, 6), vision_numeric('9174.95', 18, 6), vision_numeric('626.38', 18, 6),
         vision_numeric('6.827', 10, 4), vision_numeric('6701.33', 18, 6), vision_numeric('3100', 18, 6), vision_numeric('0', 18, 6),
         vision_numeric('9700', 18, 6), vision_numeric('6174.95', 18, 6), vision_numeric('3000', 18, 6), '${SEED_TIME}'),
        ('2026-05-31', 'EUR', vision_numeric('10250.75', 18, 6), vision_numeric('8214.95', 18, 6), vision_numeric('2035.8', 18, 6),
         vision_numeric('24.7817', 10, 4), vision_numeric('6950.75', 18, 6), vision_numeric('3300', 18, 6), vision_numeric('0', 18, 6),
         vision_numeric('10010', 18, 6), vision_numeric('5214.95', 18, 6), vision_numeric('3000', 18, 6), '${SEED_TIME}'),
        ('2026-05-31', 'USD', vision_numeric('11389.72', 18, 6), vision_numeric('9127.72', 18, 6), vision_numeric('2262', 18, 6),
         vision_numeric('24.7817', 10, 4), vision_numeric('7723.06', 18, 6), vision_numeric('3666.67', 18, 6), vision_numeric('0', 18, 6),
         vision_numeric('11122.22', 18, 6), vision_numeric('5794.39', 18, 6), vision_numeric('3333.33', 18, 6), '${SEED_TIME}')`,
    ],
    get steps() {
      return reportSteps();
    },
  },
  importCommit: {
    router: { module: "importRoutes.ts", mountPath: "/api/import" },
    seed: [
      `INSERT INTO accounts (id, name, currency, type, is_active, created_at, updated_at, import_identity) VALUES
        (1, 'Main', 'EUR', 'checking', 1, '${SEED_TIME}', '${SEED_TIME}', '00000000-0000-4000-8000-000000000001')`,
      `INSERT INTO categories (id, general, detail, path_name, name, legacy_compatible, is_active, created_at, updated_at) VALUES
        (3, 'FOOD', 'GROCERIES', 'FOOD:GROCERIES', 'Food: Groceries', 0, 1, '${SEED_TIME}', '${SEED_TIME}')`,
      `INSERT INTO recipients (id, name, normalized_name, default_category_id, is_active, created_at, updated_at) VALUES
        (10, 'DupCoffee', 'dupcoffee', 3, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (11, 'Savery', 'savery', NULL, 1, '${SEED_TIME}', '${SEED_TIME}')`,
      `INSERT INTO import_batches (id, adapter_name, source_filename, status, rows_total, rows_imported, started_at, completed_at) VALUES
        (30, 'kbc', 'kbc.csv', 'awaiting_review', 5, 0, '2024-06-01T10:00:00.000000Z', NULL),
        (31, 'ing', 'ing.csv', 'matching', 1, 0, '2024-06-02T10:00:00.000000Z', NULL),
        (21, 'generic', 'old.csv', 'complete', 0, 0, '2024-06-03T10:00:00.000000Z', '2024-06-03T10:00:09.000000Z')`,
      `INSERT INTO import_staging_rows (id, batch_id, row_index, status, tx_date, bank_account, recipient_raw, memo, amount,
         balance, comment, currency, resolved_recipient_id, user_override_recipient_id, match_source, matched_pattern_id,
         dedup_fingerprint, dedup_fingerprint_version, dedup_occurrence, source_record_hash, created_at, updated_at) VALUES
        (101, 30, 0, 'matched', '2024-06-01', 'Main', 'DupCoffee', ' Coffee ', vision_numeric('4.5', 20, 4),
         vision_numeric('100', 18, 4), 'first', 'EUR ', 10, NULL, 'exact', NULL,
         'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa', 1, NULL, 'eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee',
         '${SEED_TIME}', '${SEED_TIME}'),
        (102, 30, 1, 'matched', '2024-06-05', ' Savery', 'Savery', 'Rent', vision_numeric('58', 20, 4),
         vision_numeric('158', 18, 4), NULL, 'EUR', 11, NULL, 'fuzzy', NULL,
         'cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc', 1, NULL, NULL,
         '${SEED_TIME}', '${SEED_TIME}'),
        (103, 30, 2, 'matched', '2024-06-03', NULL, 'Nobody', 'No recipient', vision_numeric('0.5', 20, 4),
         NULL, NULL, 'EUR', NULL, NULL, 'new', NULL,
         'dddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddd', 1, NULL, NULL,
         '${SEED_TIME}', '${SEED_TIME}'),
        (104, 30, 3, 'matched', '2024-06-10', NULL, 'DupCoffee', ' Market ', vision_numeric('-2.25', 20, 4),
         vision_numeric('97.75', 18, 4), NULL, 'EUR', 10, NULL, 'pattern', NULL,
         NULL, NULL, 1, NULL,
         '${SEED_TIME}', '${SEED_TIME}'),
        (105, 30, 4, 'matched', '2024-06-12', 'Main', 'DupCoffee', 'Fresh', vision_numeric('-7.5', 20, 4),
         vision_numeric('105.25', 18, 4), NULL, NULL, 10, NULL, 'new', NULL,
         NULL, NULL, NULL, NULL,
         '${SEED_TIME}', '${SEED_TIME}')`,
      `INSERT INTO transactions (id, date, amount, currency, memo, recipient_id, account_id, is_active, created_at,
         updated_at, dedup_fingerprint, dedup_fingerprint_version) VALUES
        (200, '2024-05-01', vision_numeric('4.5', 18, 4), 'EUR', ' Coffee before', 10, 1, 1,
         '${SEED_TIME}', '${SEED_TIME}', 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa', 1),
        (201, '2024-06-10', vision_numeric('-2.25', 18, 4), 'EUR', ' Market ', 10, NULL, 1,
         '${SEED_TIME}', '${SEED_TIME}', NULL, NULL)`,
      `INSERT INTO planned_transactions (id, planned_date, amount, currency, memo, recipient_id, is_recurring,
         is_executed, is_active, created_at, updated_at) VALUES
        (1, '2024-06-05', vision_numeric('58', 18, 4), 'EUR', 'Savery rent', 11, 0, 0, 1,
         '${SEED_TIME}', '${SEED_TIME}')`,
    ],
    steps: [
      batchCommit("abc"),
      batchCommit("999"),
      batchCommit("21"),
      batchCommit("31"),
      batches(),
      batchCommit("30"),
      batchCommit("30"),
      batches(),
      batchPreview("30"),
    ],
  },
  categories: {
    router: { module: "categories.ts", mountPath: "/api/categories" },
    seed: [
      `INSERT INTO categories (id, general, detail, name, hierarchy_only, legacy_compatible, is_active, created_at,
         updated_at) VALUES
        (1, 'FOOD', '', 'FOOD', 1, 0, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (2, 'TRANSPORT', '', 'TRANSPORT', 1, 0, 1, '${SEED_TIME}', '${SEED_TIME}')`,
      `INSERT INTO categories (id, general, detail, description, is_active, created_at, updated_at) VALUES
        (3, 'FOOD', 'GROCERIES', 'Supermarkets', 1, '${SEED_TIME}', '${SEED_TIME}'),
        (4, 'FOOD', 'RESTAURANTS', NULL, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (5, 'TRANSPORT', 'FUEL', NULL, 0, '${SEED_TIME}', '${SEED_TIME}')`,
      `INSERT INTO categories (id, general, detail, name, parent_id, hierarchy_only, legacy_compatible, is_active,
         created_at, updated_at) VALUES
        (6, '__HIERARCHY_6', 'SNACKS', 'SNACKS', 3, 0, 0, 1, '${SEED_TIME}', '${SEED_TIME}')`,
      `INSERT INTO categories (id, general, detail, is_active, created_at, updated_at) VALUES
        (7, 'HOUSING', 'RENT', 1, '${SEED_TIME}', '${SEED_TIME}')`,
      `UPDATE categories SET created_at = '${SEED_TIME}', updated_at = '${SEED_TIME}'`,
      `INSERT INTO category_merge_aliases (general, detail, target_category_id, created_at) VALUES
        ('FOOD', 'TAKEAWAY', 4, '${SEED_TIME}')`,
      `INSERT INTO category_root_aliases (general, target_category_id, created_at) VALUES
        ('OLDTRANSPORT', 2, '${SEED_TIME}')`,
      `INSERT INTO recipients (id, name, normalized_name, default_category_id, created_at, updated_at) VALUES
        (1, 'Shop', 'shop', 3, '${SEED_TIME}', '${SEED_TIME}')`,
      `INSERT INTO transactions (id, date, amount, currency, recipient_id, category_id, is_active, created_at,
         updated_at) VALUES
        (1, '2024-01-05', vision_numeric('-12.5', 18, 4), 'EUR', 1, 4, 1, '${SEED_TIME}', '${SEED_TIME}')`,
    ],
    steps: [
      categoryTree,
      categories(),
      categories("?active=false"),
      categories("?general=fo"),
      categories("?detail=GRO&general=food"),
      categories("?search=market"),
      categories("?search=rest&limit=1"),
      categories("?active=0&limit=2&offset=1"),
      categories("?general=&detail="),
      categoryCreate({ general: "food", detail: " groceries " }),
      categoryCreate({
        general: "Travel",
        detail: "Hotel",
        description: "Stays",
      }),
      categoryCreate({ general: "food", detail: "takeaway" }),
      categoryCreate({}),
      categoryCreate({ general: 5, detail: "x" }),
      categoryCreate({ general: "", detail: "x" }),
      categoryCreate({ general: "a", detail: "b", description: 7 }),
      categoryCreate([]),
      categoryCreate(),
      categoryCreate({ general: "Travel", detail: "Hotel", extra: 1 }),
      nodeCreate({ name: " dessert ", parentId: 3 }),
      nodeCreate({ name: "x", parentId: 5 }),
      nodeCreate({ name: "x", parentId: 999 }),
      nodeCreate({ name: "oldtransport" }),
      nodeCreate({ name: "food" }),
      nodeCreate({ name: "   " }),
      nodeCreate({ name: "a".repeat(101) }),
      nodeCreate({ name: "y", extra: 1 }),
      nodeCreate({ name: "z", parentId: 1.5 }),
      nodeCreate({ name: "z", parentId: null, description: null }),
      nodeCreate({ name: "zz", parentId: "3", description: "d".repeat(501) }),
      nodeCreate([]),
      nodeUpdate("6", { name: "treats" }),
      nodeUpdate("3", { parentId: 6 }),
      nodeUpdate("1", { is_active: false }),
      nodeUpdate("6", { is_active: false, description: "Sweet" }),
      nodeUpdate("999", {}),
      nodeUpdate("abc", {}),
      nodeUpdate("2", { name: "vehicles" }),
      nodeUpdate("4", { description: "Eating out", parentId: null }),
      nodeUpdate("3", { parentId: 5 }),
      nodeUpdate("3", { bogus: 1 }),
      nodeUpdate("3", { name: "" }),
      nodeUpdate("3", { name: "restaurants", parentId: 4 }),
      nodeMerge("6", { targetId: 3 }),
      nodeMerge("3", { targetId: 3 }),
      nodeMerge("1", { targetId: 3 }),
      nodeMerge("999", { targetId: 3 }),
      nodeMerge("4", { targetId: "3" }),
      nodeMerge("4", { targetId: 5 }),
      nodeMerge("4", { targetId: 3 }),
      nodeDelete("3"),
      nodeDelete("5"),
      nodeDelete("5"),
      nodeDelete("abc"),
      categoryTree,
      categories("?active=false"),
      categoryCreate({ general: "food", detail: "restaurants" }),
    ],
  },
  recipients: {
    router: { module: "recipients.ts", mountPath: "/api/recipients" },
    seed: [
      `INSERT INTO categories (id, general, detail, name, hierarchy_only, legacy_compatible, created_at,
         updated_at) VALUES (1, 'FOOD', '', 'FOOD', 1, 0, '${SEED_TIME}', '${SEED_TIME}')`,
      `INSERT INTO categories (id, general, detail, created_at, updated_at) VALUES
        (2, 'FOOD', 'GROCERIES', '${SEED_TIME}', '${SEED_TIME}'),
        (3, 'LEISURE', 'COFFEE', '${SEED_TIME}', '${SEED_TIME}')`,
      `UPDATE categories SET created_at = '${SEED_TIME}', updated_at = '${SEED_TIME}'`,
      `INSERT INTO recipients (id, name, normalized_name, default_category_id, notes, is_active, created_at,
         updated_at) VALUES
        (1, 'SHOP', 'SHOP', 2, 'corner shop', 1, '${SEED_TIME}', '${SEED_TIME}'),
        (2, 'CAFÉ ÉCLAIR', 'CAFÉ ÉCLAIR', 3, NULL, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (3, 'MARKET', 'MARKET', NULL, NULL, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (4, 'TO DELETE', 'DELETE TO', NULL, NULL, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (5, 'ALBERT HEIJN 1234', '1234 ALBERT HEIJN', NULL, NULL, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (6, 'ALBERT HEIJN 5678', '5678 ALBERT HEIJN', NULL, 'branch', 1, '${SEED_TIME}', '${SEED_TIME}'),
        (7, 'OLD', 'OLD', NULL, NULL, 0, '${SEED_TIME}', '${SEED_TIME}')`,
      `INSERT INTO recipient_bank_accounts (id, recipient_id, account_number, is_primary, created_at, updated_at)
        VALUES
        (1, 1, 'BE12 3456', 1, '${SEED_TIME}', '${SEED_TIME}'),
        (2, 1, 'BE99 0000', 0, '${SEED_TIME}', '${SEED_TIME}'),
        (3, 3, 'NL01 ABCD', 0, '${SEED_TIME}', '${SEED_TIME}'),
        (4, 2, 'FR76 1111', 0, '${SEED_TIME}', '${SEED_TIME}')`,
      `INSERT INTO transactions (id, date, amount, currency, recipient_id, category_id, is_active, created_at,
         updated_at) VALUES
        (1, '2024-01-05', vision_numeric('-12.5', 18, 4), 'EUR', 1, NULL, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (2, '2024-01-06', vision_numeric('-3.2', 18, 4), 'EUR', 2, NULL, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (3, '2024-01-07', vision_numeric('-40', 18, 4), 'EUR', 3, NULL, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (4, '2024-01-08', vision_numeric('-9', 18, 4), 'EUR', 6, NULL, 1, '${SEED_TIME}', '${SEED_TIME}')`,
      `INSERT INTO transaction_splits (id, transaction_id, recipient_id, amount, created_at, updated_at) VALUES
        (1, 3, 2, vision_numeric('10', 18, 4), '${SEED_TIME}', '${SEED_TIME}')`,
      `INSERT INTO planned_transactions (id, planned_date, amount, currency, recipient_id, created_at, updated_at)
        VALUES (1, '2024-02-01', vision_numeric('-5', 18, 4), 'EUR', 3, '${SEED_TIME}', '${SEED_TIME}')`,
      `INSERT INTO recipient_match_patterns (id, recipient_id, pattern, pattern_kind, case_sensitive, priority,
         notes, created_at, updated_at) VALUES
        (1, 1, 'SHOP', 'literal_prefix', 0, 100, NULL, '${SEED_TIME}', '${SEED_TIME}'),
        (2, 1, 'SH?P*', 'glob', 1, 10, 'glob', '${SEED_TIME}', '${SEED_TIME}')`,
    ],
    steps: [
      recipients(),
      recipients("?active=false"),
      recipients("?name=sho"),
      recipients("?name=caf%C3%A9"),
      recipients("?search=groc"),
      recipients("?search=be12"),
      recipients("?search=%C3%A9clair"),
      recipients("?search=branch"),
      recipients("?uncategorized=true"),
      recipients("?default_category_id=1"),
      recipients("?default_category_id=abc"),
      recipients("?default_category_id="),
      recipients("?sort_by=default_category_name&sort_dir=desc"),
      recipients("?sort_by=primary_bank_account"),
      recipients("?sort_by=bogus&sort_dir=up"),
      recipients("?sort_by=constructor"),
      recipients("?sort_by=__proto__&sort_dir=desc"),
      recipients("?limit=2&offset=1"),
      recipients("?limit=0&offset=-4"),
      recipients("?name=a&name=b"),
      recipients("?search=a&search=b&default_category_id=x"),
      recipientRead("1"),
      recipientRead("999"),
      recipientRead("abc"),
      recipientCreate({ name: "  New  Shop " }),
      recipientCreate({ name: "shop" }),
      recipientCreate({ name: "system" }),
      recipientCreate({ name: "" }),
      recipientCreate({}),
      recipientCreate({ name: 5 }),
      recipientCreate({
        name: "Bakery",
        default_category_id: 3,
        notes: "fresh",
      }),
      recipientCreate({ name: "x", default_category_id: "abc" }),
      recipientCreate({ name: "y", default_category_id: null, notes: null }),
      recipientCreate({ name: "z", notes: 7, default_category_id: 0 }),
      recipientCreate([]),
      recipientCreate(),
      recipientUpdate("1", { name: "shop two", notes: null }),
      recipientUpdate("1", { is_active: null, name: null }),
      recipientUpdate("999", { notes: "x" }),
      recipientUpdate("3", { name: "System" }),
      recipientUpdate("3", { default_category_id: 0 }),
      recipientUpdate("3", {}),
      recipientUpdate("abc", {}),
      recipientUpdate("3", { is_active: "yes" }),
      recipientUpdate("7", { is_active: true, default_category_id: 2 }),
      recipientUpdate("3", { name: "shop two" }),
      recipientMerge("1", { alias_ids: [2, 3] }),
      recipientMerge("1", { alias_ids: [] }),
      recipientMerge("1", {}),
      recipientMerge("1", { alias_ids: "2" }),
      recipientMerge("1", { alias_ids: ["x", 2] }),
      recipientMerge("999", { alias_ids: [2] }),
      recipientMerge("2", { alias_ids: [4] }),
      recipientMerge("1", { alias_ids: [1] }),
      recipientMerge("5", { alias_ids: [6, 999] }),
      recipientMerge("abc", { alias_ids: [6] }),
      recipientRead("1"),
      recipientRead("2"),
      recipientUnmerge("2"),
      recipientUnmerge("999"),
      recipientUnmerge("abc"),
      recipientDelete("4"),
      recipientDelete("4"),
      recipientDelete("abc"),
      patternList("1"),
      patternList("999"),
      patternCreate("1", { pattern: "SHOP" }),
      patternCreate("1", {
        pattern: "SH*P",
        pattern_kind: "glob",
        case_sensitive: true,
        priority: 5,
        notes: "n",
      }),
      patternCreate("1", { pattern: "" }),
      patternCreate("1", { pattern: "   " }),
      patternCreate("1", {}),
      patternCreate("1", { pattern: 5 }),
      patternCreate("1", { pattern: "x", pattern_kind: "bogus" }),
      patternCreate("1", { pattern: "x", priority: 1.5 }),
      patternCreate("1", { pattern: "x", priority: 3000000000 }),
      patternCreate("1", { pattern: "x", priority: "1" }),
      patternCreate("1", {
        pattern: "nulls",
        pattern_kind: null,
        case_sensitive: null,
        priority: null,
        notes: null,
      }),
      patternCreate("1", { pattern: "a".repeat(501) }),
      patternCreate("1", { pattern: "x", case_sensitive: "yes" }),
      patternCreate("abc", { pattern: "x" }),
      patternCreate("1", { pattern: "^SH(OP|IP)\\b", pattern_kind: "regex" }),
      patternCreate("1", { pattern: "(", pattern_kind: "regex" }),
      patternCreate("1", { pattern: "[z-a]", pattern_kind: "regex" }),
      patternCreate("1", { pattern: "(a+)+$", pattern_kind: "regex" }),
      patternCreate("1", { pattern: "(x|y)*", pattern_kind: "regex" }),
      patternCreate("1", { pattern: "[(a+)+]", pattern_kind: "regex" }),
      patternCreate("1", { pattern: "a{2,1}", pattern_kind: "regex" }),
      patternCreate("1", { pattern: "(?<n>a)\\k<m>", pattern_kind: "regex" }),
      patternCreate("1", { pattern: "*", pattern_kind: "regex" }),
      patternCreate("1", { pattern: "\\", pattern_kind: "regex" }),
      patternPreview("1", { pattern: "SHOP" }),
      patternPreview("1", { pattern: "albert" }),
      patternPreview("1", { pattern: "albert", case_sensitive: true }),
      patternPreview("1", { pattern: "*HEIJN ????", pattern_kind: "glob" }),
      patternPreview("1", {
        pattern: "caf\u00e9",
        pattern_kind: "literal_prefix",
      }),
      patternPreview("1", { pattern: "" }),
      patternPreview("1", {
        pattern: "x",
        pattern_kind: null,
        case_sensitive: null,
      }),
      patternPreview("1", { pattern: "x", extra: 1 }),
      patternPreview("abc", { pattern: "x" }),
      patternPreview("1", { pattern: "\\d{4}$", pattern_kind: "regex" }),
      patternPreview("1", { pattern: "^caf", pattern_kind: "regex" }),
      patternPreview("1", {
        pattern: "^caf",
        pattern_kind: "regex",
        case_sensitive: true,
      }),
      patternPreview("1", { pattern: "(?=.*HEIJN)A", pattern_kind: "regex" }),
      patternPreview("1", { pattern: ")", pattern_kind: "regex" }),
      patternPreview("1", { pattern: "^É", pattern_kind: "regex" }),
      patternUpdate("1", "1", { priority: 7 }),
      patternUpdate("1", "2", { case_sensitive: false }),
      patternUpdate("1", "1", { pattern: "" }),
      patternUpdate("1", "999", { pattern: "x" }),
      patternUpdate("1", "999", { priority: 1 }),
      patternUpdate("1", "1", { is_active: false, notes: "off" }),
      patternUpdate("1", "1", { notes: null }),
      patternUpdate("1", "1", { pattern_kind: null }),
      patternUpdate("1", "1", { pattern_kind: "glob", pattern: "S*" }),
      patternUpdate("1", "1", {}),
      patternUpdate("1", "4", { pattern_kind: "regex" }),
      patternUpdate("1", "4", { pattern_kind: "regex", pattern: "SH*P(" }),
      patternUpdate("1", "3", { pattern: "(b+)*", pattern_kind: "regex" }),
      patternUpdate("1", "3", {
        pattern: "^SHOP\\s",
        pattern_kind: "regex",
        case_sensitive: true,
      }),
      patternUpdate("1", "abc", {}),
      patternUpdate("abc", "1", {}),
      patternDelete("1", "2"),
      patternDelete("1", "999"),
      patternDelete("1", "abc"),
      patternList("1"),
      recipients("?active=false&limit=1000"),
    ],
  },
  "exchange-rates-empty": {
    router: { module: "info/rates.ts", mountPath: "/api/info" },
    seed: [],
    fetch: {
      [ECB_DAILY]: { status: 503, body: "unavailable" },
      [ER_API_LATEST]: { status: 200, body: "{not json" },
    },
    steps: [ratesList("?db_only=true"), ratesRefresh, ratesList("?db_only=1")],
  },
  info: {
    router: { module: "info.ts", mountPath: "/api/info" },
    // /recurring-patterns is today-dependent (`sub_interval(today(), '3 years')`), so the
    // area records on the fixed clock and its transactions sit well inside the window.
    now: "2026-06-15T09:00:00.000Z",
    seed: [
      `INSERT INTO accounts (id, name, currency, type, created_at, updated_at, import_identity) VALUES
        (1, 'Main', 'EUR', 'checking', '${SEED_TIME}', '${SEED_TIME}', '00000000-0000-4000-8000-000000000001'),
        (2, 'Travel', 'USD', 'savings', '${SEED_TIME}', '${SEED_TIME}', '00000000-0000-4000-8000-000000000002'),
        (3, 'Dormant', 'EUR', 'checking', '${SEED_TIME}', '${SEED_TIME}', '00000000-0000-4000-8000-000000000003')`,
      `INSERT INTO categories (id, general, detail, name, path_name, legacy_compatible, created_at, updated_at) VALUES
        (21, 'SPORT', 'FITNESS', 'FITNESS', 'SPORT > FITNESS', 0, '${SEED_TIME}', '${SEED_TIME}')`,
      `INSERT INTO recipients (id, name, normalized_name, default_category_id, primary_recipient_id, is_active, created_at, updated_at) VALUES
        (1, 'GYMFIT', 'GYMFIT', NULL, NULL, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (2, 'SALARY CO', 'CO SALARY', NULL, NULL, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (3, 'CITY GYM', 'CITY GYM', 21, NULL, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (4, 'CITY GYM NORTH', 'CITY GYM NORTH', NULL, 3, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (5, 'TENANT', 'TENANT', NULL, NULL, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (6, 'ONCE SHOP', 'ONCE SHOP', NULL, NULL, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (7, 'NOISY SHOP', 'NOISY SHOP', NULL, NULL, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (8, 'PRICE UP', 'PRICE UP', NULL, NULL, 1, '${SEED_TIME}', '${SEED_TIME}')`,
      `INSERT INTO transactions (id, date, amount, currency, memo, recipient_id, account_id, is_active, created_at, updated_at) VALUES
        (101, '2024-02-01', vision_numeric('-29.5', 18, 4), 'EUR', 'GYM', 1, 1, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (102, '2024-02-08', vision_numeric('-29.5', 18, 4), 'EUR', 'GYM', 1, 1, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (103, '2024-02-15', vision_numeric('-29.5', 18, 4), 'EUR', 'GYM', 1, 1, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (104, '2024-02-22', vision_numeric('-29.5', 18, 4), 'EUR', 'GYM', 1, NULL, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (105, '2024-02-01', vision_numeric('2500', 18, 4), 'EUR', 'SALARY', 2, 2, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (106, '2024-03-01', vision_numeric('2500', 18, 4), 'EUR', 'SALARY', 2, 2, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (107, '2024-04-01', vision_numeric('2500', 18, 4), 'EUR', 'SALARY', 2, 2, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (108, '2024-05-01', vision_numeric('2500', 18, 4), 'EUR', 'SALARY', 2, 2, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (109, '2024-06-01', vision_numeric('-5', 18, 4), 'EUR', 'REFUND', 2, 2, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (110, '2024-01-10', vision_numeric('-15', 18, 4), 'EUR', 'GYM CITY', 4, 1, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (111, '2024-02-10', vision_numeric('-15', 18, 4), 'EUR', 'GYM CITY', 4, 1, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (112, '2024-03-10', vision_numeric('-15', 18, 4), 'EUR', 'GYM CITY', 4, 1, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (113, '2024-04-10', vision_numeric('-15', 18, 4), 'EUR', 'GYM CITY', 4, 1, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (114, '2024-02-10', vision_numeric('-100', 18, 4), 'EUR', 'RENT', 5, 1, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (115, '2024-02-20', vision_numeric('-100', 18, 4), 'EUR', 'RENT', 5, 1, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (116, '2024-03-02', vision_numeric('-100', 18, 4), 'EUR', 'RENT', 5, 1, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (117, '2024-03-12', vision_numeric('-100', 18, 4), 'USD', 'RENT', 5, 2, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (118, '2024-03-12', vision_numeric('-100', 18, 4), 'USD', 'RENT INACTIVE', 5, 2, 0, '${SEED_TIME}', '${SEED_TIME}'),
        (119, '2024-02-01', vision_numeric('-19.9', 18, 4), 'EUR', 'ONLY ONE', 6, 1, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (120, '2024-03-01', vision_numeric('-19.9', 18, 4), 'EUR', 'ONLY ONE MORE', 6, 1, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (121, '2024-02-01', vision_numeric('-3', 18, 4), 'EUR', 'NOISE', 7, 1, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (122, '2024-02-06', vision_numeric('-3', 18, 4), 'EUR', 'NOISE', 7, 1, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (123, '2024-03-08', vision_numeric('-3', 18, 4), 'EUR', 'NOISE', 7, 1, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (124, '2024-05-07', vision_numeric('-3', 18, 4), 'EUR', 'NOISE', 7, 1, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (125, '2024-06-08', vision_numeric('-3', 18, 4), 'EUR', 'NOISE', 7, 1, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (126, '2024-02-15', vision_numeric('-10', 18, 4), 'EUR', 'PLAN', 8, 1, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (127, '2024-03-15', vision_numeric('-10', 18, 4), 'EUR', 'PLAN', 8, 1, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (128, '2024-04-15', vision_numeric('-10', 18, 4), 'EUR', 'PLAN', 8, 1, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (129, '2024-05-15', vision_numeric('-12', 18, 4), 'EUR', 'PLAN RAISED', 8, 1, 1, '${SEED_TIME}', '${SEED_TIME}')`,
      `INSERT INTO planned_transactions (id, planned_date, amount, currency, memo, comment, url,
         account_id, recipient_id, category_id, is_recurring, recurrence_pattern, recurrence_end_date,
         max_occurrences, is_loan, loan_type, loan_principal, loan_annual_interest_rate, loan_term_months,
         loan_start_date, loan_payment_day, is_executed, is_active, created_at, updated_at) VALUES
        (1, '2026-06-01', vision_numeric('2500', 18, 4), 'EUR', 'SALARY', NULL, NULL, 1, 2, NULL,
         1, 'monthly', NULL, NULL, 0, NULL, NULL, NULL, NULL, NULL, NULL, 0, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (2, '2026-06-08', vision_numeric('-29.5', 18, 4), 'EUR', 'GYM INACTIVE', NULL, NULL, 1, 1, NULL,
         1, 'weekly', NULL, NULL, 0, NULL, NULL, NULL, NULL, NULL, NULL, 0, 0, '${SEED_TIME}', '${SEED_TIME}')`,
    ],
    steps: [
      {
        operationId: "getSupportedAdapters",
        method: "GET",
        path: "/api/info/supported-adapters",
      },
      { operationId: "getInfoBanks", method: "GET", path: "/api/info/banks" },
      {
        operationId: "getRecurringPatterns",
        method: "GET",
        path: "/api/info/recurring-patterns",
      },
      // The transaction count: the unconditional count, the optional exact-FK
      // account filter, and every branch of `assertOptionalId` (absent, empty,
      // repeated, malformed, out of range — with `account_id[]` a distinct
      // Express 5 query key that reads as absent).
      {
        operationId: "getTransactionCount",
        method: "GET",
        path: "/api/info/transaction-count",
      },
      {
        operationId: "getTransactionCount",
        method: "GET",
        path: "/api/info/transaction-count?account_id=1",
      },
      {
        operationId: "getTransactionCount",
        method: "GET",
        path: "/api/info/transaction-count?account_id=2",
      },
      {
        operationId: "getTransactionCount",
        method: "GET",
        path: "/api/info/transaction-count?account_id=3",
      },
      {
        operationId: "getTransactionCount",
        method: "GET",
        path: "/api/info/transaction-count?account_id=",
      },
      {
        operationId: "getTransactionCount",
        method: "GET",
        path: "/api/info/transaction-count?account_id",
      },
      {
        operationId: "getTransactionCount",
        method: "GET",
        path: "/api/info/transaction-count?account_id[]=1",
      },
      {
        operationId: "getTransactionCount",
        method: "GET",
        path: "/api/info/transaction-count?account_id=1&account_id=2",
      },
      {
        operationId: "getTransactionCount",
        method: "GET",
        path: "/api/info/transaction-count?account_id=0",
      },
      {
        operationId: "getTransactionCount",
        method: "GET",
        path: "/api/info/transaction-count?account_id=-1",
      },
      {
        operationId: "getTransactionCount",
        method: "GET",
        path: "/api/info/transaction-count?account_id=1.5",
      },
      {
        operationId: "getTransactionCount",
        method: "GET",
        path: "/api/info/transaction-count?account_id=abc",
      },
      {
        operationId: "getTransactionCount",
        method: "GET",
        path: "/api/info/transaction-count?account_id=2147483648",
      },
      {
        operationId: "getTransactionCount",
        method: "GET",
        path: "/api/info/transaction-count?account_id=99999999999999999999",
      },
      {
        operationId: "getTransactionCount",
        method: "GET",
        path: "/api/info/transaction-count?account_id=%201",
      },
      {
        operationId: "getTransactionCount",
        method: "GET",
        path: "/api/info/transaction-count?account_id=01",
      },
      {
        operationId: "getTransactionCount",
        method: "GET",
        path: "/api/info/transaction-count?account_id=999",
      },
    ],
  },

  // The deduction-candidates route (`routes/info/statistics.ts`): its own area because
  // its seed would perturb the `info` corpus's transaction counts. Categories whose
  // name chains tokenize into the classifier's vocabulary (one per deduction type,
  // plus the deliberate misses the classifier must answer null for), accounts with
  // the three owners, and outflows across 2025/2026 with the shapes the service
  // skips. The fixed clock pins the default year.
  deductions: {
    router: { module: "info.ts", mountPath: "/api/info" },
    now: "2026-06-15T09:00:00.000Z",
    seed: [
      `INSERT INTO categories (id, general, detail, name, path_name, legacy_compatible, created_at, updated_at) VALUES
        (31, 'PENSION', 'PENSION SAVINGS', 'PENSION SAVINGS', 'PENSION SAVINGS', 0, '${SEED_TIME}', '${SEED_TIME}'),
        (32, 'GROUP', 'GROUP LIFE INSURANCE', 'GROUP LIFE INSURANCE', 'GROUP LIFE INSURANCE', 0, '${SEED_TIME}', '${SEED_TIME}'),
        (33, 'CHARITY', 'CHARITY DONATIONS', 'CHARITY DONATIONS', 'CHARITY DONATIONS', 0, '${SEED_TIME}', '${SEED_TIME}'),
        (34, 'DAYCARE', 'DAYCARE', 'DAYCARE', 'DAYCARE', 0, '${SEED_TIME}', '${SEED_TIME}'),
        (35, 'ALIMONY', 'ALIMONY', 'ALIMONY', 'ALIMONY', 0, '${SEED_TIME}', '${SEED_TIME}'),
        (36, 'VAKBOND', 'VAKBOND', 'VAKBOND', 'VAKBOND', 0, '${SEED_TIME}', '${SEED_TIME}'),
        (37, 'MORTGAGE', 'MORTGAGE INTEREST', 'MORTGAGE INTEREST', 'MORTGAGE INTEREST', 0, '${SEED_TIME}', '${SEED_TIME}'),
        (38, 'INSURANCE', 'CAR INSURANCE', 'CAR INSURANCE', 'CAR INSURANCE', 0, '${SEED_TIME}', '${SEED_TIME}'),
        (39, 'GIFT', 'GIFT', 'GIFT', 'GIFT', 0, '${SEED_TIME}', '${SEED_TIME}')`,
      `INSERT INTO recipients (id, name, normalized_name, default_category_id, is_active, created_at, updated_at) VALUES
        (1, 'SHOP', 'shop', NULL, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (9, 'INSURANCE CO', 'CO INSURANCE', 32, 1, '${SEED_TIME}', '${SEED_TIME}')`,
      `INSERT INTO accounts (id, name, currency, type, owner, spendable, is_active, created_at, updated_at, import_identity) VALUES
        (1, 'Mine', 'EUR', 'checking', 'me', 1, 1, '${SEED_TIME}', '${SEED_TIME}', '00000000-0000-4000-8000-00000000de01'),
        (2, 'Theirs', 'EUR', 'checking', 'partner', 1, 1, '${SEED_TIME}', '${SEED_TIME}', '00000000-0000-4000-8000-00000000de02'),
        (3, 'Ours', 'EUR', 'savings', 'joint', 1, 1, '${SEED_TIME}', '${SEED_TIME}', '00000000-0000-4000-8000-00000000de03')`,
      `INSERT INTO transactions (id, date, amount, currency, memo, recipient_id, account_id, category_id, is_active, created_at, updated_at) VALUES
        (201, '2026-02-05', vision_numeric('-1000.50', 18, 4), 'EUR', 'PILLAR 2', 9, 2, 32, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (202, '2026-03-05', vision_numeric('-1000.25', 18, 4), 'EUR', 'PILLAR 2 AGAIN', 9, 3, NULL, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (203, '2026-01-15', vision_numeric('-300', 18, 4), 'EUR', 'PENSION', 1, 1, 31, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (204, '2026-02-15', vision_numeric('-300.75', 18, 4), 'EUR', 'PENSION', 1, 1, 31, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (205, '2026-04-01', vision_numeric('-120', 18, 4), 'EUR', 'DONATION', 1, 3, 33, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (206, '2026-05-01', vision_numeric('-750', 18, 4), 'EUR', 'DAYCARE', 1, 2, 34, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (207, '2026-06-01', vision_numeric('-900', 18, 4), 'EUR', 'ALIMONY', 1, NULL, 35, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (208, '2026-06-02', vision_numeric('-25', 18, 4), 'EUR', 'UNION', 1, NULL, 36, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (209, '2026-06-03', vision_numeric('-800.40', 18, 4), 'EUR', 'MORTGAGE INTEREST', 1, 1, 37, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (210, '2026-06-04', vision_numeric('-45', 18, 4), 'EUR', 'CAR INSURANCE', 1, 1, 38, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (211, '2026-06-05', vision_numeric('-60', 18, 4), 'EUR', 'BIRTHDAY GIFT', 1, 1, 39, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (212, '2026-06-06', vision_numeric('500', 18, 4), 'EUR', 'PENSION REFUND', 1, 1, 31, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (213, '2026-06-07', vision_numeric('-70', 18, 4), 'EUR', 'INACTIVE UNION', 1, 1, 36, 0, '${SEED_TIME}', '${SEED_TIME}'),
        (214, '2025-11-11', vision_numeric('-111.11', 18, 4), 'EUR', 'LAST YEAR DONATION', 1, 1, 33, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (215, '2027-01-02', vision_numeric('-222.22', 18, 4), 'EUR', 'NEXT YEAR DONATION', 1, 1, 33, 1, '${SEED_TIME}', '${SEED_TIME}')`,
    ],
    steps: [
      {
        operationId: "getDeductionCandidates",
        method: "GET",
        path: "/api/info/deduction-candidates",
      },
      {
        operationId: "getDeductionCandidates",
        method: "GET",
        path: "/api/info/deduction-candidates?year=2025",
      },
      {
        operationId: "getDeductionCandidates",
        method: "GET",
        path: "/api/info/deduction-candidates?year=2024",
      },
      {
        operationId: "getDeductionCandidates",
        method: "GET",
        path: "/api/info/deduction-candidates?year=2027",
      },
      {
        operationId: "getDeductionCandidates",
        method: "GET",
        path: "/api/info/deduction-candidates?year=",
      },
      {
        operationId: "getDeductionCandidates",
        method: "GET",
        path: "/api/info/deduction-candidates?year",
      },
      {
        operationId: "getDeductionCandidates",
        method: "GET",
        path: "/api/info/deduction-candidates?year[]=2025",
      },
      {
        operationId: "getDeductionCandidates",
        method: "GET",
        path: "/api/info/deduction-candidates?year=%202025%20",
      },
      {
        operationId: "getDeductionCandidates",
        method: "GET",
        path: "/api/info/deduction-candidates?year=%2B2025",
      },
      {
        operationId: "getDeductionCandidates",
        method: "GET",
        path: "/api/info/deduction-candidates?year=2025abc",
      },
      {
        operationId: "getDeductionCandidates",
        method: "GET",
        path: "/api/info/deduction-candidates?year=2025.0",
      },
      {
        operationId: "getDeductionCandidates",
        method: "GET",
        path: "/api/info/deduction-candidates?year=1969",
      },
      {
        operationId: "getDeductionCandidates",
        method: "GET",
        path: "/api/info/deduction-candidates?year=3001",
      },
      {
        operationId: "getDeductionCandidates",
        method: "GET",
        path: "/api/info/deduction-candidates?year=abc",
      },
      {
        operationId: "getDeductionCandidates",
        method: "GET",
        path: "/api/info/deduction-candidates?year=0x10",
      },
      {
        operationId: "getDeductionCandidates",
        method: "GET",
        path: "/api/info/deduction-candidates?year=2025&year=2026",
      },
      {
        operationId: "getDeductionCandidates",
        method: "GET",
        path: "/api/info/deduction-candidates?year=99999999999999999999",
      },
      {
        operationId: "getDeductionCandidates",
        method: "GET",
        path: "/api/info/deduction-candidates?year=2026&zzz=1",
      },
    ],
  },

  // The insights digest (`routes/info/statistics.ts`): the three detectors over one
  // seed — the recurring-expense patterns the subscription-creep slice reads, a
  // category with a flat baseline and a current-month overspend (the modified
  // z-score's near-zero-MAD branch), a stable control category, and the monthly
  // ledger the Monte-Carlo forecast needs. The steps keep every count behind a
  // digest: the count's background refresh is a race a corpus cannot record
  // deterministically, and a digest first leaves the state row ready. The fixed
  // clock pins the month-end projection and the dismissal suppression window.

  // The Belgian tax routes (P22): the overview over stored settings (the live household
  // v2, a v2 snapshot for 2024 and the frozen meta that serves it), the stateless compute,
  // the recorded-income dashboard (categories the household pins as income sources across
  // accounts of all three owners, plus the portfolio pseudo-investment with taxes and fees
  // in USD at dated rates), and the portfolio dashboard over the same investments. The
  // fixed clock pins the live tax year (2026), the 24-month summary window and the USD
  // rates (a dated historical row and a latest one, so a dated restatement and the
  // latest-rate fallback answer differently).
  belgianTax: {
    router: { module: "belgianTax.ts", mountPath: "/api/belgian-tax" },
    now: "2026-06-15T09:00:00.000Z",
    // No provider answers: the dashboard's per-date conversion would otherwise fetch the
    // live ECB history, and a recording with network access baked a real 2025 USD rate
    // into the corpus. A missing historical rate falls back to the stored latest rate on
    // both sides.
    fetch: {},
    seed: [
      `INSERT INTO user_settings (key, value, updated_at) VALUES
        ('cost_basis_method', vision_jsonb('"weighted_avg"'), '${SEED_TIME}'),
        ('belgian_tax_household_v2', vision_jsonb('${householdJson(
          household(2026, {
            taxIncomeCategoryIds: [41],
            partners: [
              partner("A", [
                { id: "act_a", kind: "employee", grossIncome: 30000 },
              ]),
              partner("B", [
                { id: "act_b", kind: "employee", grossIncome: 18000 },
              ]),
            ],
          }),
        )}'), '${SEED_TIME}'),
        ('belgian_tax_household_snapshots_v2', vision_jsonb('${householdJson({
          "2024": household(2024),
        })}'), '${SEED_TIME}'),
        ('belgian_tax_profile_snapshot_meta_v1', vision_jsonb('${householdJson({
          "2024": {
            frozenCalculation: { grossIncome: 48000, totalPIT: 11000 },
            frozenHouseholdResult: null,
            filing: "filed 2025-04-06",
          },
          "2023": { frozenCalculation: 5 },
        })}'), '${SEED_TIME}'),
        ('portfolio_tax_adjustments_v1', vision_jsonb('${householdJson({
          "2026:1": { taxes: 12.5, fees: 3.25 },
        })}'), '${SEED_TIME}'),
        ('portfolio_tax_classifications_v1', vision_jsonb('${householdJson({
          "1": { etfStructure: "distributing" },
        })}'), '${SEED_TIME}')`,
      `INSERT INTO categories (id, general, detail, name, path_name, legacy_compatible, created_at, updated_at) VALUES
        (41, 'SALARY', 'SALARY', 'SALARY', 'SALARY', 0, '${SEED_TIME}', '${SEED_TIME}'),
        (42, 'RENT', 'RENT', 'RENT', 'RENT', 0, '${SEED_TIME}', '${SEED_TIME}')`,
      `INSERT INTO accounts (id, name, currency, type, owner, spendable, is_active, created_at, updated_at, import_identity) VALUES
        (1, 'Mine', 'EUR', 'checking', 'me', 1, 1, '${SEED_TIME}', '${SEED_TIME}', '00000000-0000-4000-8000-00000000bc01'),
        (2, 'Theirs', 'EUR', 'checking', 'partner', 1, 1, '${SEED_TIME}', '${SEED_TIME}', '00000000-0000-4000-8000-00000000bc02'),
        (3, 'Ours', 'EUR', 'savings', 'joint', 1, 1, '${SEED_TIME}', '${SEED_TIME}', '00000000-0000-4000-8000-00000000bc03')`,
      `INSERT INTO recipients (id, name, normalized_name, is_active, created_at, updated_at) VALUES
        (1, 'EMPLOYER', 'employer', 1, '${SEED_TIME}', '${SEED_TIME}')`,
      `INSERT INTO transactions (id, date, amount, currency, memo, recipient_id, account_id, category_id, is_active, created_at, updated_at) VALUES
        (301, '2026-01-31', vision_numeric('2000', 18, 4), 'EUR', 'january salary', 1, 1, 41, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (302, '2026-02-28', vision_numeric('1500', 18, 4), 'EUR', 'february salary', 1, 2, 41, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (303, '2026-03-31', vision_numeric('1000.55', 18, 4), 'EUR', 'march salary', 1, 3, 41, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (304, '2026-04-30', vision_numeric('-500', 18, 4), 'EUR', 'april rent', 1, 1, 42, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (305, '2025-06-15', vision_numeric('900', 18, 4), 'EUR', 'last year salary', 1, 1, 41, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (306, '2027-01-02', vision_numeric('-100', 18, 4), 'EUR', 'next year expense', 1, 1, 42, 1, '${SEED_TIME}', '${SEED_TIME}')`,
      `INSERT INTO exchange_rates (currency_code, rate_to_eur, rate_date, is_latest, fetched_at, updated_at) VALUES
        ('USD', vision_numeric('0.92', 20, 10), '2026-01-15', 0, '2025-03-02T10:00:00.123456Z', '${SEED_TIME}'),
        ('USD', vision_numeric('0.91', 20, 10), '2099-01-02', 1, '2025-03-02T10:00:00.123456Z', '${SEED_TIME}')`,
      `INSERT INTO investments (id, name, symbol, asset_class, currency, current_price, interest_rate,
         is_active, price_provider, notes, created_at, updated_at) VALUES
        (1, 'ACME Corp', 'ACME', 'stock', 'USD', vision_numeric('150.50', 18, 6), NULL,
         1, 'manual', 'growth stock', '${SEED_TIME}', '${SEED_TIME}'),
        (2, 'Old Fund', 'OLDF', 'etf', 'EUR', vision_numeric('42', 18, 6), NULL,
         0, 'manual', 'closed', '${SEED_TIME}', '${SEED_TIME}')`,
      `INSERT INTO portfolio_transactions (id, investment_id, type, date, amount, units, price_per_unit,
         fees, taxes, currency, fx_rate_to_eur, note, created_at, updated_at) VALUES
        (401, 1, 'buy', '2026-01-10', vision_numeric('-1000', 18, 4), vision_numeric('10', 18, 8),
         vision_numeric('100', 18, 6), vision_numeric('1.5', 18, 4), vision_numeric('0', 18, 4), 'USD',
         vision_numeric('0.92', 20, 10), 'initial buy', '${SEED_TIME}', '${SEED_TIME}'),
        (402, 1, 'dividend', '2026-02-01', vision_numeric('12.25', 18, 4), NULL, NULL,
         vision_numeric('0.5', 18, 4), vision_numeric('2.75', 18, 4), 'USD', NULL, NULL, '${SEED_TIME}', '${SEED_TIME}'),
        (403, 1, 'tax', '2026-03-01', vision_numeric('-3.5', 18, 4), NULL, NULL,
         vision_numeric('0', 18, 4), vision_numeric('0', 18, 4), 'USD', NULL, 'withholding', '${SEED_TIME}', '${SEED_TIME}'),
        (404, 2, 'buy', '2024-06-01', vision_numeric('-840', 18, 4), vision_numeric('20', 18, 8),
         vision_numeric('42', 18, 6), vision_numeric('2', 18, 4), vision_numeric('1', 18, 4), 'EUR',
         NULL, 'old fund buy', '${SEED_TIME}', '${SEED_TIME}'),
        (405, 2, 'sell', '2025-05-05', vision_numeric('945', 18, 4), vision_numeric('20', 18, 8),
         vision_numeric('47.25', 18, 6), vision_numeric('1', 18, 4), vision_numeric('0.75', 18, 4), 'EUR',
         NULL, 'old fund sell', '${SEED_TIME}', '${SEED_TIME}')`,
    ],
    steps: [
      {
        operationId: "getBelgianTaxOverview",
        method: "GET",
        path: "/api/belgian-tax/overview",
      },
      {
        operationId: "getBelgianTaxOverview",
        method: "GET",
        path: "/api/belgian-tax/overview?year=2024",
      },
      {
        operationId: "getBelgianTaxOverview",
        method: "GET",
        path: "/api/belgian-tax/overview?year=2025",
      },
      {
        operationId: "getBelgianTaxOverview",
        method: "GET",
        path: "/api/belgian-tax/overview?year=abc",
      },
      {
        operationId: "getBelgianTaxOverview",
        method: "GET",
        path: "/api/belgian-tax/overview?year=20250",
      },
      {
        operationId: "getBelgianTaxOverview",
        method: "GET",
        path: "/api/belgian-tax/overview?year=%202024%20",
      },
      {
        operationId: "getBelgianTaxOverview",
        method: "GET",
        path: "/api/belgian-tax/overview?year",
      },
      {
        operationId: "getBelgianTaxOverview",
        method: "GET",
        path: "/api/belgian-tax/overview?year=2024&year=2025",
      },
      {
        operationId: "computeBelgianTax",
        method: "POST",
        path: "/api/belgian-tax/compute",
        body: {
          household: household(2026, {
            partners: [
              partner("A", [
                { id: "act_a", kind: "employee", grossIncome: 30000 },
              ]),
            ],
          }),
        },
      },
      {
        operationId: "computeBelgianTax",
        method: "POST",
        path: "/api/belgian-tax/compute",
        body: {
          household: household(2025, {
            partners: [
              partner("A", [
                {
                  id: "act_a",
                  kind: "self_employed_profits",
                  grossIncome: 40000,
                },
              ]),
              partner("B", [
                { id: "act_b", kind: "pension", grossIncome: 18000 },
              ]),
            ],
          }),
        },
      },
      {
        operationId: "computeBelgianTax",
        method: "POST",
        path: "/api/belgian-tax/compute",
        body: {},
      },
      {
        operationId: "computeBelgianTax",
        method: "POST",
        path: "/api/belgian-tax/compute",
        body: { household: null },
      },
      {
        operationId: "computeBelgianTax",
        method: "POST",
        path: "/api/belgian-tax/compute",
        body: { household: { taxYear: 2025 }, extra: 1 },
      },
      {
        operationId: "getBelgianTaxDashboard",
        method: "GET",
        path: "/api/belgian-tax/dashboard",
      },
      {
        operationId: "getBelgianTaxDashboard",
        method: "GET",
        path: "/api/belgian-tax/dashboard?year=2024",
      },
      {
        operationId: "getBelgianTaxDashboard",
        method: "GET",
        path: "/api/belgian-tax/dashboard?year=2023",
      },
      {
        operationId: "getBelgianTaxDashboard",
        method: "GET",
        path: "/api/belgian-tax/dashboard?currency=usd",
      },
      {
        operationId: "getBelgianTaxDashboard",
        method: "GET",
        path: "/api/belgian-tax/dashboard?excluded_category_ids=42",
      },
      {
        operationId: "getBelgianTaxDashboard",
        method: "GET",
        path: "/api/belgian-tax/dashboard?excluded_category_ids=41&excluded_recipient_ids=9,8",
      },
      {
        operationId: "getBelgianTaxDashboard",
        method: "GET",
        path: "/api/belgian-tax/dashboard?excluded_category_ids=abc",
      },
      {
        operationId: "getBelgianTaxDashboard",
        method: "GET",
        path: "/api/belgian-tax/dashboard?start_date=2026-01-01&end_date=2026-05-31",
      },
      {
        operationId: "getBelgianTaxDashboard",
        method: "GET",
        path: "/api/belgian-tax/dashboard?start_date=2026-05-31&end_date=2026-01-01",
      },
      {
        operationId: "getBelgianTaxDashboard",
        method: "GET",
        path: "/api/belgian-tax/dashboard?start_date=2025-02-30",
      },
      {
        operationId: "getBelgianTaxDashboard",
        method: "GET",
        path: "/api/belgian-tax/dashboard?end_date=2025-13-01",
      },
      {
        operationId: "getBelgianTaxDashboard",
        method: "GET",
        path: "/api/belgian-tax/dashboard?start=2025-01-01",
      },
      {
        operationId: "getBelgianTaxDashboard",
        method: "GET",
        path: "/api/belgian-tax/dashboard?year=1899",
      },
      {
        operationId: "getBelgianTaxDashboard",
        method: "GET",
        path: "/api/belgian-tax/dashboard?year=2201",
      },
      {
        operationId: "getBelgianTaxDashboard",
        method: "GET",
        path: "/api/belgian-tax/dashboard?currency=EURO",
      },
      {
        operationId: "getBelgianTaxDashboard",
        method: "GET",
        path: "/api/belgian-tax/dashboard?year=2024&currency=usd",
      },
      {
        operationId: "getBelgianPortfolioTaxDashboard",
        method: "GET",
        path: "/api/belgian-tax/portfolio-dashboard",
      },
      {
        operationId: "getBelgianPortfolioTaxDashboard",
        method: "GET",
        path: "/api/belgian-tax/portfolio-dashboard?year=2025",
      },
      // No non-EUR portfolio dashboard case: Swift deliberately converts the euro thresholds,
      // exemptions and manual adjustments into the display currency (Astra report 1, findings
      // 5 and 34; AstraReportBackendTests) and TypeScript does not.
      {
        operationId: "getBelgianPortfolioTaxDashboard",
        method: "GET",
        path: "/api/belgian-tax/portfolio-dashboard?year=abc",
      },
      {
        operationId: "getBelgianPortfolioTaxDashboard",
        method: "GET",
        path: "/api/belgian-tax/portfolio-dashboard?currency=12",
      },
    ],
  },
  insights: {
    router: { module: "info.ts", mountPath: "/api/info" },
    now: "2026-06-15T09:00:00.000Z",
    seed: [
      `INSERT INTO recipients (id, name, normalized_name, is_active, created_at, updated_at) VALUES
        (1, 'GYM', 'gym', 1, '${SEED_TIME}', '${SEED_TIME}'),
        (2, 'STREAM', 'stream', 1, '${SEED_TIME}', '${SEED_TIME}'),
        (3, 'SALARY CO', 'co salary', 1, '${SEED_TIME}', '${SEED_TIME}'),
        (4, 'ONEOFF', 'oneoff', 1, '${SEED_TIME}', '${SEED_TIME}'),
        (5, 'MARKET', 'market', 1, '${SEED_TIME}', '${SEED_TIME}'),
        (6, 'UTILITY CO', 'co utility', 1, '${SEED_TIME}', '${SEED_TIME}')`,
      `INSERT INTO categories (id, general, detail, name, path_name, legacy_compatible, created_at, updated_at) VALUES
        (51, 'GROCERIES', 'GROCERIES', 'GROCERIES', 'GROCERIES', 0, '${SEED_TIME}', '${SEED_TIME}'),
        (52, 'UTILITIES', 'UTILITIES', 'UTILITIES', 'UTILITIES', 0, '${SEED_TIME}', '${SEED_TIME}')`,
      `INSERT INTO accounts (id, name, currency, type, created_at, updated_at, import_identity) VALUES
        (1, 'Main', 'EUR', 'checking', '${SEED_TIME}', '${SEED_TIME}', '00000000-0000-4000-8000-00000000ef01')`,
      `INSERT INTO transactions (id, date, amount, currency, memo, recipient_id, account_id, category_id, is_active, created_at, updated_at) VALUES
        (301, '2026-03-02', vision_numeric('-29.5', 18, 4), 'EUR', 'GYM', 1, 1, NULL, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (302, '2026-03-09', vision_numeric('-29.5', 18, 4), 'EUR', 'GYM', 1, 1, NULL, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (303, '2026-03-16', vision_numeric('-29.5', 18, 4), 'EUR', 'GYM', 1, 1, NULL, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (304, '2026-03-23', vision_numeric('-29.5', 18, 4), 'EUR', 'GYM', 1, 1, NULL, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (305, '2026-04-06', vision_numeric('-34.5', 18, 4), 'EUR', 'GYM RAISED', 1, 1, NULL, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (306, '2026-04-13', vision_numeric('-34.5', 18, 4), 'EUR', 'GYM RAISED', 1, 1, NULL, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (311, '2026-02-05', vision_numeric('-12.99', 18, 4), 'EUR', 'STREAM', 2, 1, NULL, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (312, '2026-03-05', vision_numeric('-12.99', 18, 4), 'EUR', 'STREAM', 2, 1, NULL, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (313, '2026-04-05', vision_numeric('-12.99', 18, 4), 'EUR', 'STREAM', 2, 1, NULL, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (314, '2026-05-05', vision_numeric('-12.99', 18, 4), 'EUR', 'STREAM', 2, 1, NULL, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (321, '2025-10-25', vision_numeric('2500', 18, 4), 'EUR', 'SALARY', 3, 1, NULL, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (322, '2025-11-25', vision_numeric('2500', 18, 4), 'EUR', 'SALARY', 3, 1, NULL, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (323, '2025-12-25', vision_numeric('2500', 18, 4), 'EUR', 'SALARY', 3, 1, NULL, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (324, '2026-01-25', vision_numeric('2500', 18, 4), 'EUR', 'SALARY', 3, 1, NULL, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (325, '2026-02-25', vision_numeric('2500', 18, 4), 'EUR', 'SALARY', 3, 1, NULL, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (326, '2026-03-25', vision_numeric('2500', 18, 4), 'EUR', 'SALARY', 3, 1, NULL, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (327, '2026-04-25', vision_numeric('2500', 18, 4), 'EUR', 'SALARY', 3, 1, NULL, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (328, '2026-05-25', vision_numeric('2500', 18, 4), 'EUR', 'SALARY', 3, 1, NULL, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (329, '2026-06-10', vision_numeric('2500', 18, 4), 'EUR', 'SALARY', 3, 1, NULL, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (331, '2025-12-05', vision_numeric('-100', 18, 4), 'EUR', 'GROCERIES', 5, 1, 51, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (332, '2026-01-05', vision_numeric('-100', 18, 4), 'EUR', 'GROCERIES', 5, 1, 51, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (333, '2026-02-05', vision_numeric('-100', 18, 4), 'EUR', 'GROCERIES', 5, 1, 51, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (334, '2026-03-05', vision_numeric('-100', 18, 4), 'EUR', 'GROCERIES', 5, 1, 51, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (335, '2026-04-05', vision_numeric('-100', 18, 4), 'EUR', 'GROCERIES', 5, 1, 51, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (336, '2026-05-05', vision_numeric('-100', 18, 4), 'EUR', 'GROCERIES', 5, 1, 51, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (337, '2026-06-10', vision_numeric('-400', 18, 4), 'EUR', 'GROCERIES SPIKE', 5, 1, 51, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (341, '2026-01-07', vision_numeric('-100', 18, 4), 'EUR', 'UTILITIES', 6, 1, 52, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (342, '2026-02-07', vision_numeric('-100', 18, 4), 'EUR', 'UTILITIES', 6, 1, 52, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (343, '2026-03-07', vision_numeric('-100', 18, 4), 'EUR', 'UTILITIES', 6, 1, 52, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (344, '2026-04-07', vision_numeric('-100', 18, 4), 'EUR', 'UTILITIES', 6, 1, 52, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (345, '2026-05-07', vision_numeric('-100', 18, 4), 'EUR', 'UTILITIES', 6, 1, 52, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (346, '2026-06-09', vision_numeric('-100', 18, 4), 'EUR', 'UTILITIES', 6, 1, 52, 1, '${SEED_TIME}', '${SEED_TIME}')`,
    ],
    steps: [
      {
        operationId: "getInsightsDigest",
        method: "GET",
        path: "/api/info/insights-digest",
      },
      {
        operationId: "getInsightsCount",
        method: "GET",
        path: "/api/info/insights-count",
      },
      {
        operationId: "dismissInsight",
        method: "PUT",
        path: "/api/info/insight-dismissals",
        body: { kind: "subscription_new", recipient_id: 1 },
      },
      {
        operationId: "dismissInsight",
        method: "PUT",
        path: "/api/info/insight-dismissals",
        body: { kind: "subscription_price_change", recipient_id: 1 },
      },
      {
        operationId: "dismissInsight",
        method: "PUT",
        path: "/api/info/insight-dismissals",
        body: {
          kind: "category_outlier",
          category_id: 51,
          month_key: "2026-06",
        },
      },
      {
        operationId: "getInsightsDigest",
        method: "GET",
        path: "/api/info/insights-digest",
      },
      {
        operationId: "getInsightsCount",
        method: "GET",
        path: "/api/info/insights-count",
      },
      {
        operationId: "getInsightsDigest",
        method: "GET",
        path: "/api/info/insights-digest",
      },
      {
        operationId: "getInsightsCount",
        method: "GET",
        path: "/api/info/insights-count",
      },
      {
        operationId: "dismissInsight",
        method: "PUT",
        path: "/api/info/insight-dismissals",
        body: { kind: "subscription_new", recipient_id: 999 },
      },
      {
        operationId: "dismissInsight",
        method: "PUT",
        path: "/api/info/insight-dismissals",
        body: {
          kind: "category_outlier",
          category_id: 52,
          month_key: "2026-06",
        },
      },
      {
        operationId: "dismissInsight",
        method: "PUT",
        path: "/api/info/insight-dismissals",
        body: {
          kind: "category_outlier",
          category_id: 51,
          month_key: "2026-05",
        },
      },
      {
        operationId: "dismissInsight",
        method: "PUT",
        path: "/api/info/insight-dismissals",
        body: {},
      },
      {
        operationId: "dismissInsight",
        method: "PUT",
        path: "/api/info/insight-dismissals",
        body: { kind: "other" },
      },
      {
        operationId: "dismissInsight",
        method: "PUT",
        path: "/api/info/insight-dismissals",
        body: { kind: "subscription_new" },
      },
      {
        operationId: "dismissInsight",
        method: "PUT",
        path: "/api/info/insight-dismissals",
        body: { kind: "subscription_new", recipient_id: 0 },
      },
      {
        operationId: "dismissInsight",
        method: "PUT",
        path: "/api/info/insight-dismissals",
        body: { kind: "subscription_new", recipient_id: "abc" },
      },
      {
        operationId: "dismissInsight",
        method: "PUT",
        path: "/api/info/insight-dismissals",
        body: { kind: "subscription_new", recipient_id: 1, extra: 1 },
      },
      {
        operationId: "dismissInsight",
        method: "PUT",
        path: "/api/info/insight-dismissals",
        body: {
          kind: "category_outlier",
          category_id: 51,
          month_key: "2026-13",
        },
      },
      {
        operationId: "dismissInsight",
        method: "PUT",
        path: "/api/info/insight-dismissals",
        body: { kind: "category_outlier", category_id: 51 },
      },
      {
        operationId: "dismissInsight",
        method: "PUT",
        path: "/api/info/insight-dismissals",
        body: { kind: "category_outlier", category_id: 51, month_key: 5 },
      },
      {
        operationId: "dismissInsight",
        method: "PUT",
        path: "/api/info/insight-dismissals",
        body: [],
      },
    ],
  },

  attachments: {
    router: { module: "attachments.ts", mountPath: "/api/attachments" },
    // The whole area records on the fixed clock: the list after the last upload is
    // `ORDER BY created_at DESC` with no tiebreak, and the replay's one frozen
    // `now()` must meet the ordering the TypeScript recorder saw, not the sub-second
    // progression of a wall-clock run.
    now: "2026-06-15T09:00:00.000Z",
    // The upload steps answer 201 with `created_at`/`stored_path` the run wrote, and
    // write the file bytes under the throwaway ATTACHMENTS_DIR; the later list and
    // download steps read both back.
    seed: [
      `INSERT INTO accounts (id, name, currency, type, created_at, updated_at, import_identity) VALUES
        (1, 'Main', 'EUR', 'checking', '${SEED_TIME}', '${SEED_TIME}', '00000000-0000-4000-8000-000000000001')`,
      `INSERT INTO recipients (id, name, normalized_name, is_active, created_at, updated_at) VALUES
        (1, 'SHOP', 'SHOP', 1, '${SEED_TIME}', '${SEED_TIME}')`,
      `INSERT INTO transactions (id, date, amount, currency, memo, recipient_id, account_id, is_active,
         created_at, updated_at) VALUES
        (1, '2024-01-05', vision_numeric('-12.5', 18, 4), 'EUR', 'CARD 1234', 1, 1, 1,
         '${SEED_TIME}', '${SEED_TIME}')`,
      // ids leave the sequence room: a default upload insert takes nextval() (vision_sequences
      // counts default inserts only), so ids 101+ never shadow a created row (seed traps).
      `INSERT INTO attachments (id, transaction_id, filename, stored_path, mime_type, size_bytes, created_at) VALUES
        (101, 1, 'receipt.png', '1/aaaaaaaa-0000-4000-8000-000000000001.png', 'image/png', 1024,
         '2025-03-01T09:00:00.000000Z'),
        (102, 1, 'invoice.pdf', '1/bbbbbbbb-0000-4000-8000-000000000002.pdf', 'application/pdf', 2048,
         '2025-03-02T09:00:00.000000Z'),
        (103, 1, 'scan.png', '1/cccccccc-0000-4000-8000-000000000003.png', 'image/png', 512,
         '2025-03-03T09:00:00.000000Z')`,
    ],
    steps: [
      {
        operationId: "getTransactionAttachments",
        method: "GET",
        path: "/api/attachments/transaction/1",
      },
      {
        operationId: "getTransactionAttachments",
        method: "GET",
        path: "/api/attachments/transaction/1?limit=1&offset=1",
      },
      {
        operationId: "getTransactionAttachments",
        method: "GET",
        path: "/api/attachments/transaction/1?limit=0",
      },
      {
        operationId: "getTransactionAttachments",
        method: "GET",
        path: "/api/attachments/transaction/1?limit=a",
      },
      {
        operationId: "getTransactionAttachments",
        method: "GET",
        path: "/api/attachments/transaction/999",
      },
      {
        operationId: "getTransactionAttachments",
        method: "GET",
        path: "/api/attachments/transaction/abc",
      },
      {
        operationId: "getTransactionAttachments",
        method: "GET",
        path: "/api/attachments/transaction/0",
      },
      {
        operationId: "downloadAttachment",
        method: "GET",
        path: "/api/attachments/999/download",
      },
      {
        operationId: "downloadAttachment",
        method: "GET",
        path: "/api/attachments/abc/download",
      },
      {
        operationId: "deleteAttachment",
        method: "DELETE",
        path: "/api/attachments/101",
      },
      {
        operationId: "deleteAttachment",
        method: "DELETE",
        path: "/api/attachments/999",
      },
      {
        operationId: "deleteAttachment",
        method: "DELETE",
        path: "/api/attachments/abc",
      },
      // ── uploadAttachment: the hand-written multipart POST ──
      upload("/api/attachments/transaction/1", [
        [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0x01, 0x02, 0x03],
        "receipt.png",
        "image/png",
      ]),
      {
        operationId: "getTransactionAttachments",
        method: "GET",
        path: "/api/attachments/transaction/1",
      },
      {
        operationId: "downloadAttachment",
        method: "GET",
        path: "/api/attachments/1/download",
      },
      upload("/api/attachments/transaction/1", [
        [0xff, 0xd8, 0xff, 0xe0, 0x00, 0x10],
        "photo.JPG",
        "image/jpeg",
      ]),
      upload("/api/attachments/transaction/1", [
        textBytes("%PDF-1.4\nVision"),
        "doc.pdf",
        "application/pdf",
      ]),
      upload("/api/attachments/transaction/1", [
        textBytes("GIF89aVision"),
        "anim.gif",
        "image/gif",
      ]),
      upload("/api/attachments/transaction/1", [
        [
          ...textBytes("RIFF"),
          0x24,
          0x00,
          0x00,
          0x00,
          ...textBytes("WEBPVP8 "),
        ],
        "shot.webp",
        "image/webp",
      ]),
      // content sniff fails: text bytes named as a PNG
      upload("/api/attachments/transaction/1", [
        textBytes("just some plain text"),
        "fake.png",
        "image/png",
      ]),
      // a valid PNG stored under an unsupported extension
      upload("/api/attachments/transaction/1", [
        [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a],
        "evil.exe",
        "image/png",
      ]),
      // a valid PNG named .pdf: extension does not match the sniffed content
      upload("/api/attachments/transaction/1", [
        [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a],
        "pretend.pdf",
        "image/png",
      ]),
      // no extension: allowed, nothing misleading is stored
      upload("/api/attachments/transaction/1", [
        [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a],
        "noextension",
        "image/png",
      ]),
      // the file part's Content-Type is not an image or a PDF: multer's fileFilter
      upload("/api/attachments/transaction/1", [
        [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a],
        "data.txt",
        "text/plain",
      ]),
      // a text field instead of a file part
      {
        operationId: "uploadAttachment",
        method: "POST",
        path: "/api/attachments/transaction/1",
        multipart: {
          fields: { note: "no file here" },
          files: [],
        },
      },
      // no multipart at all: the JSON body parser runs, multer finds no buffer
      {
        operationId: "uploadAttachment",
        method: "POST",
        path: "/api/attachments/transaction/1",
        body: { filename: "x.png" },
      },
      // a bad :id is rejected before multer buffers the upload
      upload("/api/attachments/transaction/abc", [
        [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a],
        "bad.png",
        "image/png",
      ]),
      upload("/api/attachments/transaction/0", [
        [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a],
        "zero.png",
        "image/png",
      ]),
      // the transaction must exist (checked after the content checks)
      upload("/api/attachments/transaction/999", [
        [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a],
        "orphan.png",
        "image/png",
      ]),
      // an extra text field rides along and is ignored
      {
        operationId: "uploadAttachment",
        method: "POST",
        path: "/api/attachments/transaction/1",
        multipart: {
          fields: { caption: "monthly receipt" },
          files: [
            filePart([0xff, 0xd8, 0xff, 0xff], "tagged.jpg", "image/jpeg"),
          ],
        },
      },
      {
        operationId: "getTransactionAttachments",
        method: "GET",
        path: "/api/attachments/transaction/1",
      },
      {
        operationId: "deleteAttachment",
        method: "DELETE",
        path: "/api/attachments/1",
      },
      {
        operationId: "deleteAttachment",
        method: "DELETE",
        path: "/api/attachments/1",
      },
    ],
  },

  transactions: {
    router: { module: "transactions.ts", mountPath: "/api/transactions" },
    // The write steps' created/updated timestamps and the dedup/auto-link
    // chain must record on the same clock every run.
    now: "2026-06-15T09:00:00.000Z",
    seed: [
      `INSERT INTO categories (id, general, detail, name, hierarchy_only, legacy_compatible, created_at,
         updated_at) VALUES (1, 'FOOD', '', 'FOOD', 1, 0, '${SEED_TIME}', '${SEED_TIME}')`,
      `INSERT INTO categories (id, general, detail, created_at, updated_at) VALUES
        (2, 'FOOD', 'GROCERIES', '${SEED_TIME}', '${SEED_TIME}'),
        (3, 'LEISURE', 'COFFEE', '${SEED_TIME}', '${SEED_TIME}'),
        (10, 'TRAVEL', 'HOTEL', '${SEED_TIME}', '${SEED_TIME}')`,
      `UPDATE categories SET created_at = '${SEED_TIME}', updated_at = '${SEED_TIME}'`,
      `INSERT INTO recipients (id, name, normalized_name, default_category_id, primary_recipient_id, is_active,
         created_at, updated_at) VALUES
        (1, 'SHOP', 'SHOP', 2, NULL, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (2, 'CAFÉ ÉCLAIR', 'CAFÉ ÉCLAIR', 3, NULL, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (3, 'MARKET', 'MARKET', NULL, NULL, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (4, 'MARKET NORTH', 'MARKET NORTH', NULL, 3, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (5, 'SHOP 2', '2 SHOP', NULL, 1, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (6, 'CAFÉ BIS', 'BIS CAFÉ', 10, 2, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (7, '', '', NULL, NULL, 1, '${SEED_TIME}', '${SEED_TIME}')`,
      `INSERT INTO accounts (id, name, currency, type, created_at, updated_at, import_identity) VALUES
        (1, 'Main', 'EUR', 'checking', '${SEED_TIME}', '${SEED_TIME}', '00000000-0000-4000-8000-000000000001'),
        (2, 'Travel', 'USD', 'savings', '${SEED_TIME}', '${SEED_TIME}', '00000000-0000-4000-8000-000000000002')`,
      `INSERT INTO tags (id, slug, color, is_active, created_at, updated_at) VALUES
        (1, 'holiday', '#00aaff', 1, '${SEED_TIME}', '${SEED_TIME}'),
        (2, 'work', NULL, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (3, 'old', '#999999', 0, '${SEED_TIME}', '${SEED_TIME}')`,
      `INSERT INTO exchange_rates (currency_code, rate_to_eur, rate_date, is_latest, fetched_at, updated_at) VALUES
        ${RATE_ROW("USD", "0.9", "2025-01-02", 1)},
        ${RATE_ROW("USD", "0.95", "2024-12-31", 0)},
        ${RATE_ROW("GBP", "1.15", "2025-01-02", 1)},
        ${RATE_ROW("JPY", "0", "2025-01-02", 1)}`,
      `INSERT INTO transactions (id, date, amount, currency, balance, memo, comment, recipient_id, category_id,
         account_id, is_active, bank_sequence, is_transfer, transfer_peer_id, transfer_source, created_at,
         updated_at) VALUES
        (1, '2024-01-05', vision_numeric('-12.5', 18, 4), 'EUR', NULL, 'CARD 1234', NULL, 1, NULL, 1, 1, NULL, 0,
         NULL, NULL, '${SEED_TIME}', '${SEED_TIME}'),
        (2, '2024-01-06', vision_numeric('-3.2', 18, 4), 'EUR', vision_numeric('500', 18, 4), NULL, 'latte', 2,
         NULL, 1, 1, NULL, 0, NULL, NULL, '${SEED_TIME}', '${SEED_TIME}'),
        (3, '2024-01-06', vision_numeric('-40', 18, 4), 'EUR', NULL, 'WEEKLY', NULL, 3, NULL, 1, 1,
         vision_numeric('3', 18, 0), 0, NULL, NULL, '${SEED_TIME}', '${SEED_TIME}'),
        (4, '2024-01-07', vision_numeric('2500', 18, 4), 'EUR', NULL, 'SALARY', NULL, 4, 10, 1, 1, NULL, 0, NULL,
         NULL, '${SEED_TIME}', '${SEED_TIME}'),
        (5, '2024-02-01', vision_numeric('-9.99', 18, 4), 'EUR', NULL, NULL, NULL, 5, NULL, 1, 1, NULL, 0, NULL,
         NULL, '${SEED_TIME}', '${SEED_TIME}'),
        (6, '2024-02-02', vision_numeric('-4.5', 18, 4), 'EUR', NULL, NULL, 'bis', 6, NULL, 1, 1, NULL, 0, NULL,
         NULL, '${SEED_TIME}', '${SEED_TIME}'),
        (7, '2024-03-01', vision_numeric('250.5', 18, 4), 'USD', vision_numeric('1250.5', 18, 4), 'TOP UP', NULL, 3,
         NULL, 2, 1, NULL, 0, NULL, NULL, '${SEED_TIME}', '${SEED_TIME}'),
        (8, '2024-03-02', vision_numeric('-75', 18, 4), 'GBP', NULL, 'HOTEL', NULL, 7, 10, 2, 1, NULL, 0, NULL, NULL,
         '${SEED_TIME}', '${SEED_TIME}'),
        (9, '2024-03-03', vision_numeric('-1000', 18, 4), 'JPY', NULL, NULL, NULL, 3, NULL, 2, 1, NULL, 0, NULL, NULL,
         '${SEED_TIME}', '${SEED_TIME}'),
        (10, '2024-03-04', vision_numeric('-12', 18, 4), 'CHF', NULL, NULL, NULL, 3, NULL, 2, 1, NULL, 0, NULL, NULL,
         NULL, '${SEED_TIME}'),
        (11, '2024-03-05', vision_numeric('-100', 18, 4), 'EUR', NULL, 'TO SAVINGS', NULL, 3, NULL, 1, 1, NULL, 1,
         12, 'manual', '${SEED_TIME}', '${SEED_TIME}'),
        (12, '2024-03-05', vision_numeric('100', 18, 4), 'EUR', NULL, 'FROM MAIN', NULL, 3, NULL, 2, 1, NULL, 1, 11,
         'manual', '${SEED_TIME}', '${SEED_TIME}'),
        (13, '2024-03-06', vision_numeric('-7.25', 18, 4), 'EUR', NULL, 'OLD ROW', NULL, 1, 3, 1, 0, NULL, 0, NULL,
         NULL, '${SEED_TIME}', '${SEED_TIME}'),
        (14, '2024-01-06', vision_numeric('1.005', 18, 4), 'EUR', NULL, NULL, NULL, 3, NULL, 1, 1,
         vision_numeric('1', 18, 0), 0, NULL, NULL, '${SEED_TIME}', '${SEED_TIME}'),
        (15, '2024-04-01', vision_numeric('-20', 18, 4), 'EUR', NULL, NULL, NULL, 3, NULL, NULL, 1, NULL, 0, NULL,
         NULL, '${SEED_TIME}', '${SEED_TIME}')`,
      `INSERT INTO transaction_tags (transaction_id, tag_id) VALUES (1, 1), (1, 2), (3, 3), (5, 2), (8, 1)`,
      // A closed account for the PATCH ledger guard, and planned rows for the
      // delete guard and the create auto-link. No transfer pairs are created
      // during the write steps: the transfer reconcile timer would fire
      // mid-recording.
      `INSERT INTO accounts (id, name, currency, type, is_active, created_at, updated_at, import_identity) VALUES
        (3, 'Closed', 'EUR', 'checking', 0, '${SEED_TIME}', '${SEED_TIME}', '00000000-0000-4000-8000-000000000003')`,
      `INSERT INTO planned_transactions (id, planned_date, amount, currency, memo, account_id, recipient_id,
         is_executed, is_active, created_at, updated_at) VALUES
        (1, '2024-01-14', vision_numeric('-15.5', 18, 4), 'EUR', 'AUTO PLAN', 1, 1, 0, 1,
         '${SEED_TIME}', '${SEED_TIME}'),
        (2, '2024-01-06', vision_numeric('-40', 18, 4), 'EUR', 'LINKED', 1, 3, 0, 1,
         '${SEED_TIME}', '${SEED_TIME}')`,
      `INSERT INTO planned_transaction_executions (id, planned_transaction_id, executed_transaction_id,
         execution_date, created_at) VALUES
        (1, 2, 3, '2024-01-06', '${SEED_TIME}')`,
    ],
    steps: [
      transactions(),
      transactions("?limit=3&offset=2"),
      transactions("?limit=0&offset=-1"),
      transactions("?limit=99999"),
      transactions("?active=false"),
      transactions("?start_date=2024-01-06&end_date=2024-02-01"),
      transactions("?start_date=2024-13-01"),
      transactions("?start_date=2024/01/01"),
      transactions("?start_date=2024-02-30&end_date=2024-01-00"),
      transactions("?start_date=a&start_date=b"),
      transactions("?account_id=2"),
      transactions("?account_id=abc"),
      transactions("?account_id="),
      transactions("?account_id=1&account_id=2"),
      transactions("?bank_account=trav"),
      transactions("?bank_account=a&bank_account=b"),
      transactions("?category_id=1"),
      transactions("?category_id=3"),
      transactions("?category_id=10"),
      transactions("?category_ids=2,3"),
      transactions("?category_ids=2,x"),
      transactions("?category_ids="),
      transactions("?category_ids=5,"),
      transactions("?category_ids=2&category_ids=10"),
      transactions("?recipient_id=3"),
      transactions("?recipient_group_id=4"),
      transactions("?recipient_group_id=6"),
      transactions("?recipient_name=caf%C3%A9"),
      transactions("?recipient_name=shop"),
      transactions("?search=groc"),
      transactions("?search=12.5"),
      transactions("?search=2024-03"),
      transactions("?search=holi"),
      transactions("?search=%C3%A9clair"),
      transactions("?search=trav"),
      transactions("?search=gbp"),
      transactions("?search=a"),
      transactions("?search=%20%20x%20"),
      transactions("?sort_by=amount&sort_dir=asc"),
      transactions("?sort_by=recipient"),
      transactions("?sort_by=category&sort_dir=desc"),
      transactions("?sort_by=bank&sort_dir=asc"),
      transactions("?sort_by=constructor"),
      transactions("?sort_by=currency&sort_dir=up"),
      transactions("?sort_by=memo&sort_dir=asc"),
      transactions("?include_balance=true"),
      transactions("?include_balance=true&account_id=1&sort_by=amount"),
      transactions("?include_balance=1&limit=2&offset=1"),
      transactions("?transaction_type=income"),
      transactions("?transaction_type=expense"),
      transactions("?transaction_type=x"),
      transactions("?amount_min=10&amount_max=50"),
      transactions("?amount_min=-50&amount_signed=true"),
      transactions("?amount_exact=12.5"),
      transactions("?amount_exact=-12.5&amount_signed=true"),
      transactions("?amount_min=abc"),
      transactions("?amount_max=1e2"),
      transactions("?tags=holiday"),
      transactions("?tags=HOLIDAY,%20work"),
      transactions("?tags=old"),
      transactions("?tags=,"),
      transactions("?uncategorised=true"),
      transactions("?uncategorised=true&include_balance=true"),
      transactions("?uncategorised=true&category_id=2"),
      transactions("?uncategorised=true&limit=1&offset=99"),
      transactions("?uncategorised=true&active=false&sort_by=amount"),
      transactions("?normalize_to_eur=true"),
      transactions("?normalize_to_eur=true&target_currency=usd"),
      transactions("?normalize_to_eur=true&target_currency=GBP"),
      transactions("?normalize_to_eur=true&target_currency=XYZ"),
      transactions(
        "?normalize_to_eur=true&target_currency=a&target_currency=b",
      ),
      transactions("?normalize_to_eur=true&uncategorised=true"),
      transactions("?transaction_id=3"),
      transactions("?transaction_id=0"),
      transactions("?transaction_id=1.5"),
      transactions(
        "?transaction_id=x&start_date=bad&sort_by=a&sort_by=b&category_ids=y",
      ),
      transactionRead("1"),
      transactionRead("6"),
      transactionRead("13"),
      transactionRead("999"),
      transactionRead("abc"),
      transactionRead("0"),
      transactionRead("2147483648"),
      // --- The write port (create/update/delete), recorded against the same seed ---
      {
        operationId: "createTransaction",
        method: "POST",
        path: "/api/transactions",
        body: {
          transaction_date: "2024-01-10",
          amount: -15.5,
          account_id: 1,
          recipient_id: 1,
          memo: "manual one",
          currency: "EUR",
        },
      },
      {
        operationId: "createTransaction",
        method: "POST",
        path: "/api/transactions",
        body: {
          transaction_date: "2024-01-10",
          amount: -15.5,
          account_id: 1,
          recipient_id: 1,
          memo: "manual one",
          currency: "EUR",
        },
      },
      {
        operationId: "createTransaction",
        method: "POST",
        path: "/api/transactions",
        body: {
          transaction_date: "2024-01-10",
          amount: -15.5,
          account_id: 1,
          recipient_id: 1,
          memo: "manual one",
          currency: "EUR",
          allow_duplicate: true,
        },
      },
      {
        operationId: "createTransaction",
        method: "POST",
        path: "/api/transactions",
        body: { memo: "no fields" },
      },
      {
        operationId: "createTransaction",
        method: "POST",
        path: "/api/transactions",
        body: {
          transaction_date: "2024-01-10",
          amount: 0,
          account_id: 1,
          recipient_id: 1,
          currency: "EUR",
        },
      },
      {
        operationId: "createTransaction",
        method: "POST",
        path: "/api/transactions",
        body: {
          transaction_date: "2024-01-10",
          amount: -5,
          account_id: 1,
          recipient_id: "1e3",
          currency: "EUR",
        },
      },
      {
        operationId: "createTransaction",
        method: "POST",
        path: "/api/transactions",
        body: {
          date: "2024-01-11",
          amount: "-7.251",
          account_id: 2,
          recipient_id: 3,
          memo: "tagged create",
          currency: "usd",
          category_id: 10,
          tags: ["work", "holiday"],
        },
      },
      {
        operationId: "updateTransaction",
        method: "PATCH",
        path: "/api/transactions/1",
        body: { memo: "edited card" },
      },
      {
        operationId: "updateTransaction",
        method: "PATCH",
        path: "/api/transactions/15",
        body: { recipient_name: "market", recipient_id: null },
      },
      {
        operationId: "updateTransaction",
        method: "PATCH",
        path: "/api/transactions/1",
        body: { account_id: 3 },
      },
      {
        operationId: "updateTransaction",
        method: "PATCH",
        path: "/api/transactions/1",
        body: { transaction_date: "" },
      },
      {
        operationId: "updateTransaction",
        method: "PATCH",
        path: "/api/transactions/1",
        body: { amount: "abc" },
      },
      {
        operationId: "updateTransaction",
        method: "PATCH",
        path: "/api/transactions/999",
        body: { memo: "missing" },
      },
      {
        operationId: "deleteTransaction",
        method: "DELETE",
        path: "/api/transactions/5",
      },
      {
        operationId: "deleteTransaction",
        method: "DELETE",
        path: "/api/transactions/3",
      },
      {
        operationId: "deleteTransaction",
        method: "DELETE",
        path: "/api/transactions/999",
      },
      {
        operationId: "createTransaction",
        method: "POST",
        path: "/api/transactions",
        body: {
          transaction_date: "2024-01-15",
          amount: -15.5,
          account_id: 1,
          recipient_id: 1,
          memo: "autolink",
          currency: "EUR",
        },
      },
      transactionRead("16"),
      {
        operationId: "createTransaction",
        method: "POST",
        path: "/api/transactions",
        body: {
          date: "2024-01-16",
          amount: -3,
          account_id: 1,
          recipient_id: 2,
        },
      },
      {
        operationId: "markTransfer",
        method: "POST",
        path: "/api/transactions/transfers",
        body: { aId: 1, bId: 7 },
      },
      transactionRead("1"),
      {
        operationId: "markTransfer",
        method: "POST",
        path: "/api/transactions/transfers",
        body: { aId: 1, bId: 2 },
      },
      {
        operationId: "markTransfer",
        method: "POST",
        path: "/api/transactions/transfers",
        body: { aId: 1 },
      },
      {
        operationId: "markTransfer",
        method: "POST",
        path: "/api/transactions/transfers",
        body: { aId: 1, bId: 1 },
      },
      {
        operationId: "markTransfer",
        method: "POST",
        path: "/api/transactions/transfers",
        body: { aId: "x", bId: 2 },
      },
      {
        operationId: "markTransfer",
        method: "POST",
        path: "/api/transactions/transfers",
        body: { aId: 1.5, bId: 2 },
      },
      {
        operationId: "markTransfer",
        method: "POST",
        path: "/api/transactions/transfers",
        body: { aId: 1, bId: 999 },
      },
      {
        operationId: "markTransfer",
        method: "POST",
        path: "/api/transactions/transfers",
        body: { aId: 1, bId: 13 },
      },
      {
        operationId: "markTransfer",
        method: "POST",
        path: "/api/transactions/transfers",
        body: { aId: 1, bId: 6 },
      },
      {
        operationId: "markTransfer",
        method: "POST",
        path: "/api/transactions/transfers",
        body: { aId: 4, bId: 7 },
      },
      {
        operationId: "bulkTagTransactions",
        method: "POST",
        path: "/api/transactions/bulk-tag",
        body: {
          transaction_ids: [1, 3],
          add_slugs: ["work"],
          remove_slugs: ["holiday"],
        },
      },
      transactionRead("1"),
      {
        operationId: "bulkTagTransactions",
        method: "POST",
        path: "/api/transactions/bulk-tag",
        body: { transaction_ids: [2], add_slugs: ["old"] },
      },
      {
        operationId: "bulkTagTransactions",
        method: "POST",
        path: "/api/transactions/bulk-tag",
        body: { transaction_ids: [2], remove_slugs: ["old"] },
      },
      {
        operationId: "bulkTagTransactions",
        method: "POST",
        path: "/api/transactions/bulk-tag",
        body: { transaction_ids: [1] },
      },
      {
        operationId: "bulkTagTransactions",
        method: "POST",
        path: "/api/transactions/bulk-tag",
        body: { transaction_ids: [] },
      },
      {
        operationId: "bulkTagTransactions",
        method: "POST",
        path: "/api/transactions/bulk-tag",
        body: {},
      },
      {
        operationId: "bulkTagTransactions",
        method: "POST",
        path: "/api/transactions/bulk-tag",
        body: { transaction_ids: ["x"], add_slugs: ["work"] },
      },
      {
        operationId: "bulkTagTransactions",
        method: "POST",
        path: "/api/transactions/bulk-tag",
        body: {
          transaction_ids: [1, 2],
          add_slugs: ["work"],
          remove_slugs: ["nope"],
        },
      },
      {
        operationId: "bulkUpdateTransactions",
        method: "POST",
        path: "/api/transactions/bulk-update",
        body: { ids: [2, 3], fields: { category_id: 10 } },
      },
      {
        operationId: "bulkUpdateTransactions",
        method: "POST",
        path: "/api/transactions/bulk-update",
        body: { ids: [2], fields: { category_id: null } },
      },
      {
        operationId: "bulkUpdateTransactions",
        method: "POST",
        path: "/api/transactions/bulk-update",
        body: { ids: [2], fields: { recipient_id: 3 } },
      },
      {
        operationId: "bulkUpdateTransactions",
        method: "POST",
        path: "/api/transactions/bulk-update",
        body: { ids: [2], fields: {} },
      },
      {
        operationId: "bulkUpdateTransactions",
        method: "POST",
        path: "/api/transactions/bulk-update",
        body: { ids: [2], fields: { category_id: 0 } },
      },
      {
        operationId: "bulkUpdateTransactions",
        method: "POST",
        path: "/api/transactions/bulk-update",
        body: { ids: [2], fields: { category_id: 999 } },
      },
      {
        operationId: "bulkUpdateTransactions",
        method: "POST",
        path: "/api/transactions/bulk-update",
        body: { ids: [2], fields: { recipient_id: 999 } },
      },
      {
        operationId: "bulkUpdateTransactions",
        method: "POST",
        path: "/api/transactions/bulk-update",
        body: {},
      },
      {
        operationId: "bulkUpdateTransactions",
        method: "POST",
        path: "/api/transactions/bulk-update",
        body: { ids: [1], fields: { category_id: 10 }, expected_count: 2 },
      },
      {
        operationId: "bulkUpdateTransactions",
        method: "POST",
        path: "/api/transactions/bulk-update",
        body: {
          filter: { account_id: 2 },
          expected_count: 5001,
          fields: { category_id: 10 },
        },
      },
      {
        operationId: "bulkUpdateTransactions",
        method: "POST",
        path: "/api/transactions/bulk-update",
        body: {
          filter: { account_id: 2 },
          expected_count: 4,
          fields: { category_id: 10 },
        },
      },
      {
        operationId: "bulkUpdateTransactions",
        method: "POST",
        path: "/api/transactions/bulk-update",
        body: {
          filter: { category_id: "x" },
          expected_count: 1,
          fields: { category_id: 10 },
        },
      },
      {
        operationId: "bulkUpdateTransactions",
        method: "POST",
        path: "/api/transactions/bulk-update",
        body: {
          filter: { foo: 1 },
          expected_count: 1,
          fields: { category_id: 10 },
        },
      },
      {
        operationId: "bulkUpdateTransactions",
        method: "POST",
        path: "/api/transactions/bulk-update",
        body: {
          filter: { transactionId: 1, transaction_id: 1 },
          expected_count: 1,
          fields: { category_id: 10 },
        },
      },
      {
        operationId: "bulkUpdateTransactions",
        method: "POST",
        path: "/api/transactions/bulk-update",
        body: {
          filter: { search: "no such thing" },
          expected_count: 1,
          fields: { category_id: 10 },
        },
      },
      {
        operationId: "bulkUpdateTransactions",
        method: "POST",
        path: "/api/transactions/bulk-update",
        body: {
          filter: { uncategorised: true },
          expected_count: 1,
          fields: { is_active: true },
        },
      },
      {
        operationId: "bulkUpdateTransactions",
        method: "POST",
        path: "/api/transactions/bulk-update",
        body: { ids: [2], fields: { recipient_id: 1.5 } },
      },
      {
        operationId: "bulkUpdateTransactions",
        method: "POST",
        path: "/api/transactions/bulk-update",
        body: { ids: [2], fields: { is_active: "yes" } },
      },
      {
        operationId: "bulkDeleteTransactions",
        method: "POST",
        path: "/api/transactions/bulk-delete",
        body: { ids: [15] },
      },
      {
        operationId: "bulkDeleteTransactions",
        method: "POST",
        path: "/api/transactions/bulk-delete",
        body: { ids: [3] },
      },
      {
        operationId: "bulkDeleteTransactions",
        method: "POST",
        path: "/api/transactions/bulk-delete",
        body: { ids: [999] },
      },
      {
        operationId: "bulkDeleteTransactions",
        method: "POST",
        path: "/api/transactions/bulk-delete",
        body: { filter: { transaction_id: 999 } },
      },
      {
        operationId: "bulkDeleteTransactions",
        method: "POST",
        path: "/api/transactions/bulk-delete",
        body: { filter: { transaction_id: 999 }, expected_count: 1 },
      },
      {
        operationId: "bulkDeleteTransactions",
        method: "POST",
        path: "/api/transactions/bulk-delete",
        body: {},
      },
      {
        operationId: "exportTransactionsCsv",
        method: "GET",
        path: "/api/transactions/export/csv",
      },
      {
        operationId: "exportTransactionsCsv",
        method: "GET",
        path: "/api/transactions/export/csv?include_balance=true",
      },
      {
        operationId: "exportTransactionsCsv",
        method: "GET",
        path: "/api/transactions/export/csv?account_id=1",
      },
      {
        operationId: "exportTransactionsCsv",
        method: "GET",
        path: "/api/transactions/export/csv?start_date=2024-02-01&end_date=2024-03-01",
      },
      {
        operationId: "exportTransactionsCsv",
        method: "GET",
        path: "/api/transactions/export/csv?account_ids=1,2",
      },
      {
        operationId: "exportTransactionsCsv",
        method: "GET",
        path: "/api/transactions/export/csv?search=nope",
      },
      {
        operationId: "exportTransactionsCsv",
        method: "GET",
        path: "/api/transactions/export/csv?start_date=bad",
      },
      {
        operationId: "exportTransactionsJson",
        method: "GET",
        path: "/api/transactions/export/json",
      },
      {
        operationId: "exportTransactionsJson",
        method: "GET",
        path: "/api/transactions/export/json?recipient_id=999",
      },
      {
        operationId: "bulkExportTransactions",
        method: "POST",
        path: "/api/transactions/bulk-export",
        body: { ids: [1, 3], format: "csv" },
      },
      {
        operationId: "bulkExportTransactions",
        method: "POST",
        path: "/api/transactions/bulk-export",
        body: { ids: [2], format: "json" },
      },
      {
        operationId: "bulkExportTransactions",
        method: "POST",
        path: "/api/transactions/bulk-export",
        body: { ids: [1] },
      },
      {
        operationId: "bulkExportTransactions",
        method: "POST",
        path: "/api/transactions/bulk-export",
        body: { filter: { account_id: 1 }, expected_count: 20, format: "json" },
      },
      {
        operationId: "bulkExportTransactions",
        method: "POST",
        path: "/api/transactions/bulk-export",
        body: { ids: [999] },
      },
      {
        operationId: "bulkExportTransactions",
        method: "POST",
        path: "/api/transactions/bulk-export",
        body: { ids: [1], format: "zip" },
      },
      {
        operationId: "bulkExportTransactions",
        method: "POST",
        path: "/api/transactions/bulk-export",
        body: {},
      },
      transactions("?sort_by=date"),
    ],
  },

  planned: {
    router: {
      module: "plannedTransactions.ts",
      mountPath: "/api/planned-transactions",
    },
    // The area records under a fixed clock (see `now`): totals, suggestions and the
    // execute default date all depend on today, so a corpus recorded one day must not
    // fail the next.
    now: "2026-06-15T09:00:00.000Z",
    seed: [
      `INSERT INTO categories (id, general, detail, name, hierarchy_only, legacy_compatible, is_active,
         created_at, updated_at) VALUES
        (10, 'FOOD', '', 'FOOD', 1, 0, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (11, 'FOOD', 'GROCERIES', 'FOOD > GROCERIES', 0, 0, 1, '${SEED_TIME}', '${SEED_TIME}')`,
      `INSERT INTO recipients (id, name, normalized_name, default_category_id, primary_recipient_id,
         is_active, created_at, updated_at) VALUES
        (1, 'SHOP', 'SHOP', NULL, NULL, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (2, 'SHOP SOUTH', 'SHOP SOUTH', NULL, 1, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (3, 'MARKET', 'MARKET', 10, NULL, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (4, 'RENT CO', 'RENT CO', NULL, NULL, 1, '${SEED_TIME}', '${SEED_TIME}')`,
      `INSERT INTO accounts (id, name, currency, type, created_at, updated_at, import_identity) VALUES
        (1, 'Main', 'EUR', 'checking', '${SEED_TIME}', '${SEED_TIME}', '00000000-0000-4000-8000-000000000001'),
        (2, 'Travel', 'USD', 'savings', '${SEED_TIME}', '${SEED_TIME}', '00000000-0000-4000-8000-000000000002')`,
      `INSERT INTO tags (id, slug, color, is_active, created_at, updated_at) VALUES
        (1, 'holiday', '#00aaff', 1, '${SEED_TIME}', '${SEED_TIME}'),
        (2, 'work', NULL, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (3, 'old', '#999999', 0, '${SEED_TIME}', '${SEED_TIME}')`,
      `INSERT INTO exchange_rates (currency_code, rate_to_eur, rate_date, is_latest, fetched_at, updated_at) VALUES
        ${RATE_ROW("USD", "0.9", "2026-06-01", 1)},
        ${RATE_ROW("GBP", "1.15", "2026-06-01", 1)},
        ${RATE_ROW("JPY", "0", "2026-06-01", 1)}`,
      `INSERT INTO transactions (id, date, amount, currency, memo, recipient_id, account_id, is_active,
         created_at, updated_at) VALUES
        (101, '2026-06-10', vision_numeric('-12.5', 18, 4), 'EUR', 'CARD 1234', 1, 1, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (102, '2026-06-14', vision_numeric('-12.6', 18, 4), 'EUR', 'SHOP SOUTH', 2, 1, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (103, '2026-06-13', vision_numeric('-75', 18, 4), 'EUR', 'RENT', 4, 1, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (104, '2026-05-20', vision_numeric('-100', 18, 4), 'USD', 'HOTEL', 3, 2, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (105, '2026-06-13', vision_numeric('-12.5', 18, 4), 'EUR', 'INACTIVE', 1, 1, 0, '${SEED_TIME}', '${SEED_TIME}'),
        (106, '2026-06-01', vision_numeric('-2500', 18, 4), 'EUR', 'SALARY', 3, 1, 1, '${SEED_TIME}', '${SEED_TIME}')`,
      `INSERT INTO planned_transactions (id, planned_date, amount, currency, memo, comment, url,
         account_id, recipient_id, category_id, is_recurring, recurrence_pattern, recurrence_end_date,
         max_occurrences, is_loan, loan_type, loan_principal, loan_annual_interest_rate, loan_term_months,
         loan_start_date, loan_payment_day, is_executed, is_active, created_at, updated_at) VALUES
        (1, '2026-06-12', vision_numeric('-12.5', 18, 4), 'EUR', 'SHOP', 'monthly shop', NULL, 1, 1, 11,
         0, NULL, NULL, NULL, 0, NULL, NULL, NULL, NULL, NULL, NULL, 0, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (3, '2026-05-31', vision_numeric('-35', 18, 4), 'EUR', 'MARKET', NULL, NULL, 1, 3, NULL,
         1, 'weekly', NULL, NULL, 0, NULL, NULL, NULL, NULL, NULL, NULL, 0, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (4, '2026-05-20', vision_numeric('-20', 18, 4), 'USD', 'HOTEL SAVE', NULL, NULL, 2, 3, NULL,
         1, 'monthly', '2026-12-20', NULL, 0, NULL, NULL, NULL, NULL, NULL, NULL, 0, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (5, '2026-06-20', vision_numeric('-9.99', 18, 4), 'EUR', 'INACTIVE', NULL, NULL, 1, 1, NULL,
         0, NULL, NULL, NULL, 0, NULL, NULL, NULL, NULL, NULL, NULL, 0, 0, '${SEED_TIME}', '${SEED_TIME}'),
        (6, '2026-05-01', vision_numeric('-45', 18, 4), 'EUR', 'DONE MONTH', NULL, NULL, 1, 4, NULL,
         1, 'monthly', NULL, 1, 0, NULL, NULL, NULL, NULL, NULL, NULL, 1, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (8, '2026-05-10', vision_numeric('-120', 18, 4), 'EUR', 'LOAN', NULL, NULL, 1, 4, NULL,
         1, 'monthly', NULL, NULL, 1, 'annuity', vision_numeric('1200', 18, 4), vision_numeric('3.5', 8, 4),
         12, '2026-05-10', 10, 0, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (10, '2026-05-15', vision_numeric('-14.5', 18, 4), 'EUR', 'BOUNDED', NULL, NULL, 1, 1, NULL,
         1, 'monthly', '2026-06-20', NULL, 0, NULL, NULL, NULL, NULL, NULL, NULL, 0, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (11, '2026-06-10', vision_numeric('-8', 18, 4), 'EUR', 'EVERY 3', NULL, NULL, 1, 1, NULL,
         1, 'every 3 days', NULL, NULL, 0, NULL, NULL, NULL, NULL, NULL, NULL, 0, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (12, '2026-06-10', vision_numeric('-7', 18, 4), 'EUR', 'PADDED', NULL, NULL, 1, 1, NULL,
         1, '  BiWeekly ', NULL, NULL, 0, NULL, NULL, NULL, NULL, NULL, NULL, 0, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (13, '2027-01-15', vision_numeric('-5', 18, 4), 'GBP', 'FAR AWAY', NULL, NULL, 1, 1, NULL,
         0, NULL, NULL, NULL, 0, NULL, NULL, NULL, NULL, NULL, NULL, 0, 1, '${SEED_TIME}', '${SEED_TIME}')`,
      `INSERT INTO planned_transaction_executions (id, planned_transaction_id, executed_transaction_id,
         execution_date, created_at) VALUES
        (1, 6, 103, '2026-05-01', '${SEED_TIME}'),
        (2, 8, 103, '2026-05-10', '${SEED_TIME}')`,
      `INSERT INTO planned_transaction_loan_schedule (planned_transaction_id, installment_number, due_date,
         payment_amount, principal_amount, interest_amount, remaining_principal) VALUES
        (8, 1, '2026-06-10', vision_numeric('100', 18, 4), vision_numeric('96.5', 18, 4),
         vision_numeric('3.5', 18, 4), vision_numeric('1103.5', 18, 4)),
        (8, 2, '2026-07-10', vision_numeric('100', 18, 4), vision_numeric('96.78', 18, 4),
         vision_numeric('3.22', 18, 4), vision_numeric('1006.72', 18, 4))`,
      `INSERT INTO planned_transaction_tags (planned_transaction_id, tag_id) VALUES (1, 1), (1, 2), (8, 3)`,
    ],
    steps: [
      {
        operationId: "getPlannedTransactions",
        method: "GET",
        path: "/api/planned-transactions",
      },
      {
        operationId: "getPlannedTransactions",
        method: "GET",
        path: "/api/planned-transactions?limit=3&offset=2",
      },
      {
        operationId: "getPlannedTransactions",
        method: "GET",
        path: "/api/planned-transactions?limit=0",
      },
      {
        operationId: "getPlannedTransactions",
        method: "GET",
        path: "/api/planned-transactions?offset=-5",
      },
      {
        operationId: "getPlannedTransactions",
        method: "GET",
        path: "/api/planned-transactions?limit=99999",
      },
      {
        operationId: "getPlannedTransactions",
        method: "GET",
        path: "/api/planned-transactions?active=false",
      },
      {
        operationId: "getPlannedTransactions",
        method: "GET",
        path: "/api/planned-transactions?active=all",
      },
      {
        operationId: "getPlannedTransactions",
        method: "GET",
        path: "/api/planned-transactions?active=bogus",
      },
      {
        operationId: "getPlannedTransactions",
        method: "GET",
        path: "/api/planned-transactions?start_date=2026-05-01&end_date=2026-06-12",
      },
      {
        operationId: "getPlannedTransactions",
        method: "GET",
        path: "/api/planned-transactions?start_date=2026-13-01",
      },
      {
        operationId: "getPlannedTransactions",
        method: "GET",
        path: "/api/planned-transactions?start_date=2026/05/01",
      },
      {
        operationId: "getPlannedTransactions",
        method: "GET",
        path: "/api/planned-transactions?end_date=2026-02-30",
      },
      {
        operationId: "getPlannedTransactions",
        method: "GET",
        path: "/api/planned-transactions?account_id=1",
      },
      {
        operationId: "getPlannedTransactions",
        method: "GET",
        path: "/api/planned-transactions?account_id=abc",
      },
      {
        operationId: "getPlannedTransactions",
        method: "GET",
        path: "/api/planned-transactions?account_id=",
      },
      {
        operationId: "getPlannedTransactions",
        method: "GET",
        path: "/api/planned-transactions?account_id=1&account_id=2",
      },
      {
        operationId: "getPlannedTransactions",
        method: "GET",
        path: "/api/planned-transactions?category_id=10",
      },
      {
        operationId: "getPlannedTransactions",
        method: "GET",
        path: "/api/planned-transactions?category_id=11",
      },
      {
        operationId: "getPlannedTransactions",
        method: "GET",
        path: "/api/planned-transactions?recipient_id=1",
      },
      {
        operationId: "getPlannedTransactions",
        method: "GET",
        path: "/api/planned-transactions?recipient_id=2",
      },
      {
        operationId: "getPlannedTransactions",
        method: "GET",
        path: "/api/planned-transactions?bank_account=mai",
      },
      {
        operationId: "getPlannedTransactions",
        method: "GET",
        path: "/api/planned-transactions?bank_account=",
      },
      {
        operationId: "getPlannedTransactions",
        method: "GET",
        path: "/api/planned-transactions?bank_account=a&bank_account=b",
      },
      {
        operationId: "getPlannedTransactions",
        method: "GET",
        path: "/api/planned-transactions?search=shop",
      },
      {
        operationId: "getPlannedTransactions",
        method: "GET",
        path: "/api/planned-transactions?search=groc",
      },
      {
        operationId: "getPlannedTransactions",
        method: "GET",
        path: "/api/planned-transactions?search=",
      },
      {
        operationId: "getPlannedTransactions",
        method: "GET",
        path: "/api/planned-transactions?search=%C3%A9",
      },
      {
        operationId: "getPlannedTransactions",
        method: "GET",
        path: "/api/planned-transactions?search=bogus",
      },
      {
        operationId: "getPlannedTransactions",
        method: "GET",
        path: "/api/planned-transactions?search=a&search=b",
      },
      {
        operationId: "getPlannedTransactions",
        method: "GET",
        path: "/api/planned-transactions?search=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
      },
      {
        operationId: "getPlannedTransactions",
        method: "GET",
        path: "/api/planned-transactions?is_recurring=true",
      },
      {
        operationId: "getPlannedTransactions",
        method: "GET",
        path: "/api/planned-transactions?is_recurring=",
      },
      {
        operationId: "getPlannedTransactions",
        method: "GET",
        path: "/api/planned-transactions?is_recurring=bogus",
      },
      {
        operationId: "getPlannedTransactions",
        method: "GET",
        path: "/api/planned-transactions?is_recurring=1&is_recurring=true",
      },
      {
        operationId: "getPlannedTransactions",
        method: "GET",
        path: "/api/planned-transactions?is_executed=false",
      },
      {
        operationId: "getPlannedTransactions",
        method: "GET",
        path: "/api/planned-transactions?is_executed=1&active=false",
      },
      {
        operationId: "getPlannedTransactions",
        method: "GET",
        path: "/api/planned-transactions?is_executed=true&is_recurring=true&limit=2",
      },
      {
        operationId: "getPlannedTransactions",
        method: "GET",
        path: "/api/planned-transactions?recipient_id=x&start_date=bad&search=a&search=b&account_id=abc",
      },
      {
        operationId: "getPlannedTotals",
        method: "GET",
        path: "/api/planned-transactions/totals",
      },
      {
        operationId: "getPlannedTotals",
        method: "GET",
        path: "/api/planned-transactions/totals?currency=usd",
      },
      {
        operationId: "getPlannedTotals",
        method: "GET",
        path: "/api/planned-transactions/totals?currency=GBP",
      },
      {
        operationId: "getPlannedTotals",
        method: "GET",
        path: "/api/planned-transactions/totals?currency=XYZ",
      },
      {
        operationId: "getPlannedTotals",
        method: "GET",
        path: "/api/planned-transactions/totals?currency=xy",
      },
      {
        operationId: "getPlannedTotals",
        method: "GET",
        path: "/api/planned-transactions/totals?currency=",
      },
      {
        operationId: "getPlannedTotals",
        method: "GET",
        path: "/api/planned-transactions/totals?currency=5",
      },
      {
        operationId: "getPlannedTotals",
        method: "GET",
        path: "/api/planned-transactions/totals?currency=a&currency=b",
      },
      {
        operationId: "getPlannedMatchSuggestions",
        method: "GET",
        path: "/api/planned-transactions/match-suggestions",
      },
      {
        operationId: "executePlannedTransaction",
        method: "POST",
        path: "/api/planned-transactions/abc/execute",
        body: { executed_transaction_id: 101 },
      },
      {
        operationId: "executePlannedTransaction",
        method: "POST",
        path: "/api/planned-transactions/0/execute",
        body: { executed_transaction_id: 101 },
      },
      {
        operationId: "executePlannedTransaction",
        method: "POST",
        path: "/api/planned-transactions/1.5/execute",
        body: { executed_transaction_id: 101 },
      },
      {
        operationId: "executePlannedTransaction",
        method: "POST",
        path: "/api/planned-transactions/1/execute",
        body: {},
      },
      {
        operationId: "executePlannedTransaction",
        method: "POST",
        path: "/api/planned-transactions/1/execute",
        body: { executed_transaction_id: null },
      },
      {
        operationId: "executePlannedTransaction",
        method: "POST",
        path: "/api/planned-transactions/1/execute",
        body: { executed_transaction_id: 0 },
      },
      {
        operationId: "executePlannedTransaction",
        method: "POST",
        path: "/api/planned-transactions/1/execute",
        body: { executed_transaction_id: "" },
      },
      {
        operationId: "executePlannedTransaction",
        method: "POST",
        path: "/api/planned-transactions/1/execute",
        body: { executed_transaction_id: "abc" },
      },
      {
        operationId: "executePlannedTransaction",
        method: "POST",
        path: "/api/planned-transactions/1/execute",
        body: { executed_transaction_id: 1e3 },
      },
      {
        operationId: "executePlannedTransaction",
        method: "POST",
        path: "/api/planned-transactions/1/execute",
        body: { executed_transaction_id: 2147483648 },
      },
      {
        operationId: "executePlannedTransaction",
        method: "POST",
        path: "/api/planned-transactions/1/execute",
        body: { executed_transaction_id: 101, execution_date: "2026-13-01" },
      },
      {
        operationId: "executePlannedTransaction",
        method: "POST",
        path: "/api/planned-transactions/1/execute",
        body: { executed_transaction_id: 101, execution_date: "" },
      },
      {
        operationId: "executePlannedTransaction",
        method: "POST",
        path: "/api/planned-transactions/1/execute",
        body: { executed_transaction_id: 101, execution_date: 5 },
      },
      {
        operationId: "executePlannedTransaction",
        method: "POST",
        path: "/api/planned-transactions/999/execute",
        body: { executed_transaction_id: 101 },
      },
      {
        operationId: "executePlannedTransaction",
        method: "POST",
        path: "/api/planned-transactions/5/execute",
        body: { executed_transaction_id: 101 },
      },
      {
        operationId: "executePlannedTransaction",
        method: "POST",
        path: "/api/planned-transactions/6/execute",
        body: { executed_transaction_id: 101 },
      },
      {
        operationId: "executePlannedTransaction",
        method: "POST",
        path: "/api/planned-transactions/1/execute",
        body: { executed_transaction_id: 999 },
      },
      {
        operationId: "executePlannedTransaction",
        method: "POST",
        path: "/api/planned-transactions/3/execute",
        body: { executed_transaction_id: 104 },
      },
      {
        operationId: "executePlannedTransaction",
        method: "POST",
        path: "/api/planned-transactions/3/execute",
        body: { executed_transaction_id: 105 },
      },
      {
        operationId: "executePlannedTransaction",
        method: "POST",
        path: "/api/planned-transactions/1/execute",
        body: { executed_transaction_id: 104 },
      },
      {
        operationId: "executePlannedTransaction",
        method: "POST",
        path: "/api/planned-transactions/1/execute",
        body: { executed_transaction_id: 101, execution_date: "2026-06-13" },
      },
      {
        operationId: "getPlannedTransactions",
        method: "GET",
        path: "/api/planned-transactions?limit=2",
      },
      {
        operationId: "executePlannedTransaction",
        method: "POST",
        path: "/api/planned-transactions/3/execute",
        body: { executed_transaction_id: 101 },
      },
      {
        operationId: "getPlannedTransactions",
        method: "GET",
        path: "/api/planned-transactions?is_executed=false&active=false&limit=3",
      },
      {
        operationId: "executePlannedTransaction",
        method: "POST",
        path: "/api/planned-transactions/10/execute",
        body: { executed_transaction_id: 102 },
      },
      {
        operationId: "executePlannedTransaction",
        method: "POST",
        path: "/api/planned-transactions/10/execute",
        body: { executed_transaction_id: 102 },
      },
      {
        operationId: "getPlannedTransactions",
        method: "GET",
        path: "/api/planned-transactions?active=false&limit=5",
      },
      {
        operationId: "executePlannedTransaction",
        method: "POST",
        path: "/api/planned-transactions/12/execute",
        body: { executed_transaction_id: 103 },
      },
      {
        operationId: "getPlannedTransactions",
        method: "GET",
        path: "/api/planned-transactions?limit=4",
      },
      {
        operationId: "getPlannedMatchSuggestions",
        method: "GET",
        path: "/api/planned-transactions/match-suggestions",
      },
      {
        operationId: "getPlannedTotals",
        method: "GET",
        path: "/api/planned-transactions/totals?currency=EUR",
      },
      {
        operationId: "createPlannedTransaction",
        method: "POST",
        path: "/api/planned-transactions",
        body: {
          planned_date: "2026-07-01",
          amount: -12.5,
          account_id: 1,
          memo: "rent",
          comment: "first",
        },
      },
      {
        operationId: "getPlannedTransactions",
        method: "GET",
        path: "/api/planned-transactions?active=false&limit=3",
      },
      {
        operationId: "createPlannedTransaction",
        method: "POST",
        path: "/api/planned-transactions",
        body: { account_id: 1 },
      },
      {
        operationId: "createPlannedTransaction",
        method: "POST",
        path: "/api/planned-transactions",
        body: { account_id: 1, planned_date: "2026-07-01" },
      },
      {
        operationId: "createPlannedTransaction",
        method: "POST",
        path: "/api/planned-transactions",
        body: { account_id: 1, planned_date: "2026-07-01", amount: 0 },
      },
      {
        operationId: "createPlannedTransaction",
        method: "POST",
        path: "/api/planned-transactions",
        body: { account_id: 1, planned_date: "2026-07-01", amount: "abc" },
      },
      {
        operationId: "createPlannedTransaction",
        method: "POST",
        path: "/api/planned-transactions",
        body: { account_id: 1, planned_date: "2026-07-01", amount: 1e15 },
      },
      {
        operationId: "createPlannedTransaction",
        method: "POST",
        path: "/api/planned-transactions",
        body: { planned_date: "2026-07-01", amount: -5 },
      },
      {
        operationId: "createPlannedTransaction",
        method: "POST",
        path: "/api/planned-transactions",
        body: { planned_date: "2026-07-01", amount: -5, account_id: "2" },
      },
      {
        operationId: "createPlannedTransaction",
        method: "POST",
        path: "/api/planned-transactions",
        body: { planned_date: "2026-07-01", amount: -5, account_id: -1 },
      },
      {
        operationId: "createPlannedTransaction",
        method: "POST",
        path: "/api/planned-transactions",
        body: { planned_date: "2026-07-01", amount: -5, account_id: 1.5 },
      },
      {
        operationId: "createPlannedTransaction",
        method: "POST",
        path: "/api/planned-transactions",
        body: { planned_date: "2026-07-01", amount: -5, account_id: 999 },
      },
      {
        operationId: "createPlannedTransaction",
        method: "POST",
        path: "/api/planned-transactions",
        body: {
          planned_date: "2026-07-01",
          amount: -12.5,
          account_id: 1,
          memo: null,
          currency: "usd",
          comment: "upper",
          url: "",
          tags: ["holiday", "old"],
        },
      },
      {
        operationId: "createPlannedTransaction",
        method: "POST",
        path: "/api/planned-transactions",
        body: {
          planned_date: "2026-07-01",
          amount: -12.5,
          account_id: 1,
          memo: 5,
        },
      },
      {
        operationId: "createPlannedTransaction",
        method: "POST",
        path: "/api/planned-transactions",
        body: {
          planned_date: "2026-07-01",
          amount: -12.5,
          account_id: 1,
          currency: "xy",
        },
      },
      {
        operationId: "createPlannedTransaction",
        method: "POST",
        path: "/api/planned-transactions",
        body: {
          planned_date: "2026-07-01",
          amount: -12.5,
          account_id: 1,
          currency: "",
        },
      },
      {
        operationId: "createPlannedTransaction",
        method: "POST",
        path: "/api/planned-transactions",
        body: {
          planned_date: "2026-07-01",
          amount: -12.5,
          account_id: 1,
          tags: "holiday",
        },
      },
      {
        operationId: "createPlannedTransaction",
        method: "POST",
        path: "/api/planned-transactions",
        body: {
          planned_date: "2026-07-01",
          amount: -12.5,
          account_id: 1,
          tags: [5],
        },
      },
      {
        operationId: "createPlannedTransaction",
        method: "POST",
        path: "/api/planned-transactions",
        body: {
          planned_date: "2026-07-01",
          amount: -12.5,
          account_id: 1,
          is_recurring: true,
          recurrence_pattern: "fortnightly",
        },
      },
      {
        operationId: "createPlannedTransaction",
        method: "POST",
        path: "/api/planned-transactions",
        body: {
          planned_date: "2026-07-01",
          amount: -12.5,
          account_id: 1,
          is_recurring: true,
          recurrence_pattern: "every 5 days",
          recurrence_end_date: "2026-12-31",
          max_occurrences: 5,
        },
      },
      {
        operationId: "createPlannedTransaction",
        method: "POST",
        path: "/api/planned-transactions",
        body: {
          planned_date: "2026-07-01",
          amount: -12.5,
          account_id: 1,
          recurrence_end_date: "2026-1-1",
        },
      },
      {
        operationId: "createPlannedTransaction",
        method: "POST",
        path: "/api/planned-transactions",
        body: {
          planned_date: "2026-07-01",
          amount: -12.5,
          account_id: 1,
          max_occurrences: 0,
        },
      },
      {
        operationId: "createPlannedTransaction",
        method: "POST",
        path: "/api/planned-transactions",
        body: {
          planned_date: "2026-07-01",
          amount: -12.5,
          account_id: 1,
          max_occurrences: 1.5,
        },
      },
      {
        operationId: "createPlannedTransaction",
        method: "POST",
        path: "/api/planned-transactions",
        body: {
          planned_date: "2026-07-01",
          amount: -12.5,
          account_id: 1,
          reminder_days_before: 2.5,
        },
      },
      {
        operationId: "createPlannedTransaction",
        method: "POST",
        path: "/api/planned-transactions",
        body: {
          planned_date: "2026-07-01",
          amount: -12.5,
          account_id: 1,
          reminder_days_before: 366,
        },
      },
      {
        operationId: "createPlannedTransaction",
        method: "POST",
        path: "/api/planned-transactions",
        body: {
          planned_date: "2026-07-01",
          amount: -12.5,
          account_id: 1,
          reminder_days_before: 3,
        },
      },
      {
        operationId: "createPlannedTransaction",
        method: "POST",
        path: "/api/planned-transactions",
        body: {
          planned_date: "2026-07-01",
          amount: -12.5,
          account_id: 1,
          bank_account: "Main",
        },
      },
      {
        operationId: "createPlannedTransaction",
        method: "POST",
        path: "/api/planned-transactions",
        body: {
          is_loan: true,
          loan_type: "amortizing",
          loan_principal: 12000,
          loan_annual_interest_rate: 3.5,
          loan_term_months: 6,
          loan_start_date: "2026-07-01",
          loan_payment_day: 20,
          account_id: 1,
          memo: " mortgage ",
          tags: ["holiday"],
          max_occurrences: 3,
        },
      },
      {
        operationId: "getPlannedTransactions",
        method: "GET",
        path: "/api/planned-transactions?active=false&limit=2",
      },
      {
        operationId: "createPlannedTransaction",
        method: "POST",
        path: "/api/planned-transactions",
        body: {
          is_loan: true,
          loan_type: "annuity",
          loan_principal: 12000,
          loan_annual_interest_rate: 3.5,
          loan_term_months: 6,
          loan_start_date: "2026-07-01",
          loan_payment_day: 20,
          account_id: 1,
        },
      },
      {
        operationId: "createPlannedTransaction",
        method: "POST",
        path: "/api/planned-transactions",
        body: {
          is_loan: true,
          loan_type: "interest_only",
          loan_principal: "2400",
          loan_term_months: 3,
          loan_start_date: "2026-07-15",
          loan_payment_day: 5,
          loan_annual_interest_rate: null,
          account_id: 1,
        },
      },
      {
        operationId: "createPlannedTransaction",
        method: "POST",
        path: "/api/planned-transactions",
        body: {
          is_loan: 1,
          loan_type: "fixed_principal",
          loan_principal: 1000,
          loan_term_months: 601,
          loan_start_date: "2026-07-01",
          account_id: 1,
        },
      },
      {
        operationId: "updatePlannedTransaction",
        method: "PATCH",
        path: "/api/planned-transactions/999",
        body: { memo: "no" },
      },
      {
        operationId: "updatePlannedTransaction",
        method: "PATCH",
        path: "/api/planned-transactions/1",
        body: { currency: null },
      },
      {
        operationId: "updatePlannedTransaction",
        method: "PATCH",
        path: "/api/planned-transactions/1",
        body: { currency: "xy" },
      },
      {
        operationId: "updatePlannedTransaction",
        method: "PATCH",
        path: "/api/planned-transactions/1",
        body: { amount: 0 },
      },
      {
        operationId: "updatePlannedTransaction",
        method: "PATCH",
        path: "/api/planned-transactions/1",
        body: { amount: 1e15 },
      },
      {
        operationId: "updatePlannedTransaction",
        method: "PATCH",
        path: "/api/planned-transactions/1",
        body: { amount: "", reminder_days_before: 400 },
      },
      {
        operationId: "updatePlannedTransaction",
        method: "PATCH",
        path: "/api/planned-transactions/1",
        body: { recurrence_pattern: "fortnightly" },
      },
      {
        operationId: "updatePlannedTransaction",
        method: "PATCH",
        path: "/api/planned-transactions/13",
        body: { recurrence_pattern: "quarterly", is_recurring: true },
      },
      {
        operationId: "updatePlannedTransaction",
        method: "PATCH",
        path: "/api/planned-transactions/13",
        body: {
          recurrence_pattern: "quarterly",
          is_recurring: true,
          memo: " PAD ",
        },
      },
      {
        operationId: "updatePlannedTransaction",
        method: "PATCH",
        path: "/api/planned-transactions/999",
        body: { recipient_name: "SHOP" },
      },
      {
        operationId: "updatePlannedTransaction",
        method: "PATCH",
        path: "/api/planned-transactions/13",
        body: { recipient_name: "NOBODY" },
      },
      {
        operationId: "updatePlannedTransaction",
        method: "PATCH",
        path: "/api/planned-transactions/13",
        body: { recipient_name: "shop south" },
      },
      {
        operationId: "updatePlannedTransaction",
        method: "PATCH",
        path: "/api/planned-transactions/13",
        body: { category_name: "FOOD" },
      },
      {
        operationId: "updatePlannedTransaction",
        method: "PATCH",
        path: "/api/planned-transactions/13",
        body: { category_name: "NOPE" },
      },
      {
        operationId: "updatePlannedTransaction",
        method: "PATCH",
        path: "/api/planned-transactions/13",
        body: { category_name: "food:grocERIES" },
      },
      {
        operationId: "updatePlannedTransaction",
        method: "PATCH",
        path: "/api/planned-transactions/13",
        body: { tags: [] },
      },
      {
        operationId: "updatePlannedTransaction",
        method: "PATCH",
        path: "/api/planned-transactions/13",
        body: { tags: ["work", "unknown-tag", "old"] },
      },
      {
        operationId: "getPlannedTransactions",
        method: "GET",
        path: "/api/planned-transactions?active=all&limit=3",
      },
      {
        operationId: "updatePlannedTransaction",
        method: "PATCH",
        path: "/api/planned-transactions/13",
        body: { is_active: false },
      },
      {
        operationId: "updatePlannedTransaction",
        method: "PATCH",
        path: "/api/planned-transactions/13",
        body: { is_active: true, account_id: 2, currency: "USD" },
      },
      {
        operationId: "updatePlannedTransaction",
        method: "PATCH",
        path: "/api/planned-transactions/13",
        body: { account_id: 999 },
      },
      {
        operationId: "updatePlannedTransaction",
        method: "PATCH",
        path: "/api/planned-transactions/8",
        body: { loan_principal: 13000 },
      },
      {
        operationId: "getPlannedTransactions",
        method: "GET",
        path: "/api/planned-transactions?active=false&limit=2",
      },
      {
        operationId: "updatePlannedTransaction",
        method: "PATCH",
        path: "/api/planned-transactions/13",
        body: {
          is_loan: true,
          loan_type: "fixed_principal",
          loan_principal: 5000,
          loan_term_months: 5,
          loan_start_date: "2026-06-01",
          loan_payment_day: 1,
        },
      },
      {
        operationId: "getPlannedTransactions",
        method: "GET",
        path: "/api/planned-transactions?active=false&limit=3",
      },
      {
        operationId: "updatePlannedTransaction",
        method: "PATCH",
        path: "/api/planned-transactions/13",
        body: { is_loan: false },
      },
      {
        operationId: "getPlannedTransactions",
        method: "GET",
        path: "/api/planned-transactions?active=false&limit=3",
      },
      {
        operationId: "deletePlannedTransaction",
        method: "DELETE",
        path: "/api/planned-transactions/abc",
      },
      {
        operationId: "deletePlannedTransaction",
        method: "DELETE",
        path: "/api/planned-transactions/0",
      },
      {
        operationId: "deletePlannedTransaction",
        method: "DELETE",
        path: "/api/planned-transactions/999",
      },
      {
        operationId: "deletePlannedTransaction",
        method: "DELETE",
        path: "/api/planned-transactions/12",
      },
      {
        operationId: "getPlannedTransactions",
        method: "GET",
        path: "/api/planned-transactions?limit=100",
      },
      {
        operationId: "deletePlannedTransaction",
        method: "DELETE",
        path: "/api/planned-transactions/8",
      },
      {
        operationId: "getPlannedTransactions",
        method: "GET",
        path: "/api/planned-transactions?active=false",
      },
    ],
  },

  // The cross-workspace computes (ADR-098): both routes are pure POSTs over the
  // seeded budgeting + portfolio data, so this corpus has no writes to mutate —
  // instead of a mutations twin it grows a seeded fuzz loop over hostile bodies.
  // It records on the fixed clock: the cash horizon, the overdue-expense clamp and
  // the 7-day rate-freshness cutoff are all today-dependent, and the seeded USD
  // rate is fresh while GBP is stale and CHF has no row at all.
  crossWorkspace: {
    router: { module: "crossWorkspace.ts", mountPath: "/api/cross-workspace" },
    now: "2026-06-15T09:00:00.000Z",
    seed: [
      `INSERT INTO recipients (id, name, normalized_name, created_at, updated_at) VALUES
        (1, 'Shop', 'shop', '${SEED_TIME}', '${SEED_TIME}')`,
      `INSERT INTO accounts (id, name, display_name, institution, currency, type, liquidity_class, spendable,
         in_net_worth, tax_wrapper, owner, multi_currency_cash, has_cash_sleeve, funding_account_id, is_active,
         closed_at, created_at, updated_at, import_identity) VALUES
        (1, 'Main', 'Main checking', 'KBC', 'EUR', 'checking', 'liquid', 1, 1, 'none', 'me', 1, 1, NULL, 1, NULL,
         '${SEED_TIME}', '${SEED_TIME}', '00000000-0000-4000-8000-00000000cc01'),
        (2, 'Dollar', NULL, 'ING', 'USD', 'savings', 'liquid', 1, 1, 'none', 'me', 1, 1, NULL, 1, NULL,
         '${SEED_TIME}', '${SEED_TIME}', '00000000-0000-4000-8000-00000000cc02'),
        (3, 'Vault', NULL, NULL, 'EUR', 'savings', 'illiquid', 0, 1, 'none', 'me', 0, 1, NULL, 1, NULL,
         '${SEED_TIME}', '${SEED_TIME}', '00000000-0000-4000-8000-00000000cc03'),
        (4, 'Retired', NULL, NULL, 'EUR', 'checking', 'liquid', 1, 1, 'none', 'me', 0, 1, NULL, 0, '2026-01-01T00:00:00.000000Z',
         '${SEED_TIME}', '${SEED_TIME}', '00000000-0000-4000-8000-00000000cc04')`,
      `INSERT INTO transactions (id, date, amount, currency, balance, recipient_id, account_id, is_active,
         created_at, updated_at) VALUES
        (1, '2026-06-12', vision_numeric('1000', 18, 4), 'EUR', vision_numeric('1000', 18, 4), 1, 1, 1,
         '${SEED_TIME}', '${SEED_TIME}'),
        (2, '2026-06-13', vision_numeric('-9.99', 18, 4), 'EUR', NULL, 1, 1, 1,
         '${SEED_TIME}', '${SEED_TIME}'),
        (3, '2026-06-15', vision_numeric('12', 18, 4), 'EUR', NULL, 1, 1, 1,
         '${SEED_TIME}', '${SEED_TIME}'),
        (4, '2026-06-12', vision_numeric('250', 18, 4), 'USD', vision_numeric('250', 18, 4), 1, 2, 1,
         '${SEED_TIME}', '${SEED_TIME}'),
        (5, '2026-06-13', vision_numeric('-30.75', 18, 4), 'USD', NULL, 1, 2, 1,
         '${SEED_TIME}', '${SEED_TIME}'),
        (6, '2026-06-14', vision_numeric('45', 18, 4), 'CHF', vision_numeric('45', 18, 4), 1, 2, 1,
         '${SEED_TIME}', '${SEED_TIME}'),
        (7, '2026-06-12', vision_numeric('5000', 18, 4), 'EUR', vision_numeric('5000', 18, 4), 1, 3, 1,
         '${SEED_TIME}', '${SEED_TIME}'),
        (8, '2026-06-12', vision_numeric('77', 18, 4), 'EUR', vision_numeric('77', 18, 4), 1, 4, 1,
         '${SEED_TIME}', '${SEED_TIME}')`,
      // USD and CHF are fresh (the latest rows sit inside the 7-day cutoff), GBP is
      // stale, JPY has no row: the branches of the rate checks (a missing target rate
      // is what answers 500, via the seeded `currency: "JPY"` steps).
      `INSERT INTO exchange_rates (currency_code, rate_to_eur, rate_date, is_latest, fetched_at, updated_at) VALUES
        ${RATE_ROW("USD", "0.85", "2026-06-01", 0)},
        ${RATE_ROW("USD", "0.9", "2026-06-12", 1)},
        ${RATE_ROW("GBP", "1.1541", "2026-01-05", 1)},
        ${RATE_ROW("CHF", "0.95", "2026-06-11", 1)}`,
      `INSERT INTO investments (id, name, symbol, asset_class, currency, current_price, interest_rate,
         is_active, price_provider, notes, created_at, updated_at) VALUES
        (1, 'ACME Corp', 'ACME', 'stock', 'USD', vision_numeric('150.50', 18, 6), NULL,
         1, 'manual', 'usd stock', '${SEED_TIME}', '${SEED_TIME}'),
        (2, 'City Loft', NULL, 'real_estate', 'EUR', vision_numeric('250000', 18, 6), NULL,
         1, 'manual', NULL, '${SEED_TIME}', '${SEED_TIME}'),
        (3, 'Bond Fund', 'BOND', 'bond', 'EUR', vision_numeric('100', 18, 6), NULL,
         1, 'manual', NULL, '${SEED_TIME}', '${SEED_TIME}')`,
      `INSERT INTO portfolio_transactions (id, investment_id, type, date, amount, units, price_per_unit,
         fees, taxes, currency, fx_rate_to_eur, note, account_id, created_at, updated_at) VALUES
        (1, 1, 'buy', '2024-01-10', vision_numeric('1505', 18, 4), vision_numeric('10', 18, 8),
         vision_numeric('150.50', 18, 6), vision_numeric('1.5', 18, 4), vision_numeric('0', 18, 4), 'USD',
         vision_numeric('0.9', 20, 10), 'initial buy', 2, '${SEED_TIME}', '${SEED_TIME}'),
        (2, 2, 'rent_income', '2024-02-01', vision_numeric('950.40', 18, 4), NULL, NULL,
         vision_numeric('0', 18, 4), vision_numeric('0', 18, 4), 'EUR', NULL, 'february rent', NULL,
         '${SEED_TIME}', '${SEED_TIME}'),
        (3, 3, 'buy', '2024-02-01', vision_numeric('5000', 18, 4), vision_numeric('50', 18, 8),
         vision_numeric('100', 18, 6), vision_numeric('0', 18, 4), vision_numeric('0', 18, 4), 'EUR',
         NULL, 'bond ladder', 1, '${SEED_TIME}', '${SEED_TIME}')`,
      `INSERT INTO planned_transactions (id, planned_date, amount, currency, memo, comment, url,
         account_id, recipient_id, category_id, is_recurring, recurrence_pattern, recurrence_end_date,
         max_occurrences, is_loan, loan_type, loan_principal, loan_annual_interest_rate, loan_term_months,
         loan_start_date, loan_payment_day, is_executed, is_active, created_at, updated_at) VALUES
        (1, '2026-06-05', vision_numeric('-100', 18, 4), 'EUR', 'RECURRING RENT', NULL, NULL, 1, 1, NULL,
         1, 'monthly', NULL, NULL, 0, NULL, NULL, NULL, NULL, NULL, NULL, 0, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (2, '2026-06-20', vision_numeric('-50', 18, 4), 'USD', 'USD BILL', NULL, NULL, 2, NULL, NULL,
         0, NULL, NULL, NULL, 0, NULL, NULL, NULL, NULL, NULL, NULL, 0, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (3, '2026-06-25', vision_numeric('2000', 18, 4), 'EUR', 'SALARY', NULL, NULL, 1, NULL, NULL,
         0, NULL, NULL, NULL, 0, NULL, NULL, NULL, NULL, NULL, NULL, 0, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (4, '2026-07-01', vision_numeric('-29.5', 18, 4), 'EUR', 'WEEKLY GYM', NULL, NULL, 1, NULL, NULL,
         1, 'weekly', NULL, NULL, 0, NULL, NULL, NULL, NULL, NULL, NULL, 0, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (5, '2026-05-01', vision_numeric('-15', 18, 4), 'EUR', 'OVERDUE', NULL, NULL, 1, NULL, NULL,
         0, NULL, NULL, NULL, 0, NULL, NULL, NULL, NULL, NULL, NULL, 0, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (6, '2026-06-08', vision_numeric('-10', 18, 4), 'EUR', 'LATE BILL', NULL, NULL, 1, NULL, NULL,
         0, NULL, NULL, NULL, 0, NULL, NULL, NULL, NULL, NULL, NULL, 0, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (7, '2026-07-05', vision_numeric('-20', 18, 4), 'CHF', 'CHF SUBSCRIPTION', NULL, NULL, 2, NULL, NULL,
         1, 'monthly', NULL, NULL, 0, NULL, NULL, NULL, NULL, NULL, NULL, 0, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (8, '2026-10-01', vision_numeric('-100', 18, 4), 'EUR', 'BEYOND HORIZON', NULL, NULL, 1, NULL, NULL,
         0, NULL, NULL, NULL, 0, NULL, NULL, NULL, NULL, NULL, NULL, 0, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (9, '2026-06-10', vision_numeric('-5', 18, 4), 'EUR', 'ALREADY EXECUTED', NULL, NULL, 1, NULL, NULL,
         0, NULL, NULL, 1, 0, NULL, NULL, NULL, NULL, NULL, NULL, 0, 1, '${SEED_TIME}', '${SEED_TIME}')`,
      `INSERT INTO planned_transaction_executions (planned_transaction_id, executed_transaction_id, execution_date, created_at) VALUES
        (9, 3, '2026-06-10', '${SEED_TIME}')`,
    ],
    steps: crossWorkspaceSteps,
  },
  analysisProposals: {
    router: { module: "analysis.ts", mountPath: "/api/analysis" },
    // The P23 AI edit proposals: preview and apply over a saved analysis built by the
    // real create service (the seed is the row and version it wrote, with fixed ids and
    // stamps). The pointer walk, the version checks and the schema rejections are the
    // corpus's ground truth; generateAnalysisProposal needs the P25 Ollama upstream and
    // stays on Bun.
    seed: [
      `INSERT INTO saved_analyses (id, definition_id, name, workspace, current_version, refresh_mode, parameters_json, charts_json, source_references_json, refresh_status, last_successful_run_id, last_error_json, created_at, updated_at) VALUES
('afb08242-255a-420f-a383-b69d512d48cd', 'analysis:72e220cd-b323-4143-8287-c4e1238b7174', 'Monthly spending', 'budgeting', 1, 'live', vision_jsonb('{"currency":"USD","formulaModel":{"formulas":[],"assumptions":[],"assumptionValues":{}},"scenarioModel":{"joins":[],"attachments":[]}}'), vision_jsonb('[{"kind":"line"}]'), vision_jsonb('[]'), 'never-run', NULL, NULL, '2025-03-01T09:00:00.000000Z', '2025-03-01T09:00:00.000000Z')`,
      `INSERT INTO saved_analysis_definition_versions (saved_analysis_id, version, definition_json, created_at, state_json) VALUES
('afb08242-255a-420f-a383-b69d512d48cd', 1, vision_jsonb('{"name":"Monthly spending","source":{"kind":"visual-plan","joins":[{"type":"left","pathId":"transactions.account","datasetId":"accounts"}],"limit":50,"select":[{"id":"month","source":{"kind":"field","columnId":"month","datasetId":"transactions"}},{"id":"currency","source":{"kind":"field","columnId":"currency","datasetId":"transactions"}},{"id":"sum_amount","source":{"kind":"metric","calculationId":"sum_amount"}}],"filters":[{"left":{"kind":"field","columnId":"currency","datasetId":"transactions"},"right":{"kind":"literal","value":"EUR"},"operator":"eq"}],"groupBy":["month","currency"],"orderBy":[{"outputId":"sum_amount","direction":"desc"}],"datasetId":"transactions","planVersion":1,"generatedSql":"SELECT date_trunc(''month'', analysis_base.transaction_date) AS \\"month\\", analysis_base.currency AS \\"currency\\", dec_sum(amount) AS \\"sum_amount\\"\\nFROM vision_analysis.transactions_v2 AS analysis_base LEFT JOIN vision_analysis.accounts_v1 AS analysis_account ON analysis_account.account_id = analysis_base.account_id\\nWHERE analysis_base.currency = $1\\nGROUP BY date_trunc(''month'', analysis_base.transaction_date), analysis_base.currency\\nORDER BY dec_key(dec_sum(amount)) DESC NULLS FIRST"},"datasets":[{"id":"transactions","schemaVersion":1,"requiredColumns":[],"authorizationScope":"local-user-database"},{"id":"accounts","schemaVersion":1,"requiredColumns":[],"authorizationScope":"local-user-database"}],"reporting":{"dateToParameterId":"date_to","currencyParameterId":"currency","dateFromParameterId":"date_from","timezoneParameterId":"timezone"},"workspace":"budgeting","parameters":[{"id":"currency","type":"currency","label":"Reporting currency","required":true,"sensitive":false,"defaultValue":"USD"},{"id":"timezone","type":"string","label":"Reporting timezone","required":true,"sensitive":false,"defaultValue":"Europe/Brussels"},{"id":"date_from","type":"date","label":"From","required":true,"sensitive":false,"defaultValue":"2000-01-01"},{"id":"date_to","type":"date","label":"To","required":true,"sensitive":false,"defaultValue":"2026-05-31"}],"assumptions":[],"calculations":[{"id":"sum_amount","kind":"metric","unit":{"kind":"money","currency":"EUR"},"label":"Net amount","expression":"sum_amount","resultType":"decimal","dependencies":[],"metricVersion":"analysis-catalog-v1","languageVersion":"analysis-sql-v1"}],"definitionId":"analysis:72e220cd-b323-4143-8287-c4e1238b7174","presentations":[],"expectedResult":{"columns":[{"id":"month","type":"date","label":"Month","nullable":true},{"id":"currency","type":"currency","label":"Currency","nullable":true},{"id":"sum_amount","type":"decimal","unit":{"kind":"money","currency":"EUR"},"label":"Net amount","nullable":false,"calculationId":"sum_amount","calculationVersion":"analysis-catalog-v1"}]},"contractVersion":1,"definitionVersion":1}'), '2025-03-01T09:00:00.000000Z', vision_jsonb('{"charts":[{"kind":"line"}],"parameters":{"currency":"USD","formulaModel":{"formulas":[],"assumptions":[],"assumptionValues":{}},"scenarioModel":{"joins":[],"attachments":[]}},"refreshMode":"live","sourceReferences":[]}'))`,
    ],
    steps: [
      {
        operationId: "previewAnalysisProposal",
        method: "POST",
        path: "/api/analysis/ai-proposals/preview",
        body: {
          schemaVersion: 1,
          savedAnalysisId: "afb08242-255a-420f-a383-b69d512d48cd",
          baseVersion: 1,
          rationale: "Rename and widen the plan",
          operations: [
            { op: "replace", path: "/name", value: "Monthly spending edited" },
            { op: "add", path: "/charts/-", value: { kind: "bar" } },
            { op: "remove", path: "/parameters/currency" },
          ],
        },
      },
      {
        operationId: "previewAnalysisProposal",
        method: "POST",
        path: "/api/analysis/ai-proposals/preview",
        body: {
          schemaVersion: 1,
          savedAnalysisId: "afb08242-255a-420f-a383-b69d512d48cd",
          baseVersion: 2,
          rationale: "Bad base",
          operations: [{ op: "replace", path: "/name", value: "Nope" }],
        },
      },
      {
        operationId: "previewAnalysisProposal",
        method: "POST",
        path: "/api/analysis/ai-proposals/preview",
        body: {
          schemaVersion: 1,
          savedAnalysisId: "missing-analysis",
          baseVersion: 1,
          rationale: "Missing",
          operations: [{ op: "replace", path: "/name", value: "Nope" }],
        },
      },
      {
        operationId: "previewAnalysisProposal",
        method: "POST",
        path: "/api/analysis/ai-proposals/preview",
        body: {
          schemaVersion: 1,
          savedAnalysisId: "afb08242-255a-420f-a383-b69d512d48cd",
          baseVersion: 1,
          rationale: "Bad path",
          operations: [{ op: "replace", path: "/nope", value: "x" }],
        },
      },
      {
        operationId: "previewAnalysisProposal",
        method: "POST",
        path: "/api/analysis/ai-proposals/preview",
        body: {
          schemaVersion: 1,
          savedAnalysisId: "afb08242-255a-420f-a383-b69d512d48cd",
          baseVersion: 1,
          rationale: "Bad array index",
          operations: [{ op: "replace", path: "/charts/5", value: "x" }],
        },
      },
      {
        operationId: "previewAnalysisProposal",
        method: "POST",
        path: "/api/analysis/ai-proposals/preview",
        body: {
          schemaVersion: 1,
          savedAnalysisId: "afb08242-255a-420f-a383-b69d512d48cd",
          baseVersion: 1,
          rationale: "Forbidden property",
          operations: [
            { op: "replace", path: "/parameters/__proto__", value: "x" },
          ],
        },
      },
      {
        operationId: "previewAnalysisProposal",
        method: "POST",
        path: "/api/analysis/ai-proposals/preview",
        body: {
          schemaVersion: 1,
          savedAnalysisId: "afb08242-255a-420f-a383-b69d512d48cd",
          baseVersion: 1,
          rationale: "No operations",
          operations: [],
        },
      },
      {
        operationId: "previewAnalysisProposal",
        method: "POST",
        path: "/api/analysis/ai-proposals/preview",
        body: {
          schemaVersion: 2,
          savedAnalysisId: "afb08242-255a-420f-a383-b69d512d48cd",
          baseVersion: 1,
          rationale: "Wrong schema",
          operations: [{ op: "replace", path: "/name", value: "x" }],
        },
      },
      {
        operationId: "previewAnalysisProposal",
        method: "POST",
        path: "/api/analysis/ai-proposals/preview",
        body: {
          schemaVersion: 1,
          savedAnalysisId: "afb08242-255a-420f-a383-b69d512d48cd",
          baseVersion: 1,
          rationale: "Invalid plan edit",
          operations: [
            { op: "replace", path: "/querySpec/plan/fields", value: ["nope"] },
          ],
        },
      },
      {
        operationId: "applyAnalysisProposal",
        method: "POST",
        path: "/api/analysis/ai-proposals/apply",
        body: {
          schemaVersion: 1,
          savedAnalysisId: "afb08242-255a-420f-a383-b69d512d48cd",
          baseVersion: 1,
          rationale: "Apply the rename",
          operations: [
            { op: "replace", path: "/name", value: "Monthly spending applied" },
          ],
        },
      },
      {
        operationId: "applyAnalysisProposal",
        method: "POST",
        path: "/api/analysis/ai-proposals/apply",
        body: {
          schemaVersion: 1,
          savedAnalysisId: "afb08242-255a-420f-a383-b69d512d48cd",
          baseVersion: 1,
          rationale: "Stale base",
          operations: [{ op: "replace", path: "/name", value: "Again" }],
        },
      },
      {
        operationId: "listSavedAnalysisVersions",
        method: "GET",
        path: "/api/analysis/saved/afb08242-255a-420f-a383-b69d512d48cd/versions",
      },
    ],
  },
  analysisMonitors: {
    router: {
      module: "analysisMonitors.ts",
      mountPath: "/api/analysis/monitors",
    },
    // The P23 monitor CRUD and check: the list with the latest observation embedded,
    // the threshold and dossier creates (the target, frozen and field checks), the patch
    // with its condition-change resets, the observations, the notification inbox with
    // its idempotent read, and the check itself — the multi-row analysis that cannot
    // prove its condition, the single-row one whose seeded prior observation sits on the
    // far side of its boundary (the crossing trigger writes its notification, then the
    // next check reports the episode already handled), a first check's baseline, the
    // dossier evidence hash, and the disabled and missing ids.
    seed: [
      `INSERT INTO saved_analyses (id, definition_id, name, workspace, current_version, refresh_mode, parameters_json, charts_json, source_references_json, refresh_status, last_successful_run_id, last_error_json, created_at, updated_at) VALUES
('afb08242-255a-420f-a383-b69d512d48cd', 'analysis:72e220cd-b323-4143-8287-c4e1238b7174', 'Monthly spending', 'budgeting', 1, 'live', vision_jsonb('{"currency":"USD","formulaModel":{"formulas":[],"assumptions":[],"assumptionValues":{}},"scenarioModel":{"joins":[],"attachments":[]}}'), vision_jsonb('[{"kind":"line"}]'), vision_jsonb('[]'), 'never-run', NULL, NULL, '2025-03-01T09:00:00.000000Z', '2025-03-01T09:00:00.000000Z')`,
      `INSERT INTO saved_analysis_definition_versions (saved_analysis_id, version, definition_json, created_at, state_json) VALUES
('afb08242-255a-420f-a383-b69d512d48cd', 1, vision_jsonb('{"name":"Monthly spending","source":{"kind":"visual-plan","joins":[{"type":"left","pathId":"transactions.account","datasetId":"accounts"}],"limit":50,"select":[{"id":"month","source":{"kind":"field","columnId":"month","datasetId":"transactions"}},{"id":"currency","source":{"kind":"field","columnId":"currency","datasetId":"transactions"}},{"id":"sum_amount","source":{"kind":"metric","calculationId":"sum_amount"}}],"filters":[{"left":{"kind":"field","columnId":"currency","datasetId":"transactions"},"right":{"kind":"literal","value":"EUR"},"operator":"eq"}],"groupBy":["month","currency"],"orderBy":[{"outputId":"sum_amount","direction":"desc"}],"datasetId":"transactions","planVersion":1,"generatedSql":"SELECT date_trunc(''month'', analysis_base.transaction_date) AS \\"month\\", analysis_base.currency AS \\"currency\\", dec_sum(amount) AS \\"sum_amount\\"\\nFROM vision_analysis.transactions_v2 AS analysis_base LEFT JOIN vision_analysis.accounts_v1 AS analysis_account ON analysis_account.account_id = analysis_base.account_id\\nWHERE analysis_base.currency = $1\\nGROUP BY date_trunc(''month'', analysis_base.transaction_date), analysis_base.currency\\nORDER BY dec_key(dec_sum(amount)) DESC NULLS FIRST"},"datasets":[{"id":"transactions","schemaVersion":1,"requiredColumns":[],"authorizationScope":"local-user-database"},{"id":"accounts","schemaVersion":1,"requiredColumns":[],"authorizationScope":"local-user-database"}],"reporting":{"dateToParameterId":"date_to","currencyParameterId":"currency","dateFromParameterId":"date_from","timezoneParameterId":"timezone"},"workspace":"budgeting","parameters":[{"id":"currency","type":"currency","label":"Reporting currency","required":true,"sensitive":false,"defaultValue":"USD"},{"id":"timezone","type":"string","label":"Reporting timezone","required":true,"sensitive":false,"defaultValue":"Europe/Brussels"},{"id":"date_from","type":"date","label":"From","required":true,"sensitive":false,"defaultValue":"2000-01-01"},{"id":"date_to","type":"date","label":"To","required":true,"sensitive":false,"defaultValue":"2026-05-31"}],"assumptions":[],"calculations":[{"id":"sum_amount","kind":"metric","unit":{"kind":"money","currency":"EUR"},"label":"Net amount","expression":"sum_amount","resultType":"decimal","dependencies":[],"metricVersion":"analysis-catalog-v1","languageVersion":"analysis-sql-v1"}],"definitionId":"analysis:72e220cd-b323-4143-8287-c4e1238b7174","presentations":[],"expectedResult":{"columns":[{"id":"month","type":"date","label":"Month","nullable":true},{"id":"currency","type":"currency","label":"Currency","nullable":true},{"id":"sum_amount","type":"decimal","unit":{"kind":"money","currency":"EUR"},"label":"Net amount","nullable":false,"calculationId":"sum_amount","calculationVersion":"analysis-catalog-v1"}]},"contractVersion":1,"definitionVersion":1}'), '2025-03-01T09:00:00.000000Z', vision_jsonb('{"charts":[{"kind":"line"}],"parameters":{"currency":"USD","formulaModel":{"formulas":[],"assumptions":[],"assumptionValues":{}},"scenarioModel":{"joins":[],"attachments":[]}},"refreshMode":"live","sourceReferences":[]}'))`,
      `INSERT INTO saved_analyses (id, definition_id, name, workspace, current_version, refresh_mode,
         parameters_json, charts_json, source_references_json, refresh_status, created_at, updated_at) VALUES
      ('frozen-one', 'analysis:frozen', 'Frozen drift', 'portfolio', 1, 'frozen',
         vision_jsonb('{"currency": "USD"}'), vision_jsonb('[]'), vision_jsonb('[]'), 'never-run',
         '${SEED_TIME}', '${SEED_TIME}')`,
      `INSERT INTO saved_analysis_definition_versions (saved_analysis_id, version, definition_json, created_at) VALUES
      ('frozen-one', 1, vision_jsonb('{"contractVersion": 1, "definitionId": "analysis:frozen", "definitionVersion": 1,
         "name": "Frozen drift", "workspace": "portfolio", "expectedResult": {"columns": [{"id": "sum_amount", "label": "Net", "type": "decimal", "nullable": true}]}}'),
         '${SEED_TIME}')`,
      `INSERT INTO research_dossiers (id, version, workspace, title, content_json, created_at, updated_at) VALUES
      ('11111111-1111-4111-8111-111111111111', 2, 'research', 'Growth dossier', vision_jsonb('{"evidence":[{"id":"e-2","note":"first"},{"id":"e-1","note":"second"}]}'),
         '${SEED_TIME}', '${SEED_TIME}')`,
      `INSERT INTO analysis_monitors (id, kind, title, enabled, saved_analysis_id, dossier_id,
         historical_target_id, target_label, field_id, operator, threshold, interval_minutes, cooldown_minutes,
         next_due_at, condition_revision, created_at, updated_at) VALUES
      ('22222222-2222-4222-8222-222222222222', 'analysis-threshold', 'Watch spending', 1,
         'afb08242-255a-420f-a383-b69d512d48cd', NULL, 'afb08242-255a-420f-a383-b69d512d48cd',
         'Monthly spending', 'sum_amount', 'above', '100', 60, 30, '${SEED_TIME}', 1,
         '${SEED_TIME}', '${SEED_TIME}')`,
      `INSERT INTO analysis_monitors (id, kind, title, enabled, saved_analysis_id, dossier_id,
         historical_target_id, target_label, field_id, operator, threshold, interval_minutes, cooldown_minutes,
         next_due_at, condition_revision, created_at, updated_at) VALUES
      ('33333333-3333-4333-8333-333333333333', 'dossier-evidence', 'Watch the dossier', 1, NULL,
         '11111111-1111-4111-8111-111111111111', '11111111-1111-4111-8111-111111111111',
         'Growth dossier', NULL, NULL, NULL, 1440, 1440, '${SEED_TIME}', 1,
         '${SEED_TIME}', '${SEED_TIME}')`,
      `INSERT INTO analysis_monitor_observations (id, monitor_id, status, previous_value, current_value,
         analysis_definition_version, analysis_run_status, coverage_json, reason_code, reason, checked_at,
         condition_revision) VALUES
      ('44444444-4444-4444-8444-444444444444', '22222222-2222-4222-8222-222222222222', 'baseline', NULL, '123.5',
         1, 'completed', vision_jsonb('{"status": "unknown"}'), 'baseline', 'First check', '${SEED_TIME}', 1)`,
      `INSERT INTO analysis_monitor_notifications (id, monitor_id, observation_id, kind, title, reason_code,
         reason, previous_value, current_value, episode_key, created_at) VALUES
      ('55555555-5555-4555-8555-555555555555', '22222222-2222-4222-8222-222222222222',
         '44444444-4444-4444-8444-444444444444', 'analysis-threshold', 'Spending above threshold',
         'threshold-triggered', 'Spending crossed the threshold', '100', '123.5',
         '66666666-6666-4666-8666-666666666666', '${SEED_TIME}')`,
      `INSERT INTO saved_analyses (id, definition_id, name, workspace, current_version, refresh_mode,
         parameters_json, charts_json, source_references_json, refresh_status, created_at, updated_at) VALUES
      ('77777777-7777-4777-8777-77777777777a', 'analysis:custom-one', 'Total spending', 'budgeting', 1, 'live',
         vision_jsonb('{}'), vision_jsonb('[]'), vision_jsonb('[]'), 'never-run', '${SEED_TIME}', '${SEED_TIME}')`,
      `INSERT INTO saved_analysis_definition_versions (saved_analysis_id, version, definition_json, created_at) VALUES
      ('77777777-7777-4777-8777-77777777777a', 1, vision_jsonb('{"name":"Total spending","source":{"kind":"custom-sql","text":"SELECT 97.25 AS \\"sum_amount\\"","datasetIds":["transactions"]},"datasets":[{"id":"transactions","schemaVersion":1,"requiredColumns":[],"authorizationScope":"local-user-database"}],"reporting":{"dateToParameterId":"date_to","currencyParameterId":"currency","dateFromParameterId":"date_from","timezoneParameterId":"timezone"},"workspace":"budgeting","parameters":[],"assumptions":[],"calculations":[],"definitionId":"analysis:custom-one","presentations":[],"expectedResult":{"columns":[{"id":"sum_amount","type":"decimal","label":"Net","nullable":true}]},"contractVersion":1,"definitionVersion":1}'), '${SEED_TIME}')`,
      `INSERT INTO analysis_monitors (id, kind, title, enabled, saved_analysis_id, dossier_id,
         historical_target_id, target_label, field_id, operator, threshold, interval_minutes, cooldown_minutes,
         next_due_at, condition_revision, created_at, updated_at) VALUES
      ('77777777-7777-4777-8777-77777777777b', 'analysis-threshold', 'Watch the total', 1,
         '77777777-7777-4777-8777-77777777777a', NULL, '77777777-7777-4777-8777-77777777777a',
         'Total spending', 'sum_amount', 'below', '100', 60, 1440, '${SEED_TIME}', 1,
         '${SEED_TIME}', '${SEED_TIME}')`,
      `INSERT INTO analysis_monitors (id, kind, title, enabled, saved_analysis_id, dossier_id,
         historical_target_id, target_label, field_id, operator, threshold, interval_minutes, cooldown_minutes,
         next_due_at, condition_revision, created_at, updated_at) VALUES
      ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', 'analysis-threshold', 'First watch', 1,
         '77777777-7777-4777-8777-77777777777a', NULL, '77777777-7777-4777-8777-77777777777a',
         'Total spending', 'sum_amount', 'above', '90', 60, 1440, '${SEED_TIME}', 1,
         '${SEED_TIME}', '${SEED_TIME}')`,
      `INSERT INTO analysis_monitor_observations (id, monitor_id, status, previous_value, current_value,
         analysis_definition_version, analysis_run_status, coverage_json, reason_code, reason, checked_at,
         condition_revision) VALUES
      ('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb', '77777777-7777-4777-8777-77777777777b', 'unchanged', '100',
         '150', 1, 'completed', vision_jsonb('{"status": "unknown"}'), 'threshold-not-met',
         'The threshold condition is not met.', '${SEED_TIME}', 1)`,
      `INSERT INTO analysis_monitors (id, kind, title, enabled, saved_analysis_id, dossier_id,
         historical_target_id, target_label, field_id, operator, threshold, interval_minutes, cooldown_minutes,
         next_due_at, condition_revision, created_at, updated_at) VALUES
      ('88888888-8888-4888-8888-888888888888', 'analysis-threshold', 'Paused watch', 0,
         '77777777-7777-4777-8777-77777777777a', NULL, '77777777-7777-4777-8777-77777777777a',
         'Total spending', 'sum_amount', 'below', '90', 60, 1440, '${SEED_TIME}', 1,
         '${SEED_TIME}', '${SEED_TIME}')`,
    ],
    steps: [
      {
        operationId: "listAnalysisMonitors",
        method: "GET",
        path: "/api/analysis/monitors",
      },
      {
        operationId: "listAnalysisMonitors",
        method: "GET",
        path: "/api/analysis/monitors?limit=1&offset=1",
      },
      {
        operationId: "listAnalysisMonitors",
        method: "GET",
        path: "/api/analysis/monitors?limit=0",
      },
      {
        operationId: "listAnalysisMonitors",
        method: "GET",
        path: "/api/analysis/monitors?limit=abc",
      },
      {
        operationId: "createAnalysisMonitor",
        method: "POST",
        path: "/api/analysis/monitors",
        body: {
          kind: "analysis-threshold",
          savedAnalysisId: "afb08242-255a-420f-a383-b69d512d48cd",
          fieldId: "sum_amount",
          operator: "above",
          threshold: "100",
          title: "Watch net cash flow",
          intervalMinutes: 60,
          cooldownMinutes: 30,
        },
      },
      {
        operationId: "createAnalysisMonitor",
        method: "POST",
        path: "/api/analysis/monitors",
        body: {
          kind: "analysis-threshold",
          savedAnalysisId: "99999999-9999-4999-8999-999999999999",
          fieldId: "sum_amount",
          operator: "above",
          threshold: "100",
          title: "Missing target",
        },
      },
      {
        operationId: "createAnalysisMonitor",
        method: "POST",
        path: "/api/analysis/monitors",
        body: {
          kind: "analysis-threshold",
          savedAnalysisId: "frozen-one",
          fieldId: "sum_amount",
          operator: "above",
          threshold: "100",
          title: "Frozen target",
        },
      },
      {
        operationId: "createAnalysisMonitor",
        method: "POST",
        path: "/api/analysis/monitors",
        body: {
          kind: "analysis-threshold",
          savedAnalysisId: "afb08242-255a-420f-a383-b69d512d48cd",
          fieldId: "nope",
          operator: "above",
          threshold: "100",
          title: "Bad field",
        },
      },
      {
        operationId: "createAnalysisMonitor",
        method: "POST",
        path: "/api/analysis/monitors",
        body: {
          kind: "analysis-threshold",
          savedAnalysisId: "afb08242-255a-420f-a383-b69d512d48cd",
          fieldId: "sum_amount",
          operator: "above",
          threshold: "12.5.7",
          title: "Bad threshold",
        },
      },
      {
        operationId: "createAnalysisMonitor",
        method: "POST",
        path: "/api/analysis/monitors",
        body: {
          kind: "dossier-evidence",
          dossierId: "11111111-1111-4111-8111-111111111111",
          title: "Watch the dossier",
        },
      },
      {
        operationId: "createAnalysisMonitor",
        method: "POST",
        path: "/api/analysis/monitors",
        body: {
          kind: "dossier-evidence",
          dossierId: "99999999-9999-4999-8999-999999999999",
          title: "Missing dossier",
        },
      },
      {
        operationId: "patchAnalysisMonitor",
        method: "PATCH",
        path: "/api/analysis/monitors/22222222-2222-4222-8222-222222222222",
        body: { title: "Watch net cash flow renamed" },
      },
      {
        operationId: "patchAnalysisMonitor",
        method: "PATCH",
        path: "/api/analysis/monitors/22222222-2222-4222-8222-222222222222",
        body: { threshold: "250", operator: "below" },
      },
      {
        operationId: "patchAnalysisMonitor",
        method: "PATCH",
        path: "/api/analysis/monitors/22222222-2222-4222-8222-222222222222",
        body: {},
      },
      {
        operationId: "patchAnalysisMonitor",
        method: "PATCH",
        path: "/api/analysis/monitors/33333333-3333-4333-8333-333333333333",
        body: { threshold: "10" },
      },
      {
        operationId: "patchAnalysisMonitor",
        method: "PATCH",
        path: "/api/analysis/monitors/99999999-9999-4999-8999-999999999999",
        body: { title: "Missing" },
      },
      {
        operationId: "listAnalysisMonitorObservations",
        method: "GET",
        path: "/api/analysis/monitors/22222222-2222-4222-8222-222222222222/observations",
      },
      {
        operationId: "listAnalysisMonitorObservations",
        method: "GET",
        path: "/api/analysis/monitors/99999999-9999-4999-8999-999999999999/observations",
      },
      {
        operationId: "listAnalysisMonitorNotifications",
        method: "GET",
        path: "/api/analysis/monitors/notifications",
      },
      {
        operationId: "readAnalysisMonitorNotification",
        method: "POST",
        path: "/api/analysis/monitors/notifications/55555555-5555-4555-8555-555555555555/read",
      },
      {
        operationId: "readAnalysisMonitorNotification",
        method: "POST",
        path: "/api/analysis/monitors/notifications/55555555-5555-4555-8555-555555555555/read",
      },
      {
        operationId: "readAnalysisMonitorNotification",
        method: "POST",
        path: "/api/analysis/monitors/notifications/99999999-9999-4999-8999-999999999999/read",
      },
      // The check: the multi-row analysis cannot prove its condition, the single-row
      // one baselines then crosses below its boundary, the dossier's evidence hashes
      // to a baseline, and the disabled and missing ids answer 409/404.
      {
        operationId: "checkAnalysisMonitor",
        method: "POST",
        path: "/api/analysis/monitors/22222222-2222-4222-8222-222222222222/check",
      },
      {
        operationId: "checkAnalysisMonitor",
        method: "POST",
        path: "/api/analysis/monitors/22222222-2222-4222-8222-222222222222/check",
      },
      {
        operationId: "checkAnalysisMonitor",
        method: "POST",
        path: "/api/analysis/monitors/77777777-7777-4777-8777-77777777777b/check",
      },
      {
        operationId: "checkAnalysisMonitor",
        method: "POST",
        path: "/api/analysis/monitors/77777777-7777-4777-8777-77777777777b/check",
      },
      {
        operationId: "checkAnalysisMonitor",
        method: "POST",
        path: "/api/analysis/monitors/aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa/check",
      },
      {
        operationId: "checkAnalysisMonitor",
        method: "POST",
        path: "/api/analysis/monitors/33333333-3333-4333-8333-333333333333/check",
      },
      {
        operationId: "checkAnalysisMonitor",
        method: "POST",
        path: "/api/analysis/monitors/88888888-8888-4888-8888-888888888888/check",
      },
      {
        operationId: "checkAnalysisMonitor",
        method: "POST",
        path: "/api/analysis/monitors/99999999-9999-4999-8999-999999999999/check",
      },
      {
        operationId: "listAnalysisMonitorNotifications",
        method: "GET",
        path: "/api/analysis/monitors/notifications",
      },
      {
        operationId: "deleteAnalysisMonitor",
        method: "DELETE",
        path: "/api/analysis/monitors/33333333-3333-4333-8333-333333333333",
      },
      {
        operationId: "deleteAnalysisMonitor",
        method: "DELETE",
        path: "/api/analysis/monitors/33333333-3333-4333-8333-333333333333",
      },
      {
        operationId: "listAnalysisMonitors",
        method: "GET",
        path: "/api/analysis/monitors",
      },
    ],
  },
  analysisSavedWrites: {
    router: { module: "analysis.ts", mountPath: "/api/analysis" },
    // The P23 saved-analysis writes: create (a visual plan, a financial service plan,
    // a custom SQL spec, a row formula, a scenario model), update (rename, querySpec
    // change, expectedVersion conflicts), the version history and restore (including
    // the legacy version without state). The create writes now() stamps, so the
    // answer's timestamps compare by form only.
    seed: [
      `INSERT INTO saved_analyses (id, definition_id, name, workspace, current_version, refresh_mode,
         parameters_json, charts_json, source_references_json, refresh_status, last_successful_run_id,
         last_error_json, created_at, updated_at) VALUES
      ('legacy-one', 'analysis:legacy', 'Legacy scan', 'research', 2, 'live',
         vision_jsonb('{"currency": "EUR"}'), vision_jsonb('[]'), vision_jsonb('[]'), 'never-run', NULL,
         NULL, '${SEED_TIME}', '2026-04-02T08:00:00.000000Z')`,
      `INSERT INTO saved_analysis_definition_versions (saved_analysis_id, version, definition_json, created_at, state_json) VALUES
      ('legacy-one', 1, vision_jsonb('{"contractVersion": 1, "definitionId": "analysis:legacy", "definitionVersion": 1, "name": "Legacy scan", "workspace": "research"}'),
         '${SEED_TIME}', NULL),
      ('legacy-one', 2, vision_jsonb('{"contractVersion": 1, "definitionId": "analysis:legacy", "definitionVersion": 2, "name": "Legacy scan", "workspace": "research"}'),
         '2026-04-02T08:00:00.000000Z',
         vision_jsonb('{"parameters": {"currency": "EUR"}, "charts": [], "sourceReferences": [], "refreshMode": "live"}'))`,
    ],
    steps: [
      {
        operationId: "createSavedAnalysis",
        method: "POST",
        path: "/api/analysis/saved",
        body: {
          name: "Monthly spending",
          workspace: "budgeting",
          querySpec: {
            mode: "visual",
            plan: {
              datasetId: "transactions",
              fields: ["month", "currency"],
              groups: ["month", "currency"],
              measures: ["sum_amount"],
              joins: ["transactions.account"],
              filters: [
                {
                  fieldId: "transaction_date",
                  operator: "gte",
                  value: "2026-01-01",
                },
                { fieldId: "memo", operator: "contains", value: "shop" },
                { fieldId: "comment", operator: "is-null" },
              ],
              orderBy: [{ id: "sum_amount", direction: "desc" }],
              limit: 50,
              reportingCurrency: "EUR",
            },
          },
          parameters: { currency: "USD" },
          charts: [{ kind: "line" }],
          sourceReferences: [],
          refreshMode: "live",
        },
      },
      {
        operationId: "createSavedAnalysis",
        method: "POST",
        path: "/api/analysis/saved",
        body: {
          name: "Positions by currency",
          workspace: "portfolio",
          querySpec: {
            mode: "visual",
            plan: {
              datasetId: "positions",
              fields: ["investment_name", "currency"],
              measures: ["current_value"],
            },
          },
          refreshMode: "frozen",
        },
      },
      {
        operationId: "createSavedAnalysis",
        method: "POST",
        path: "/api/analysis/saved",
        body: {
          name: "Custom ledger scan",
          workspace: "research",
          querySpec: {
            mode: "sql",
            sql: "SELECT transaction_id AS id, amount AS amount FROM vision_analysis.transactions_v2",
            datasetIds: ["transactions"],
            columns: [
              { id: "id", label: "Transaction", type: "integer" },
              {
                id: "amount",
                label: "Amount",
                type: "decimal",
                nullable: true,
              },
            ],
          },
        },
      },
      {
        operationId: "createSavedAnalysis",
        method: "POST",
        path: "/api/analysis/saved",
        body: {
          name: "With formula",
          workspace: "budgeting",
          querySpec: {
            mode: "visual",
            plan: {
              datasetId: "cash-flows",
              fields: ["month", "currency"],
              groups: ["month", "currency"],
              measures: ["sum_spending"],
              filters: [{ fieldId: "currency", operator: "eq", value: "EUR" }],
            },
          },
          formulas: [
            {
              id: "net_after_tax",
              label: "Net after tax",
              scope: "row",
              expression: "sum_spending * 0.79",
              resultType: "decimal",
              unit: { kind: "money", currency: "EUR" },
            },
          ],
          assumptions: [
            {
              id: "tax_rate",
              label: "Tax rate",
              type: "decimal",
              defaultValue: "0.21",
              editable: true,
              source: "user",
              unit: { kind: "percentage", percentageBasis: "ratio" },
            },
          ],
          assumptionValues: { tax_rate: "0.21" },
        },
      },
      {
        operationId: "createSavedAnalysis",
        method: "POST",
        path: "/api/analysis/saved",
        body: {
          name: "Scenario attached",
          workspace: "cross-workspace",
          querySpec: {
            mode: "visual",
            plan: {
              datasetId: "accounts",
              fields: ["account_name", "currency"],
            },
          },
          parameters: {
            scenarioModel: {
              attachments: [
                {
                  id: "budget",
                  fileName: "budget.csv",
                  importedAt: "2026-05-01T10:00:00.000Z",
                  sha256:
                    "a1b2c3d4e5f6a1b2c3d4e5f6a1b2c3d4e5f6a1b2c3d4e5f6a1b2c3d4e5f6a1b2",
                  columns: [
                    { id: "account", label: "Account", type: "string" },
                    { id: "budget", label: "Budget", type: "decimal" },
                  ],
                  rows: [
                    { account: "Alpha Checking", budget: "100.5" },
                    { account: "Beta Savings", budget: 200 },
                  ],
                },
              ],
              joins: [
                {
                  inputId: "budget",
                  resultColumn: "account_name",
                  inputColumn: "account",
                },
              ],
            },
          },
        },
      },
      {
        operationId: "createSavedAnalysis",
        method: "POST",
        path: "/api/analysis/saved",
        body: {
          name: "Bad field",
          workspace: "budgeting",
          querySpec: {
            mode: "visual",
            plan: { datasetId: "transactions", fields: ["nope"] },
          },
        },
      },
      {
        operationId: "createSavedAnalysis",
        method: "POST",
        path: "/api/analysis/saved",
        body: {
          name: "Bad workspace",
          workspace: "personal",
          querySpec: {
            mode: "visual",
            plan: { datasetId: "transactions", fields: ["transaction_id"] },
          },
        },
      },
      {
        operationId: "createSavedAnalysis",
        method: "POST",
        path: "/api/analysis/saved",
        body: {
          name: "Bad formula id",
          workspace: "budgeting",
          querySpec: {
            mode: "visual",
            plan: { datasetId: "transactions", fields: ["transaction_id"] },
          },
          formulas: [
            {
              id: "1bad",
              scope: "row",
              expression: "1",
              resultType: "decimal",
            },
          ],
        },
      },
      {
        operationId: "createSavedAnalysis",
        method: "POST",
        path: "/api/analysis/saved",
        body: {
          name: "Bad scenario join",
          workspace: "budgeting",
          querySpec: {
            mode: "visual",
            plan: { datasetId: "accounts", fields: ["account_name"] },
          },
          parameters: {
            scenarioModel: {
              attachments: [
                {
                  id: "budget",
                  fileName: "budget.csv",
                  importedAt: "2026-05-01T10:00:00.000Z",
                  sha256:
                    "a1b2c3d4e5f6a1b2c3d4e5f6a1b2c3d4e5f6a1b2c3d4e5f6a1b2c3d4e5f6a1b2",
                  columns: [
                    { id: "account", label: "Account", type: "string" },
                  ],
                  rows: [{ account: "Alpha" }],
                },
              ],
              joins: [
                {
                  inputId: "budget",
                  resultColumn: "missing_column",
                  inputColumn: "account",
                },
              ],
            },
          },
        },
      },
      {
        operationId: "createSavedAnalysis",
        method: "POST",
        path: "/api/analysis/saved",
        body: {
          name: "x".repeat(201),
          workspace: "budgeting",
          querySpec: {
            mode: "visual",
            plan: { datasetId: "transactions", fields: ["transaction_id"] },
          },
        },
      },
      {
        operationId: "createSavedAnalysis",
        method: "POST",
        path: "/api/analysis/saved",
        body: {
          name: "Bad formula result type",
          workspace: "budgeting",
          querySpec: {
            mode: "visual",
            plan: { datasetId: "transactions", fields: ["transaction_id"] },
          },
          formulas: [
            {
              id: "pct",
              scope: "row",
              expression: "1",
              resultType: "percentage",
            },
          ],
        },
      },
      {
        operationId: "createSavedAnalysis",
        method: "POST",
        path: "/api/analysis/saved",
        body: {
          name: "Bad formula unit",
          workspace: "budgeting",
          querySpec: {
            mode: "visual",
            plan: { datasetId: "transactions", fields: ["transaction_id"] },
          },
          formulas: [
            {
              id: "pct",
              scope: "row",
              expression: "1",
              resultType: "integer",
              unit: {
                kind: "money",
                currency: "EUR",
                currencyColumn: "currency",
              },
            },
          ],
        },
      },
      {
        operationId: "createSavedAnalysis",
        method: "POST",
        path: "/api/analysis/saved",
        body: {
          name: "Bad assumption default",
          workspace: "budgeting",
          querySpec: {
            mode: "visual",
            plan: { datasetId: "transactions", fields: ["transaction_id"] },
          },
          assumptions: [
            {
              id: "rate",
              label: "Rate",
              type: "date",
              defaultValue: "not-a-date",
              editable: true,
              source: "user",
            },
          ],
        },
      },
      {
        operationId: "createSavedAnalysis",
        method: "POST",
        path: "/api/analysis/saved",
        body: {
          name: "Empty formula label",
          workspace: "budgeting",
          querySpec: {
            mode: "visual",
            plan: { datasetId: "transactions", fields: ["transaction_id"] },
          },
          formulas: [
            {
              id: "pct",
              scope: "row",
              expression: "1",
              resultType: "decimal",
              label: "",
            },
          ],
        },
      },
      {
        operationId: "createSavedAnalysis",
        method: "POST",
        path: "/api/analysis/saved",
        body: {
          name: "Bad query mode",
          workspace: "budgeting",
          querySpec: {
            mode: "mdx",
            plan: { datasetId: "transactions", fields: ["transaction_id"] },
          },
        },
      },
      {
        operationId: "createSavedAnalysis",
        method: "POST",
        path: "/api/analysis/saved",
        body: {
          name: "Bad formula rounding",
          workspace: "budgeting",
          querySpec: {
            mode: "visual",
            plan: { datasetId: "transactions", fields: ["transaction_id"] },
          },
          formulas: [
            {
              id: "pct",
              scope: "row",
              expression: "1",
              resultType: "decimal",
              rounding: { mode: "half-even", scale: 13 },
            },
          ],
        },
      },
      {
        operationId: "createSavedAnalysis",
        method: "POST",
        path: "/api/analysis/saved",
        body: {
          name: "Custom SQL without datasets",
          workspace: "budgeting",
          querySpec: {
            mode: "sql",
            sql: "SELECT 1 AS one",
            datasetIds: [],
            columns: [{ id: "one", type: "integer" }],
          },
        },
      },
      {
        operationId: "listSavedAnalyses",
        method: "GET",
        path: "/api/analysis/saved",
      },
      {
        operationId: "updateSavedAnalysis",
        method: "PUT",
        path: "/api/analysis/saved/legacy-one",
        body: {
          name: "Legacy scan renamed",
          expectedVersion: 2,
          querySpec: {
            mode: "visual",
            plan: {
              datasetId: "holdings",
              fields: ["event_date"],
              groups: ["event_date"],
              measures: ["count"],
            },
          },
        },
      },
      {
        operationId: "updateSavedAnalysis",
        method: "PUT",
        path: "/api/analysis/saved/legacy-one",
        body: {
          expectedVersion: 2,
          querySpec: {
            mode: "visual",
            plan: { datasetId: "transactions", fields: ["transaction_id"] },
          },
        },
      },
      {
        operationId: "updateSavedAnalysis",
        method: "PUT",
        path: "/api/analysis/saved/missing-one",
        body: {
          querySpec: {
            mode: "visual",
            plan: { datasetId: "transactions", fields: ["transaction_id"] },
          },
        },
      },
      {
        operationId: "listSavedAnalysisVersions",
        method: "GET",
        path: "/api/analysis/saved/legacy-one/versions",
      },
      {
        operationId: "restoreSavedAnalysisVersion",
        method: "POST",
        path: "/api/analysis/saved/legacy-one/restore",
        body: { version: 2, expectedVersion: 3 },
      },
      {
        operationId: "restoreSavedAnalysisVersion",
        method: "POST",
        path: "/api/analysis/saved/legacy-one/restore",
        body: { version: 1, expectedVersion: 4 },
      },
      {
        operationId: "restoreSavedAnalysisVersion",
        method: "POST",
        path: "/api/analysis/saved/legacy-one/restore",
        body: { version: 99, expectedVersion: 4 },
      },
      {
        operationId: "restoreSavedAnalysisVersion",
        method: "POST",
        path: "/api/analysis/saved/missing-one/restore",
        body: { version: 1, expectedVersion: 1 },
      },
      {
        operationId: "listSavedAnalyses",
        method: "GET",
        path: "/api/analysis/saved",
      },
    ],
  },
  analysisSaved: {
    router: { module: "analysis.ts", mountPath: "/api/analysis" },
    // The P23 saved-analysis reads and the delete: the list over the current-version
    // join with its last successful run, the 404s, the version history (with a legacy
    // version whose state is NULL) and the idempotent delete. The create, update,
    // restore and run routes stay on Bun until the definition contract sub-phase.
    seed: [
      `INSERT INTO saved_analyses (id, definition_id, name, workspace, current_version, refresh_mode,
         parameters_json, charts_json, source_references_json, refresh_status, last_successful_run_id,
         last_error_json, created_at, updated_at) VALUES
      ('sa-one', 'analysis:one', 'Monthly spending', 'budgeting', 2, 'live',
         vision_jsonb('{"currency": "EUR", "formulaModel": {"formulas": [], "assumptions": [], "assumptionValues": {}}}'),
         vision_jsonb('[]'), vision_jsonb('[]'), 'succeeded', NULL, NULL, '${SEED_TIME}', '2026-05-02T08:00:00.000000Z'),
      ('sa-two', 'analysis:two', 'Broker drift', 'portfolio', 1, 'frozen',
         vision_jsonb('{"currency": "USD"}'), vision_jsonb('[{"kind": "line"}]'), vision_jsonb('[]'),
         'failed', NULL, vision_jsonb('{"code": "execution-failed", "message": "sandbox timeout"}'),
         '${SEED_TIME}', '2026-06-03T08:00:00.000000Z'),
      ('sa-three', 'analysis:three', 'FX scan', 'cross-workspace', 2, 'live',
         vision_jsonb('{"currency": "EUR", "scenarioModel": {"attachments": [], "joins": []}}'),
         vision_jsonb('[]'), vision_jsonb('[{"kind": "dossier", "id": "d1"}]'),
         'succeeded', NULL, NULL, '${SEED_TIME}', '2026-07-04T08:00:00.000000Z')`,

      `INSERT INTO saved_analysis_definition_versions (saved_analysis_id, version, definition_json, created_at, state_json) VALUES
      ('sa-one', 1, vision_jsonb('{"contractVersion": 1, "definitionId": "analysis:one", "definitionVersion": 1, "name": "Monthly spending", "workspace": "budgeting"}'),
         '${SEED_TIME}', NULL),
      ('sa-one', 2, vision_jsonb('{"contractVersion": 1, "definitionId": "analysis:one", "definitionVersion": 2, "name": "Monthly spending", "workspace": "budgeting"}'),
         '2026-05-02T08:00:00.000000Z',
         vision_jsonb('{"parameters": {"currency": "EUR"}, "charts": [], "sourceReferences": [], "refreshMode": "live"}')),
      ('sa-two', 1, vision_jsonb('{"contractVersion": 1, "definitionId": "analysis:two", "definitionVersion": 1, "name": "Broker drift", "workspace": "portfolio"}'),
         '${SEED_TIME}',
         vision_jsonb('{"parameters": {"currency": "USD"}, "charts": [{"kind": "line"}], "sourceReferences": [], "refreshMode": "frozen"}')),
      ('sa-three', 1, vision_jsonb('{"contractVersion": 1, "definitionId": "analysis:three", "definitionVersion": 1, "name": "FX scan", "workspace": "cross-workspace"}'),
         '${SEED_TIME}', NULL),
      ('sa-three', 2, vision_jsonb('{"contractVersion": 1, "definitionId": "analysis:three", "definitionVersion": 2, "name": "FX scan", "workspace": "cross-workspace"}'),
         '2026-07-04T08:00:00.000000Z',
         vision_jsonb('{"parameters": {"currency": "EUR"}, "charts": [], "sourceReferences": [{"kind": "dossier", "id": "d1"}], "refreshMode": "live"}'))`,

      `INSERT INTO saved_analysis_runs (id, saved_analysis_id, definition_version, status, parameters_json,
         result_json, error_json, started_at, completed_at, created_at) VALUES
      ('run-one', 'sa-three', 2, 'completed', vision_jsonb('{"currency": "EUR"}'),
         vision_jsonb('{"rows": [], "columns": [], "complete": true}'), NULL, '${SEED_TIME}', '${SEED_TIME}', '${SEED_TIME}')`,

      `UPDATE saved_analyses SET last_successful_run_id = 'run-one' WHERE id = 'sa-three'`,
    ],
    steps: [
      {
        operationId: "listSavedAnalyses",
        method: "GET",
        path: "/api/analysis/saved",
      },
      {
        operationId: "listSavedAnalyses",
        method: "GET",
        path: "/api/analysis/saved?workspace=budgeting",
      },
      {
        operationId: "listSavedAnalyses",
        method: "GET",
        path: "/api/analysis/saved?workspace=",
      },
      {
        operationId: "listSavedAnalyses",
        method: "GET",
        path: "/api/analysis/saved?workspace=research",
      },
      {
        operationId: "listSavedAnalyses",
        method: "GET",
        path: "/api/analysis/saved?workspace=bogus",
      },
      {
        operationId: "listSavedAnalyses",
        method: "GET",
        path: "/api/analysis/saved?workspace=budgeting&workspace=portfolio",
      },
      {
        operationId: "getSavedAnalysis",
        method: "GET",
        path: "/api/analysis/saved/sa-one",
      },
      {
        operationId: "getSavedAnalysis",
        method: "GET",
        path: "/api/analysis/saved/missing",
      },
      {
        operationId: "listSavedAnalysisVersions",
        method: "GET",
        path: "/api/analysis/saved/sa-three/versions",
      },
      {
        operationId: "listSavedAnalysisVersions",
        method: "GET",
        path: "/api/analysis/saved/missing/versions",
      },
      {
        operationId: "deleteSavedAnalysis",
        method: "DELETE",
        path: "/api/analysis/saved/sa-two",
      },
      {
        operationId: "deleteSavedAnalysis",
        method: "DELETE",
        path: "/api/analysis/saved/sa-two",
      },
      {
        operationId: "listSavedAnalyses",
        method: "GET",
        path: "/api/analysis/saved",
      },
    ],
  },
  analysisExecution: {
    router: { module: "analysis.ts", mountPath: "/api/analysis" },
    // The P23 execution routes over the base datasets: the SQL and visual
    // modes of `/execute` (the executor's checks, the sandbox run, the page
    // window and the workbench/formula pipeline over its result), the
    // read-only rejections, `/drill` with its rebuilt plan, `/pivot` with its
    // subtotal levels, `/saved/:id/run` (the seeded definition executed, its
    // run row and stored result echoed back) and `/cancel` of a request that
    // is not running. Records for the executor port: the corpus is committed
    // once its replay exists, as `everyCorpusIsReplayed` requires.
    now: SEED_TIME,
    seed: [
      `INSERT INTO accounts (id, name, currency, type) VALUES (1, 'Checking', 'EUR', 'checking')`,
      `INSERT INTO recipients (id, name, normalized_name) VALUES (1, 'Grocer', 'grocer')`,
      `INSERT INTO transactions (id, date, amount, currency, recipient_id, account_id, memo) VALUES
(1, '2024-01-15', vision_numeric('100.5', 18, 4), 'EUR', 1, 1, 'groceries'),
(2, '2024-02-20', vision_numeric('-3.25', 18, 4), 'EUR', 1, 1, 'refund'),
(3, '2024-03-10', vision_numeric('7', 18, 4), 'USD', 1, 1, NULL)`,
      `INSERT INTO saved_analyses (id, definition_id, name, workspace, current_version, refresh_mode, parameters_json, charts_json, source_references_json, refresh_status, last_successful_run_id, last_error_json, created_at, updated_at) VALUES
('afb08242-255a-420f-a383-b69d512d48cd', 'analysis:72e220cd-b323-4143-8287-c4e1238b7174', 'Monthly spending', 'budgeting', 1, 'live', vision_jsonb('{"currency":"USD","formulaModel":{"formulas":[],"assumptions":[],"assumptionValues":{}},"scenarioModel":{"joins":[],"attachments":[]}}'), vision_jsonb('[{"kind":"line"}]'), vision_jsonb('[]'), 'never-run', NULL, NULL, '2025-03-01T09:00:00.000000Z', '2025-03-01T09:00:00.000000Z')`,
      `INSERT INTO saved_analysis_definition_versions (saved_analysis_id, version, definition_json, created_at, state_json) VALUES
('afb08242-255a-420f-a383-b69d512d48cd', 1, vision_jsonb('{"name":"Monthly spending","source":{"kind":"visual-plan","joins":[{"type":"left","pathId":"transactions.account","datasetId":"accounts"}],"limit":50,"select":[{"id":"month","source":{"kind":"field","columnId":"month","datasetId":"transactions"}},{"id":"currency","source":{"kind":"field","columnId":"currency","datasetId":"transactions"}},{"id":"sum_amount","source":{"kind":"metric","calculationId":"sum_amount"}}],"filters":[{"left":{"kind":"field","columnId":"currency","datasetId":"transactions"},"right":{"kind":"literal","value":"EUR"},"operator":"eq"}],"groupBy":["month","currency"],"orderBy":[{"outputId":"sum_amount","direction":"desc"}],"datasetId":"transactions","planVersion":1,"generatedSql":"SELECT date_trunc(''month'', analysis_base.transaction_date) AS \\"month\\", analysis_base.currency AS \\"currency\\", dec_sum(amount) AS \\"sum_amount\\"\\nFROM vision_analysis.transactions_v2 AS analysis_base LEFT JOIN vision_analysis.accounts_v1 AS analysis_account ON analysis_account.account_id = analysis_base.account_id\\nWHERE analysis_base.currency = $1\\nGROUP BY date_trunc(''month'', analysis_base.transaction_date), analysis_base.currency\\nORDER BY dec_key(dec_sum(amount)) DESC NULLS FIRST"},"datasets":[{"id":"transactions","schemaVersion":1,"requiredColumns":[],"authorizationScope":"local-user-database"},{"id":"accounts","schemaVersion":1,"requiredColumns":[],"authorizationScope":"local-user-database"}],"reporting":{"dateToParameterId":"date_to","currencyParameterId":"currency","dateFromParameterId":"date_from","timezoneParameterId":"timezone"},"workspace":"budgeting","parameters":[{"id":"currency","type":"currency","label":"Reporting currency","required":true,"sensitive":false,"defaultValue":"USD"},{"id":"timezone","type":"string","label":"Reporting timezone","required":true,"sensitive":false,"defaultValue":"Europe/Brussels"},{"id":"date_from","type":"date","label":"From","required":true,"sensitive":false,"defaultValue":"2000-01-01"},{"id":"date_to","type":"date","label":"To","required":true,"sensitive":false,"defaultValue":"2026-05-31"}],"assumptions":[],"calculations":[{"id":"sum_amount","kind":"metric","unit":{"kind":"money","currency":"EUR"},"label":"Net amount","expression":"sum_amount","resultType":"decimal","dependencies":[],"metricVersion":"analysis-catalog-v1","languageVersion":"analysis-sql-v1"}],"definitionId":"analysis:72e220cd-b323-4143-8287-c4e1238b7174","presentations":[],"expectedResult":{"columns":[{"id":"month","type":"date","label":"Month","nullable":true},{"id":"currency","type":"currency","label":"Currency","nullable":true},{"id":"sum_amount","type":"decimal","unit":{"kind":"money","currency":"EUR"},"label":"Net amount","nullable":false,"calculationId":"sum_amount","calculationVersion":"analysis-catalog-v1"}]},"contractVersion":1,"definitionVersion":1}'), '2025-03-01T09:00:00.000000Z', vision_jsonb('{"charts":[{"kind":"line"}],"parameters":{"currency":"USD","formulaModel":{"formulas":[],"assumptions":[],"assumptionValues":{}},"scenarioModel":{"joins":[],"attachments":[]}},"refreshMode":"live","sourceReferences":[]}'))`,
      `INSERT INTO exchange_rates (currency_code, rate_to_eur, rate_date, is_latest, fetched_at, updated_at) VALUES
('USD', vision_numeric('0.92', 20, 10), '2024-06-01', 0, '${SEED_TIME}', '${SEED_TIME}'),
('USD', vision_numeric('0.9123456789', 20, 10), '2099-01-02', 1, '${SEED_TIME}', '${SEED_TIME}')`,
      `INSERT INTO investments (id, name, symbol, asset_class, currency, current_price, is_active,
         created_at, updated_at) VALUES
(1, 'ACME Corp', 'ACME', 'stock', 'EUR', vision_numeric('150.50', 18, 6), 1, '${SEED_TIME}', '${SEED_TIME}'),
(2, 'USD Tech', 'USDT', 'stock', 'USD', vision_numeric('90', 18, 6), 1, '${SEED_TIME}', '${SEED_TIME}')`,
      `INSERT INTO portfolio_transactions (id, investment_id, type, date, amount, units, price_per_unit,
         fees, taxes, currency, created_at, updated_at) VALUES
(1, 1, 'buy', '2024-01-10', vision_numeric('1000', 18, 4), vision_numeric('10', 18, 8),
 vision_numeric('100', 18, 6), vision_numeric('1.5', 18, 4), vision_numeric('0', 18, 4), 'EUR',
 '${SEED_TIME}', '${SEED_TIME}'),
(2, 2, 'buy', '2024-02-01', vision_numeric('920', 18, 4), vision_numeric('10', 18, 8),
 vision_numeric('92', 18, 6), vision_numeric('0', 18, 4), vision_numeric('0', 18, 4), 'USD',
 '${SEED_TIME}', '${SEED_TIME}')`,
      `INSERT INTO portfolio_performance_snapshots (snapshot_date, currency, value, invested, gain_loss,
         return_pct, computed_at) VALUES
('2024-01-31', 'EUR', vision_numeric('1100', 18, 6), vision_numeric('1001.5', 18, 6),
 vision_numeric('98.5', 18, 6), vision_numeric('9.83', 10, 4), '${SEED_TIME}'),
('2024-02-29', 'EUR', vision_numeric('2100', 18, 6), vision_numeric('1921.5', 18, 6),
 vision_numeric('178.5', 18, 6), vision_numeric('9.29', 10, 4), '${SEED_TIME}')`,
    ],
    steps: [
      {
        operationId: "executeAnalysis",
        method: "POST",
        path: "/api/analysis/execute",
        body: {
          mode: "sql",
          requestId: "exec-0001",
          sql: "SELECT transaction_id, amount, currency FROM vision_analysis.transactions_v2",
          datasetIds: ["transactions"],
        },
      },
      {
        operationId: "executeAnalysis",
        method: "POST",
        path: "/api/analysis/execute",
        body: {
          mode: "sql",
          requestId: "exec-0002",
          sql: "SELECT transaction_id, amount FROM vision_analysis.transactions_v2 WHERE currency = $1 ORDER BY transaction_id",
          values: ["EUR"],
          datasetIds: ["transactions"],
          limit: 1,
        },
      },
      {
        operationId: "executeAnalysis",
        method: "POST",
        path: "/api/analysis/execute",
        body: {
          mode: "sql",
          requestId: "exec-0003",
          sql: "SELECT transaction_id, amount FROM vision_analysis.transactions_v2",
          datasetIds: ["transactions"],
          columns: [
            { id: "transaction_id", label: "Transaction", type: "integer" },
            { id: "amount", label: "Amount", type: "decimal", nullable: true },
          ],
          workbench: {
            steps: [
              {
                type: "calculate",
                formula: {
                  id: "doubled",
                  scope: "row",
                  expression: "row.amount * 2",
                },
                assumptions: {},
              },
            ],
          },
          formulaModel: {
            formulas: [
              { id: "total", scope: "summary", expression: "SUM(row.doubled)" },
            ],
            assumptions: [],
            assumptionValues: {},
          },
        },
      },
      {
        operationId: "executeAnalysis",
        method: "POST",
        path: "/api/analysis/execute",
        body: {
          mode: "sql",
          sql: "SELECT transaction_id FROM vision_analysis.transactions_v2",
          datasetIds: ["transactions"],
        },
      },
      {
        operationId: "executeAnalysis",
        method: "POST",
        path: "/api/analysis/execute",
        body: {
          mode: "sql",
          requestId: "exec-0004",
          sql: "SELECT transaction_id FROM vision_analysis.transactions_v2",
          datasetIds: ["transactions"],
          values: [["nested"]],
        },
      },
      {
        operationId: "executeAnalysis",
        method: "POST",
        path: "/api/analysis/execute",
        body: {
          mode: "sql",
          requestId: "exec-0005",
          sql: "UPDATE vision_analysis.transactions_v2 SET amount = '1'",
          datasetIds: ["transactions"],
        },
      },
      {
        operationId: "executeAnalysis",
        method: "POST",
        path: "/api/analysis/execute",
        body: {
          mode: "sql",
          requestId: "exec-0006",
          sql: "SELECT transaction_id, account_name FROM vision_analysis.transactions_v2 t JOIN vision_analysis.accounts_v1 a ON a.account_id = t.account_id",
          datasetIds: ["transactions"],
        },
      },
      {
        operationId: "executeAnalysis",
        method: "POST",
        path: "/api/analysis/execute",
        body: {
          mode: "sql",
          requestId: "exec-0007",
          sql: "SELECT transaction_id FROM sqlite_master",
          datasetIds: ["transactions"],
        },
      },
      {
        operationId: "executeAnalysis",
        method: "POST",
        path: "/api/analysis/execute",
        body: {
          mode: "sql",
          requestId: "exec-0008",
          sql: "SELECT transaction_id FROM vision_analysis.transactions_v2",
        },
      },
      {
        operationId: "executeAnalysis",
        method: "POST",
        path: "/api/analysis/execute",
        body: {
          mode: "sql",
          requestId: "exec-0009",
          sql: "SELECT transaction_id FROM vision_analysis.holding_events_v1",
          datasetIds: ["transactions"],
        },
      },
      {
        operationId: "executeAnalysis",
        method: "POST",
        path: "/api/analysis/execute",
        body: { mode: "sql" },
      },
      {
        operationId: "executeAnalysis",
        method: "POST",
        path: "/api/analysis/execute",
        body: {
          mode: "visual",
          plan: { datasetId: "transactions" },
          requestId: "exec-0010",
        },
      },
      {
        operationId: "executeAnalysis",
        method: "POST",
        path: "/api/analysis/execute",
        body: {
          mode: "visual",
          plan: {
            datasetId: "transactions",
            fields: ["month", "currency"],
            groups: ["month", "currency"],
            measures: ["sum_amount"],
          },
          requestId: "exec-0011",
        },
      },
      {
        operationId: "executeAnalysis",
        method: "POST",
        path: "/api/analysis/execute",
        body: {
          mode: "visual",
          plan: {
            datasetId: "transactions",
            fields: ["transaction_id", "amount"],
            filters: [{ fieldId: "currency", operator: "eq", value: "EUR" }],
            orderBy: [{ id: "amount", direction: "desc" }],
            limit: 2,
          },
          requestId: "exec-0012",
        },
      },
      {
        operationId: "executeAnalysis",
        method: "POST",
        path: "/api/analysis/execute",
        body: {
          mode: "visual",
          plan: {
            datasetId: "positions",
            fields: [
              "investment_name",
              "original_currency",
              "total_units",
              "current_value",
              "coverage",
            ],
          },
          requestId: "fin-00001",
        },
      },
      {
        operationId: "executeAnalysis",
        method: "POST",
        path: "/api/analysis/execute",
        body: {
          mode: "visual",
          plan: {
            datasetId: "positions",
            fields: ["investment_name"],
            groups: ["investment_name"],
            measures: ["sum_current_value", "count"],
          },
          requestId: "fin-00002",
        },
      },
      {
        operationId: "executeAnalysis",
        method: "POST",
        path: "/api/analysis/execute",
        body: {
          mode: "visual",
          plan: {
            datasetId: "fx-history",
            fields: ["date", "currency", "rate_to_eur"],
          },
          requestId: "fin-00003",
        },
      },
      {
        operationId: "executeAnalysis",
        method: "POST",
        path: "/api/analysis/execute",
        body: {
          mode: "visual",
          plan: {
            datasetId: "portfolio-history",
            fields: ["date", "value"],
          },
          requestId: "fin-00004",
        },
      },
      {
        operationId: "executeAnalysis",
        method: "POST",
        path: "/api/analysis/execute",
        body: {
          mode: "visual",
          plan: {
            datasetId: "positions",
            fields: ["investment_name"],
            from: "2024-01-01",
            to: "2024-12-31",
          },
          requestId: "fin-00005",
        },
      },
      {
        operationId: "executeAnalysis",
        method: "POST",
        path: "/api/analysis/execute",
        body: {
          mode: "visual",
          plan: {
            datasetId: "positions",
            fields: ["no_such_field"],
          },
          requestId: "fin-00006",
        },
      },
      {
        operationId: "executeAnalysis",
        method: "POST",
        path: "/api/analysis/execute",
        body: {
          mode: "visual",
          plan: {
            datasetId: "positions",
            fields: ["investment_name", "current_value"],
            measures: ["sum_current_value"],
          },
          requestId: "fin-00007",
        },
      },
      {
        operationId: "drillAnalysis",
        method: "POST",
        path: "/api/analysis/drill",
        body: {
          plan: {
            datasetId: "transactions",
            fields: ["month", "currency"],
            groups: ["month", "currency"],
            measures: ["sum_amount"],
          },
          row: { month: "2024-01-01", currency: "EUR" },
          requestId: "drill-0001",
        },
      },
      {
        operationId: "executeAnalysisPivot",
        method: "POST",
        path: "/api/analysis/pivot",
        body: {
          plan: {
            datasetId: "transactions",
            fields: ["month", "currency"],
            groups: ["month", "currency"],
            measures: ["sum_amount"],
          },
          config: {
            rows: ["month"],
            columns: ["currency"],
            values: ["sum_amount"],
          },
          requestId: "pivot-0001",
        },
      },
      {
        operationId: "executeAnalysisPivot",
        method: "POST",
        path: "/api/analysis/pivot",
        body: {
          plan: { datasetId: "no-such-dataset", fields: ["x"] },
          config: { rows: ["x"] },
        },
      },
      {
        operationId: "runSavedAnalysis",
        method: "POST",
        path: "/api/analysis/saved/afb08242-255a-420f-a383-b69d512d48cd/run",
      },
      {
        operationId: "runSavedAnalysis",
        method: "POST",
        path: "/api/analysis/saved/missing-analysis/run",
      },
      {
        operationId: "cancelAnalysis",
        method: "POST",
        path: "/api/analysis/cancel/not-running-id",
      },
      {
        operationId: "cancelAnalysis",
        method: "POST",
        path: "/api/analysis/cancel/short",
      },
    ],
  },
  analysisCatalog: {
    router: { module: "analysis.ts", mountPath: "/api/analysis" },
    // The P23 catalog read: the approved datasets, their fields, measures and
    // joins, plus the financial service datasets. The answer is static, so the
    // seed stays empty and the area needs no mutations corpus.
    seed: [],
    steps: [
      {
        operationId: "getAnalysisCatalog",
        method: "GET",
        path: "/api/analysis/catalog",
      },
    ],
  },
  watchlist: {
    router: { module: "watchlist.ts", mountPath: "/api/watchlist" },
    now: "2026-06-15T09:00:00.000Z",
    seed: [
      `INSERT INTO watchlist (id, name, symbol, asset_class, target_price, currency, notes,
         price_provider_id, added_price, created_at, updated_at) VALUES
        (1, 'ACME Corp', 'ACME', 'stock', vision_numeric('150.25', 18, 6), 'USD', 'grow to 200',
         'yahoo', vision_numeric('120.5', 18, 6),
         '2026-06-10T08:00:00.000000Z', '2026-06-10T08:00:00.000000Z'),
        (2, 'Crypto bet', 'BTC', 'crypto', vision_numeric('90000', 18, 6), 'EUR', NULL,
         NULL, NULL, '2026-06-11T08:00:00.000000Z', '2026-06-11T08:00:00.000000Z'),
        (3, 'Gold etf', NULL, 'etf', vision_numeric('55.5', 18, 6), 'EUR', 'hedge',
         'yahoo', NULL, '2026-06-12T08:00:00.000000Z', '2026-06-12T08:00:00.000000Z'),
        (4, 'Sofar fund', 'SF', 'stock', vision_numeric('12', 18, 6), 'EUR', NULL,
         NULL, NULL, '2026-06-13T08:00:00.000000Z', '2026-06-13T08:00:00.000000Z')`,
    ],
    steps: [
      { operationId: "getWatchlist", method: "GET", path: "/api/watchlist" },
      {
        operationId: "getWatchlist",
        method: "GET",
        path: "/api/watchlist?limit=2&offset=1",
      },
      {
        operationId: "getWatchlist",
        method: "GET",
        path: "/api/watchlist?asset_class=stock",
      },
      {
        operationId: "getWatchlist",
        method: "GET",
        path: "/api/watchlist?asset_class=etf&limit=5001",
      },
      {
        operationId: "getWatchlist",
        method: "GET",
        path: "/api/watchlist?limit=abc",
      },
      {
        operationId: "getWatchlist",
        method: "GET",
        path: "/api/watchlist?asset_class=stock&asset_class=etf",
      },
      {
        operationId: "addToWatchlist",
        method: "POST",
        path: "/api/watchlist",
        body: {
          name: "New pick",
          symbol: "NPK",
          asset_class: "stock",
          target_price: 42.5,
          currency: "usd",
          notes: "from the market page",
          price_provider_id: "yahoo",
          added_price: 40.25,
        },
      },
      {
        operationId: "addToWatchlist",
        method: "POST",
        path: "/api/watchlist",
        body: { name: "Bare", asset_class: "metals", target_price: "12.50" },
      },
      {
        operationId: "addToWatchlist",
        method: "POST",
        path: "/api/watchlist",
        body: { name: 123, asset_class: "crypto", target_price: 0.000001 },
      },
      {
        operationId: "addToWatchlist",
        method: "POST",
        path: "/api/watchlist",
        body: { asset_class: "stock", target_price: 5 },
      },
      {
        operationId: "addToWatchlist",
        method: "POST",
        path: "/api/watchlist",
        body: { name: "X", asset_class: "stock", target_price: 0 },
      },
      {
        operationId: "addToWatchlist",
        method: "POST",
        path: "/api/watchlist",
        body: { name: "X", asset_class: "stock", target_price: -2 },
      },
      {
        operationId: "addToWatchlist",
        method: "POST",
        path: "/api/watchlist",
        body: { name: "X", asset_class: "stock", target_price: "abc" },
      },
      {
        operationId: "addToWatchlist",
        method: "POST",
        path: "/api/watchlist",
        body: { name: "X", asset_class: "bond", target_price: 5 },
      },
      {
        operationId: "addToWatchlist",
        method: "POST",
        path: "/api/watchlist",
        body: {
          name: "X",
          asset_class: "stock",
          target_price: 5,
          currency: null,
        },
      },
      {
        operationId: "addToWatchlist",
        method: "POST",
        path: "/api/watchlist",
        body: {
          name: "X",
          asset_class: "stock",
          target_price: 5,
          currency: "xx",
        },
      },
      {
        operationId: "addToWatchlist",
        method: "POST",
        path: "/api/watchlist",
        body: {
          name: "   ",
          asset_class: "bond",
          target_price: -2,
          currency: "xx",
          symbol: "y".repeat(21),
        },
      },
      {
        operationId: "updateWatchlistItem",
        method: "PATCH",
        path: "/api/watchlist/1",
        body: { name: "ACME target up", target_price: 200.1234567 },
      },
      {
        operationId: "updateWatchlistItem",
        method: "PATCH",
        path: "/api/watchlist/1",
        body: { notes: null, symbol: null },
      },
      {
        operationId: "updateWatchlistItem",
        method: "PATCH",
        path: "/api/watchlist/1",
        body: {},
      },
      {
        operationId: "updateWatchlistItem",
        method: "PATCH",
        path: "/api/watchlist/1",
        body: { added_price: 3 },
      },
      {
        operationId: "updateWatchlistItem",
        method: "PATCH",
        path: "/api/watchlist/999",
        body: { name: "Missing" },
      },
      {
        operationId: "updateWatchlistItem",
        method: "PATCH",
        path: "/api/watchlist/abc",
        body: { name: "Bad id" },
      },
      {
        operationId: "deleteWatchlistItem",
        method: "DELETE",
        path: "/api/watchlist/2",
      },
      {
        operationId: "deleteWatchlistItem",
        method: "DELETE",
        path: "/api/watchlist/2",
      },
      {
        operationId: "getWatchlist",
        method: "GET",
        path: "/api/watchlist?limit=5000",
      },
    ],
  },
  market: {
    router: { module: "marketLookup.ts", mountPath: "/api/market" },
    // No table of its own: every answer comes from the stubbed provider calls.
    seed: [],
    // The quotes need the crumb chase, which the stubs cannot carry cookies through, so
    // every quote step records the degraded empty batch both sides answer; the search,
    // chart and news URLs carry the answers their shaping pins.
    now: "2026-06-15T09:00:00.000Z",
    fetch: {
      "https://query2.finance.yahoo.com/v1/finance/search?lang=en-US&region=US&quotesCount=8&newsCount=0&enableFuzzyQuery=false&quotesQueryId=tss_match_phrase_query&multiQuoteQueryId=multi_quote_single_token_query&newsQueryId=news_cie_vespa&enableCb=true&enableNavLinks=true&enableEnhancedTrivialQuery=true&q=app":
        {
          status: 200,
          body: JSON.stringify({
            quotes: [
              {
                symbol: "AAPL",
                shortname: "Apple Inc.",
                quoteType: "EQUITY",
                exchDisp: "NasdaqGS",
              },
              { shortname: "no symbol entry" },
              {
                symbol: "MSFT",
                longname: "Microsoft",
                quoteType: 42,
                exchange: "XNAS",
              },
            ],
            news: [],
          }),
        },
      "https://query2.finance.yahoo.com/v8/finance/chart/AAPL?useYfid=true&interval=1d&includePrePost=false&events=div%7Csplit%7Cearn&lang=en-US&period1=1778803200&period2=1781514000":
        {
          status: 200,
          body: JSON.stringify({
            chart: {
              result: [
                {
                  meta: { symbol: "AAPL", currency: "USD" },
                  timestamp: [1781433600, 1781520000, 1781606400],
                  indicators: {
                    quote: [
                      {
                        close: [150.5, null, 152.75],
                        high: [151, 153, 154],
                        low: [149, 150.5, 152],
                        open: [150, 152, 153],
                        volume: [1000, 2000, 3000],
                      },
                    ],
                  },
                },
              ],
              error: null,
            },
          }),
        },
      "https://query2.finance.yahoo.com/v8/finance/chart/AAPL?useYfid=true&interval=1wk&includePrePost=false&events=div%7Csplit%7Cearn&lang=en-US&period1=1623715200&period2=1781514000":
        {
          status: 200,
          body: JSON.stringify({
            chart: {
              result: [
                {
                  meta: { symbol: "AAPL" },
                  timestamp: [1623715200],
                  indicators: {
                    quote: [
                      {
                        close: [130.2],
                        high: [131],
                        low: [129],
                        open: [130],
                        volume: [10],
                      },
                    ],
                  },
                },
              ],
              error: null,
            },
          }),
        },
      ...Object.fromEntries(
        [
          ["AAPL", 3],
          ["AAPL", 20],
          ["SPY", 20],
          ["QQQ", 20],
          ["DIA", 20],
        ].map(([symbol, newsCount]) => [
          `https://query2.finance.yahoo.com/v1/finance/search?lang=en-US&region=US&quotesCount=0&newsCount=${newsCount}&enableFuzzyQuery=false&quotesQueryId=tss_match_phrase_query&multiQuoteQueryId=multi_quote_single_token_query&newsQueryId=news_cie_vespa&enableCb=true&enableNavLinks=true&enableEnhancedTrivialQuery=true&q=${symbol}`,
          {
            status: 200,
            body: JSON.stringify({
              quotes: [],
              news:
                symbol === "AAPL"
                  ? newsCount === 3
                    ? [
                        {
                          title: "Apple announces thing",
                          link: "https://finance.yahoo.com/apple",
                          publisher: "Reuters",
                          providerPublishTime: 1781433600,
                          thumbnail: {
                            resolutions: [
                              { url: "https://img.yahoo.com/small.png" },
                              { url: "http://img.yahoo.com/insecure.jpg" },
                            ],
                          },
                        },
                        {
                          title: "Apple announces thing",
                          publisher: "AP",
                          providerPublishTime: 0,
                        },
                        {
                          title: "Older apple note",
                          link: null,
                          publisher: "Bloomberg",
                          providerPublishTime: "not-a-date",
                        },
                      ]
                    : [
                        {
                          title: "Apple count fallback",
                          publisher: "Reuters",
                          providerPublishTime: 1781433600,
                          thumbnail: { resolutions: [] },
                        },
                      ]
                  : symbol === "SPY"
                    ? [
                        {
                          title: "Index rally",
                          publisher: "WSJ",
                          providerPublishTime: 1781347200,
                          thumbnail: {
                            resolutions: [{ url: "//cdn.yahoo.com/spy.png" }],
                          },
                        },
                        {
                          title: "Index rally",
                          publisher: "AP",
                          providerPublishTime: 1781257200,
                          thumbnail: { resolutions: [{ url: "ftp://nope" }] },
                        },
                      ]
                    : symbol === "QQQ"
                      ? [
                          {
                            title: "QQQ earnings",
                            publisher: "Bloomberg",
                            providerPublishTime: 1781520000,
                          },
                        ]
                      : [],
            }),
          },
        ]),
      ),
    },
    steps: [
      {
        operationId: "marketSearch",
        method: "GET",
        path: "/api/market/search?q=app",
      },
      {
        operationId: "marketSearch",
        method: "GET",
        path: "/api/market/search",
      },
      {
        operationId: "marketSearch",
        method: "GET",
        path: "/api/market/search?q=",
      },
      {
        operationId: "marketSearch",
        method: "GET",
        path: "/api/market/search?q=a&q=b",
      },
      {
        operationId: "marketQuote",
        method: "GET",
        path: "/api/market/quote?symbols=AAPL,MSFT",
      },
      { operationId: "marketQuote", method: "GET", path: "/api/market/quote" },
      {
        operationId: "marketQuote",
        method: "GET",
        path: "/api/market/quote?symbols=",
      },
      {
        operationId: "marketQuote",
        method: "GET",
        path: "/api/market/quote?symbols= AAPL , MSFT ,&detail=basic",
      },
      {
        operationId: "marketQuote",
        method: "GET",
        path: "/api/market/quote?symbols=AAPL&symbols=MSFT",
      },
      {
        operationId: "marketQuote",
        method: "GET",
        path: "/api/market/quote?symbols=AAPL&detail=a&detail=b",
      },
      {
        operationId: "marketChart",
        method: "GET",
        path: "/api/market/chart?symbol=AAPL&range=1mo&interval=1d",
      },
      {
        operationId: "marketChart",
        method: "GET",
        path: "/api/market/chart?symbol=AAPL&range=5y&interval=1wk",
      },
      { operationId: "marketChart", method: "GET", path: "/api/market/chart" },
      {
        operationId: "marketChart",
        method: "GET",
        path: "/api/market/chart?symbol=AAPL&interval=2h",
      },
      {
        operationId: "marketChart",
        method: "GET",
        path: "/api/market/chart?symbol=AAPL&range=whatever",
      },
      {
        operationId: "marketNews",
        method: "GET",
        path: "/api/market/news?symbols=AAPL&count=3",
      },
      { operationId: "marketNews", method: "GET", path: "/api/market/news" },
      {
        operationId: "marketNews",
        method: "GET",
        path: "/api/market/news?symbols=AAPL&count=abc",
      },
      {
        operationId: "marketNews",
        method: "GET",
        path: "/api/market/news?symbols=AAPL&count=0",
      },
      {
        operationId: "marketNews",
        method: "GET",
        path: "/api/market/news?symbols=AAPL&count=1&count=2",
      },
    ],
  },
  providerKeys: {
    router: { module: "research.ts", mountPath: "/api/research" },
    // Only the provider-key routes of the research router: no outbound provider call and
    // no timestamp in an answer, so no clock and no fetch stub.
    seed: [],
    steps: [
      {
        operationId: "researchListProviderKeys",
        method: "GET",
        path: "/api/research/provider-keys",
      },
      {
        operationId: "researchSetProviderKey",
        method: "PUT",
        path: "/api/research/provider-keys/twelve_data",
        body: { api_key: "  abcd1234  " },
      },
      {
        operationId: "researchListProviderKeys",
        method: "GET",
        path: "/api/research/provider-keys",
      },
      {
        operationId: "researchSetProviderKey",
        method: "PUT",
        path: "/api/research/provider-keys/yahoo",
        body: { api_key: "x" },
      },
      {
        operationId: "researchSetProviderKey",
        method: "PUT",
        path: "/api/research/provider-keys/finnhub",
        body: { api_key: "   " },
      },
      {
        operationId: "researchSetProviderKey",
        method: "PUT",
        path: "/api/research/provider-keys/finnhub",
        body: {},
      },
      {
        operationId: "researchSetProviderKey",
        method: "PUT",
        path: "/api/research/provider-keys/finnhub",
        body: { api_key: null },
      },
      {
        operationId: "researchSetProviderKey",
        method: "PUT",
        path: "/api/research/provider-keys/finnhub",
        body: { api_key: 42 },
      },
      {
        operationId: "researchClearProviderKey",
        method: "DELETE",
        path: "/api/research/provider-keys/twelve_data",
      },
      {
        operationId: "researchListProviderKeys",
        method: "GET",
        path: "/api/research/provider-keys",
      },
      {
        operationId: "researchClearProviderKey",
        method: "DELETE",
        path: "/api/research/provider-keys/twelve_data",
      },
      {
        operationId: "researchClearProviderKey",
        method: "DELETE",
        path: "/api/research/provider-keys/not_a_provider",
      },
    ],
  },
  researchDossiers: {
    router: {
      module: "researchDossiers.ts",
      mountPath: "/api/research-dossiers",
    },
    now: "2026-06-15T09:00:00.000Z",
    seed: [
      `INSERT INTO categories (id, general, detail, path_name, name, legacy_compatible, is_active, created_at, updated_at) VALUES
        (1, 'FOOD', 'GROCERIES', 'FOOD:GROCERIES', 'Food: Groceries', 0, 1, '${SEED_TIME}', '${SEED_TIME}')`,
      `INSERT INTO investments (id, name, symbol, asset_class, currency, current_price, is_active,
         price_provider, created_at, updated_at) VALUES
        (1, 'ACME Corp', 'ACME', 'stock', 'USD', vision_numeric('150.5', 18, 6), 1, 'manual',
         '${SEED_TIME}', '${SEED_TIME}')`,
      `INSERT INTO saved_analyses (id, definition_id, name, workspace, created_at, updated_at) VALUES
        ('sa-1', 'def-1', 'My analysis', 'research', '${SEED_TIME}', '${SEED_TIME}')`,
      `INSERT INTO ai_research_documents (id, title, source_name, media_type, content_sha256, version,
         extraction_status, created_at, updated_at) VALUES
        ('11111111-1111-4111-8111-111111111111', 'Annual report', 'manual.pdf', 'application/pdf',
         'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa', 2, 'ready', '${SEED_TIME}', '${SEED_TIME}')`,
      `INSERT INTO ai_research_passages (id, document_id, ordinal, content, created_at) VALUES
        ('22222222-2222-4222-8222-222222222222', '11111111-1111-4111-8111-111111111111', 0,
         'the passage', '${SEED_TIME}'),
        ('22222222-2222-4222-8222-222222222223', '11111111-1111-4111-8111-111111111111', 1,
         'the second passage', '${SEED_TIME}')`,
      // Two seeded dossiers: one with a live category link and one unavailable investment
      // link (its live target never existed), the second with two versions for the restore.
      `INSERT INTO research_dossiers (id, version, workspace, title, content_json, created_at, updated_at) VALUES
        ('44444444-4444-4444-8444-444444444444', 1, 'research', 'Seeded dossier',
         vision_jsonb('{"title":"Seeded dossier","workspace":"research","question":"Why ACME?","userThesis":"grows with index","assumptions":["markets rise"],"openQuestions":[],"conclusion":"","reviewDate":null,"evidence":[],"links":{"categoryIds":[1],"investmentIds":[],"savedAnalysisIds":["sa-1"]}}'), '2026-06-01T08:00:00.000000Z', '2026-06-01T08:00:00.000000Z'),
        ('55555555-5555-4555-8555-555555555555', 2, 'portfolio', 'Second dossier',
         vision_jsonb('{"title":"Seeded dossier v1","workspace":"research","question":"Why ACME?","userThesis":"","assumptions":[],"openQuestions":[],"conclusion":"","reviewDate":"2026-01-15","evidence":[],"links":{"categoryIds":[],"investmentIds":[],"savedAnalysisIds":[]}}'), '2026-06-02T08:00:00.000000Z', '2026-06-03T08:00:00.000000Z')`,
      `INSERT INTO research_dossier_versions (dossier_id, version, snapshot_json, created_at) VALUES
        ('44444444-4444-4444-8444-444444444444', 1, vision_jsonb('{"title":"Seeded dossier","workspace":"research","question":"Why ACME?","userThesis":"grows with index","assumptions":["markets rise"],"openQuestions":[],"conclusion":"","reviewDate":null,"evidence":[],"links":{"categoryIds":[1],"investmentIds":[],"savedAnalysisIds":["sa-1"]}}'), '2026-06-01T08:00:00.000000Z'),
        ('55555555-5555-4555-8555-555555555555', 1, vision_jsonb('{"title":"Seeded dossier v1","workspace":"research","question":"Why ACME?","userThesis":"","assumptions":[],"openQuestions":[],"conclusion":"","reviewDate":"2026-01-15","evidence":[],"links":{"categoryIds":[],"investmentIds":[],"savedAnalysisIds":[]}}'), '2026-06-02T08:00:00.000000Z'),
        ('55555555-5555-4555-8555-555555555555', 2, vision_jsonb('{"title":"Seeded dossier","workspace":"research","question":"Why ACME?","userThesis":"grows with index","assumptions":["markets rise"],"openQuestions":[],"conclusion":"","reviewDate":null,"evidence":[],"links":{"categoryIds":[1],"investmentIds":[],"savedAnalysisIds":["sa-1"]}}'), '2026-06-03T08:00:00.000000Z')`,
      `INSERT INTO research_dossier_links (dossier_id, link_type, ordinal, historical_id,
         label_snapshot, category_id) VALUES
        ('44444444-4444-4444-8444-444444444444', 'category', 0, '1', 'Food: Groceries', 1)`,
      `INSERT INTO research_dossier_links (dossier_id, link_type, ordinal, historical_id,
         label_snapshot) VALUES
        ('44444444-4444-4444-8444-444444444444', 'investment', 0, '9', 'Old fund')`,
    ],
    steps: [
      {
        operationId: "listResearchDossiers",
        method: "GET",
        path: "/api/research-dossiers",
      },
      {
        operationId: "listResearchDossiers",
        method: "GET",
        path: "/api/research-dossiers?limit=1",
      },
      {
        operationId: "listResearchDossiers",
        method: "GET",
        path: "/api/research-dossiers?limit=abc",
      },
      {
        operationId: "listResearchDossiers",
        method: "GET",
        path: "/api/research-dossiers?limit=0",
      },
      {
        operationId: "listResearchDossiers",
        method: "GET",
        path: "/api/research-dossiers?limit=501&offset=1.5",
      },
      {
        operationId: "exportResearchDossiers",
        method: "GET",
        path: "/api/research-dossiers/export",
      },
      {
        operationId: "getResearchDossier",
        method: "GET",
        path: "/api/research-dossiers/44444444-4444-4444-8444-444444444444",
      },
      {
        operationId: "listResearchDossierVersions",
        method: "GET",
        path: "/api/research-dossiers/44444444-4444-4444-8444-444444444444/versions",
      },
      {
        operationId: "listResearchDossierVersions",
        method: "GET",
        path: "/api/research-dossiers/55555555-5555-4555-8555-555555555555/versions",
      },
      {
        operationId: "getResearchDossier",
        method: "GET",
        path: "/api/research-dossiers/not-a-uuid",
      },
      {
        operationId: "getResearchDossier",
        method: "GET",
        path: "/api/research-dossiers/33333333-3333-4333-8333-333333333333",
      },
      {
        operationId: "createResearchDossier",
        method: "POST",
        path: "/api/research-dossiers",
        body: { title: "  Trimmed  ", question: "Why?", workspace: "research" },
      },
      {
        operationId: "createResearchDossier",
        method: "POST",
        path: "/api/research-dossiers",
        body: {
          title: "With evidence",
          question: "Why?",
          workspace: "research",
          reviewDate: "2026-01-15",
          userThesis: "thesis text",
          assumptions: ["a1", "a2"],
          openQuestions: ["q1"],
          conclusion: "done",
          evidence: [
            {
              stance: "support",
              origin: "user",
              claim: "Revenue grew",
              notes: "from the annual report",
              source: {
                title: "Annual report citation",
                reference: "page 12",
                sourceDate: "2026-01-15",
                accessedAt: "2026-01-15T10:00:00.123Z",
                documentId: "11111111-1111-4111-8111-111111111111",
                passageOrdinal: 0,
              },
            },
          ],
          links: {
            categoryIds: [1],
            investmentIds: [1],
            savedAnalysisIds: ["sa-1"],
          },
        },
      },
      {
        operationId: "createResearchDossier",
        method: "POST",
        path: "/api/research-dossiers",
        body: {
          title: "Missing doc",
          question: "Why?",
          workspace: "research",
          evidence: [
            {
              stance: "context",
              origin: "ai-draft",
              claim: "c",
              source: {
                title: "s",
                reference: "r",
                documentId: "99999999-9999-4999-8999-999999999999",
              },
            },
          ],
        },
      },
      {
        operationId: "createResearchDossier",
        method: "POST",
        path: "/api/research-dossiers",
        body: {
          title: "Version mismatch",
          question: "Why?",
          workspace: "research",
          evidence: [
            {
              stance: "support",
              origin: "user",
              claim: "c",
              source: {
                title: "s",
                reference: "r",
                documentId: "11111111-1111-4111-8111-111111111111",
                documentVersion: 3,
              },
            },
          ],
        },
      },
      {
        operationId: "createResearchDossier",
        method: "POST",
        path: "/api/research-dossiers",
        body: {
          title: "Passage mismatch",
          question: "Why?",
          workspace: "research",
          evidence: [
            {
              stance: "support",
              origin: "user",
              claim: "c",
              source: {
                title: "s",
                reference: "r",
                documentId: "11111111-1111-4111-8111-111111111111",
                passageOrdinal: 5,
              },
            },
          ],
        },
      },
      {
        operationId: "createResearchDossier",
        method: "POST",
        path: "/api/research-dossiers",
        body: {
          title: "Dup evidence",
          question: "Why?",
          workspace: "research",
          evidence: [
            {
              id: "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa",
              stance: "support",
              origin: "user",
              claim: "c",
              source: { title: "s", reference: "r" },
            },
            {
              id: "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa",
              stance: "oppose",
              origin: "user",
              claim: "c2",
              source: { title: "s2", reference: "r2" },
            },
          ],
        },
      },
      {
        operationId: "createResearchDossier",
        method: "POST",
        path: "/api/research-dossiers",
        body: {
          title: "Dup link",
          question: "Why?",
          workspace: "research",
          links: {
            categoryIds: [1, 1],
            investmentIds: [],
            savedAnalysisIds: [],
          },
        },
      },
      {
        operationId: "createResearchDossier",
        method: "POST",
        path: "/api/research-dossiers",
        body: {
          title: "Unknown link",
          question: "Why?",
          workspace: "research",
          links: { categoryIds: [99], investmentIds: [], savedAnalysisIds: [] },
        },
      },
      {
        operationId: "createResearchDossier",
        method: "POST",
        path: "/api/research-dossiers",
        body: {
          title: "Unknown analysis link",
          question: "Why?",
          workspace: "research",
          links: {
            categoryIds: [],
            investmentIds: [],
            savedAnalysisIds: ["sa-x"],
          },
        },
      },
      {
        operationId: "createResearchDossier",
        method: "POST",
        path: "/api/research-dossiers",
        body: { title: "  ", question: "Why?", workspace: "x" },
      },
      {
        operationId: "createResearchDossier",
        method: "POST",
        path: "/api/research-dossiers",
        body: { title: "t", question: "Why?", workspace: "research", zzz: 1 },
      },
      {
        operationId: "updateResearchDossier",
        method: "PUT",
        path: "/api/research-dossiers/44444444-4444-4444-8444-444444444444",
        body: {
          title: "Seeded dossier",
          question: "Why ACME now?",
          workspace: "research",
          expectedVersion: 1,
          assumptions: [],
          openQuestions: [],
          links: { categoryIds: [1], investmentIds: [1], savedAnalysisIds: [] },
        },
      },
      {
        operationId: "updateResearchDossier",
        method: "PUT",
        path: "/api/research-dossiers/44444444-4444-4444-8444-444444444444",
        body: {
          title: "Seeded dossier",
          question: "Why ACME now?",
          workspace: "research",
          expectedVersion: 1,
        },
      },
      {
        operationId: "updateResearchDossier",
        method: "PUT",
        path: "/api/research-dossiers/44444444-4444-4444-8444-444444444444",
        body: {
          title: "Seeded dossier",
          question: "Why?",
          workspace: "research",
          expectedVersion: "x",
        },
      },
      {
        operationId: "restoreResearchDossier",
        method: "POST",
        path: "/api/research-dossiers/44444444-4444-4444-8444-444444444444/restore",
        body: { version: 1, expectedVersion: 2 },
      },
      {
        operationId: "restoreResearchDossier",
        method: "POST",
        path: "/api/research-dossiers/44444444-4444-4444-8444-444444444444/restore",
        body: { version: 99, expectedVersion: 3 },
      },
      {
        operationId: "restoreResearchDossier",
        method: "POST",
        path: "/api/research-dossiers/55555555-5555-4555-8555-555555555555/restore",
        body: { version: 1, expectedVersion: 99 },
      },
      {
        operationId: "exportResearchDossier",
        method: "GET",
        path: "/api/research-dossiers/44444444-4444-4444-8444-444444444444/export",
      },
      {
        operationId: "deleteResearchDossier",
        method: "DELETE",
        path: "/api/research-dossiers/55555555-5555-4555-8555-555555555555",
      },
      {
        operationId: "deleteResearchDossier",
        method: "DELETE",
        path: "/api/research-dossiers/55555555-5555-4555-8555-555555555555",
      },
    ],
  },
  // The research reads of routes/research.ts over the aggregator stack. Only the
  // keyless providers can answer: Yahoo for search/chart/news (the quote-dependent
  // analyst and fundamentals adapters need the crumb chase, which the stubs cannot
  // carry cookies through, so both answer the degraded unavailable path), so the
  // corpus pins the cached race-to-first, the empty shapes and the route schemas.
  research: {
    router: { module: "research.ts", mountPath: "/api/research" },
    now: "2026-06-15T09:00:00.000Z",
    seed: [],
    fetch: {
      "https://query2.finance.yahoo.com/v1/finance/search?lang=en-US&region=US&quotesCount=8&newsCount=0&enableFuzzyQuery=false&quotesQueryId=tss_match_phrase_query&multiQuoteQueryId=multi_quote_single_token_query&newsQueryId=news_cie_vespa&enableCb=true&enableNavLinks=true&enableEnhancedTrivialQuery=true&q=app":
        {
          status: 200,
          body: JSON.stringify({
            quotes: [
              {
                symbol: "AAPL",
                shortname: "Apple Inc.",
                quoteType: "EQUITY",
                exchDisp: "NasdaqGS",
              },
              { shortname: "no symbol entry" },
              {
                symbol: "MSFT",
                longname: "Microsoft",
                quoteType: 42,
                exchange: "XNAS",
              },
            ],
            news: [],
          }),
        },
      "https://query2.finance.yahoo.com/v8/finance/chart/AAPL?useYfid=true&interval=1d&includePrePost=false&events=div%7Csplit%7Cearn&lang=en-US&period1=1778803200&period2=1781514000":
        {
          status: 200,
          body: JSON.stringify({
            chart: {
              result: [
                {
                  meta: { symbol: "AAPL", currency: "USD" },
                  timestamp: [1781433600, 1781520000, 1781606400],
                  indicators: {
                    quote: [
                      {
                        close: [150.5, null, 152.75],
                        high: [151, 153, null],
                        low: [149, 150.5, 152],
                        open: [150, 152, 153],
                        volume: [1000, null, 3000],
                      },
                    ],
                  },
                },
              ],
              error: null,
            },
          }),
        },
      "https://query2.finance.yahoo.com/v8/finance/chart/AAPL?useYfid=true&interval=1d&includePrePost=false&events=div%7Csplit%7Cearn&lang=en-US&period1=1623715200&period2=1781514000":
        {
          status: 200,
          body: JSON.stringify({
            chart: {
              result: [
                {
                  meta: { symbol: "AAPL" },
                  timestamp: [1623715200],
                  indicators: {
                    quote: [
                      {
                        close: [130.2],
                        high: [131],
                        low: [129],
                        open: [130],
                        volume: [10],
                      },
                    ],
                  },
                },
              ],
              error: null,
            },
          }),
        },
      "https://query2.finance.yahoo.com/v8/finance/chart/AAPL?useYfid=true&interval=1d&includePrePost=false&events=div%7Csplit%7Cearn&lang=en-US&period1=1773532800&period2=1781514000":
        {
          status: 200,
          body: JSON.stringify({
            chart: {
              result: [
                {
                  meta: { currency: "USD" },
                  timestamp: [1773532800, 1776211200],
                  indicators: {
                    quote: [
                      {
                        close: [99.5, 100.25],
                        high: [100, 101],
                        low: [99, 100],
                        open: [99, 100],
                        volume: [10, 20],
                      },
                    ],
                  },
                },
              ],
              error: null,
            },
          }),
        },
      "https://query2.finance.yahoo.com/v1/finance/search?lang=en-US&region=US&quotesCount=0&newsCount=20&enableFuzzyQuery=false&quotesQueryId=tss_match_phrase_query&multiQuoteQueryId=multi_quote_single_token_query&newsQueryId=news_cie_vespa&enableCb=true&enableNavLinks=true&enableEnhancedTrivialQuery=true&q=AAPL":
        {
          status: 200,
          body: JSON.stringify({
            quotes: [],
            news: [
              {
                title: "Apple announces thing",
                link: "https://finance.yahoo.com/apple",
                publisher: "Reuters",
                providerPublishTime: 1781433600,
                thumbnail: {
                  resolutions: [
                    { url: "https://img.yahoo.com/small.png" },
                    { url: "http://img.yahoo.com/insecure.jpg" },
                  ],
                },
              },
              {
                title: "Apple announces thing",
                publisher: "AP",
                providerPublishTime: 0,
              },
              {
                title: "Older apple note",
                link: null,
                publisher: "Bloomberg",
                providerPublishTime: "not-a-date",
              },
              {
                title: "Raw wrapped time",
                publisher: "AP",
                providerPublishTime: { raw: 1781347200 },
                thumbnail: {
                  resolutions: [{ url: "//cdn.yahoo.com/raw.png" }],
                },
              },
            ],
          }),
        },
    },
    steps: [
      {
        operationId: "researchSearch",
        method: "GET",
        path: "/api/research/search?q=app",
      },
      {
        operationId: "researchSearch",
        method: "GET",
        path: "/api/research/search",
      },
      {
        operationId: "researchSearch",
        method: "GET",
        path: "/api/research/search?q=",
      },
      {
        operationId: "researchSearch",
        method: "GET",
        path: "/api/research/search?q=a&q=b",
      },
      {
        operationId: "researchSearch",
        method: "GET",
        path: "/api/research/search?q=app",
      },
      {
        operationId: "researchChart",
        method: "GET",
        path: "/api/research/chart?symbol=AAPL",
      },
      {
        operationId: "researchChart",
        method: "GET",
        path: "/api/research/chart?symbol=AAPL&range=5y",
      },
      {
        operationId: "researchChart",
        method: "GET",
        path: "/api/research/chart?symbol=AAPL&range=3mo",
      },
      {
        operationId: "researchChart",
        method: "GET",
        path: "/api/research/chart?symbol=AAPL&range=zz&provider=twelve_data",
      },
      {
        operationId: "researchChart",
        method: "GET",
        path: "/api/research/chart?symbol=NOPE&range=1mo&asset_class=stock",
      },
      {
        operationId: "researchChart",
        method: "GET",
        path: "/api/research/chart?symbol=AAPL",
      },
      {
        operationId: "researchChart",
        method: "GET",
        path: "/api/research/chart",
      },
      {
        operationId: "researchChart",
        method: "GET",
        path: "/api/research/chart?symbol=",
      },
      {
        operationId: "researchAnalyst",
        method: "GET",
        path: "/api/research/analyst?symbol=AAPL",
      },
      {
        operationId: "researchAnalyst",
        method: "GET",
        path: "/api/research/analyst",
      },
      {
        operationId: "researchAnalyst",
        method: "GET",
        path: "/api/research/analyst?symbol=AAPL&asset_class=stock",
      },
      {
        operationId: "researchNews",
        method: "GET",
        path: "/api/research/news?symbol=AAPL",
      },
      {
        operationId: "researchNews",
        method: "GET",
        path: "/api/research/news",
      },
      {
        operationId: "researchNews",
        method: "GET",
        path: "/api/research/news?symbol=zzz",
      },
      {
        operationId: "researchNews",
        method: "GET",
        path: "/api/research/news?symbol=AAPL",
      },
      {
        operationId: "researchScorecard",
        method: "GET",
        path: "/api/research/scorecard?symbol=AAPL",
      },
      {
        operationId: "researchScorecard",
        method: "GET",
        path: "/api/research/scorecard",
      },
      {
        operationId: "researchScorecard",
        method: "GET",
        path: "/api/research/scorecard?symbol=AAPL&asset_class=stock",
      },
    ],
  },
  // The macro routes (ADR-082): the curated catalog search over the keyless
  // Eurostat/DBnomics adapters, and the provider-pinned series fetch with its
  // range trim. FRED stays key-gated, so only its refused/unavailable paths pin.
  researchMacro: {
    router: { module: "research.ts", mountPath: "/api/research" },
    now: "2026-06-15T09:00:00.000Z",
    seed: [],
    fetch: {
      "https://ec.europa.eu/eurostat/api/dissemination/statistics/1.0/data/prc_hicp_midx?geo=BE&coicop=CP00&unit=I15":
        {
          status: 200,
          body: JSON.stringify({
            label: "HICP - monthly data (index)",
            dimension: {
              time: {
                category: {
                  index: {
                    "2025-01": 0,
                    "2025-02": 1,
                    "2025-03": 2,
                    "2025-04": 3,
                    "2025-05": 4,
                    "2025-06": 5,
                    "2025-07": 6,
                    "2025-08": 7,
                    "2025-09": 8,
                    "2025-10": 9,
                    "2025-11": 10,
                    "2025-12": 11,
                    "2026-01": 12,
                    "2026-02": 13,
                    "2026-03": 14,
                    "2026-04": 15,
                    "2026-05": 16,
                    "2026-06": 17,
                  },
                },
              },
            },
            value: [
              "109.1",
              109.4,
              null,
              "NA",
              110.2,
              110.5,
              110.9,
              111.1,
              111.4,
              111.6,
              111.9,
              112.0,
              112.3,
              112.6,
              112.9,
              113.1,
              113.4,
              113.6,
            ],
          }),
        },
      "https://ec.europa.eu/eurostat/api/dissemination/statistics/1.0/data/prc_hicp_midx?geo=LU&coicop=CP00&unit=I15":
        {
          status: 200,
          body: JSON.stringify({
            label: "HICP - monthly data, Luxembourg",
            dimension: {
              time: { category: { index: ["2025-11", "2025-12", "2026-01"] } },
            },
            value: [107.5, 108.1, 108.4],
          }),
        },
      "https://api.db.nomics.world/v22/series/IMF/EXR/D.USD.EUR.SP00.A?observations=1":
        {
          status: 200,
          body: JSON.stringify({
            series: {
              docs: [
                {
                  series_name: "US dollar / Euro, end of period",
                  "@frequency": "monthly",
                  period_start_day: ["2025-01-31", "2025-02-28", "2025-03-31"],
                  value: [1.03, "NA", "1.05"],
                },
              ],
            },
          }),
        },
      "https://api.db.nomics.world/v22/series/ECB/EXR/NOPE.A?observations=1": {
        status: 200,
        body: JSON.stringify({ series: { docs: [] } }),
      },
    },
    steps: [
      {
        operationId: "researchMacroSearch",
        method: "GET",
        path: "/api/research/macro/search",
      },
      {
        operationId: "researchMacroSearch",
        method: "GET",
        path: "/api/research/macro/search?q=",
      },
      {
        operationId: "researchMacroSearch",
        method: "GET",
        path: "/api/research/macro/search?q=inflation",
      },
      {
        operationId: "researchMacroSearch",
        method: "GET",
        path: "/api/research/macro/search?q=inflation",
      },
      {
        operationId: "researchMacroSearch",
        method: "GET",
        path: "/api/research/macro/search?q=inflation belgium",
      },
      {
        operationId: "researchMacroSearch",
        method: "GET",
        path: "/api/research/macro/search?q=unemployment europe",
      },
      {
        operationId: "researchMacroSearch",
        method: "GET",
        path: "/api/research/macro/search?q=gdp eurozone",
      },
      {
        operationId: "researchMacroSearch",
        method: "GET",
        path: "/api/research/macro/search?q=nosuchterm",
      },
      {
        operationId: "researchMacroSeries",
        method: "GET",
        path: "/api/research/macro/series?provider=eurostat&series_id=prc_hicp_midx%3Fgeo%3DBE%26coicop%3DCP00%26unit%3DI15&range=1y",
      },
      {
        operationId: "researchMacroSeries",
        method: "GET",
        path: "/api/research/macro/series?provider=eurostat&series_id=prc_hicp_midx%3Fgeo%3DBE%26coicop%3DCP00%26unit%3DI15&range=1y",
      },
      {
        operationId: "researchMacroSeries",
        method: "GET",
        path: "/api/research/macro/series?provider=eurostat&series_id=prc_hicp_midx%3Fgeo%3DBE%26coicop%3DCP00%26unit%3DI15",
      },
      {
        operationId: "researchMacroSeries",
        method: "GET",
        path: "/api/research/macro/series?provider=eurostat&series_id=prc_hicp_midx%3Fgeo%3DLU%26coicop%3DCP00%26unit%3DI15",
      },
      {
        operationId: "researchMacroSeries",
        method: "GET",
        path: "/api/research/macro/series?provider=dbnomics&series_id=IMF%2FEXR%2FD.USD.EUR.SP00.A",
      },
      {
        operationId: "researchMacroSeries",
        method: "GET",
        path: "/api/research/macro/series?provider=dbnomics&series_id=ECB%2FEXR%2FNOPE.A&range=1y",
      },
      {
        operationId: "researchMacroSeries",
        method: "GET",
        path: "/api/research/macro/series?provider=fred&series_id=CPIAUCSL&range=1y",
      },
      {
        operationId: "researchMacroSeries",
        method: "GET",
        path: "/api/research/macro/series?provider=eurostat&series_id=bogus",
      },
      {
        operationId: "researchMacroSeries",
        method: "GET",
        path: "/api/research/macro/series?provider=nope&series_id=x",
      },
      {
        operationId: "researchMacroSeries",
        method: "GET",
        path: "/api/research/macro/series?provider=eurostat",
      },
    ],
  },
  // The portfolio forecast (ADR-081): the route's input assembly over the pure
  // projection core and the portfolio summary/snapshot services. The forward
  // view needs the quote/analyst/fundamentals adapters, which a cookie-less stub
  // cannot serve, so the corpus pins the assembly and both simulators without it.
  researchForecast: {
    router: { module: "research.ts", mountPath: "/api/research" },
    now: "2026-06-15T09:00:00.000Z",
    seed: [
      `INSERT INTO investments (id, name, symbol, asset_class, currency, current_price, interest_rate,
         is_active, price_provider, price_provider_id, notes, created_at, updated_at) VALUES
        (1, 'ACME Corp', 'ACME', 'stock', 'EUR', vision_numeric('150.50', 18, 6), NULL,
         1, 'yahoo', 'ACME.YH', 'held stock', '${SEED_TIME}', '${SEED_TIME}'),
        (2, 'Bond Fund', 'BOND', 'bond', 'EUR', vision_numeric('100', 18, 6), NULL,
         1, 'manual', NULL, NULL, '${SEED_TIME}', '${SEED_TIME}')`,
      `INSERT INTO portfolio_transactions (id, investment_id, type, date, amount, units, price_per_unit,
         fees, taxes, currency, note, account_id, created_at, updated_at) VALUES
        (1, 1, 'buy', '2024-01-10', vision_numeric('1000', 18, 4), vision_numeric('10', 18, 8),
         vision_numeric('100', 18, 6), vision_numeric('1.5', 18, 4), vision_numeric('0', 18, 4), 'EUR',
         'initial buy', NULL, '${SEED_TIME}', '${SEED_TIME}'),
        (2, 1, 'buy', '2024-03-10', vision_numeric('505', 18, 4), vision_numeric('5', 18, 8),
         vision_numeric('101', 18, 6), vision_numeric('0', 18, 4), vision_numeric('0', 18, 4), 'EUR',
         'second buy', NULL, '${SEED_TIME}', '${SEED_TIME}'),
        (3, 2, 'buy', '2024-02-01', vision_numeric('5000', 18, 4), vision_numeric('50', 18, 8),
         vision_numeric('100', 18, 6), vision_numeric('0', 18, 4), vision_numeric('0', 18, 4), 'EUR',
         'bond ladder', NULL, '${SEED_TIME}', '${SEED_TIME}')`,
      `INSERT INTO portfolio_performance_snapshots (snapshot_date, currency, value, invested, gain_loss,
         return_pct, computed_at) VALUES
        ('2026-01-15', 'EUR', vision_numeric('1502', 18, 6), vision_numeric('1501.5', 18, 6),
         vision_numeric('0.5', 18, 6), vision_numeric('0.03', 10, 4), '${SEED_TIME}'),
        ('2026-02-15', 'EUR', vision_numeric('1510', 18, 6), vision_numeric('1501.5', 18, 6),
         vision_numeric('8.5', 18, 6), vision_numeric('0.56', 10, 4), '${SEED_TIME}'),
        ('2026-03-15', 'EUR', vision_numeric('1517', 18, 6), vision_numeric('1501.5', 18, 6),
         vision_numeric('15.5', 18, 6), vision_numeric('1.03', 10, 4), '${SEED_TIME}'),
        ('2026-04-15', 'EUR', vision_numeric('1521', 18, 6), vision_numeric('1501.5', 18, 6),
         vision_numeric('19.5', 18, 6), vision_numeric('1.3', 10, 4), '${SEED_TIME}'),
        ('2026-05-15', 'EUR', vision_numeric('1530', 18, 6), vision_numeric('1501.5', 18, 6),
         vision_numeric('28.5', 18, 6), vision_numeric('1.9', 10, 4), '${SEED_TIME}')`,
    ],
    steps: [
      {
        operationId: "researchPortfolioForecast",
        method: "POST",
        path: "/api/research/portfolio-forecast",
        body: {
          horizon_months: 6,
          monthly_contribution: 100,
          paths: 100,
          seed: "probe-seed",
        },
      },
      {
        operationId: "researchPortfolioForecast",
        method: "POST",
        path: "/api/research/portfolio-forecast",
        body: {
          horizon_months: 6,
          monthly_contribution: 100,
          paths: 100,
          seed: "probe-seed",
          method: "block_bootstrap",
        },
      },
      {
        operationId: "researchPortfolioForecast",
        method: "POST",
        path: "/api/research/portfolio-forecast",
        body: {
          horizon_months: 6,
          target_value: 3000,
          goal_month: 3,
          seed: "probe-seed",
        },
      },
      {
        operationId: "researchPortfolioForecast",
        method: "POST",
        path: "/api/research/portfolio-forecast",
        body: {
          horizon_months: 6,
          monthly_contribution_schedule: [100, 200],
          seed: "probe-seed",
        },
      },
      {
        operationId: "researchPortfolioForecast",
        method: "POST",
        path: "/api/research/portfolio-forecast",
        body: { horizon_months: 6, forward_blend: 1, seed: "probe-seed" },
      },
      {
        operationId: "researchPortfolioForecast",
        method: "POST",
        path: "/api/research/portfolio-forecast",
        body: { horizon_months: 6, currency: "usd", seed: "probe-seed" },
      },
      {
        operationId: "researchPortfolioForecast",
        method: "POST",
        path: "/api/research/portfolio-forecast",
        body: {
          horizon_months: 6,
          monthly_contribution_schedule: [1, 2, 3, 4, 5, 6, 7],
        },
      },
      {
        operationId: "researchPortfolioForecast",
        method: "POST",
        path: "/api/research/portfolio-forecast",
        body: { horizon_months: 6, goal_month: 3 },
      },
      {
        operationId: "researchPortfolioForecast",
        method: "POST",
        path: "/api/research/portfolio-forecast",
        body: {
          horizon_months: 6,
          target_value: 3000,
          goal_month: 9,
          seed: "probe-seed",
        },
      },
      {
        operationId: "researchPortfolioForecast",
        method: "POST",
        path: "/api/research/portfolio-forecast",
        body: {
          horizon_months: "abc",
          paths: 3,
          forward_blend: 2,
          method: "zz",
          seed: "probe-seed",
        },
      },
    ],
  },
  // The cross-provider symbol map (ADR-079): the list/save/delete over the
  // instrument_provider_map table and the resolve/audit over the adapter stack.
  // The audit's quote needs the crumb chase, so the yahoo quote pins the
  // fetch-failure error text the cookie-less stub produces on both sides.
  researchMappings: {
    router: { module: "research.ts", mountPath: "/api/research" },
    now: "2026-06-15T09:00:00.000Z",
    seed: [
      `INSERT INTO investments (id, name, symbol, asset_class, currency, current_price, interest_rate,
         is_active, price_provider, price_provider_id, notes, created_at, updated_at) VALUES
        (1, 'ACME Corp', 'ACME', 'stock', 'EUR', vision_numeric('150.50', 18, 6), NULL,
         1, 'yahoo', 'ACME.YH', 'held stock', '${SEED_TIME}', '${SEED_TIME}')`,
      `INSERT INTO instrument_provider_map (id, instrument_key, key_type, provider, provider_symbol,
         resolved_name, exchange, currency, status, verified_at, created_at, updated_at) VALUES
        (1, 'US0378331005', 'isin', 'yahoo', 'AAPL', 'Apple Inc.', 'NasdaqGS', 'USD', 'confirmed',
         NULL, '${SEED_TIME}', '${SEED_TIME}'),
        (2, 'US0378331005', 'isin', 'twelve_data', 'AAPL.TD', 'Apple Inc. TD', NULL, NULL, 'auto',
         NULL, '${SEED_TIME}', '${SEED_TIME}'),
        (3, 'US0378331005', 'isin', 'kinesis', NULL, NULL, NULL, NULL, 'failed',
         NULL, '${SEED_TIME}', '${SEED_TIME}'),
        (4, 'INT-1', 'internal', 'yahoo', 'ACME.YH', 'ACME Corp', NULL, 'EUR', 'confirmed',
         '2026-06-02T08:00:00.000000Z', '${SEED_TIME}', '${SEED_TIME}')`,
    ],
    fetch: {
      "https://query2.finance.yahoo.com/v1/finance/search?lang=en-US&region=US&quotesCount=8&newsCount=0&enableFuzzyQuery=false&quotesQueryId=tss_match_phrase_query&multiQuoteQueryId=multi_quote_single_token_query&newsQueryId=news_cie_vespa&enableCb=true&enableNavLinks=true&enableEnhancedTrivialQuery=true&q=app":
        {
          status: 200,
          body: JSON.stringify({
            quotes: [
              {
                symbol: "AAPL",
                shortname: "Apple Inc.",
                quoteType: "EQUITY",
                exchDisp: "NasdaqGS",
              },
              { symbol: "APLE", shortname: "Apple Paradise", exchange: "XPAR" },
            ],
            news: [],
          }),
        },
    },
    steps: [
      {
        operationId: "researchListMappings",
        method: "GET",
        path: "/api/research/mappings?instrument_key=US0378331005&key_type=isin",
      },
      {
        operationId: "researchListMappings",
        method: "GET",
        path: "/api/research/mappings?instrument_key=US0378331005",
      },
      {
        operationId: "researchListMappings",
        method: "GET",
        path: "/api/research/mappings?instrument_key=US0378331005&key_type=internal",
      },
      {
        operationId: "researchListMappings",
        method: "GET",
        path: "/api/research/mappings?instrument_key=US0378331005&key_type=bogus",
      },
      {
        operationId: "researchListMappings",
        method: "GET",
        path: "/api/research/mappings",
      },
      {
        operationId: "researchListMappings",
        method: "GET",
        path: "/api/research/mappings?instrument_key=INT-1&key_type=internal",
      },
      {
        operationId: "researchListMappings",
        method: "GET",
        path: "/api/research/mappings?instrument_key=A&instrument_key=B",
      },
      {
        operationId: "researchResolveMappings",
        method: "POST",
        path: "/api/research/mappings/resolve",
        body: {
          instrument_key: "US0000000002",
          key_type: "isin",
          query: "app",
          investment_id: 1,
        },
      },
      {
        operationId: "researchResolveMappings",
        method: "POST",
        path: "/api/research/mappings/resolve",
        body: {
          instrument_key: "US0378331005",
          key_type: "isin",
          query: "app",
        },
      },
      {
        operationId: "researchResolveMappings",
        method: "POST",
        path: "/api/research/mappings/resolve",
        body: {
          instrument_key: "US7777777777",
          key_type: "isin",
          query: "app",
        },
      },
      {
        operationId: "researchResolveMappings",
        method: "POST",
        path: "/api/research/mappings/resolve",
        body: {
          instrument_key: "US9999999999",
          key_type: "isin",
          query: "zzz",
        },
      },
      {
        operationId: "researchResolveMappings",
        method: "POST",
        path: "/api/research/mappings/resolve",
        body: { instrument_key: "US0378331005", key_type: "isin" },
      },
      {
        operationId: "researchResolveMappings",
        method: "POST",
        path: "/api/research/mappings/resolve",
        body: { key_type: "isin", query: "app" },
      },
      {
        operationId: "researchResolveMappings",
        method: "POST",
        path: "/api/research/mappings/resolve",
        body: {
          instrument_key: "US0378331005",
          key_type: "bogus",
          query: "app",
        },
      },
      {
        operationId: "researchResolveMappings",
        method: "POST",
        path: "/api/research/mappings/resolve",
        body: {
          instrument_key: "US0378331005",
          key_type: "isin",
          query: "app",
          investment_id: "abc",
        },
      },
      {
        operationId: "researchResolveMappings",
        method: "POST",
        path: "/api/research/mappings/resolve",
        body: {
          instrument_key: "US0378331005",
          key_type: "isin",
          query: "app",
          investment_id: "12abc",
        },
      },
      {
        operationId: "researchResolveMappings",
        method: "POST",
        path: "/api/research/mappings/resolve",
        body: {
          instrument_key: "US0378331005",
          key_type: "isin",
          query: "app",
          investment_id: "",
        },
      },
      {
        operationId: "researchResolveMappings",
        method: "POST",
        path: "/api/research/mappings/resolve",
        body: {
          instrument_key: "US0378331005",
          key_type: "isin",
          query: "app",
          investment_id: 999,
        },
      },
      {
        operationId: "researchSaveMappings",
        method: "POST",
        path: "/api/research/mappings",
        body: {
          instrument_key: "US0378331005",
          key_type: "isin",
          mappings: [
            {
              provider: "yahoo",
              provider_symbol: "AAPL2",
              resolved_name: "Apple two",
              exchange: "NasdaqGS",
              currency: "USD",
              status: "confirmed",
            },
            {
              provider: "binance",
              providerSymbol: "AACME-BTC",
              resolvedName: "Binance listing",
            },
          ],
        },
      },
      {
        operationId: "researchListMappings",
        method: "GET",
        path: "/api/research/mappings?instrument_key=US0378331005&key_type=isin",
      },
      {
        operationId: "researchSaveMappings",
        method: "POST",
        path: "/api/research/mappings",
        body: {
          instrument_key: "US0378331005",
          key_type: "isin",
          mappings: [],
        },
      },
      {
        operationId: "researchSaveMappings",
        method: "POST",
        path: "/api/research/mappings",
        body: {
          instrument_key: "US0378331005",
          key_type: "isin",
          mappings: "x",
        },
      },
      {
        operationId: "researchSaveMappings",
        method: "POST",
        path: "/api/research/mappings",
        body: { instrument_key: "US0378331005", key_type: "isin" },
      },
      {
        operationId: "researchSaveMappings",
        method: "POST",
        path: "/api/research/mappings",
        body: {
          instrument_key: "US0378331005",
          key_type: "isin",
          mappings: [{}],
        },
      },
      {
        operationId: "researchSaveMappings",
        method: "POST",
        path: "/api/research/mappings",
        body: {
          instrument_key: "US0378331005",
          key_type: "isin",
          mappings: [{ provider: "" }],
        },
      },
      {
        operationId: "researchAuditMappings",
        method: "POST",
        path: "/api/research/mappings/audit",
        body: { instrument_key: "US0378331005", key_type: "isin" },
      },
      {
        operationId: "researchAuditMappings",
        method: "POST",
        path: "/api/research/mappings/audit",
        body: { instrument_key: "US9999999999", key_type: "isin" },
      },
      {
        operationId: "researchAuditMappings",
        method: "POST",
        path: "/api/research/mappings/audit",
        body: { key_type: "isin" },
      },
      {
        operationId: "researchDeleteMapping",
        method: "DELETE",
        path: "/api/research/mappings/1",
      },
      {
        operationId: "researchDeleteMapping",
        method: "DELETE",
        path: "/api/research/mappings/1",
      },
      {
        operationId: "researchDeleteMapping",
        method: "DELETE",
        path: "/api/research/mappings/abc",
      },
      {
        operationId: "researchDeleteMapping",
        method: "DELETE",
        path: "/api/research/mappings/999999",
      },
    ],
  },

  // ── P25: the AI areas ──
  //
  // The Ollama REST API the AI routes call is stubbed by URL exactly like the providers are:
  // the recorder's fetch stub replaces globalThis.fetch for every outbound call, so the
  // corpus pins the client's normalization (the unreachable, the HTTP error with its
  // upstream detail, the loose response schemas) and the residency hints' best-effort 204s.
  // GET /api/ai/model/fit reports the machine's total memory (`os.totalmem()`), which no
  // corpus can pin across hosts; its Swift port is covered by AiModelTests instead.
  aiModels: {
    router: { module: "ai.ts", mountPath: "/api/ai" },
    env: { OLLAMA_URL: "http://127.0.0.1:11434" },
    seed: [],
    steps: [
      // Unreachable: every status field degrades to the failure shape.
      {
        operationId: "getAiStatus",
        method: "GET",
        path: "/api/ai/status",
      },
      {
        operationId: "getAiModels",
        method: "GET",
        path: "/api/ai/models",
      },
      // Reachable: the normalized status and the model list.
      {
        operationId: "getAiStatus",
        method: "GET",
        path: "/api/ai/status",
        fetch: {
          "http://127.0.0.1:11434/api/tags": {
            status: 200,
            body: JSON.stringify({
              models: [
                {
                  name: "llama3.1:8b",
                  size: 4944515488,
                  modified_at: "2025-02-01T10:00:00.000Z",
                  details: {
                    family: "llama",
                    parameter_size: "8.0B",
                    quantization_level: "Q4_K_M",
                  },
                },
                { name: "nomic-embed-text" },
              ],
            }),
          },
        },
      },
      {
        operationId: "getAiModels",
        method: "GET",
        path: "/api/ai/models",
      },
      // An HTTP error with Ollama's own error body becomes the upstream 502.
      {
        operationId: "getAiModels",
        method: "GET",
        path: "/api/ai/models",
        fetch: {
          "http://127.0.0.1:11434/api/tags": {
            status: 500,
            body: JSON.stringify({ error: "boom" }),
          },
        },
      },
      // The residency hints are best-effort: whatever happens, 204.
      {
        operationId: "warmAiModel",
        method: "POST",
        path: "/api/ai/model/warm",
        body: { model: "llama3.1:8b" },
        fetch: {
          "http://127.0.0.1:11434/api/tags": {
            status: 200,
            body: JSON.stringify({
              models: [{ name: "llama3.1:8b", size: 1024 }],
            }),
          },
          "http://127.0.0.1:11434/api/show": {
            status: 200,
            body: JSON.stringify({
              model_info: {
                "general.architecture": "llama",
                "llama.block_count": 32,
                "llama.context_length": 131072,
                "llama.embedding_length": 4096,
                "llama.attention.head_count": 32,
                "llama.attention.head_count_kv": 8,
                "llama.attention.key_length": 128,
                "llama.attention.value_length": 128,
              },
            }),
          },
          "http://127.0.0.1:11434/api/chat": {
            status: 200,
            body: JSON.stringify({ done: true }),
          },
        },
      },
      // A blank model in the body is the schema's own 400.
      {
        operationId: "warmAiModel",
        method: "POST",
        path: "/api/ai/model/warm",
        body: { model: " " },
      },
      // Release of a model that is not resident is a no-op.
      {
        operationId: "releaseAiModel",
        method: "POST",
        path: "/api/ai/model/release",
        body: {},
        fetch: {
          "http://127.0.0.1:11434/api/ps": {
            status: 200,
            body: JSON.stringify({ models: [] }),
          },
        },
      },
      // Release of the resident model asks Ollama to unload it.
      {
        operationId: "releaseAiModel",
        method: "POST",
        path: "/api/ai/model/release",
        body: { model: "llama3.1:8b" },
        fetch: {
          "http://127.0.0.1:11434/api/tags": {
            status: 200,
            body: JSON.stringify({
              models: [{ name: "llama3.1:8b", size: 1024 }],
            }),
          },
          "http://127.0.0.1:11434/api/ps": {
            status: 200,
            body: JSON.stringify({
              models: [{ name: "llama3.1:8b", model: "llama3.1:8b" }],
            }),
          },
          "http://127.0.0.1:11434/api/chat": {
            status: 200,
            body: JSON.stringify({ done: true }),
          },
        },
      },
      // A fetch failure during a hint is swallowed: still 204.
      {
        operationId: "warmAiModel",
        method: "POST",
        path: "/api/ai/model/warm",
        body: {},
      },
    ],
  },

  // The conversation CRUD of routes/ai.ts: the bounded list, the loose create schema, the
  // read with the presented tool messages, the rename and the delete. The chat routes need
  // the tool dispatcher and arrive with their own corpus in the chat sub-phase.
  aiConversations: {
    router: { module: "ai.ts", mountPath: "/api/ai" },
    env: { OLLAMA_URL: "http://127.0.0.1:11434" },
    seed: [
      `INSERT INTO ai_conversations (id, title, model, created_at, updated_at) VALUES
        ('11111111-1111-4111-8111-111111111111', 'Groceries month', 'llama3.1:8b', '2025-03-01T09:00:00.000000Z', '2025-03-02T09:00:00.000000Z'),
        ('22222222-2222-4222-8222-222222222222', 'New conversation', 'mistral:7b', '2025-03-03T09:00:00.000000Z', '2025-03-03T10:00:00.000000Z'),
        ('33333333-3333-4333-8333-333333333333', 'Portfolio review', 'llama3.1:8b', '2025-03-04T09:00:00.000000Z', '2025-03-05T09:00:00.000000Z')`,
      `INSERT INTO ai_messages (id, conversation_id, role, content, created_at) VALUES
        ('44444444-4444-4444-8444-444444444444', '11111111-1111-4111-8111-111111111111', 'user', 'What did I spend on groceries?', '2025-03-01T09:01:00.000000Z'),
        ('55555555-5555-4555-8555-555555555555', '11111111-1111-4111-8111-111111111111', 'assistant', 'You spent 42.50 EUR.', '2025-03-01T09:01:05.000000Z')`,
      `INSERT INTO ai_messages (id, conversation_id, role, content, tool_name, tool_args, tool_result, created_at) VALUES
        ('66666666-6666-4666-8666-666666666666', '33333333-3333-4333-8333-333333333333', 'tool', null, 'getSpendByCategory',
          vision_jsonb('{"from":"2025-01-01","to":"2025-01-31"}'),
          vision_jsonb('{"ok":true,"data":[{"category":"Groceries","total":42.5,"count":2},{"category":"Rent","total":10,"count":1}],"meta":{"from":"2025-01-01","to":"2025-01-31","rowsScanned":3,"categoryCount":2,"currency":"EUR","renderAs":"bar","xField":"category","yField":"total"}}'),
          '2025-03-04T09:01:00.000000Z')`,
      `INSERT INTO ai_messages (id, conversation_id, role, content, status, created_at) VALUES
        ('77777777-7777-4777-8777-777777777777', '33333333-3333-4333-8333-333333333333', 'assistant', 'The groceries category dominates.', 'error', '2025-03-04T09:01:06.000000Z')`,
    ],
    steps: [
      {
        operationId: "getAiConversations",
        method: "GET",
        path: "/api/ai/conversations",
      },
      {
        operationId: "getAiConversations",
        method: "GET",
        path: "/api/ai/conversations?limit=2",
      },
      {
        operationId: "getAiConversations",
        method: "GET",
        path: "/api/ai/conversations?limit=0",
      },
      {
        operationId: "getAiConversations",
        method: "GET",
        path: "/api/ai/conversations?limit=999&offset=1",
      },
      {
        operationId: "getAiConversations",
        method: "GET",
        path: "/api/ai/conversations?offset=2&limit=1.9",
      },
      {
        operationId: "createAiConversation",
        method: "POST",
        path: "/api/ai/conversations",
        body: {},
      },
      {
        operationId: "createAiConversation",
        method: "POST",
        path: "/api/ai/conversations",
        body: { title: "  Tax questions  " },
      },
      {
        operationId: "createAiConversation",
        method: "POST",
        path: "/api/ai/conversations",
        body: { title: "x".repeat(200) },
      },
      {
        operationId: "createAiConversation",
        method: "POST",
        path: "/api/ai/conversations",
        body: { title: "x".repeat(201) },
      },
      {
        operationId: "createAiConversation",
        method: "POST",
        path: "/api/ai/conversations",
        body: { title: 5 },
      },
      {
        operationId: "createAiConversation",
        method: "POST",
        path: "/api/ai/conversations",
        body: { title: "", model: "" },
      },
      {
        operationId: "createAiConversation",
        method: "POST",
        path: "/api/ai/conversations",
        body: { model: null },
      },
      {
        operationId: "createAiConversation",
        method: "POST",
        path: "/api/ai/conversations",
        body: { title: "Too long", model: " ", extra: 1 },
      },
      {
        operationId: "getAiConversation",
        method: "GET",
        path: "/api/ai/conversations/11111111-1111-4111-8111-111111111111",
      },
      {
        operationId: "getAiConversation",
        method: "GET",
        path: "/api/ai/conversations/33333333-3333-4333-8333-333333333333",
      },
      {
        operationId: "getAiConversation",
        method: "GET",
        path: "/api/ai/conversations/not-a-uuid",
      },
      {
        operationId: "getAiConversation",
        method: "GET",
        path: "/api/ai/conversations/99999999-9999-4999-8999-999999999999",
      },
      {
        operationId: "updateAiConversation",
        method: "PATCH",
        path: "/api/ai/conversations/22222222-2222-4222-8222-222222222222",
        body: { title: "Renamed" },
      },
      {
        operationId: "updateAiConversation",
        method: "PATCH",
        path: "/api/ai/conversations/22222222-2222-4222-8222-222222222222",
        body: { title: " " },
      },
      {
        operationId: "updateAiConversation",
        method: "PATCH",
        path: "/api/ai/conversations/22222222-2222-4222-8222-222222222222",
        body: { title: "x".repeat(201) },
      },
      {
        operationId: "updateAiConversation",
        method: "PATCH",
        path: "/api/ai/conversations/99999999-9999-4999-8999-999999999999",
        body: { title: "Missing" },
      },
      {
        operationId: "deleteAiConversation",
        method: "DELETE",
        path: "/api/ai/conversations/22222222-2222-4222-8222-222222222222",
      },
      {
        operationId: "deleteAiConversation",
        method: "DELETE",
        path: "/api/ai/conversations/22222222-2222-4222-8222-222222222222",
      },
    ],
  },

  // POST /api/ai/chat/stream: one streamed turn as the raw SSE text the route writes, with
  // the Ollama /api/chat answer stubbed by URL exactly like the model corpus stubs it. A
  // stub serves every iteration of the tool loop the same body, so a stubbed tool call
  // repeats until the iteration cap: the corpus pins the frames of the cap fallback too.
  // The whole area records under a fixed clock: the ids and timestamps the turn writes are
  // masked or fixed, so the SSE text replays byte-for-byte on any day.
  aiChat: {
    router: { module: "ai.ts", mountPath: "/api/ai" },
    env: { OLLAMA_URL: "http://127.0.0.1:11434" },
    now: "2026-06-15T09:00:00.000Z",
    seed: [
      `INSERT INTO ai_conversations (id, title, model, created_at, updated_at) VALUES
        ('11111111-1111-4111-8111-111111111111', 'Groceries month', 'llama3.1:8b', '2025-03-01T09:00:00.000000Z', '2025-03-02T09:00:00.000000Z'),
        ('22222222-2222-4222-8222-222222222222', 'Portfolio review', 'llama3.1:8b', '2025-03-03T09:00:00.000000Z', '2025-03-03T10:00:00.000000Z'),
        ('33333333-3333-4333-8333-333333333333', 'New conversation', 'llama3.1:8b', '2025-03-05T09:00:00.000000Z', '2025-03-05T09:00:00.000000Z')`,
      `INSERT INTO ai_messages (id, conversation_id, role, content, status, created_at) VALUES
        ('44444444-4444-4444-8444-444444444444', '11111111-1111-4111-8111-111111111111', 'user', 'What did I spend on groceries?', 'complete', '2025-03-01T09:01:00.000000Z'),
        ('55555555-5555-4555-8555-555555555555', '11111111-1111-4111-8111-111111111111', 'assistant', 'You spent 42.50 EUR.', 'complete', '2025-03-01T09:01:05.000000Z')`,
      `INSERT INTO ai_messages (id, conversation_id, role, content, status, created_at) VALUES
        ('66666666-6666-4666-8666-666666666666', '22222222-2222-4222-8222-222222222222', 'user', 'Summarize my portfolio.', 'complete', '2025-03-03T09:01:00.000000Z')`,
    ],
    steps: [
      // The chat body schema's own 400s travel the envelope: they fire before the writer.
      {
        operationId: "aiChatStream",
        method: "POST",
        path: "/api/ai/chat/stream",
        body: { message: "" },
      },
      {
        operationId: "aiChatStream",
        method: "POST",
        path: "/api/ai/chat/stream",
        body: { message: "   " },
      },
      {
        operationId: "aiChatStream",
        method: "POST",
        path: "/api/ai/chat/stream",
        body: { message: "x".repeat(4001) },
      },
      {
        operationId: "aiChatStream",
        method: "POST",
        path: "/api/ai/chat/stream",
        body: { conversationId: "not-a-uuid", message: "hi" },
      },
      {
        operationId: "aiChatStream",
        method: "POST",
        path: "/api/ai/chat/stream",
        body: { message: "hi", useTools: "yes" },
      },
      {
        operationId: "aiChatStream",
        method: "POST",
        path: "/api/ai/chat/stream",
        body: { message: "hi", model: " " },
      },
      // An unknown conversation fails inside the turn, after the headers: the error rides
      // the SSE `error` frame.
      {
        operationId: "aiChatStream",
        method: "POST",
        path: "/api/ai/chat/stream",
        body: {
          conversationId: "99999999-9999-4999-8999-999999999999",
          message: "hi",
        },
      },
      // A retry of a turn that already completed is the service's own 409 error frame.
      {
        operationId: "aiChatStream",
        method: "POST",
        path: "/api/ai/chat/stream",
        body: {
          conversationId: "11111111-1111-4111-8111-111111111111",
          message: "ignored",
          retryLastTurn: true,
        },
      },
      // A retry without a conversation cannot replay any turn.
      {
        operationId: "aiChatStream",
        method: "POST",
        path: "/api/ai/chat/stream",
        body: { message: "ignored", retryLastTurn: true },
      },
      // A retry replays the seeded trailing user row: no new user_message frame, and the
      // complete turn lands after the assistant answer.
      {
        operationId: "aiChatStream",
        method: "POST",
        path: "/api/ai/chat/stream",
        body: {
          conversationId: "22222222-2222-4222-8222-222222222222",
          message: "ignored",
          useTools: false,
          retryLastTurn: true,
        },
        fetch: {
          "http://127.0.0.1:11434/api/chat": {
            status: 200,
            body: [
              JSON.stringify({
                message: {
                  role: "assistant",
                  content: "Your portfolio is small.",
                },
                done: false,
              }),
              JSON.stringify({
                done: true,
                eval_count: 12,
                prompt_eval_count: 40,
              }),
            ].join("\n"),
          },
        },
      },
      // The read shows the row the retry persisted (the seeded user row keeps its place:
      // the two rows' timestamps differ, so the corpus's order is the query's own).
      {
        operationId: "getAiConversation",
        method: "GET",
        path: "/api/ai/conversations/22222222-2222-4222-8222-222222222222",
      },
      // A plain streamed turn on a fresh conversation: the persisted user row, the content
      // deltas and the terminal `complete` frame.
      {
        operationId: "aiChatStream",
        method: "POST",
        path: "/api/ai/chat/stream",
        body: {
          message: "How much did I spend on groceries?",
          useTools: false,
        },
      },
      // A turn on the untitled conversation: the model override sticks and the default
      // title is replaced by the truncated message.
      {
        operationId: "aiChatStream",
        method: "POST",
        path: "/api/ai/chat/stream",
        body: {
          conversationId: "33333333-3333-4333-8333-333333333333",
          message: "What stands out in my finances?",
          model: "mistral:7b",
          useTools: false,
        },
      },
      // The model pre-call of ADR-110 §4: the digest tool runs before the model turn and
      // its row streams as a tool_call/tool_result pair.
      {
        operationId: "aiChatStream",
        method: "POST",
        path: "/api/ai/chat/stream",
        body: {
          message: "What stands out in my finances?",
          useTools: false,
          insightsPreCall: true,
        },
        fetch: {
          "http://127.0.0.1:11434/api/chat": {
            status: 200,
            body: [
              JSON.stringify({
                message: {
                  role: "assistant",
                  content: "Nothing stands out yet.",
                },
                done: false,
              }),
              JSON.stringify({
                done: true,
                eval_count: 18,
                prompt_eval_count: 90,
              }),
            ].join("\n"),
          },
        },
      },
      // An unreachable Ollama is the provider failure the stream reports as an error frame.
      {
        operationId: "aiChatStream",
        method: "POST",
        path: "/api/ai/chat/stream",
        body: { message: "Try again", useTools: false },
        fetch: {},
      },
      // A stubbed tool call repeats for every iteration of the loop, so the turn falls
      // through to the iteration-cap assistant message with its `error` status.
      {
        operationId: "aiChatStream",
        method: "POST",
        path: "/api/ai/chat/stream",
        body: {
          message: "Break down my spending by category.",
          useTools: true,
        },
        fetch: {
          "http://127.0.0.1:11434/api/chat": {
            status: 200,
            body: [
              JSON.stringify({
                message: {
                  role: "assistant",
                  content: "",
                  tool_calls: [
                    {
                      function: {
                        name: "getSpendByCategory",
                        arguments: { from: "2025-01-01", to: "2025-01-31" },
                      },
                    },
                  ],
                },
                done: false,
              }),
              JSON.stringify({
                done: true,
                eval_count: 30,
                prompt_eval_count: 210,
                total_duration: 2_000_000_000,
              }),
            ].join("\n"),
          },
        },
      },
    ],
  },

  // The research document routes of routes/aiResearchDocuments.ts: the bounded list, the
  // multipart ingest over services/aiResearchDocuments.ts (the extraction, the Ollama
  // embeddings, the duplicate and version rules of the repository) and the delete. GET
  // /:id is not in the native client's allow-list and stays on Bun. A ready upload's
  // Ollama /api/embed answer is stubbed by URL exactly like the chat stubs; an
  // unreachable embedding endpoint degrades to passages without embeddings, the
  // service's own fallback. The whole area records under the fixed clock: the ingest
  // writes now() timestamps the replay compares by form.
  aiResearchDocuments: {
    router: {
      module: "aiResearchDocuments.ts",
      mountPath: "/api/ai-research/documents",
    },
    env: { OLLAMA_URL: "http://127.0.0.1:11434" },
    now: "2026-06-15T09:00:00.000Z",
    seed: [
      `INSERT INTO ai_research_documents (id, title, source_name, media_type, content_sha256, version, extraction_status, extraction_error, created_at, updated_at) VALUES
        ('aaaaaaaa-0000-4000-8000-000000000001', 'ACME annual report', 'ACME report', 'text/plain', '1111111111111111111111111111111111111111111111111111111111111111', 2, 'ready', NULL, '2025-03-01T09:00:00.000000Z', '2025-03-01T09:00:00.000000Z')`,
      `INSERT INTO ai_research_passages (id, document_id, ordinal, page_number, section, content, created_at) VALUES
        ('bbbbbbbb-0000-4000-8000-000000000001', 'aaaaaaaa-0000-4000-8000-000000000001', 0, NULL, 'Margins', 'What were ACME margins in 2024? The gross margin was 42 percent.', '2025-03-01T09:00:00.000000Z')`,
    ],
    fetch: {
      "http://127.0.0.1:11434/api/embed": {
        status: 200,
        body: JSON.stringify({
          model: "nomic-embed-text",
          embeddings: Array.from({ length: 16 }, () => [0.5, 0.25]),
        }),
      },
    },
    steps: [
      {
        operationId: "listAiResearchDocuments",
        method: "GET",
        path: "/api/ai-research/documents",
      },
      {
        operationId: "deleteAiResearchDocument",
        method: "DELETE",
        path: "/api/ai-research/documents/not-a-uuid",
      },
      {
        operationId: "deleteAiResearchDocument",
        method: "DELETE",
        path: "/api/ai-research/documents/99999999-9999-4999-8999-999999999999",
      },
      // The happy path: a ready text upload with both text fields, one passage.
      {
        operationId: "createAiResearchDocument",
        method: "POST",
        path: "/api/ai-research/documents",
        multipart: {
          fields: { title: "Q1 notes", source_name: "q1-notes.txt" },
          files: [
            filePart(
              textBytes(
                "What were ACME margins in 2024? The gross margin was 42 percent.",
              ),
              "q1.txt",
              "text/plain",
            ),
          ],
        },
      },
      // The same source and bytes return the stored document unchanged: the duplicate rule.
      {
        operationId: "createAiResearchDocument",
        method: "POST",
        path: "/api/ai-research/documents",
        multipart: {
          fields: { title: "Q1 notes again", source_name: "q1-notes.txt" },
          files: [
            filePart(
              textBytes(
                "What were ACME margins in 2024? The gross margin was 42 percent.",
              ),
              "q1-copy.txt",
              "text/plain",
            ),
          ],
        },
      },
      // The same source with new bytes is the next version.
      {
        operationId: "createAiResearchDocument",
        method: "POST",
        path: "/api/ai-research/documents",
        multipart: {
          files: [
            filePart(
              textBytes(
                "The 2025 gross margin improved to 44 percent of revenue.",
              ),
              "q1-v2.txt",
              "text/plain",
            ),
          ],
        },
      },
      // An unreachable embedding endpoint degrades to a ready document without embeddings.
      {
        operationId: "createAiResearchDocument",
        method: "POST",
        path: "/api/ai-research/documents",
        fetch: {},
        multipart: {
          fields: { source_name: "offline-notes.txt" },
          files: [
            filePart(
              textBytes("Offline evidence text."),
              "offline.txt",
              "text/plain",
            ),
          ],
        },
      },
      // The embed stub comes back for the rest of the area.
      {
        operationId: "createAiResearchDocument",
        method: "POST",
        path: "/api/ai-research/documents",
        fetch: {
          "http://127.0.0.1:11434/api/embed": {
            status: 200,
            body: JSON.stringify({
              model: "nomic-embed-text",
              embeddings: Array.from({ length: 16 }, () => [0.5, 0.25]),
            }),
          },
        },
        multipart: {
          files: [
            filePart(
              textBytes("%PDF-1.4 fake pdf bytes"),
              "report.pdf",
              "application/pdf",
            ),
          ],
        },
      },
      // text/html runs the entity-aware cleaner; the status stays ready.
      {
        operationId: "createAiResearchDocument",
        method: "POST",
        path: "/api/ai-research/documents",
        multipart: {
          fields: { title: "ACME html notes", source_name: "acme.html" },
          files: [
            filePart(
              textBytes(
                "<html><body><p>Gross margin &amp;lt; was 42%.</p><script>evil()</script><p>Second line.</p></body></html>",
              ),
              "acme.html",
              "text/html",
            ),
          ],
        },
      },
      // A NUL byte in the text fails the utf-8 decode.
      {
        operationId: "createAiResearchDocument",
        method: "POST",
        path: "/api/ai-research/documents",
        multipart: {
          files: [filePart([65, 0, 66], "binary.txt", "text/plain")],
        },
      },
      // An empty file reaches the service's own guard and becomes the wrapped 400.
      {
        operationId: "createAiResearchDocument",
        method: "POST",
        path: "/api/ai-research/documents",
        multipart: {
          files: [filePart([], "empty.txt", "text/plain")],
        },
      },
      // No file part at all is the route's own 400.
      {
        operationId: "createAiResearchDocument",
        method: "POST",
        path: "/api/ai-research/documents",
        multipart: {
          fields: { title: "No file" },
          files: [],
        },
      },
      // Empty text fields fall back to the uploaded file's name.
      {
        operationId: "createAiResearchDocument",
        method: "POST",
        path: "/api/ai-research/documents",
        multipart: {
          fields: { title: "", source_name: "" },
          files: [
            filePart(
              textBytes("Named by the file."),
              "fallback.txt",
              "text/plain",
            ),
          ],
        },
      },
      // An unsupported type that is not the PDF special case.
      {
        operationId: "createAiResearchDocument",
        method: "POST",
        path: "/api/ai-research/documents",
        multipart: {
          files: [
            filePart(
              textBytes("raw bytes"),
              "blob.bin",
              "application/octet-stream",
            ),
          ],
        },
      },
      // A markdown heading becomes the passage's section.
      {
        operationId: "createAiResearchDocument",
        method: "POST",
        path: "/api/ai-research/documents",
        multipart: {
          fields: { source_name: "notes.md" },
          files: [
            filePart(
              textBytes("# Heading\n\nBody under the heading."),
              "notes.md",
              "text/markdown",
            ),
          ],
        },
      },
      // The list again: every ingest, newest first.
      {
        operationId: "listAiResearchDocuments",
        method: "GET",
        path: "/api/ai-research/documents",
      },
      {
        operationId: "deleteAiResearchDocument",
        method: "DELETE",
        path: "/api/ai-research/documents/aaaaaaaa-0000-4000-8000-000000000001",
      },
      {
        operationId: "deleteAiResearchDocument",
        method: "DELETE",
        path: "/api/ai-research/documents/aaaaaaaa-0000-4000-8000-000000000001",
      },
    ],
  },

  // The AI investigations of routes/ai.ts's sibling routes/aiResearch.ts: the strict
  // request schema, the job rows, the resume of waiting/failed/queued jobs and the
  // cancel. The jobs the routes start run against the stubbed Ollama (/api/chat for the
  // planner and the synthesis, /api/embed for the document search); the seeded jobs have
  // fixed ids because a created job's random id never reaches a later step's path. The
  // area records under the fixed clock: every timestamp the run writes compares by form.
  aiResearch: {
    router: { module: "aiResearch.ts", mountPath: "/api/ai-research" },
    env: { OLLAMA_URL: "http://127.0.0.1:11434" },
    now: "2026-06-15T09:00:00.000Z",
    seed: [
      `INSERT INTO ai_research_documents (id, title, source_name, media_type, content_sha256, version, extraction_status, extraction_error, created_at, updated_at) VALUES
        ('aaaaaaaa-0000-4000-8000-000000000001', 'ACME annual report', 'ACME report', 'text/plain', '1111111111111111111111111111111111111111111111111111111111111111', 2, 'ready', NULL, '2025-03-01T09:00:00.000000Z', '2025-03-01T09:00:00.000000Z')`,
      `INSERT INTO ai_research_passages (id, document_id, ordinal, page_number, section, content, created_at) VALUES
        ('bbbbbbbb-0000-4000-8000-000000000001', 'aaaaaaaa-0000-4000-8000-000000000001', 0, NULL, 'Margins', 'What were ACME margins in 2024? The gross margin was 42 percent.', '2025-03-01T09:00:00.000000Z')`,
      // A waiting job: the comparison ambiguity stopped it before any step ran.
      `INSERT INTO ai_investigation_jobs (id, question, route, model, depth, language, state, scope_json, plan_json, checkpoint_json, created_at, updated_at) VALUES
        ('11111111-0000-4000-8000-000000000001', 'Compare my spending this month', 'local', NULL, 'quick', 'en', 'waiting',
          vision_jsonb('{"scope":{"workspaces":["budgeting"],"accountIds":[],"investmentIds":[],"dateFrom":null,"dateTo":null,"currency":"EUR","constraints":[]},"researchMode":"local-only","publicWebQuery":null,"publicSymbols":[],"publicMacroQueries":[],"clarification":null,"savedAnalysisId":null}'),
          vision_jsonb('{"schemaVersion":1,"resolvedScope":{"workspaces":["budgeting"],"accountIds":[],"investmentIds":[],"dateFrom":null,"dateTo":null,"currency":"EUR","constraints":[]},"assumptions":["All accounts in the selected workspaces are in scope."],"ambiguity":{"material":true,"question":"Which comparison periods should Vision use?"},"steps":[{"id":"context","tool":"getCategories","args":{},"purpose":"Establish the available analysis context","dependsOn":[],"canRunInParallel":true}],"answerDepth":"quick","language":"en"}'),
          vision_jsonb('{}'), '2025-03-02T09:00:00.000000Z', '2025-03-02T09:00:00.000000Z')`,
      // A completed job with a stored plan, result and checkpoint.
      `INSERT INTO ai_investigation_jobs (id, question, route, model, depth, language, state, scope_json, plan_json, checkpoint_json, result_json, started_at, completed_at, created_at, updated_at) VALUES
        ('22222222-0000-4000-8000-000000000002', 'What is my category tree?', 'local', NULL, 'quick', 'en', 'completed',
          vision_jsonb('{"scope":{"workspaces":["budgeting"],"accountIds":[],"investmentIds":[],"dateFrom":null,"dateTo":null,"currency":"EUR","constraints":[]},"researchMode":"local-only","publicWebQuery":null,"publicSymbols":[],"publicMacroQueries":[],"clarification":null,"savedAnalysisId":null}'),
          vision_jsonb('{"schemaVersion":1,"resolvedScope":{"workspaces":["budgeting"],"accountIds":[],"investmentIds":[],"dateFrom":null,"dateTo":null,"currency":"EUR","constraints":[]},"assumptions":["All accounts in the selected workspaces are in scope."],"ambiguity":{"material":false,"question":null},"steps":[{"id":"context","tool":"getCategories","args":{},"purpose":"Establish the available analysis context","dependsOn":[],"canRunInParallel":true}],"answerDepth":"quick","language":"en"}'),
          vision_jsonb('{}'),
          vision_jsonb('{"schemaVersion":1,"status":"complete","depth":"quick","language":"en","summary":"The category tree is empty.","facts":[],"calculations":[],"interpretations":[],"assumptions":[],"missingInformation":[],"conflicts":[],"evidence":[],"analysisReference":null}'),
          '2025-03-02T09:00:05.000000Z', '2025-03-02T09:00:06.000000Z', '2025-03-02T09:00:00.000000Z', '2025-03-02T09:00:06.000000Z')`,
      // A queued job, for the cancel of a live one.
      `INSERT INTO ai_investigation_jobs (id, question, route, model, depth, language, state, scope_json, checkpoint_json, created_at, updated_at) VALUES
        ('33333333-0000-4000-8000-000000000003', 'What were ACME margins?', 'local', NULL, 'quick', 'en', 'queued',
          vision_jsonb('{"scope":{"workspaces":["research"],"accountIds":[],"investmentIds":[],"dateFrom":null,"dateTo":null,"currency":"EUR","constraints":[]},"researchMode":"local-only","publicWebQuery":null,"publicSymbols":[],"publicMacroQueries":[],"clarification":null,"savedAnalysisId":null}'),
          vision_jsonb('{}'), '2025-03-03T09:00:00.000000Z', '2025-03-03T09:00:00.000000Z')`,
      // A failed job with a completed local step and a stored provider result, for the
      // resume that resets the retryable steps and clears the checkpoint.
      `INSERT INTO ai_investigation_jobs (id, question, route, model, depth, language, state, scope_json, plan_json, checkpoint_json, result_json, error_json, started_at, completed_at, created_at, updated_at) VALUES
        ('44444444-0000-4000-8000-000000000004', 'What are my balances?', 'local', NULL, 'quick', 'en', 'failed',
          vision_jsonb('{"scope":{"workspaces":["budgeting"],"accountIds":[],"investmentIds":[],"dateFrom":null,"dateTo":null,"currency":"EUR","constraints":[]},"researchMode":"local-only","publicWebQuery":null,"publicSymbols":[],"publicMacroQueries":[],"clarification":null,"savedAnalysisId":null}'),
          vision_jsonb('{"schemaVersion":1,"resolvedScope":{"workspaces":["budgeting"],"accountIds":[],"investmentIds":[],"dateFrom":null,"dateTo":null,"currency":"EUR","constraints":[]},"assumptions":["All accounts in the selected workspaces are in scope."],"ambiguity":{"material":false,"question":null},"steps":[{"id":"balances","tool":"getBankBalances","args":{},"purpose":"Establish current account balances","dependsOn":[],"canRunInParallel":true}],"answerDepth":"quick","language":"en"}'),
          vision_jsonb('{"providerResult":{"schemaVersion":1,"status":"abstained","depth":"quick","language":"en","summary":"There is not enough verified evidence to answer this question.","facts":[],"calculations":[],"interpretations":[],"assumptions":[],"missingInformation":["A valid structured model response is unavailable."],"conflicts":[],"evidence":[],"analysisReference":null}}'),
          vision_jsonb('{"schemaVersion":1,"status":"abstained","depth":"quick","language":"en","summary":"There is not enough verified evidence to answer this question.","facts":[],"calculations":[],"interpretations":[],"assumptions":[],"missingInformation":["A valid structured model response is unavailable."],"conflicts":[],"evidence":[],"analysisReference":null}'),
          vision_jsonb('{"code":"SYNTHESIS_FAILED","message":"the model was offline"}'),
          '2025-03-04T09:00:05.000000Z', '2025-03-04T09:00:06.000000Z', '2025-03-04T09:00:00.000000Z', '2025-03-04T09:00:06.000000Z')`,
      `INSERT INTO ai_investigation_steps (job_id, step_id, state, attempt, result_json, started_at, completed_at, updated_at) VALUES
        ('44444444-0000-4000-8000-000000000004', 'balances', 'completed', 1, vision_jsonb('{"ok":true,"data":[],"meta":{}}'), '2025-03-04T09:00:01.000000Z', '2025-03-04T09:00:02.000000Z', '2025-03-04T09:00:02.000000Z')`,
      // A queued detailed job with the research workspace, for the planner pass.
      `INSERT INTO ai_investigation_jobs (id, question, route, model, depth, language, state, scope_json, checkpoint_json, created_at, updated_at) VALUES
        ('55555555-0000-4000-8000-000000000005', 'What were ACME margins?', 'local', NULL, 'detailed', 'en', 'queued',
          vision_jsonb('{"scope":{"workspaces":["research"],"accountIds":[],"investmentIds":[],"dateFrom":null,"dateTo":null,"currency":"EUR","constraints":[]},"researchMode":"local-only","publicWebQuery":null,"publicSymbols":[],"publicMacroQueries":[],"clarification":null,"savedAnalysisId":null}'),
          vision_jsonb('{}'), '2025-03-05T09:00:00.000000Z', '2025-03-05T09:00:00.000000Z')`,
      // A queued quick job, for the synthesis failure pass.
      `INSERT INTO ai_investigation_jobs (id, question, route, model, depth, language, state, scope_json, checkpoint_json, created_at, updated_at) VALUES
        ('66666666-0000-4000-8000-000000000006', 'What were ACME margins?', 'local', NULL, 'quick', 'en', 'queued',
          vision_jsonb('{"scope":{"workspaces":["research"],"accountIds":[],"investmentIds":[],"dateFrom":null,"dateTo":null,"currency":"EUR","constraints":[]},"researchMode":"local-only","publicWebQuery":null,"publicSymbols":[],"publicMacroQueries":[],"clarification":null,"savedAnalysisId":null}'),
          vision_jsonb('{}'), '2025-03-06T09:00:00.000000Z', '2025-03-06T09:00:00.000000Z')`,
    ],
    fetch: {
      "http://127.0.0.1:11434/api/chat": {
        status: 200,
        body: JSON.stringify({
          message: {
            role: "assistant",
            content:
              "Vision answer: " +
              JSON.stringify({
                schemaVersion: 1,
                status: "complete",
                depth: "quick",
                language: "en",
                summary: "Groceries spending stayed within the usual range.",
                facts: [],
                calculations: [],
                interpretations: [],
                assumptions: [],
                missingInformation: [],
                conflicts: [],
                evidence: [],
                analysisReference: null,
              }),
          },
          done: true,
          eval_count: 30,
          prompt_eval_count: 210,
        }),
      },
      "http://127.0.0.1:11434/api/embed": {
        status: 200,
        body: JSON.stringify({
          model: "nomic-embed-text",
          embeddings: Array.from({ length: 16 }, () => [0.5, 0.25]),
        }),
      },
    },
    steps: [
      // The create answers with the queued row; the job the background task runs is
      // never read again (its id is masked), so its timing stays unobservable.
      {
        operationId: "createAiInvestigation",
        method: "POST",
        path: "/api/ai-research/investigations",
        body: {
          question: "Summarize my balances",
          scope: { workspaces: ["budgeting"] },
        },
      },
      // A comparison question without dates stops at the waiting state.
      {
        operationId: "createAiInvestigation",
        method: "POST",
        path: "/api/ai-research/investigations",
        body: {
          question: "Compare my spending this month",
          scope: { workspaces: ["budgeting"] },
        },
      },
      // The request schema's own 400s, in the order the checks run.
      {
        operationId: "createAiInvestigation",
        method: "POST",
        path: "/api/ai-research/investigations",
        body: { question: "No scope" },
      },
      {
        operationId: "createAiInvestigation",
        method: "POST",
        path: "/api/ai-research/investigations",
        body: { question: "Empty workspaces", scope: { workspaces: [] } },
      },
      {
        operationId: "createAiInvestigation",
        method: "POST",
        path: "/api/ai-research/investigations",
        body: {
          question: "Unknown key",
          scope: { workspaces: ["budgeting"] },
          extra: 1,
        },
      },
      {
        operationId: "createAiInvestigation",
        method: "POST",
        path: "/api/ai-research/investigations",
        body: {
          question: "Bad range",
          scope: {
            workspaces: ["budgeting"],
            dateFrom: "2026-06-02",
            dateTo: "2026-06-01",
          },
        },
      },
      {
        operationId: "createAiInvestigation",
        method: "POST",
        path: "/api/ai-research/investigations",
        body: {
          question: "Web mode",
          scope: { workspaces: ["research"] },
          researchMode: "public-web",
        },
      },
      {
        operationId: "createAiInvestigation",
        method: "POST",
        path: "/api/ai-research/investigations",
        body: {
          question: "Providers mode",
          scope: { workspaces: ["portfolio"] },
          researchMode: "public-providers",
        },
      },
      {
        operationId: "createAiInvestigation",
        method: "POST",
        path: "/api/ai-research/investigations",
        body: {
          question: "Bad symbol",
          scope: { workspaces: ["portfolio"] },
          researchMode: "public-providers",
          publicSymbols: ["!!!"],
        },
      },
      {
        operationId: "createAiInvestigation",
        method: "POST",
        path: "/api/ai-research/investigations",
        body: {
          question: "Bad route",
          route: "cloud",
          scope: { workspaces: ["budgeting"] },
        },
      },
      {
        operationId: "createAiInvestigation",
        method: "POST",
        path: "/api/ai-research/investigations",
        body: { question: "", scope: { workspaces: ["budgeting"] } },
      },
      {
        operationId: "createAiInvestigation",
        method: "POST",
        path: "/api/ai-research/investigations",
        body: {
          question: "Bad depth",
          depth: "deep",
          scope: { workspaces: ["budgeting"] },
        },
      },
      {
        operationId: "createAiInvestigation",
        method: "POST",
        path: "/api/ai-research/investigations",
      },
      // The seeded waiting job: the stored plan, no steps, no provider calls.
      {
        operationId: "getAiInvestigation",
        method: "GET",
        path: "/api/ai-research/investigations/11111111-0000-4000-8000-000000000001",
      },
      {
        operationId: "getAiInvestigation",
        method: "GET",
        path: "/api/ai-research/investigations/not-a-uuid",
      },
      {
        operationId: "getAiInvestigation",
        method: "GET",
        path: "/api/ai-research/investigations/99999999-9999-4999-8999-999999999999",
      },
      // The resume of the waiting job: the clarification, then the date range, then the
      // run to completion against the stubbed Ollama.
      {
        operationId: "resumeAiInvestigation",
        method: "POST",
        path: "/api/ai-research/investigations/11111111-0000-4000-8000-000000000001/resume",
        body: {},
      },
      {
        operationId: "resumeAiInvestigation",
        method: "POST",
        path: "/api/ai-research/investigations/11111111-0000-4000-8000-000000000001/resume",
        body: { clarification: "This month" },
      },
      {
        operationId: "resumeAiInvestigation",
        method: "POST",
        path: "/api/ai-research/investigations/11111111-0000-4000-8000-000000000001/resume",
        body: {
          clarification: "This month",
          scope: {
            workspaces: ["budgeting"],
            dateFrom: "2026-06-01",
            dateTo: "2026-06-15",
          },
        },
      },
      {
        operationId: "getAiInvestigation",
        method: "GET",
        path: "/api/ai-research/investigations/11111111-0000-4000-8000-000000000001",
      },
      // A completed job: resume is a no-op, cancel is a 404.
      {
        operationId: "resumeAiInvestigation",
        method: "POST",
        path: "/api/ai-research/investigations/22222222-0000-4000-8000-000000000002/resume",
        body: {},
      },
      {
        operationId: "cancelAiInvestigation",
        method: "POST",
        path: "/api/ai-research/investigations/22222222-0000-4000-8000-000000000002/cancel",
      },
      // A live queued job cancels into the cancelled state.
      {
        operationId: "cancelAiInvestigation",
        method: "POST",
        path: "/api/ai-research/investigations/33333333-0000-4000-8000-000000000003/cancel",
      },
      {
        operationId: "getAiInvestigation",
        method: "GET",
        path: "/api/ai-research/investigations/33333333-0000-4000-8000-000000000003",
      },
      {
        operationId: "deleteAiInvestigation",
        method: "DELETE",
        path: "/api/ai-research/investigations/33333333-0000-4000-8000-000000000003",
      },
      {
        operationId: "deleteAiInvestigation",
        method: "DELETE",
        path: "/api/ai-research/investigations/33333333-0000-4000-8000-000000000003",
      },
      // The failed job before and after its resume: the reset step reruns, the stored
      // provider result is cleared and re-stored, the synthesis completes.
      {
        operationId: "getAiInvestigation",
        method: "GET",
        path: "/api/ai-research/investigations/44444444-0000-4000-8000-000000000004",
      },
      {
        operationId: "resumeAiInvestigation",
        method: "POST",
        path: "/api/ai-research/investigations/44444444-0000-4000-8000-000000000004/resume",
        body: {},
      },
      {
        operationId: "getAiInvestigation",
        method: "GET",
        path: "/api/ai-research/investigations/44444444-0000-4000-8000-000000000004",
      },
      // The detailed planner pass: the stub's answer serves the planner (no stepIds, so
      // the baseline order stays) and the synthesis; the documents step cites the seeded
      // passage.
      {
        operationId: "resumeAiInvestigation",
        method: "POST",
        path: "/api/ai-research/investigations/55555555-0000-4000-8000-000000000005/resume",
        body: {},
      },
      {
        operationId: "getAiInvestigation",
        method: "GET",
        path: "/api/ai-research/investigations/55555555-0000-4000-8000-000000000005",
      },
      // With every provider unreachable, the steps still collect the keyword evidence
      // and the synthesis failure falls back to the partial answer.
      {
        operationId: "resumeAiInvestigation",
        method: "POST",
        path: "/api/ai-research/investigations/66666666-0000-4000-8000-000000000006/resume",
        body: {},
        fetch: {},
      },
      {
        operationId: "getAiInvestigation",
        method: "GET",
        path: "/api/ai-research/investigations/66666666-0000-4000-8000-000000000006",
        fetch: {
          "http://127.0.0.1:11434/api/chat": {
            status: 200,
            body: JSON.stringify({
              message: {
                role: "assistant",
                content:
                  "Vision answer: " +
                  JSON.stringify({
                    schemaVersion: 1,
                    status: "complete",
                    depth: "quick",
                    language: "en",
                    summary:
                      "Groceries spending stayed within the usual range.",
                    facts: [],
                    calculations: [],
                    interpretations: [],
                    assumptions: [],
                    missingInformation: [],
                    conflicts: [],
                    evidence: [],
                    analysisReference: null,
                  }),
              },
              done: true,
              eval_count: 30,
              prompt_eval_count: 210,
            }),
          },
          "http://127.0.0.1:11434/api/embed": {
            status: 200,
            body: JSON.stringify({
              model: "nomic-embed-text",
              embeddings: Array.from({ length: 16 }, () => [0.5, 0.25]),
            }),
          },
        },
      },
      {
        operationId: "deleteAiInvestigation",
        method: "DELETE",
        path: "/api/ai-research/investigations/22222222-0000-4000-8000-000000000002",
      },
    ],
  },

  // The admin database-maintenance routes (P26, `routes/admin.ts` and
  // `services/dbEditor.ts`). The stats and vacuum answers carry this process's
  // maintenance bookkeeping and `now()`-stamped timestamps, so the area records
  // on the fixed clock like the watchlist corpus. The `__xmin` tokens and the
  // cursors below are deterministic digests of the seeded rows and the request,
  // so the recorded answers match every re-record.
  adminDatabase: {
    router: { module: "admin.ts", mountPath: "/api/admin" },
    now: "2026-06-15T09:00:00.000Z",
    seed: [
      `INSERT INTO tags (id, slug, color, is_active, created_at, updated_at) VALUES
        (1, 'editor-a', '#00aaff', 1, '2026-06-10T08:00:00.000000Z', '2026-06-10T08:00:00.000000Z'),
        (2, 'editor-b', NULL, 0, '2026-06-11T08:00:00.000000Z', '2026-06-11T08:00:00.000000Z')`,
      `INSERT INTO watchlist (id, name, symbol, asset_class, target_price, currency, notes,
         price_provider_id, added_price, created_at, updated_at) VALUES
        (1, 'Editor pick', 'EDT', 'stock', vision_numeric('123.45', 18, 6), 'EUR', 'watch',
         'yahoo', vision_numeric('100.00', 18, 6),
         '2026-06-10T08:00:00.000000Z', '2026-06-10T08:00:00.000000Z')`,
      `INSERT INTO belgian_inflation_rates (id, month_date, monthly_rate, source, fetched_at) VALUES
        (1, '2026-01-01', vision_numeric('0.01234567', 10, 8), 'statbel', '2026-06-10T08:00:00.000000Z'),
        (2, '2026-02-01', vision_numeric('-0.00000001', 10, 8), 'statbel', '2026-06-10T08:00:00.000000Z')`,
      `INSERT INTO ai_conversations (id, title, model, created_at, updated_at) VALUES
        ('11111111-0000-4000-8000-000000000001', 'Alpha chat', 'llama3.1:8b',
         '2026-06-10T08:00:00.000000Z', '2026-06-10T08:00:00.000000Z'),
        ('22222222-0000-4000-8000-000000000002', 'Beta chat', 'mistral:7b',
         '2026-06-11T08:00:00.000000Z', '2026-06-11T08:00:00.000000Z')`,
      `INSERT INTO user_settings ("key", value, updated_at, created_at) VALUES
        ('ui.theme', vision_jsonb('{"mode":"dark","density":2}'),
         '2026-06-10T08:00:00.000000Z', '2026-06-10T08:00:00.000000Z'),
        ('includeTransfers', vision_jsonb('true'),
         '2026-06-10T08:00:00.000000Z', '2026-06-10T08:00:00.000000Z')`,
      `INSERT INTO categories (id, general, detail, name, is_active, created_at, updated_at) VALUES
        (10, 'expense', 'editor', 'Editor category', 1,
         '2026-06-10T08:00:00.000000Z', '2026-06-10T08:00:00.000000Z')`,
      `INSERT INTO mv_monthly_summary (month_start, month, year, currency, transaction_count,
         total_income, total_spending, net_amount, category_id, category_id_key, category_name) VALUES
        ('2026-04-01', 4, 2026, 'EUR', 12, vision_numeric('1200.50'), vision_numeric('-300.25'),
         vision_numeric('900.25'), 10, 10, 'Editor category'),
        ('2026-05-01', 5, 2026, 'EUR', 8, vision_numeric('800.00'), vision_numeric('-100.00'),
         vision_numeric('700.00'), 10, 10, 'Editor category')`,
    ],
    steps: [
      {
        operationId: "adminGetTableSchema",
        method: "GET",
        path: "/api/admin/database/tables/tags/schema",
      },
      {
        operationId: "adminGetTableSchema",
        method: "GET",
        path: "/api/admin/database/tables/mv_monthly_summary/schema",
      },
      {
        operationId: "adminGetTableSchema",
        method: "GET",
        path: "/api/admin/database/tables/nope/schema",
      },
      {
        operationId: "adminGetTableRows",
        method: "GET",
        path: "/api/admin/database/tables/tags/rows",
      },
      {
        operationId: "adminGetTableRows",
        method: "GET",
        path: "/api/admin/database/tables/tags/rows?limit=1",
      },
      {
        operationId: "adminGetTableRows",
        method: "GET",
        path:
          "/api/admin/database/tables/tags/rows?limit=1&cursor=" + TAGS_CURSOR,
      },
      {
        operationId: "adminGetTableRows",
        method: "GET",
        path: "/api/admin/database/tables/tags/rows?limit=0",
      },
      {
        operationId: "adminGetTableRows",
        method: "GET",
        path: "/api/admin/database/tables/tags/rows?limit=abc",
      },
      {
        operationId: "adminGetTableRows",
        method: "GET",
        path: "/api/admin/database/tables/tags/rows?orderBy=slug&dir=DESC",
      },
      {
        operationId: "adminGetTableRows",
        method: "GET",
        path: "/api/admin/database/tables/tags/rows?orderBy=color",
      },
      {
        operationId: "adminGetTableRows",
        method: "GET",
        path:
          "/api/admin/database/tables/tags/rows?filters=" +
          encodeURIComponent('[{"column":"color","op":"isnull"}]'),
      },
      {
        operationId: "adminGetTableRows",
        method: "GET",
        path:
          "/api/admin/database/tables/tags/rows?filters=" +
          encodeURIComponent('[{"column":"is_active","op":"eq","value":true}]'),
      },
      {
        operationId: "adminGetTableRows",
        method: "GET",
        path:
          "/api/admin/database/tables/tags/rows?filters=" +
          encodeURIComponent(
            '[{"column":"slug","op":"contains","value":"itor-a"}]',
          ),
      },
      {
        operationId: "adminGetTableRows",
        method: "GET",
        path:
          "/api/admin/database/tables/tags/rows?filters=" +
          encodeURIComponent(
            '[{"column":"slug","op":"startsWith","value":"EDITOR"}]',
          ),
      },
      {
        operationId: "adminGetTableRows",
        method: "GET",
        path:
          "/api/admin/database/tables/watchlist/rows?filters=" +
          encodeURIComponent(
            '[{"column":"target_price","op":"gte","value":100}]',
          ),
      },
      {
        operationId: "adminGetTableRows",
        method: "GET",
        path: "/api/admin/database/tables/belgian_inflation_rates/rows?orderBy=month_date&dir=desc",
      },
      {
        operationId: "adminGetTableRows",
        method: "GET",
        path:
          "/api/admin/database/tables/ai_conversations/rows?filters=" +
          encodeURIComponent(
            '[{"column":"id","op":"eq","value":"{11111111-0000-4000-8000-000000000001}"}]',
          ),
      },
      {
        operationId: "adminGetTableRows",
        method: "GET",
        path:
          "/api/admin/database/tables/tags/rows?filters=" +
          encodeURIComponent('[{"column":"nope"}]'),
      },
      {
        operationId: "adminGetTableRows",
        method: "GET",
        path:
          "/api/admin/database/tables/tags/rows?filters=" +
          encodeURIComponent('[{"column":"slug","op":"regex"}]'),
      },
      {
        operationId: "adminGetTableRows",
        method: "GET",
        path:
          "/api/admin/database/tables/tags/rows?filters=" +
          encodeURIComponent("{bad"),
      },
      {
        operationId: "adminGetTableRows",
        method: "GET",
        path: "/api/admin/database/tables/tags/rows?filters=not-array",
      },
      {
        operationId: "adminGetTableRows",
        method: "GET",
        path: "/api/admin/database/tables/tags/rows?where=1",
      },
      {
        operationId: "adminGetTableRows",
        method: "GET",
        path: "/api/admin/database/tables/tags/rows?cursor=%21%21",
      },
      {
        operationId: "adminGetTableRows",
        method: "GET",
        path: "/api/admin/database/tables/tags/rows",
      },
      {
        operationId: "adminGetTableRows",
        method: "GET",
        path: "/api/admin/database/tables/user_settings/rows",
      },
      {
        operationId: "adminGetTableRows",
        method: "GET",
        path: "/api/admin/database/tables/mv_monthly_summary/rows?limit=1",
      },
      {
        operationId: "adminGetTableRows",
        method: "GET",
        path:
          "/api/admin/database/tables/mv_monthly_summary/rows?limit=1&cursor=" +
          MV_CURSOR,
      },
      {
        operationId: "adminGetTableRows",
        method: "GET",
        path:
          "/api/admin/database/tables/tags/rows?limit=1&cursor=" + MV_CURSOR,
      },
      {
        operationId: "adminGetTableRows",
        method: "GET",
        path: "/api/admin/database/tables/nope/rows",
      },
      {
        operationId: "adminMutateTableRows",
        method: "POST",
        path: "/api/admin/database/tables/tags/mutate",
        body: {
          dryRun: true,
          changes: [
            {
              op: "insert",
              values: { slug: "dry-run", color: "#fff", is_active: false },
            },
          ],
        },
      },
      {
        operationId: "adminMutateTableRows",
        method: "POST",
        path: "/api/admin/database/tables/tags/mutate",
        body: {
          dryRun: true,
          changes: [
            {
              op: "update",
              pk: { id: 1 },
              set: { slug: "renamed", color: null },
            },
            { op: "delete", pk: { id: 2 } },
          ],
        },
      },
      {
        operationId: "adminMutateTableRows",
        method: "POST",
        path: "/api/admin/database/tables/tags/mutate",
        body: {
          dryRun: true,
          changes: [{ op: "upsert", values: { slug: "x" } }],
        },
      },
      {
        operationId: "adminMutateTableRows",
        method: "POST",
        path: "/api/admin/database/tables/tags/mutate",
        body: {
          dryRun: true,
          changes: [{ op: "update", set: { slug: "renamed" } }],
        },
      },
      {
        operationId: "adminMutateTableRows",
        method: "POST",
        path: "/api/admin/database/tables/tags/mutate",
        body: {
          dryRun: true,
          changes: [
            { op: "update", pk: { id: 1 }, set: { id: 9, slug: "renamed" } },
          ],
        },
      },
      {
        operationId: "adminMutateTableRows",
        method: "POST",
        path: "/api/admin/database/tables/tags/mutate",
        body: { changes: [] },
      },
      {
        operationId: "adminMutateTableRows",
        method: "POST",
        path: "/api/admin/database/tables/tags/mutate",
        body: { changes: [{ op: "insert", values: { unknown_column: 1 } }] },
      },
      {
        operationId: "adminMutateTableRows",
        method: "POST",
        path: "/api/admin/database/tables/tags/mutate",
        body: {
          changes: [
            {
              op: "insert",
              values: { slug: "editor-c", color: "#fff", is_active: "yes" },
            },
          ],
        },
      },
      {
        operationId: "adminGetTableRows",
        method: "GET",
        path: "/api/admin/database/tables/tags/rows",
      },
      {
        operationId: "adminMutateTableRows",
        method: "POST",
        path: "/api/admin/database/tables/tags/mutate",
        body: {
          changes: [
            {
              op: "update",
              pk: { id: 1 },
              set: { color: "#123456" },
              xmin: "36d1701e8334204fb0a2f9db58d6fab7",
            },
          ],
        },
      },
      {
        operationId: "adminMutateTableRows",
        method: "POST",
        path: "/api/admin/database/tables/tags/mutate",
        body: {
          changes: [
            {
              op: "update",
              pk: { id: 1 },
              set: { color: "#654321" },
              xmin: "00000000000000000000000000000000",
            },
          ],
        },
      },
      {
        operationId: "adminMutateTableRows",
        method: "POST",
        path: "/api/admin/database/tables/tags/mutate",
        body: {
          changes: [
            {
              op: "delete",
              pk: { id: 3 },
              xmin: "29e684ee35e9afdb98c03ff7998af0de",
            },
          ],
        },
      },
      {
        operationId: "adminMutateTableRows",
        method: "POST",
        path: "/api/admin/database/tables/tags/mutate",
        body: { changes: [{ op: "delete", pk: { id: 999 } }] },
      },
      {
        operationId: "adminMutateTableRows",
        method: "POST",
        path: "/api/admin/database/tables/tags/mutate",
        body: { changes: [{ op: "insert", values: { slug: null } }] },
      },
      {
        operationId: "adminMutateTableRows",
        method: "POST",
        path: "/api/admin/database/tables/tags/mutate",
        body: { changes: [{ op: "insert", values: { slug: "editor-a" } }] },
      },
      {
        operationId: "adminMutateTableRows",
        method: "POST",
        path: "/api/admin/database/tables/ai_conversations/mutate",
        body: {
          changes: [
            {
              op: "insert",
              values: {
                id: "not-a-uuid",
                title: "Bad id",
                model: "llama3.1:8b",
              },
            },
          ],
        },
      },
      {
        operationId: "adminMutateTableRows",
        method: "POST",
        path: "/api/admin/database/tables/belgian_inflation_rates/mutate",
        body: {
          changes: [
            {
              op: "insert",
              values: {
                id: 3,
                month_date: "2026-03-04T23:00:00Z",
                monthly_rate: "12.3.4",
                source: "statbel",
              },
            },
          ],
        },
      },
      {
        operationId: "adminMutateTableRows",
        method: "POST",
        path: "/api/admin/database/tables/belgian_inflation_rates/mutate",
        body: {
          changes: [
            {
              op: "insert",
              values: {
                id: 4,
                month_date: "2026-03-05T10:00:00Z",
                monthly_rate: 0.5,
                source: "statbel-".repeat(8),
              },
            },
          ],
        },
      },
      {
        operationId: "adminMutateTableRows",
        method: "POST",
        path: "/api/admin/database/tables/belgian_inflation_rates/mutate",
        body: {
          changes: [
            {
              op: "insert",
              values: {
                id: 5,
                month_date: "2026-03-06T23:00:00Z",
                monthly_rate: 0.5,
                source: "statbel",
              },
            },
          ],
        },
      },
      {
        operationId: "adminGetTableRows",
        method: "GET",
        path: "/api/admin/database/tables/belgian_inflation_rates/rows?orderBy=id",
      },
      {
        operationId: "adminMutateTableRows",
        method: "POST",
        path: "/api/admin/database/tables/attachments/mutate",
        body: {
          changes: [
            {
              op: "insert",
              values: {
                id: 1,
                transaction_id: 999999,
                filename: "proof.pdf",
                stored_path: "attachments/proof.pdf",
                mime_type: "application/pdf",
                size_bytes: 100,
              },
            },
          ],
        },
      },
      {
        operationId: "adminMutateTableRows",
        method: "POST",
        path: "/api/admin/database/tables/attachments/mutate",
        body: {
          changes: [
            {
              op: "insert",
              values: {
                transaction_id: 1,
                filename: "proof.pdf",
                stored_path: "attachments/proof.pdf",
                mime_type: "application/pdf",
                size_bytes: 1e30,
              },
            },
          ],
        },
      },
      {
        operationId: "adminMutateTableRows",
        method: "POST",
        path: "/api/admin/database/tables/user_settings/mutate",
        body: {
          changes: [
            {
              op: "insert",
              values: { key: "includeTransfers", value: 1 },
            },
          ],
        },
      },
      {
        operationId: "adminMutateTableRows",
        method: "POST",
        path: "/api/admin/database/tables/user_settings/mutate",
        body: {
          changes: [
            {
              op: "insert",
              values: { key: "editor.json", value: { a: [1, 2], b: "x" } },
            },
          ],
        },
      },
      {
        operationId: "adminMutateTableRows",
        method: "POST",
        path: "/api/admin/database/tables/mv_monthly_summary/mutate",
        body: { changes: [{ op: "insert", values: { month: 6 } }] },
      },
      {
        operationId: "adminMutateTableRows",
        method: "POST",
        path: "/api/admin/database/tables/categories/mutate",
        body: {
          changes: [
            {
              op: "update",
              pk: { id: 10 },
              set: { description: "refreshed by the editor" },
            },
          ],
        },
      },
      {
        operationId: "adminMutateTableRows",
        method: "POST",
        path: "/api/admin/database/tables/nope/mutate",
        body: { changes: [{ op: "insert", values: { a: 1 } }] },
      },
      {
        operationId: "adminDatabaseVacuum",
        method: "POST",
        path: "/api/admin/database/vacuum",
        body: {},
      },
      {
        operationId: "adminDatabaseVacuum",
        method: "POST",
        path: "/api/admin/database/vacuum",
        body: { table: "tags" },
      },
      {
        operationId: "adminDatabaseVacuum",
        method: "POST",
        path: "/api/admin/database/vacuum",
        body: { table: null },
      },
      {
        operationId: "adminDatabaseVacuum",
        method: "POST",
        path: "/api/admin/database/vacuum",
        body: { table: "nope" },
      },
      {
        operationId: "adminDatabaseVacuum",
        method: "POST",
        path: "/api/admin/database/vacuum",
        body: { table: "" },
      },
      {
        operationId: "adminDatabaseVacuum",
        method: "POST",
        path: "/api/admin/database/vacuum",
        body: { table: 5 },
      },
    ],
  },

  // The provider-health half of the admin routes (P26 sub-phase 26b, the
  // `adminProvidersHealth`/`adminProviderProbe` routes over
  // `services/providerHealthService.ts`). The probes run against the recorder's stubbed
  // `fetch` map, so a success and every failure shape (an HTTP error status, an
  // unreachable host, a missing key, the unset Kinesis base URL, the Yahoo crumb page's
  // unreachable first fetch) is deterministic, and the fixed clock pins the NOW() stamps
  // the upserts write.
  adminProviders: {
    router: { module: "admin.ts", mountPath: "/api/admin" },
    now: "2026-06-15T09:00:00.000Z",
    seed: [
      `INSERT INTO provider_health (provider, kind, last_success_at, last_error_at, last_error,
         consecutive_failures, updated_at) VALUES
        ('binance', 'price', '2026-06-10T08:00:00.000000Z', NULL, NULL, 0,
         '2026-06-10T08:00:00.000000Z'),
        ('yahoo', 'price', NULL, '2026-06-11T08:00:00.000000Z', 'HTTP 429', 2,
         '2026-06-11T08:00:00.000000Z'),
        ('fmp', 'research', NULL, '2026-06-12T08:00:00.000000Z',
         'FMP_API_KEY not configured', 1, '2026-06-12T08:00:00.000000Z')`,
    ],
    fetch: {
      "https://api.binance.com/api/v3/ticker/price?symbol=BTCUSDT": {
        status: 200,
        body: JSON.stringify({ symbol: "BTCUSDT", price: "123.45" }),
      },
      "https://www.ecb.europa.eu/stats/eurofxref/eurofxref-daily.xml": {
        status: 500,
        body: "<Error/>",
      },
      "https://ec.europa.eu/eurostat/api/dissemination/statistics/1.0/data/prc_hicp_midx?geo=BE&coicop=CP00&unit=I15":
        {
          status: 200,
          body: JSON.stringify({ value: {} }),
        },
    },
    steps: [
      {
        operationId: "adminProvidersHealth",
        method: "GET",
        path: "/api/admin/providers/health",
      },
      {
        operationId: "adminProviderProbe",
        method: "POST",
        path: "/api/admin/providers/nope/probe",
      },
      {
        operationId: "adminProviderProbe",
        method: "POST",
        path: "/api/admin/providers/binance/probe",
      },
      {
        operationId: "adminProviderProbe",
        method: "POST",
        path: "/api/admin/providers/ecb/probe",
      },
      {
        operationId: "adminProviderProbe",
        method: "POST",
        path: "/api/admin/providers/statbel/probe",
      },
      {
        operationId: "adminProviderProbe",
        method: "POST",
        path: "/api/admin/providers/eurostat/probe",
      },
      {
        operationId: "adminProviderProbe",
        method: "POST",
        path: "/api/admin/providers/open.er-api/probe",
      },
      {
        operationId: "adminProviderProbe",
        method: "POST",
        path: "/api/admin/providers/kinesis/probe",
      },
      {
        operationId: "adminProviderProbe",
        method: "POST",
        path: "/api/admin/providers/twelve_data/probe",
      },
      {
        operationId: "adminProviderProbe",
        method: "POST",
        path: "/api/admin/providers/finnhub/probe",
      },
      {
        operationId: "adminProviderProbe",
        method: "POST",
        path: "/api/admin/providers/fmp/probe",
      },
      {
        operationId: "adminProviderProbe",
        method: "POST",
        path: "/api/admin/providers/alpha_vantage/probe",
      },
      {
        operationId: "adminProviderProbe",
        method: "POST",
        path: "/api/admin/providers/yahoo/probe",
      },
      {
        // A second binance probe whose answer fails: the step's own fetch map replaces
        // the area's, so the upsert's conflict branch increments the failure count.
        operationId: "adminProviderProbe",
        method: "POST",
        path: "/api/admin/providers/binance/probe",
        fetch: {
          "https://api.binance.com/api/v3/ticker/price?symbol=BTCUSDT": {
            status: 404,
            body: "{}",
          },
        },
      },
      {
        operationId: "adminProvidersHealth",
        method: "GET",
        path: "/api/admin/providers/health",
      },
    ],
  },
};

/** The model's accepted proposal of the analysisProposals corpus's first preview. */
const PROPOSAL_VALID = JSON.stringify({
  rationale: "Rename and widen the plan",
  operations: [
    { op: "replace", path: "/name", value: "Monthly spending edited" },
    { op: "add", path: "/charts/-", value: { kind: "bar" } },
    { op: "remove", path: "/parameters/currency" },
  ],
});

// POST /api/analysis/saved/{id}/ai-proposal (generateAnalysisProposal): the route's body
// schema, the saved-analysis lookup, the Ollama chat with `format: "json"` stubbed by URL,
// the strict edit-proposal contract the model's JSON must meet, and the preview the
// accepted proposal runs. Built on the analysisProposals seed (the same saved analysis).
// Each step that reaches the model sets its own stub, so the answer never leaks from one
// step into the next.
AREAS.analysisProposalGenerate = {
  router: { module: "analysis.ts", mountPath: "/api/analysis" },
  env: { OLLAMA_URL: "http://127.0.0.1:11434" },
  seed: requiredArea("analysisProposals").seed,
  steps: [
    // The body schema's own 400s, before the lookup or the model.
    proposalGenerate({}),
    proposalGenerate({ instruction: "" }),
    proposalGenerate({ instruction: "   " }),
    proposalGenerate({ instruction: "x".repeat(2001) }),
    proposalGenerate({ instruction: ` ${"y".repeat(2000)} ` }, proposalChat(PROPOSAL_VALID)),
    proposalGenerate({ instruction: 5 }),
    proposalGenerate({ instruction: "Rename", model: 5 }),
    proposalGenerate({ instruction: 5, model: false }),
    proposalGenerate([]),
    proposalGenerate(undefined),
    // An unknown saved analysis is the service's 404, before the model is asked.
    proposalGenerate({ instruction: "Rename" }, proposalChat(PROPOSAL_VALID), "missing-analysis"),
    // The model: unreachable, an HTTP error with Ollama's detail, and a 200 with junk.
    proposalGenerate({ instruction: "Rename" }, {}),
    proposalGenerate(
      { instruction: "Rename" },
      {
        "http://127.0.0.1:11434/api/chat": {
          status: 404,
          body: JSON.stringify({ error: "model 'nope' not found" }),
        },
      },
    ),
    proposalGenerate(
      { instruction: "Rename" },
      {
        "http://127.0.0.1:11434/api/chat": {
          status: 200,
          body: JSON.stringify({ message: { role: "assistant" }, done: true }),
        },
      },
    ),
    proposalGenerate({ instruction: "Rename" }, proposalChat("not json")),
    proposalGenerate({ instruction: "Rename" }, proposalChat("[1]")),
    proposalGenerate({ instruction: "Rename" }, proposalChat("42")),
    proposalGenerate({ instruction: "Rename" }, proposalChat("null")),
    proposalGenerate(
      { instruction: "Rename" },
      proposalChat(JSON.stringify({ rationale: "", operations: [{ op: "replace", path: "/name", value: "x" }] })),
    ),
    proposalGenerate(
      { instruction: "Rename" },
      proposalChat(JSON.stringify({ rationale: "r".repeat(2001), operations: [{ op: "replace", path: "/name", value: "x" }] })),
    ),
    proposalGenerate(
      { instruction: "Rename" },
      proposalChat(JSON.stringify({ rationale: "é".repeat(1500), operations: [{ op: "replace", path: "/name", value: "Accented" }] })),
    ),
    proposalGenerate(
      { instruction: "Rename" },
      proposalChat(JSON.stringify({ rationale: "Nothing", operations: [] })),
    ),
    proposalGenerate(
      { instruction: "Rename" },
      proposalChat(JSON.stringify({
        rationale: "Too many",
        operations: Array.from({ length: 31 }, () => ({ op: "replace", path: "/name", value: "x" })),
      })),
    ),
    proposalGenerate(
      { instruction: "Rename" },
      proposalChat(JSON.stringify({ rationale: "Thirty", operations: Array.from({ length: 30 }, (_, i) => ({ op: "replace", path: "/name", value: `n${i}` })) })),
    ),
    proposalGenerate(
      { instruction: "Rename" },
      proposalChat(JSON.stringify({ rationale: "Bad op", operations: [{ op: "move", path: "/name", value: "x" }] })),
    ),
    proposalGenerate(
      { instruction: "Rename" },
      proposalChat(JSON.stringify({ rationale: "Bad path", operations: [{ op: "replace", path: "/nope", value: "x" }] })),
    ),
    proposalGenerate(
      { instruction: "Rename" },
      proposalChat(JSON.stringify({ rationale: "Prefix", operations: [{ op: "replace", path: "/names", value: "x" }] })),
    ),
    proposalGenerate(
      { instruction: "Rename" },
      proposalChat(JSON.stringify({ rationale: "Newline", operations: [{ op: "replace", path: "/name/a\nb", value: "x" }] })),
    ),
    proposalGenerate(
      { instruction: "Rename" },
      proposalChat(JSON.stringify({ rationale: "Separator", operations: [{ op: "replace", path: "/name\u2028", value: "x" }] })),
    ),
    proposalGenerate(
      { instruction: "Rename" },
      proposalChat(JSON.stringify({ rationale: "Extra key", operations: [{ op: "replace", path: "/name", value: "x", from: "/charts" }] })),
    ),
    proposalGenerate(
      { instruction: "Rename" },
      proposalChat(JSON.stringify({ rationale: "Object ops", operations: { op: "replace", path: "/name", value: "x" } })),
    ),
    proposalGenerate(
      { instruction: "Rename" },
      proposalChat(JSON.stringify({ rationale: 7, operations: [{ op: "replace", path: "/name", value: "x" }] })),
    ),
    // Accepted proposals: the preview's before and after. Extra top-level keys of the
    // model's JSON are dropped (only rationale and operations are read), whitespace around
    // the JSON is fine, and the model override, null and "" fall back as the service does.
    proposalGenerate({ instruction: "  Rename and widen  " }, proposalChat(PROPOSAL_VALID)),
    proposalGenerate(
      { instruction: "Rename", model: "mistral:7b" },
      proposalChat(` \n${JSON.stringify({ rationale: "Rename", operations: [{ op: "replace", path: "/name", value: "Renamed" }], schemaVersion: 9, extra: true })}\n `),
    ),
    proposalGenerate(
      { instruction: "Rename", model: null },
      proposalChat(JSON.stringify({ rationale: "Chart", operations: [{ op: "add", path: "/charts/0", value: { kind: "bar" } }] })),
    ),
    proposalGenerate(
      { instruction: "Rename", model: "" },
      proposalChat(JSON.stringify({ rationale: "Remove", operations: [{ op: "remove", path: "/charts/0" }] })),
    ),
    // Within the contract, outside the analysis: the preview's own pointer failures. A
    // proposal that leaves the definition unbuildable (no name, a visual querySpec without
    // a plan) fails inside `__buildDefinition` with a ZodError dump or an engine TypeError
    // text; the shared preview port does not reproduce those texts, so they are not pinned
    // here (listed as a residual difference of the preview).
    proposalGenerate(
      { instruction: "Rename" },
      proposalChat(JSON.stringify({ rationale: "Missing hop", operations: [{ op: "replace", path: "/parameters/nope/x", value: 1 }] })),
    ),
    proposalGenerate(
      { instruction: "Rename" },
      proposalChat(JSON.stringify({ rationale: "Index", operations: [{ op: "replace", path: "/charts/7", value: 1 }] })),
    ),
    proposalGenerate(
      { instruction: "Rename" },
      proposalChat(JSON.stringify({ rationale: "Forbidden", operations: [{ op: "add", path: "/parameters/__proto__", value: 1 }] })),
    ),
    proposalGenerate(
      { instruction: "Rename" },
      proposalChat(JSON.stringify({ rationale: "Query", operations: [{ op: "replace", path: "/querySpec/plan/limit", value: 10 }] })),
    ),
  ],
};

/** The Ollama `/api/chat` stub whose message carries `content`. */
function proposalChat(content: string): Record<string, { status: number; body: string }> {
  return {
    "http://127.0.0.1:11434/api/chat": {
      status: 200,
      body: JSON.stringify({
        model: "llama3.1:8b",
        message: { role: "assistant", content },
        done: true,
      }),
    },
  };
}

/** `POST /api/analysis/saved/{id}/ai-proposal` with `body` (undefined: no body) and `fetch`. */
function proposalGenerate(
  body: unknown,
  fetch?: Record<string, { status: number; body: string }>,
  id = "afb08242-255a-420f-a383-b69d512d48cd",
): ParityStep {
  return {
    operationId: "generateAnalysisProposal",
    method: "POST",
    path: `/api/analysis/saved/${id}/ai-proposal`,
    ...(body === undefined ? {} : { body }),
    ...(fetch === undefined ? {} : { fetch }),
  };
}

/** An area the corpus defines, or a thrown error naming it. */
function requiredArea(name: string): ParityArea {
  const area = AREAS[name];
  if (area === undefined) throw new Error(`the ${name} area is missing`);
  return area;
}

/** `POST /api/investments` with `body`. */
function investmentCreate(body: unknown): ParityStep {
  return { operationId: "createInvestment", method: "POST", path: "/api/investments", body };
}

/** `PATCH /api/investments/{id}` with `body`. */
function investmentUpdate(id: string, body: unknown): ParityStep {
  return { operationId: "updateInvestment", method: "PATCH", path: `/api/investments/${id}`, body };
}

/** `DELETE /api/investments/{id}`. */
function investmentDelete(id: string): ParityStep {
  return { operationId: "deleteInvestment", method: "DELETE", path: `/api/investments/${id}` };
}

/** `GET /api/investments/{id}`, to read a write's stored state back. */
function investmentWriteRead(id: string): ParityStep {
  return { operationId: "getInvestment", method: "GET", path: `/api/investments/${id}` };
}

/** `GET /api/investments`, to read the list a write changed. */
function investmentWriteList(query = ""): ParityStep {
  return { operationId: "getInvestments", method: "GET", path: `/api/investments${query}` };
}

/** Steps as the corpus stores them: JSON round-tripped, so `-0` and dropped keys compare equal. */
const asRecorded = (steps: ParityStep[]): ParityStep[] =>
  JSON.parse(JSON.stringify(steps)) as ParityStep[];

/** A seeded run of mutated requests per area (scripts/lib/nativeParityMutations.ts). */

function mutationAreas(): Record<string, ParityArea> {
  const tags = AREAS.tags;
  const settings = AREAS.settings;
  const rates = AREAS["exchange-rates"];
  const accountArea = AREAS.accounts;
  const categoryArea = AREAS.categories;
  const recipientArea = AREAS.recipients;
  const transactionArea = AREAS.transactions;
  const plannedArea = AREAS.planned;
  const importParsersArea = AREAS.importParsers;
  const importBatchesArea = AREAS.importBatches;
  const importReviewArea = AREAS.importReview;
  const importUploadsArea = AREAS.importUploads;
  const investmentsArea = AREAS.investments;
  const aiConversationsArea = AREAS.aiConversations;
  const aiModelsArea = AREAS.aiModels;
  const aiChatArea = AREAS.aiChat;
  const aiResearchDocumentsArea = AREAS.aiResearchDocuments;
  const aiResearchArea = AREAS.aiResearch;
  const adminDatabaseArea = AREAS.adminDatabase;
  const adminProvidersArea = AREAS.adminProviders;
  if (
    tags === undefined ||
    settings === undefined ||
    rates === undefined ||
    accountArea === undefined ||
    categoryArea === undefined ||
    recipientArea === undefined ||
    transactionArea === undefined ||
    plannedArea === undefined ||
    importParsersArea === undefined ||
    importBatchesArea === undefined ||
    importReviewArea === undefined ||
    importUploadsArea === undefined ||
    investmentsArea === undefined ||
    aiConversationsArea === undefined ||
    aiModelsArea === undefined ||
    aiChatArea === undefined ||
    aiResearchDocumentsArea === undefined ||
    aiResearchArea === undefined ||
    adminDatabaseArea === undefined ||
    adminProvidersArea === undefined
  )
    throw new Error("missing base area");

  const tagRandom = new Random(0x7a65);
  const colors = [
    "#00aaff",
    "#FFF",
    "#12345g",
    "red",
    "",
    null,
    5,
    [],
    {},
    "#123456 ",
    "#abcdef",
  ];
  const tagSteps: ParityStep[] = [];
  for (let i = 0; i < 160; i++) {
    if (tagRandom.chance(0.65)) {
      const body: Record<string, unknown> = {};
      if (tagRandom.chance(0.92))
        body.slug = tagRandom.chance(0.85)
          ? randomText(tagRandom)
          : randomValue(tagRandom, 1);
      if (tagRandom.chance(0.6)) body.color = tagRandom.pick(colors);
      if (tagRandom.chance(0.1))
        body[tagRandom.pick(["extra", "is_active", "id"])] = randomValue(
          tagRandom,
          0,
        );
      tagSteps.push({
        operationId: "createTag",
        method: "POST",
        path: "/api/tags",
        body,
      });
    } else {
      const query = randomQuery(tagRandom, ["active", "limit", "offset"]);
      tagSteps.push({
        operationId: "getTags",
        method: "GET",
        path: `/api/tags${query}`,
      });
    }
  }
  tagSteps.push({
    operationId: "getTags",
    method: "GET",
    path: "/api/tags?active=all&limit=1000",
  });

  const parserRandom = new Random(0x9c1f);
  const parserStep: ParityStep[] = [];
  const parserIds = [
    "1",
    "2",
    "999",
    "5",
    "abc",
    "0",
    "1e3",
    "2147483648",
    "-1",
  ];
  const names = ["KBC main", "  Bulk  ", "", 0, null, [], "", "x".repeat(120)];
  const configs = [
    null,
    [],
    "text",
    0,
    {},
    PARSER_CONFIG,
    { dateColumn: "D", recipientColumn: "R", amountColumn: "A" },
    { ...PARSER_CONFIG, encoding: "UTF8" },
    { ...PARSER_CONFIG, encoding: "latin-1" },
    { ...PARSER_CONFIG, encoding: "windows-1252" },
    { ...PARSER_CONFIG, encoding: "bogus" },
    { ...PARSER_CONFIG, encoding: 7 },
    { ...PARSER_CONFIG, number_format: "decimal_dot" },
    { ...PARSER_CONFIG, number_format: "bogus" },
    { ...PARSER_CONFIG, number_format: 3 },
    { ...PARSER_CONFIG, skipRows: "" },
    { ...PARSER_CONFIG, skipRows: "3a" },
    { ...PARSER_CONFIG, skipRows: 2 },
    { ...PARSER_CONFIG, skipRows: -1 },
    { ...PARSER_CONFIG, separator: "" },
    { ...PARSER_CONFIG, separator: "\t" },
    { ...PARSER_CONFIG, dateFormat: "  " },
    { ...PARSER_CONFIG, memoColumn: 0 },
    { ...PARSER_CONFIG, extraKey: "dropped" },
    { dateColumn: "", recipientColumn: "R", amountColumn: "A" },
    { dateColumn: 5, recipientColumn: [], amountColumn: {} },
  ];
  for (let i = 0; i < 420; i++) {
    const roll = parserRandom.next();
    if (roll < 0.5) {
      parserStep.push({
        operationId: "createCustomParser",
        method: "POST",
        path: "/api/import/parsers",
        body: {
          ...(parserRandom.chance(0.9)
            ? { name: parserRandom.pick(names) }
            : {}),
          ...(parserRandom.chance(0.9)
            ? { config: parserRandom.pick(configs) }
            : {}),
          ...(parserRandom.chance(0.05)
            ? { extra: randomValue(parserRandom, 0) }
            : {}),
        },
      });
    } else if (roll < 0.75) {
      const body: Record<string, unknown> = {};
      if (parserRandom.chance(0.6)) body.name = parserRandom.pick(names);
      if (parserRandom.chance(0.6)) body.config = parserRandom.pick(configs);
      parserStep.push({
        operationId: "updateCustomParser",
        method: "PATCH",
        path: `/api/import/parsers/${parserRandom.pick(parserIds)}`,
        body,
      });
      if (parserRandom.chance(0.06))
        parserStep.push({
          operationId: "deleteCustomParser",
          method: "DELETE",
          path: `/api/import/parsers/${parserRandom.pick(parserIds)}`,
        });
    } else {
      parserStep.push(parserList());
    }
  }
  parserStep.push(parserList());

  const batchRandom = new Random(0x4b7c);
  const batchSteps: ParityStep[] = [];
  const batchIds = [
    "1",
    "2",
    "3",
    "4",
    "5",
    "6",
    "999",
    "0",
    "-3",
    "abc",
    "1e3",
    "2.5",
    "00001",
    "9007199254740991",
    "9007199254740992",
    "0x10",
    "+5",
    " 12 ",
    "",
  ];
  for (let i = 0; i < 420; i++) {
    const roll = batchRandom.next();
    if (roll < 0.55) {
      batchSteps.push(batchDelete(batchRandom.pick(batchIds)));
    } else {
      batchSteps.push(
        batches(`?${randomQuery(batchRandom, ["limit", "offset", "status"])}`),
      );
    }
  }
  batchSteps.push(batches());

  // The review area's writes: overrides aimed at random batch/row ids with random id
  // values, with previews between. The ids stay inside the seed's (10, 11, 3, 4) or the
  // malformed set: a syntactically valid but nonexistent id reaches the database write
  // and fails its foreign key, a 500 the corpus cannot meaningfully pin.
  const reviewRandom = new Random(0x6f11);
  const reviewSteps: ParityStep[] = [];
  const reviewBatchIds = [
    "20",
    "21",
    "999",
    "0",
    "-3",
    "abc",
    "1e3",
    "2.5",
    "00020",
    "9007199254740991",
    "9007199254740992",
    "+20",
    " 20 ",
  ];
  const reviewRowIds = [
    "1",
    "2",
    "3",
    "4",
    "5",
    "6",
    "999",
    "0",
    "-1",
    "abc",
    "4.5",
    "0002",
  ];
  const reviewRecipientIds: unknown[] = [
    null,
    10,
    11,
    0,
    -1,
    "10",
    "abc",
    [],
    {},
    true,
    false,
    3.5,
    9007199254740991,
    2147483648,
  ];
  const reviewCategoryIds: unknown[] = [
    null,
    3,
    4,
    999,
    0,
    -1,
    "3",
    "abc",
    [],
    {},
    true,
    false,
    2.5,
    2147483648,
  ];
  for (let i = 0; i < 420; i++) {
    const roll = reviewRandom.next();
    if (roll < 0.25) {
      reviewSteps.push(batchPreview(reviewRandom.pick(reviewBatchIds)));
    } else if (roll < 0.65) {
      const id = reviewRandom.pick(reviewBatchIds);
      const rowId = reviewRandom.pick(reviewRowIds);
      if (reviewRandom.chance(0.12)) {
        reviewSteps.push(batchOverrideRecipient(id, rowId));
      } else {
        reviewSteps.push(
          batchOverrideRecipient(id, rowId, {
            recipient_id: reviewRandom.pick(reviewRecipientIds),
          }),
        );
      }
    } else {
      const id = reviewRandom.pick(reviewBatchIds);
      const rowId = reviewRandom.pick(reviewRowIds);
      if (reviewRandom.chance(0.12)) {
        reviewSteps.push(batchOverrideCategory(id, rowId));
      } else {
        reviewSteps.push(
          batchOverrideCategory(id, rowId, {
            category_id: reviewRandom.pick(reviewCategoryIds),
          }),
        );
      }
    }
    if (reviewRandom.chance(0.1)) reviewSteps.push(batchPreview("20"));
  }
  reviewSteps.push(batchPreview("20"));

  // The investments area's mutations: only its read requests, with seeded-random
  // query strings (repeated keys, garbage bounds, invalid id lists) over the five
  // ported operations. The { id } reads use the ids the seed owns plus shapes that
  // probe `validateId`'s accept set.
  const investmentRandom = new Random(0x1a2b);
  const investmentIds = [
    "1",
    "2",
    "3",
    "999",
    "0",
    "-1",
    "abc",
    "1.5",
    "01",
    "1e3",
    "2147483648",
    " 5",
  ];
  const investmentQueryValues = [
    "",
    "1",
    "2",
    "0",
    "-3",
    "1001",
    "200000",
    "5001",
    "abc",
    "1.5",
    "1e2",
    "true",
    "false",
    "all",
    "stock",
  ];
  const investmentPick = () => investmentRandom.pick(investmentQueryValues);
  const investmentPairs = (names: readonly string[]) => {
    const count = investmentRandom.int(5);
    const pairs: string[] = [];
    for (let i = 0; i < count; i++) {
      const name = investmentRandom.chance(0.9)
        ? investmentRandom.pick(names)
        : "other";
      pairs.push(
        investmentRandom.chance(0.1) ? name : `${name}=${investmentPick()}`,
      );
    }
    return pairs.length === 0 ? "" : `?${pairs.join("&")}`;
  };
  const investmentWithQuery = (path: string, query: string) =>
    path + (query === "" ? "" : query);
  const investmentJoin = (query: string, extra: string) => {
    if (query === "" || extra === "") return query + extra;
    return `${query}&${extra.slice(1)}`;
  };
  const investmentSteps: ParityStep[] = [];
  for (let i = 0; i < 60; i++) {
    investmentSteps.push({
      operationId: "getInvestments",
      method: "GET",
      path: `/api/investments${investmentPairs(["asset_class", "active", "limit", "offset"])}`,
    });
    if (investmentRandom.chance(0.7))
      investmentSteps.push({
        operationId: "getInvestmentSummary",
        method: "GET",
        path: `/api/investments/${investmentRandom.pick(investmentIds)}/summary`,
      });
    if (investmentRandom.chance(0.7))
      investmentSteps.push({
        operationId: "getInvestmentTransactions",
        method: "GET",
        path: `/api/investments/${investmentRandom.pick(investmentIds)}/transactions${investmentPairs(["type", "limit", "offset"])}`,
      });
    if (investmentRandom.chance(0.8)) {
      // `investment_ids` alone decides 400 vs 200, so probe the element accept set
      // (digit runs, duplicates, repeated keys, garbage) as often as the real one.
      const ids = Array.from({ length: 1 + investmentRandom.int(4) }, () =>
        investmentRandom.pick(investmentIds),
      );
      let query = investmentRandom.chance(0.2)
        ? ""
        : `?investment_ids=${encodeURIComponent(ids.join(","))}`;
      if (investmentRandom.chance(0.15) && query !== "")
        query += `&investment_ids=${investmentRandom.pick(investmentIds)}`;
      investmentSteps.push({
        operationId: "getBulkPortfolioTransactions",
        method: "GET",
        path: investmentWithQuery(
          "/api/investments/transactions",
          investmentJoin(
            query,
            investmentPairs([
              "type",
              "per_investment_limit",
              "limit",
              "offset",
            ]),
          ),
        ),
      });
    }
    if (investmentRandom.chance(0.3))
      investmentSteps.push({
        operationId: "listInvestmentProviders",
        method: "GET",
        path: "/api/investments/providers",
      });
  }

  // The investment writes (P29): mutants of every hand-written create and update body, the
  // writes aimed at random ids (live, deleted, malformed), and a list and a single read after
  // every few writes so a wrong stored row shows up as a difference.
  const investmentWritesArea = AREAS.investmentWrites;
  if (investmentWritesArea === undefined)
    throw new Error("the investmentWrites area is missing");
  const investmentWriteRandom = new Random(0x1e57);
  const investmentWriteIds = [
    "1",
    "2",
    "3",
    "4",
    "5",
    "6",
    "999",
    "0",
    "-1",
    "abc",
    "1e3",
    "2.5",
    "0003",
    "2147483648",
    "9007199254740993",
  ];
  const investmentWriteSteps: ParityStep[] = [];
  let investmentWritesSinceRead = 0;
  for (const step of mutatedSteps(
    investmentWriteRandom,
    investmentWritesArea.steps.filter(
      (candidate) =>
        candidate.operationId === "createInvestment" ||
        candidate.operationId === "updateInvestment",
    ),
    5,
  )) {
    const retarget =
      step.operationId === "updateInvestment" && investmentWriteRandom.chance(0.4);
    investmentWriteSteps.push(
      retarget
        ? {
            ...step,
            path: `/api/investments/${investmentWriteRandom.pick(investmentWriteIds)}`,
          }
        : step,
    );
    investmentWritesSinceRead++;
    if (investmentWriteRandom.chance(0.04))
      investmentWriteSteps.push(
        investmentDelete(investmentWriteRandom.pick(investmentWriteIds)),
      );
    if (investmentWritesSinceRead >= 4 || investmentWriteRandom.chance(0.15)) {
      investmentWritesSinceRead = 0;
      investmentWriteSteps.push(
        investmentWriteRead(investmentWriteRandom.pick(investmentWriteIds)),
      );
      // The full list is the bulk of the corpus; one read point in three carries it.
      if (investmentWriteRandom.chance(0.35))
        investmentWriteSteps.push(
          investmentWriteList(
            investmentWriteRandom.chance(0.5)
              ? "?active=false&limit=1000"
              : randomQuery(investmentWriteRandom, [
                  "asset_class",
                  "active",
                  "limit",
                  "offset",
                ]),
          ),
        );
    }
  }
  investmentWriteSteps.push(investmentWriteList("?active=false&limit=1000"));

  // generateAnalysisProposal: the request mutations of the area's own steps, then model
  // answers drawn around the edit contract (rationale, operation count, op, path and the
  // strict keys) and the upstream failures. Operation values stay ones the definition
  // builds, so an accepted proposal never lands in the preview's unported build texts.
  const proposalArea = requiredArea("analysisProposalGenerate");
  const proposalRandom = new Random(0x9e0a);
  const proposalSteps: ParityStep[] = mutatedSteps(proposalRandom, proposalArea.steps, 2);
  const proposalOperation = (): unknown => {
    if (proposalRandom.chance(0.03)) return proposalRandom.pick([null, "replace", 7, []]);
    const kind = proposalRandom.int(6);
    let operation: Record<string, unknown>;
    if (kind === 0)
      operation = {
        op: "replace",
        path: "/name",
        value: proposalRandom.pick(["Renamed", "Monthly spending v2", "Net", "Ünïcode name", `N${proposalRandom.int(1000)}`]),
      };
    else if (kind === 1)
      operation = { op: "add", path: "/charts/-", value: { kind: proposalRandom.pick(["bar", "line"]) } };
    else if (kind === 2)
      operation = {
        op: proposalRandom.pick(["add", "replace", "remove"]),
        path: "/charts/0",
        value: { kind: proposalRandom.pick(["bar", "line"]) },
      };
    else if (kind === 3)
      operation = { op: "replace", path: "/querySpec/plan/limit", value: 1 + proposalRandom.int(200) };
    else if (kind === 4)
      operation = {
        op: proposalRandom.pick(["replace", "remove"]),
        path: "/parameters/currency",
        value: proposalRandom.pick(["EUR", "USD"]),
      };
    else
      operation = {
        op: proposalRandom.pick(["replace", "add", "remove"]),
        path: proposalRandom.pick([
          "/names", "/nope", "name", "", "/name\n", "/name/\u2029x", "/charts/9", "/charts/x",
          "/parameters/nope/x", "/charts/__proto__", "/querySpec/constructor", "/Name",
        ]),
        value: "x",
      };
    if (proposalRandom.chance(0.06))
      operation.op = proposalRandom.pick(["move", "", "ADD", 5, null]);
    if (proposalRandom.chance(0.05)) delete operation.path;
    if (proposalRandom.chance(0.05)) operation[proposalRandom.pick(["from", "Value", "op "])] = "/charts";
    if (operation.op === "remove" && proposalRandom.chance(0.7)) delete operation.value;
    return operation;
  };
  for (let i = 0; i < 170; i++) {
    const roll = proposalRandom.int(100);
    let fetch: Record<string, { status: number; body: string }>;
    if (roll < 3) fetch = {};
    else if (roll < 7)
      fetch = {
        "http://127.0.0.1:11434/api/chat": {
          status: proposalRandom.pick([400, 404, 500, 503]),
          body: JSON.stringify({ error: randomText(proposalRandom) }),
        },
      };
    else if (roll < 11) fetch = proposalChat(randomText(proposalRandom));
    else if (roll < 14) fetch = proposalChat(proposalRandom.pick(["null", "[]", "1", '"text"', "{}", "true"]));
    else {
      const candidate: Record<string, unknown> = {};
      if (!proposalRandom.chance(0.03))
        candidate.rationale = proposalRandom.chance(0.05)
          ? proposalRandom.pick([7, null, ["why"], true])
          : randomText(proposalRandom);
      const countRoll = proposalRandom.int(100);
      const count = countRoll < 4 ? 0 : countRoll < 7 ? 31 : countRoll < 9 ? 30 : 1 + proposalRandom.int(3);
      if (!proposalRandom.chance(0.03))
        candidate.operations = proposalRandom.chance(0.04)
          ? proposalOperation()
          : Array.from({ length: count }, proposalOperation);
      if (proposalRandom.chance(0.1)) candidate[proposalRandom.pick(["schemaVersion", "baseVersion", "extra"])] = 2;
      const text = JSON.stringify(proposalRandom.chance(0.04) ? [candidate] : candidate);
      fetch = proposalChat(proposalRandom.chance(0.1) ? ` \n${text}\t` : text);
    }
    const body: Record<string, unknown> = {
      instruction: proposalRandom.chance(0.85) ? "Edit the analysis" : randomText(proposalRandom),
    };
    if (proposalRandom.chance(0.3))
      body.model = proposalRandom.pick(["mistral:7b", null, "", "llama3.1:8b"]);
    proposalSteps.push(
      proposalGenerate(
        body,
        fetch,
        proposalRandom.chance(0.04) ? proposalRandom.pick(["missing-analysis", "%20", "AFB08242-255A-420F-A383-B69D512D48CD"]) : undefined,
      ),
    );
  }

  const settingRandom = new Random(0x5e77);
  const settingSteps: ParityStep[] = [];
  const keys = [
    ...new Set(
      settings.steps.map((step) =>
        decodeURIComponent(step.path.split("/")[3] ?? ""),
      ),
    ),
  ].filter((key) => key !== "" && !key.startsWith("?"));
  for (const step of mutatedSteps(settingRandom, settings.steps, 3)) {
    settingSteps.push(step);
    if (settingRandom.chance(0.15)) {
      const key = settingRandom.chance(0.8)
        ? settingRandom.pick(keys)
        : randomText(settingRandom, 3);
      settingSteps.push(read(encodeURIComponent(key)));
    }
    if (settingRandom.chance(0.03))
      settingSteps.push(list(randomQuery(settingRandom, ["withBaselines"])));
  }
  settingSteps.push(list("?withBaselines=true"));

  const rateRandom = new Random(0xfe);
  const ecbStatus = [200, 200, 200, 200, 404, 500];
  if (rates.fetch === undefined)
    throw new Error("exchange-rates has no provider answers");
  const rateSteps: ParityStep[] = [
    { ...ratesRefresh, fetch: rates.fetch },
    ratesList("?db_only=true"),
  ];
  for (let i = 0; i < 80; i++) {
    rateSteps.push({
      ...ratesRefresh,
      fetch: {
        [ECB_DAILY]: {
          status: rateRandom.pick(ecbStatus),
          body: randomEcbXml(rateRandom),
        },
        [ER_API_LATEST]: {
          status: rateRandom.pick(ecbStatus),
          body: randomErApi(rateRandom),
        },
      },
    });
    rateSteps.push(
      ratesList(
        rateRandom.chance(0.8)
          ? "?db_only=true"
          : randomQuery(rateRandom, ["db_only"]),
      ),
    );
  }

  // The create and update bodies mutated, between random list queries and
  // updates or deletes of random ids, so later steps meet what earlier ones wrote.
  const accountRandom = new Random(0xacc7);
  const ids = [
    "1",
    "2",
    "3",
    "4",
    "5",
    "6",
    "7",
    "8",
    "9",
    "0",
    "999",
    "abc",
    "1.5",
    "01",
    "2147483648",
  ];
  const accountSteps: ParityStep[] = [];
  for (const step of mutatedSteps(accountRandom, accountArea.steps, 3)) {
    accountSteps.push(
      step.method === "PATCH" && accountRandom.chance(0.3)
        ? accountUpdate(accountRandom.pick(ids), step.body)
        : step,
    );
    if (accountRandom.chance(0.15))
      accountSteps.push(
        accounts(randomQuery(accountRandom, ["active", "limit", "offset"])),
      );
    if (accountRandom.chance(0.04))
      accountSteps.push(accountDelete(accountRandom.pick(ids)));
  }
  accountSteps.push(accounts("?active=all"));

  // The category bodies mutated; node updates and merges sometimes aimed at
  // random ids, with random list queries, tree reads and node deletes between.
  const categoryRandom = new Random(0xca7e);
  const categorySteps: ParityStep[] = [];
  for (const step of mutatedSteps(categoryRandom, categoryArea.steps, 3)) {
    if (step.operationId === "updateCategoryNode" && categoryRandom.chance(0.3))
      categorySteps.push(nodeUpdate(categoryRandom.pick(ids), step.body));
    else if (
      step.operationId === "mergeCategoryNode" &&
      categoryRandom.chance(0.3)
    )
      categorySteps.push(nodeMerge(categoryRandom.pick(ids), step.body));
    else categorySteps.push(step);
    if (categoryRandom.chance(0.12))
      categorySteps.push(
        categories(
          randomQuery(categoryRandom, [
            "active",
            "general",
            "detail",
            "search",
            "limit",
            "offset",
          ]),
        ),
      );
    if (categoryRandom.chance(0.05)) categorySteps.push(categoryTree);
    if (categoryRandom.chance(0.04))
      categorySteps.push(nodeDelete(categoryRandom.pick(ids)));
  }
  categorySteps.push(categoryTree, categories("?active=false"));

  // The recipient and pattern bodies mutated; writes sometimes aimed at random
  // ids, with random list queries, reads, unmerges and deletes between.
  const recipientRandom = new Random(0x2ec1);
  const recipientSteps: ParityStep[] = [];
  for (const step of mutatedSteps(recipientRandom, recipientArea.steps, 3)) {
    const target = recipientRandom.chance(0.3)
      ? recipientRandom.pick(ids)
      : undefined;
    if (target !== undefined && step.operationId === "updateRecipient")
      recipientSteps.push(recipientUpdate(target, step.body));
    else if (target !== undefined && step.operationId === "mergeRecipient")
      recipientSteps.push(recipientMerge(target, step.body));
    else if (
      target !== undefined &&
      step.operationId === "updateRecipientPattern"
    )
      recipientSteps.push(patternUpdate("1", target, step.body));
    else recipientSteps.push(step);
    if (recipientRandom.chance(0.12))
      recipientSteps.push(
        recipients(
          randomQuery(recipientRandom, [
            "active",
            "name",
            "search",
            "sort_by",
            "sort_dir",
            "default_category_id",
            "uncategorized",
            "limit",
            "offset",
          ]),
        ),
      );
    if (recipientRandom.chance(0.05))
      recipientSteps.push(recipientRead(recipientRandom.pick(ids)));
    if (recipientRandom.chance(0.04))
      recipientSteps.push(recipientUnmerge(recipientRandom.pick(ids)));
    if (recipientRandom.chance(0.03))
      recipientSteps.push(recipientDelete(recipientRandom.pick(ids)));
    if (recipientRandom.chance(0.03))
      recipientSteps.push(patternList(recipientRandom.pick(ids)));
  }
  recipientSteps.push(recipients("?active=false&limit=1000"), patternList("1"));

  // Reads only: random list queries and reads of random ids.
  const transactionRandom = new Random(0x7a11);
  const transactionSteps: ParityStep[] = [];
  for (let i = 0; i < 200; i++) {
    transactionSteps.push(
      transactions(randomQuery(transactionRandom, TRANSACTION_QUERY_KEYS)),
    );
    if (transactionRandom.chance(0.1))
      transactionSteps.push(transactionRead(transactionRandom.pick(ids)));
  }

  // The planned-payments area's writes: mutated execute bodies, executes aimed at
  // random ids, deletes now and then, with random list, totals and suggestion reads
  // between, all under the area's fixed clock.
  const plannedRandom = new Random(0x91a3);
  const plannedSteps: ParityStep[] = [];
  const executeIds = [
    "1",
    "3",
    "4",
    "5",
    "6",
    "8",
    "10",
    "11",
    "12",
    "13",
    "0",
    "-1",
    "abc",
    "1e3",
    "999",
  ];
  const transactionIds = [
    "101",
    "102",
    "103",
    "104",
    "105",
    "106",
    "0",
    "-1",
    "abc",
    "1.5",
    "999",
    "2147483648",
  ];
  const plannedPasses = mutatedSteps(plannedRandom, plannedArea.steps, 3);
  // Three passes of the mutated bodies: the area writes, so the corpus needs the
  // hundreds of steps the hand-written one cannot reach.
  const plannedRounds = [0, 1, 2].flatMap(() => plannedPasses);
  for (const step of plannedRounds) {
    if (
      step.operationId === "executePlannedTransaction" &&
      plannedRandom.chance(0.25)
    ) {
      plannedSteps.push({
        operationId: "executePlannedTransaction",
        method: "POST",
        path: `/api/planned-transactions/${plannedRandom.pick(executeIds)}/execute`,
        body: step.body,
      });
    } else {
      plannedSteps.push(step);
    }
    if (plannedRandom.chance(0.12)) {
      plannedSteps.push({
        operationId: "getPlannedTransactions",
        method: "GET",
        path: `/api/planned-transactions${randomQuery(plannedRandom, [
          "start_date",
          "end_date",
          "bank_account",
          "account_id",
          "category_id",
          "recipient_id",
          "is_recurring",
          "is_executed",
          "search",
          "active",
          "limit",
          "offset",
        ])}`,
      });
    }
    if (plannedRandom.chance(0.05)) {
      plannedSteps.push({
        operationId: "getPlannedTotals",
        method: "GET",
        path: `/api/planned-transactions/totals${randomQuery(plannedRandom, ["currency"])}`,
      });
    }
    if (plannedRandom.chance(0.05)) {
      plannedSteps.push({
        operationId: "getPlannedMatchSuggestions",
        method: "GET",
        path: "/api/planned-transactions/match-suggestions",
      });
    }
    if (plannedRandom.chance(0.02)) {
      plannedSteps.push({
        operationId: "executePlannedTransaction",
        method: "POST",
        path: `/api/planned-transactions/${plannedRandom.pick(executeIds)}/execute`,
        body: { executed_transaction_id: plannedRandom.pick(transactionIds) },
      });
    }
    if (plannedRandom.chance(0.04)) {
      plannedSteps.push({
        operationId: "deletePlannedTransaction",
        method: "DELETE",
        path: `/api/planned-transactions/${plannedRandom.pick(executeIds)}`,
      });
    }
  }
  // The upload area's mutations: uploads with mutated multipart fields, file
  // names, content types and CSV contents, with batch reads between so a wrong
  // staged state shows up as a difference. Every bank name routes to a real
  // adapter or fails the pipeline's own validation — an unknown name is the
  // pipeline's 500, which the corpus cannot replay usefully.
  const uploadRandom = new Random(0x7a16e);
  const uploadSteps: ParityStep[] = [];
  const uploadBankNames = ["kbc", "KBC", "K B C", "kbc ", "", "  "];
  const uploadFileNames = [
    "a.csv",
    "b.CSV",
    "c.txt",
    "x.tar.gz",
    " sta-p až 1.csv",
    "UP.CSV",
  ];
  const uploadContentTypes = [
    "text/csv",
    "text/plain",
    "application/vnd.ms-excel",
    "application/octet-stream",
    "",
    "application/json",
  ];
  const uploadDates = [
    "10/07/2024",
    "10/13/2024",
    "31/12/2024",
    "",
    "aa/bb/cccc",
    "1/2/2024",
    "2024-07-10",
  ];
  const uploadAmounts = [
    "-1,25",
    "0,00",
    "9,95",
    "-0,01",
    "1e3,45",
    "",
    "abc",
    "12",
  ];
  const uploadCounterparties = [
    "DupCoffee",
    "DUPCOFFEE",
    "fresh place x2c",
    "Fresh Café",
    "",
    "   ",
    "Стамбул food",
    "Dup Coffee",
  ];
  const uploadCustomBodies = (): Record<string, string> => {
    const fields: Record<string, string> = {};
    if (uploadRandom.chance(0.92))
      fields.bank_name = uploadRandom.pick(uploadBankNames);
    if (uploadRandom.chance(0.8))
      fields.date_format = uploadRandom.pick([
        "%Y-%m-%d",
        "%d/%m/%Y",
        "",
        "Y-m-d",
      ]);
    if (uploadRandom.chance(0.8))
      fields.date_column = uploadRandom.pick([
        "Date",
        "date",
        "Datum",
        "",
        "  ",
      ]);
    if (uploadRandom.chance(0.8))
      fields.recipient_column = uploadRandom.pick([
        "Name",
        "Naam",
        "",
        "Payee",
      ]);
    if (uploadRandom.chance(0.8))
      fields.amount_column = uploadRandom.pick(["Amount", "Bedrag", "", "Amt"]);
    if (uploadRandom.chance(0.4))
      fields.memo_column = uploadRandom.pick(["Memo", "", "Note"]);
    if (uploadRandom.chance(0.3))
      fields.number_format = uploadRandom.pick([
        "auto",
        "dot",
        "comma",
        "weird",
      ]);
    if (uploadRandom.chance(0.3))
      fields.separator = uploadRandom.pick([",", ";", ";;", "\t", ",,"]);
    if (uploadRandom.chance(0.3))
      fields.skip_rows = uploadRandom.pick(["0", "1", "-2", "3", "abc"]);
    if (uploadRandom.chance(0.2))
      fields.encoding = uploadRandom.pick(["utf-8", "latin1", "", "utf8"]);
    return fields;
  };
  const uploadBatchIds = ["1", "2", "3", "4", "10", "999", "0", "abc", "1e3"];
  const uploadCsvContent = (): string => {
    if (uploadRandom.chance(0.15))
      return "\uFEFFgarbage header;line;with\nno structure";
    const rows: string[] = [];
    const count = 1 + uploadRandom.int(3);
    for (let r = 0; r < count; r++) {
      rows.push(
        kbcLine(
          uploadRandom.pick(uploadDates),
          uploadRandom.pick(uploadAmounts),
          uploadRandom.pick(["100,00", "", "-5,00"]),
          uploadRandom.chance(0.5) ? "" : "1,00",
          uploadRandom.chance(0.5) ? "" : "2,00",
          uploadRandom.pick(uploadCounterparties),
        ),
      );
    }
    return rows.join("");
  };
  const uploadRecipientsContent = (): string => {
    const rows: string[] = ["name,category,bank_account,address"];
    const count = 1 + uploadRandom.int(3);
    for (let r = 0; r < count; r++) {
      rows.push(
        [
          uploadRandom.pick(uploadCounterparties),
          uploadRandom.pick([
            "FOOD:GROCERIES",
            "IMPORT:MUT",
            "no colon here",
            "",
            "general:",
            ":detail",
          ]),
          uploadRandom.chance(0.3)
            ? uploadRandom.pick(["BE10", "", "abc"])
            : "",
          uploadRandom.chance(0.3)
            ? uploadRandom.pick(["Street 1", "", "x;s"])
            : "",
        ].join(","),
      );
    }
    return rows.join("\n");
  };
  const uploadCategoriesContent = (): string => {
    const rows: string[] = ["category,description"];
    const count = 1 + uploadRandom.int(3);
    for (let r = 0; r < count; r++) {
      rows.push(
        [
          uploadRandom.pick([
            "IMPORT:MUT" + r,
            "no colon",
            "",
            "gen:eral",
            "FOOD:GROCERIES",
            "INTER:SPIØ",
          ]),
          uploadRandom.pick(["", "d", "x;s"] as string[]),
        ].join(","),
      );
    }
    return rows.join("\n");
  };
  const withMultipart = (
    operationId: string,
    path: string,
    content: string,
  ): ParityStep => {
    if (uploadRandom.chance(0.08)) {
      // No file part at all: the route's "No file uploaded" answer.
      return csvUploadStep(operationId, path, {
        filename: "",
        content: "",
        fields: uploadCustomBodies(),
      });
    }
    return csvUploadStep(operationId, path, {
      filename: uploadRandom.pick(uploadFileNames),
      contentType: uploadRandom.pick(uploadContentTypes),
      content,
      fields: uploadCustomBodies(),
    });
  };
  for (let i = 0; i < 430; i++) {
    const roll = uploadRandom.next();
    if (roll < 0.5) {
      uploadSteps.push(
        withMultipart("importCsv", "/api/import/csv", uploadCsvContent()),
      );
    } else if (roll < 0.68) {
      uploadSteps.push(
        withMultipart(
          "importCsvCustom",
          "/api/import/csv/custom",
          "Date,Name,Amount,Memo\n2024-07-01,FreshCustom,10.50,Custom memo\n2024-07-02,Second,\x221,\n",
        ),
      );
    } else if (roll < 0.85) {
      uploadSteps.push(
        withMultipart(
          "importRecipients",
          "/api/import/recipients",
          uploadRecipientsContent(),
        ),
      );
    } else {
      uploadSteps.push(
        withMultipart(
          "importCategories",
          "/api/import/categories",
          uploadCategoriesContent(),
        ),
      );
    }
    if (uploadRandom.chance(0.1)) {
      // The batch list grows with every upload, so the corpus keeps each read
      // a bounded page; the preview reads carry the staged state.
      uploadSteps.push(batches("?limit=5&offset=0"));
    }
    if (uploadRandom.chance(0.08)) {
      uploadSteps.push(batchPreview(uploadRandom.pick(uploadBatchIds)));
    }
  }
  uploadSteps.push(
    batches("?limit=5"),
    batchPreview("2"),
    withMultipart("importCsv", "/api/import/csv", uploadCsvContent()),
    withMultipart(
      "importCsvStream",
      "/api/import/csv/stream",
      kbcLine("01/06/2025", "-1,00", "99,00", "", "1,00", "DupCoffee"),
    ),
    batches("?limit=5"),
  );

  plannedSteps.push(
    {
      operationId: "getPlannedTransactions",
      method: "GET",
      path: "/api/planned-transactions?limit=100",
    },
    {
      operationId: "getPlannedTotals",
      method: "GET",
      path: "/api/planned-transactions/totals",
    },
    {
      operationId: "getPlannedMatchSuggestions",
      method: "GET",
      path: "/api/planned-transactions/match-suggestions",
    },
  );

  // The accounts hub totals (`accountTotalsService.ts`): every hand-written query branch,
  // then seeded random query strings and hostile currency values over the route's
  // single `currency` key.
  const accountTotalsRandom = new Random(0x707a);
  const totals = (query = ""): ParityStep => ({
    operationId: "getAccountTotals",
    method: "GET",
    path: `/api/accounts/totals${query}`,
  });
  const TOTALS_CURRENCIES = [
    "",
    "USD",
    "usd",
    "EUR",
    "eur",
    "GBP",
    "JPY",
    "jpy",
    "XYZ",
    "SEK",
    "usdt",
    "123",
    "US$",
    "eu ro",
    "1e3",
    "Infinity",
    "null",
  ];
  const accountTotalsSteps: ParityStep[] = [
    totals(),
    totals("?currency=USD"),
    totals("?currency=usd"),
    totals("?currency="),
    totals("?currency=XYZ"),
    totals("?currency=USDT"),
    totals("?currency=123"),
    totals("?currency=%20USD%20"),
    totals("?currency=Jpy"),
    totals("?target_currency=USD"),
    totals("?currency=EUR&currency=USD"),
  ];
  while (accountTotalsSteps.length < 220) {
    if (accountTotalsRandom.chance(0.4)) {
      accountTotalsSteps.push(
        totals(
          `?${randomQuery(accountTotalsRandom, [
            "currency",
            "target_currency",
            "limit",
          ])}`,
        ),
      );
    } else if (accountTotalsRandom.chance(0.5)) {
      accountTotalsSteps.push(
        totals(
          `?currency=${encodeURIComponent(accountTotalsRandom.pick(TOTALS_CURRENCIES))}`,
        ),
      );
    } else {
      accountTotalsSteps.push(
        totals(
          `?currency=${encodeURIComponent(randomText(accountTotalsRandom, 3))}`,
        ),
      );
    }
  }

  // The bank-balances aggregation: every hand-written query branch, then seeded
  // random query strings and hostile currency values over the route's
  // `currency`/`target_currency` keys.
  const bankBalancesRandom = new Random(0x6a1e);
  const bankBalances = (query = ""): ParityStep => ({
    operationId: "getBankBalances",
    method: "GET",
    path: `/api/aggregations/bank-balances${query}`,
  });
  const BANK_CURRENCIES = [
    "",
    "USD",
    "usd",
    "EUR",
    "eur",
    "GBP",
    "JPY",
    "jpy",
    "XYZ",
    "SEK",
    "usdt",
    "123",
    "US$",
    "eu ro",
    "1e3",
    "Infinity",
    "null",
  ];
  const bankBalancesHandWritten: ParityStep[] = [
    bankBalances(),
    bankBalances("?currency=USD"),
    bankBalances("?currency=usd"),
    bankBalances("?currency="),
    bankBalances("?currency=XYZ"),
    bankBalances("?currency=USDT"),
    bankBalances("?currency=123"),
    bankBalances("?currency=%20USD%20"),
    bankBalances("?target_currency=USD"),
    bankBalances("?target_currency=usd"),
    bankBalances("?currency=USD&currency=EUR"),
  ];
  const bankBalancesSteps: ParityStep[] = [...bankBalancesHandWritten];
  while (bankBalancesSteps.length < 220) {
    if (bankBalancesRandom.chance(0.4)) {
      bankBalancesSteps.push(
        bankBalances(
          `?${randomQuery(bankBalancesRandom, [
            "currency",
            "target_currency",
            "limit",
          ])}`,
        ),
      );
    } else if (bankBalancesRandom.chance(0.5)) {
      bankBalancesSteps.push(
        bankBalances(
          `?${bankBalancesRandom.chance(0.5) ? "currency" : "target_currency"}=${encodeURIComponent(
            bankBalancesRandom.pick(BANK_CURRENCIES),
          )}`,
        ),
      );
    } else {
      bankBalancesSteps.push(
        bankBalances(
          `?currency=${encodeURIComponent(randomText(bankBalancesRandom, 3))}`,
        ),
      );
    }
  }

  // ── The P25 AI areas' mutations ──────────────────────────────────────────────
  //
  // The three corpora the AI sub-phases landed without (section 6b): the conversation
  // CRUD, the model residency hints against the stubbed loopback Ollama, and the chat
  // stream. The chat one keeps the corpus's determinism rules: the clock stays fixed and
  // no step ever reads or retries a conversation after a fresh turn in the same run, so
  // the rows a turn appends (one shared timestamp) are never ordered against each other.
  const conversationRandom = new Random(0x5a17);
  const conversationIds = [
    "11111111-1111-4111-8111-111111111111",
    "22222222-2222-4222-8222-222222222222",
    "33333333-3333-4333-8333-333333333333",
    "99999999-9999-4999-8999-999999999999",
    "AAAAAAAA-1111-4111-8111-111111111111",
    "not-a-uuid",
    "0",
    "-1",
    "abc",
    "1e3",
    "2147483648",
    "",
  ];
  const conversationTitles: unknown[] = [
    "Tax questions",
    "  Padded  ",
    "",
    "x".repeat(200),
    "x".repeat(201),
    "Groceries éü month",
    5,
    null,
    [],
    {},
    true,
  ];
  const conversationModels: unknown[] = [
    "llama3.1:8b",
    "mistral:7b",
    "",
    " ",
    null,
    5,
    [],
    "x".repeat(201),
    "llama3.1:8b",
  ];
  const conversationSteps: ParityStep[] = [
    ...mutatedSteps(conversationRandom, aiConversationsArea.steps, 3),
  ];
  for (let i = 0; i < 430; i++) {
    const roll = conversationRandom.next();
    if (roll < 0.3) {
      const body: Record<string, unknown> = {};
      if (conversationRandom.chance(0.9)) {
        body.title = conversationRandom.pick(conversationTitles);
      }
      if (conversationRandom.chance(0.5)) {
        body.model = conversationRandom.pick(conversationModels);
      }
      if (conversationRandom.chance(0.06)) {
        body[conversationRandom.pick(["extra", "title"])] = randomValue(
          conversationRandom,
          1,
        );
      }
      conversationSteps.push({
        operationId: "createAiConversation",
        method: "POST",
        path: "/api/ai/conversations",
        body,
      });
    } else if (roll < 0.45) {
      const id = conversationRandom.pick(conversationIds);
      const body: Record<string, unknown> = {};
      if (conversationRandom.chance(0.9)) {
        body.title = conversationRandom.pick(conversationTitles);
      }
      if (conversationRandom.chance(0.2)) {
        body.model = conversationRandom.pick(conversationModels);
      }
      conversationSteps.push({
        operationId: "updateAiConversation",
        method: "PATCH",
        path: `/api/ai/conversations/${id}`,
        body,
      });
    } else if (roll < 0.52) {
      conversationSteps.push({
        operationId: "deleteAiConversation",
        method: "DELETE",
        path: `/api/ai/conversations/${conversationRandom.pick(conversationIds)}`,
      });
    } else if (roll < 0.8) {
      const query = randomQuery(conversationRandom, ["limit", "offset"]);
      conversationSteps.push({
        operationId: "getAiConversations",
        method: "GET",
        path: `/api/ai/conversations${query}`,
      });
    } else {
      conversationSteps.push({
        operationId: "getAiConversation",
        method: "GET",
        path: `/api/ai/conversations/${conversationRandom.pick(conversationIds)}`,
      });
    }
  }

  const aiModelsRandom = new Random(0x6b2d);
  const modelBodies: Record<string, unknown>[] = [
    {},
    { model: "llama3.1:8b" },
    { model: "" },
    { model: " " },
    { model: 5 },
    { model: null },
    { model: [] },
    { model: {} },
    { model: "x".repeat(201) },
    { model: "nomic-embed-text" },
    { model: "Mistral:7b" },
    { model: "1e3" },
    { model: "0" },
  ];
  const aiModelsSteps: ParityStep[] = [];
  for (let i = 0; i < 230; i++) {
    const roll = aiModelsRandom.next();
    if (roll < 0.3) {
      aiModelsSteps.push({
        operationId: "getAiStatus",
        method: "GET",
        path: "/api/ai/status",
      });
    } else if (roll < 0.6) {
      aiModelsSteps.push({
        operationId: "getAiModels",
        method: "GET",
        path: "/api/ai/models",
      });
    } else if (roll < 0.85) {
      let body: Record<string, unknown> = aiModelsRandom.pick(modelBodies);
      if (aiModelsRandom.chance(0.3)) {
        const mutated = mutate(aiModelsRandom, body);
        if (
          typeof mutated === "object" &&
          mutated !== null &&
          !Array.isArray(mutated)
        ) {
          body = mutated as Record<string, unknown>;
        }
      }
      aiModelsSteps.push({
        operationId: "warmAiModel",
        method: "POST",
        path: "/api/ai/model/warm",
        body,
      });
    } else {
      let body: Record<string, unknown> = aiModelsRandom.pick(modelBodies);
      if (aiModelsRandom.chance(0.3)) {
        const mutated = mutate(aiModelsRandom, body);
        if (
          typeof mutated === "object" &&
          mutated !== null &&
          !Array.isArray(mutated)
        ) {
          body = mutated as Record<string, unknown>;
        }
      }
      aiModelsSteps.push({
        operationId: "releaseAiModel",
        method: "POST",
        path: "/api/ai/model/release",
        body,
      });
    }
  }

  const chatRandom = new Random(0x7e40);
  const chatConversationIds = [
    "11111111-1111-4111-8111-111111111111",
    "22222222-2222-4222-8222-222222222222",
    "33333333-3333-4333-8333-333333333333",
    "99999999-9999-4999-8999-999999999999",
    "not-a-uuid",
    "",
  ];
  const chatMessages: unknown[] = [
    "What did I spend on groceries?",
    "Summarize my portfolio.",
    "How much did I save this year?",
    "x".repeat(4000),
    "x".repeat(4001),
    "",
    "   ",
    5,
    null,
    [],
    {},
  ];
  const chatModels: unknown[] = [
    "llama3.1:8b",
    " ",
    5,
    null,
    "x".repeat(201),
    "mistral:7b",
  ];
  const chatFlags: unknown[] = [true, false, "yes", 1, null, [], {}];
  const aiChatSteps: ParityStep[] = [
    // The hand-written corpus's per-step stubs are dropped: the area-level stub below
    // serves every step, so no step replaces the recorder's map.
    ...mutatedSteps(chatRandom, aiChatArea.steps, 3).map(
      ({ fetch: _fetch, ...rest }) => rest,
    ),
  ];
  for (let i = 0; i < 420; i++) {
    const body: Record<string, unknown> = {};
    if (chatRandom.chance(0.95)) {
      body.message = chatRandom.pick(chatMessages);
    }
    if (chatRandom.chance(0.9)) {
      body.conversationId = chatRandom.pick(chatConversationIds);
    }
    if (chatRandom.chance(0.3)) {
      body.model = chatRandom.pick(chatModels);
    }
    if (chatRandom.chance(0.2)) {
      body[chatRandom.pick(["useTools", "insightsPreCall", "retryLastTurn"])] =
        chatRandom.pick(chatFlags);
    }
    aiChatSteps.push({
      operationId: "aiChatStream",
      method: "POST",
      path: "/api/ai/chat/stream",
      body,
    });
  }

  // ── The P25 research AI areas' mutations ──────────────────────────────
  //
  // The two corpora the research sub-phase landed without (section 6b): the
  // research document ingests and the investigations. The document one mutates the
  // multipart fields, the file names, the content types and the uploaded bytes, with
  // list reads between; every ingest lands under the fixed clock, so the list's
  // `updated_at desc` tie is the same tie the hand-written corpus already replays
  // (the rows insert in the same order on both sides). The investigation one mutates
  // the strict request, resume and scope bodies over the seeded jobs: a created job's
  // masked id never reaches a later step's path, the steps a resume writes order by
  // `step_id`, and the public research modes stay on their validation errors, so no
  // job the corpus runs ever calls an unstubbed provider.
  const researchDocumentsRandom = new Random(0x7264);
  const researchDocumentIds = [
    "aaaaaaaa-0000-4000-8000-000000000001",
    "99999999-9999-4999-8999-999999999999",
    "AAAAAAAA-0000-4000-8000-000000000001",
    "not-a-uuid",
    "0",
    "abc",
    "1e3",
    "",
  ];
  const researchDocumentFields = [
    "Q1 notes",
    "  Padded  ",
    "",
    "é中文 rocket 🚀",
    "x".repeat(300),
    "a\tb\nc",
  ];
  const researchDocumentNames = [
    "notes.txt",
    "report.pdf",
    "page.html",
    "README.md",
    "data.bin",
    "no-extension",
    "UPPER.TXT",
    "x.csv",
  ];
  const researchDocumentTypes = [
    "text/plain",
    "text/html",
    "text/markdown",
    "application/pdf",
    "application/octet-stream",
    "",
    "text/csv",
    "application/json",
  ];
  const researchDocumentContents = [
    "What were ACME margins in 2024? The gross margin was 42 percent.",
    "# Heading\n\nBody under the heading.",
    "<html><body><p>Gross margin &amp;lt; was 42%.</p><script>evil()</script></body></html>",
    "Multi\n\nparagraph\n\ntext with\n\nmore than\n\nnine\n\nlines\n\nfor the\n\nsplit.",
    "%PDF-1.4 fake pdf bytes",
    "",
    "x".repeat(120),
  ];
  const researchDocumentBytes = (): number[] =>
    researchDocumentsRandom.chance(0.08)
      ? [65, 0, 66]
      : textBytes(
          researchDocumentsRandom.chance(0.85)
            ? researchDocumentsRandom.pick(researchDocumentContents)
            : randomText(researchDocumentsRandom, 40),
        );
  const researchDocumentSteps: ParityStep[] = [];
  for (let i = 0; i < 380; i++) {
    const roll = researchDocumentsRandom.next();
    if (roll < 0.6) {
      const fields: Record<string, string> = {};
      if (researchDocumentsRandom.chance(0.8)) {
        fields.title = researchDocumentsRandom.pick(researchDocumentFields);
      }
      if (researchDocumentsRandom.chance(0.8)) {
        fields.source_name = researchDocumentsRandom.pick(
          researchDocumentFields,
        );
      }
      const files = researchDocumentsRandom.chance(0.06)
        ? []
        : [
            filePart(
              researchDocumentBytes(),
              researchDocumentsRandom.pick(researchDocumentNames),
              researchDocumentsRandom.pick(researchDocumentTypes),
            ),
          ];
      researchDocumentSteps.push({
        operationId: "createAiResearchDocument",
        method: "POST",
        path: "/api/ai-research/documents",
        multipart: { fields, files },
      });
    } else if (roll < 0.8) {
      researchDocumentSteps.push({
        operationId: "listAiResearchDocuments",
        method: "GET",
        path: "/api/ai-research/documents",
      });
    } else {
      researchDocumentSteps.push({
        operationId: "deleteAiResearchDocument",
        method: "DELETE",
        path: `/api/ai-research/documents/${encodeURIComponent(
          researchDocumentsRandom.pick(researchDocumentIds),
        )}`,
      });
    }
  }

  const investigationRandom = new Random(0x7261);
  const investigationIds = [
    "11111111-0000-4000-8000-000000000001",
    "22222222-0000-4000-8000-000000000002",
    "33333333-0000-4000-8000-000000000003",
    "44444444-0000-4000-8000-000000000004",
    "55555555-0000-4000-8000-000000000005",
    "66666666-0000-4000-8000-000000000006",
    "99999999-9999-4999-8999-999999999999",
    "not-a-uuid",
    "0",
    "abc",
    "",
  ];
  const investigationQuestions: unknown[] = [
    "Summarize my balances",
    "Compare my spending this month",
    "What were ACME margins?",
    "",
    "   ",
    "x".repeat(8001),
    5,
    null,
    [],
    {},
  ];
  const investigationWorkspaces: unknown[] = [
    ["budgeting"],
    ["research"],
    ["portfolio"],
    [],
    ["nope"],
    ["budgeting", "research"],
    "budgeting",
    5,
  ];
  const investigationModes: unknown[] = [
    "local-only",
    "public-providers",
    "public-web",
    "cloud",
    5,
    null,
  ];
  const investigationRoutes: unknown[] = ["local", "cloud", 5, null];
  const investigationSymbols: unknown[] = [
    [],
    ["ACME"],
    ["!!!"],
    ["a"],
    ["x".repeat(21)],
    5,
  ];
  const investigationMacroQueries: unknown[] = [
    [],
    ["inflation"],
    [""],
    [5],
    5,
  ];
  const investigationDepths: unknown[] = ["quick", "detailed", "deep", 5, null];
  const investigationLanguages: unknown[] = ["en", "nl", "fr", 5, null];
  const investigationDates: unknown[] = [
    "2026-06-01",
    "2026-06-15",
    "2026-13-01",
    "2026-06-31",
    "01-06-2026",
    "",
    5,
    null,
  ];
  const investigationCurrencies: unknown[] = [
    "EUR",
    "USD",
    "usd",
    "",
    "EU",
    5,
    null,
  ];
  const investigationConstraints: unknown[] = [
    [],
    ["Focus on food"],
    [""],
    5,
    "x",
  ];
  const investigationAccountIds: unknown[] = [
    [],
    [1],
    [0],
    [-1],
    [1.5],
    [9999999999],
    5,
  ];
  const investigationClarifications: unknown[] = [
    "This month",
    "",
    "  ",
    5,
    null,
    [],
    {},
    "x".repeat(1001),
  ];
  const investigationScopes = (): Record<string, unknown> => {
    const scope: Record<string, unknown> = {
      workspaces: investigationRandom.pick(investigationWorkspaces),
    };
    if (investigationRandom.chance(0.6))
      scope.accountIds = investigationRandom.pick(investigationAccountIds);
    if (investigationRandom.chance(0.6))
      scope.dateFrom = investigationRandom.pick(investigationDates);
    if (investigationRandom.chance(0.6))
      scope.dateTo = investigationRandom.pick(investigationDates);
    if (investigationRandom.chance(0.5))
      scope.currency = investigationRandom.pick(investigationCurrencies);
    if (investigationRandom.chance(0.3))
      scope.constraints = investigationRandom.pick(investigationConstraints);
    if (investigationRandom.chance(0.2))
      scope.extra = randomValue(investigationRandom, 1);
    return scope;
  };
  const investigationBodies = (): Record<string, unknown> => {
    const body: Record<string, unknown> = {};
    if (investigationRandom.chance(0.95))
      body.question = investigationRandom.pick(investigationQuestions);
    const mode = investigationRandom.pick(investigationModes);
    if (investigationRandom.chance(0.6)) body.researchMode = mode;
    // The public modes stay on their validation errors: a public-web body never
    // carries a publicWebQuery and a public-providers body never carries symbols or
    // macro queries, so every job the corpus runs stays local-only.
    if (mode !== "public-providers" && investigationRandom.chance(0.4))
      body.publicSymbols = investigationRandom.pick(investigationSymbols);
    if (mode !== "public-providers" && investigationRandom.chance(0.4))
      body.publicMacroQueries = investigationRandom.pick(
        investigationMacroQueries,
      );
    if (investigationRandom.chance(0.2))
      body.clarification = investigationRandom.pick(
        investigationClarifications,
      );
    if (investigationRandom.chance(0.2))
      body.depth = investigationRandom.pick(investigationDepths);
    if (investigationRandom.chance(0.2))
      body.language = investigationRandom.pick(investigationLanguages);
    if (investigationRandom.chance(0.2))
      body.route = investigationRandom.pick(investigationRoutes);
    if (investigationRandom.chance(0.9)) body.scope = investigationScopes();
    if (investigationRandom.chance(0.1))
      body[investigationRandom.pick(["extra", "savedAnalysisId", "model"])] =
        randomValue(investigationRandom, 1);
    return body;
  };
  const resumeBodies = (): Record<string, unknown> => {
    const body: Record<string, unknown> = {};
    if (investigationRandom.chance(0.7))
      body.clarification = investigationRandom.pick(
        investigationClarifications,
      );
    if (investigationRandom.chance(0.7)) body.scope = investigationScopes();
    if (investigationRandom.chance(0.1))
      body[investigationRandom.pick(["extra", "clarification"])] = randomValue(
        investigationRandom,
        1,
      );
    return body;
  };
  const investigationSteps: ParityStep[] = [];
  for (let i = 0; i < 380; i++) {
    const roll = investigationRandom.next();
    if (roll < 0.5) {
      investigationSteps.push({
        operationId: "createAiInvestigation",
        method: "POST",
        path: "/api/ai-research/investigations",
        body: investigationBodies(),
      });
    } else if (roll < 0.65) {
      investigationSteps.push({
        operationId: "getAiInvestigation",
        method: "GET",
        path: `/api/ai-research/investigations/${encodeURIComponent(
          investigationRandom.pick(investigationIds),
        )}`,
      });
    } else if (roll < 0.85) {
      investigationSteps.push({
        operationId: "resumeAiInvestigation",
        method: "POST",
        path: `/api/ai-research/investigations/${investigationRandom.pick([
          "11111111-0000-4000-8000-000000000001",
          "44444444-0000-4000-8000-000000000004",
        ])}/resume`,
        body: resumeBodies(),
      });
    } else if (roll < 0.95) {
      investigationSteps.push({
        operationId: "cancelAiInvestigation",
        method: "POST",
        path: `/api/ai-research/investigations/${encodeURIComponent(
          investigationRandom.pick(investigationIds),
        )}/cancel`,
      });
    } else {
      investigationSteps.push({
        operationId: "deleteAiInvestigation",
        method: "DELETE",
        path: `/api/ai-research/investigations/${encodeURIComponent(
          investigationRandom.pick(investigationIds),
        )}`,
      });
    }
  }

  // ── The P26 admin database area's mutations ────────────────────────────────
  //
  // Random schema reads, browse queries (filters, sort, cursors) and row edits
  // against the corpus's seeded tables. The materialized-view base tables
  // (transactions, recipients, categories) stay out: a committed edit schedules
  // the debounced refresh, which a run this long would fire mid-corpus.
  const adminDbRandom = new Random(0xa4d6);
  const adminTables = [
    "tags",
    "watchlist",
    "belgian_inflation_rates",
    "ai_conversations",
    "user_settings",
    "mv_monthly_summary",
    "attachments",
  ];
  const adminTableIds = [
    "1",
    "2",
    "3",
    "10",
    "999",
    "0",
    "-1",
    "abc",
    "1e3",
    "",
  ];
  const adminFilterColumns = [
    "id",
    "slug",
    "color",
    "is_active",
    "created_at",
    "nope",
    "",
  ];
  const adminFilterOps = [
    "eq",
    "ne",
    "lt",
    "lte",
    "gt",
    "gte",
    "contains",
    "startsWith",
    "isnull",
    "notnull",
    "regex",
    "",
  ];
  const adminFilterValues: unknown[] = [
    1,
    0,
    -1,
    1.5,
    true,
    false,
    null,
    "",
    "editor-a",
    "ITOR",
    "2026",
    "not a number",
    [],
    {},
  ];
  const adminSortColumns = ["id", "slug", "color", "nope", ""];
  const adminDirs = ["asc", "desc", "DESC", "ASC", "nope", ""];
  const adminMutateOps = ["insert", "update", "delete", "upsert", ""];
  const adminColumnValues: unknown[] = [
    "editor-x",
    "  padded  ",
    "#00aaff",
    "",
    null,
    5,
    -1,
    1.25,
    true,
    false,
    "yes",
    "off",
    "2026-06-01",
    "2026-13-40",
    "x".repeat(60),
    [],
    {},
  ];

  /** One random `filters` parameter: a JSON array of structured clauses, or a
   * string the route's JSON.parse rejects (the Swift side answers with the same
   * JavaScriptCore message). */
  function adminFilters(random: Random): string {
    if (random.chance(0.15)) return encodeURIComponent(randomText(random, 3));
    const count = 1 + random.int(3);
    const filters: unknown[] = [];
    for (let i = 0; i < count; i++) {
      const filter: Record<string, unknown> = {
        column: random.pick(adminFilterColumns),
      };
      if (random.chance(0.8)) filter.op = random.pick(adminFilterOps);
      if (random.chance(0.8)) filter.value = random.pick(adminFilterValues);
      filters.push(filter);
    }
    return encodeURIComponent(JSON.stringify(filters));
  }

  const adminDbSteps: ParityStep[] = [
    ...mutatedSteps(adminDbRandom, adminDatabaseArea.steps, 3),
  ];
  for (let i = 0; i < 430; i++) {
    const roll = adminDbRandom.next();
    const table = adminDbRandom.pick(adminTables);
    if (roll < 0.12) {
      adminDbSteps.push({
        operationId: "adminGetTableSchema",
        method: "GET",
        path: `/api/admin/database/tables/${encodeURIComponent(
          adminDbRandom.chance(0.85) ? table : randomText(adminDbRandom, 2),
        )}/schema`,
      });
    } else if (roll < 0.5) {
      const query: string[] = [];
      if (adminDbRandom.chance(0.7))
        query.push(
          `limit=${encodeURIComponent(adminDbRandom.pick(adminTableIds))}`,
        );
      if (adminDbRandom.chance(0.4))
        query.push(
          `orderBy=${encodeURIComponent(adminDbRandom.pick(adminSortColumns))}`,
        );
      if (adminDbRandom.chance(0.4))
        query.push(`dir=${encodeURIComponent(adminDbRandom.pick(adminDirs))}`);
      if (adminDbRandom.chance(0.6))
        query.push(`filters=${adminFilters(adminDbRandom)}`);
      if (adminDbRandom.chance(0.1))
        query.push(`where=${encodeURIComponent(randomText(adminDbRandom, 2))}`);
      adminDbSteps.push({
        operationId: "adminGetTableRows",
        method: "GET",
        path:
          `/api/admin/database/tables/${encodeURIComponent(table)}/rows` +
          (query.length > 0 ? `?${query.join("&")}` : ""),
      });
    } else if (roll < 0.85) {
      const change: Record<string, unknown> = {
        op: adminDbRandom.pick(adminMutateOps),
      };
      if (adminDbRandom.chance(0.8)) {
        const values: Record<string, unknown> = {};
        for (const column of [
          "slug",
          "color",
          "is_active",
          "name",
          "value",
          "title",
          "unknown_column",
        ]) {
          if (adminDbRandom.chance(0.4))
            values[column] = adminDbRandom.pick(adminColumnValues);
        }
        change.values = values;
      }
      if (adminDbRandom.chance(0.7)) {
        const set: Record<string, unknown> = {};
        for (const column of [
          "slug",
          "color",
          "is_active",
          "name",
          "value",
          "id",
          "unknown_column",
        ]) {
          if (adminDbRandom.chance(0.4))
            set[column] = adminDbRandom.pick(adminColumnValues);
        }
        change.set = set;
      }
      if (adminDbRandom.chance(0.8)) {
        change.pk =
          table === "user_settings"
            ? {
                key: adminDbRandom.pick([
                  "ui.theme",
                  "includeTransfers",
                  "nope",
                  "",
                ]),
              }
            : { id: adminDbRandom.pick(adminTableIds) };
      }
      if (adminDbRandom.chance(0.25))
        change.xmin = adminDbRandom.pick([
          "36d1701e8334204fb0a2f9db58d6fab7",
          "00000000000000000000000000000000",
          "x".repeat(32),
          5,
        ]);
      adminDbSteps.push({
        operationId: "adminMutateTableRows",
        method: "POST",
        path: `/api/admin/database/tables/${encodeURIComponent(table)}/mutate`,
        body: {
          changes: [change],
          ...(adminDbRandom.chance(0.3)
            ? { dryRun: adminDbRandom.chance(0.8) }
            : {}),
        },
      });
    } else {
      const body: Record<string, unknown> = {};
      if (adminDbRandom.chance(0.8))
        body.table = adminDbRandom.chance(0.7)
          ? table
          : randomText(adminDbRandom, 2);
      adminDbSteps.push({
        operationId: "adminDatabaseVacuum",
        method: "POST",
        path: "/api/admin/database/vacuum",
        body,
      });
    }
  }

  // ── The P26 provider-health area's mutations ─────────────────────────────────
  //
  // Random provider names against the probe (the known list, hostile text and
  // path-breaking shapes), probes with step-local answer maps, and health reads
  // between the writes so the upserts' NOW() stamps and failure counters are
  // pinned in order on the fixed clock.
  const adminProbeRandom = new Random(0x7c31);
  const adminProbeNames = [
    "binance",
    "yahoo",
    "kinesis",
    "ecb",
    "open.er-api",
    "statbel",
    "eurostat",
    "twelve_data",
    "finnhub",
    "fmp",
    "alpha_vantage",
    "constructor",
    "toString",
    "nope",
    "",
    "  spaced  ",
    "biNance",
    "BINANCE",
    "a/b",
    "../binance",
    "binance%20",
  ];
  const adminProbeFailures: Record<string, { status: number; body: string }>[] =
    [
      {
        "https://api.binance.com/api/v3/ticker/price?symbol=BTCUSDT": {
          status: 500,
          body: "{}",
        },
      },
      {
        "https://api.binance.com/api/v3/ticker/price?symbol=BTCUSDT": {
          status: 200,
          body: "{}",
        },
        "https://www.ecb.europa.eu/stats/eurofxref/eurofxref-daily.xml": {
          status: 503,
          body: "",
        },
      },
    ];
  const adminProbeSteps: ParityStep[] = [];
  for (let i = 0; i < 210; i++) {
    const roll = adminProbeRandom.next();
    if (roll < 0.75) {
      const step: ParityStep = {
        operationId: "adminProviderProbe",
        method: "POST",
        path: `/api/admin/providers/${encodeURIComponent(
          adminProbeRandom.pick(adminProbeNames),
        )}/probe`,
      };
      if (adminProbeRandom.chance(0.12)) {
        step.fetch = adminProbeRandom.pick(adminProbeFailures);
      }
      adminProbeSteps.push(step);
    } else {
      adminProbeSteps.push({
        operationId: "adminProvidersHealth",
        method: "GET",
        path: "/api/admin/providers/health",
      });
    }
  }

  return {
    "transactions-mutations": {
      ...transactionArea,
      steps: asRecorded(transactionSteps),
    },
    "recipients-mutations": {
      ...recipientArea,
      steps: asRecorded(recipientSteps),
    },
    "categories-mutations": {
      ...categoryArea,
      steps: asRecorded(categorySteps),
    },
    "accounts-mutations": { ...accountArea, steps: asRecorded(accountSteps) },
    "tags-mutations": { ...tags, steps: asRecorded(tagSteps) },
    "settings-mutations": { ...settings, steps: asRecorded(settingSteps) },
    "exchange-rates-mutations": { ...rates, steps: asRecorded(rateSteps) },
    "importParsers-mutations": {
      ...importParsersArea,
      steps: asRecorded(parserStep),
    },
    "investments-mutations": {
      ...investmentsArea,
      steps: asRecorded(investmentSteps),
    },
    "analysisProposalGenerate-mutations": { ...proposalArea, steps: asRecorded(proposalSteps) },
    "investmentWrites-mutations": {
      ...investmentWritesArea,
      steps: asRecorded(investmentWriteSteps),
    },
    "portfolio-transactions-mutations": {
      router: { module: "investments.ts", mountPath: "/api/investments" },
      seed: [
        `INSERT INTO accounts (id, name, display_name, institution, currency, type, liquidity_class, spendable,
           in_net_worth, tax_wrapper, owner, multi_currency_cash, has_cash_sleeve, funding_account_id, is_active,
           closed_at, created_at, updated_at, import_identity) VALUES
          (1, 'Bolero', 'Bolero brokerage', 'Bolero', 'EUR', 'brokerage', 'liquid', 1, 1, 'tax_advantaged', 'me', 0, 1, NULL, 1, NULL,
           '${SEED_TIME}', '${SEED_TIME}', '00000000-0000-4000-8000-00000000aa01'),
          (2, 'Degiro', NULL, 'Degiro', 'USD', 'brokerage', 'liquid', 1, 1, 'none', 'me', 1, 1, NULL, 1, NULL,
           '${SEED_TIME}', '${SEED_TIME}', '00000000-0000-4000-8000-00000000aa02'),
          (3, 'Cash', NULL, NULL, 'EUR', 'checking', 'liquid', 1, 1, 'none', 'me', 0, 1, NULL, 1, NULL,
           '${SEED_TIME}', '${SEED_TIME}', '00000000-0000-4000-8000-00000000aa03')`,
        `INSERT INTO exchange_rates (currency_code, rate_to_eur, rate_date, is_latest, fetched_at, updated_at) VALUES
          ${RATE_ROW("USD", "0.9163", "2025-01-02", 1)},
          ${RATE_ROW("GBP", "1.1541", "2025-01-02", 1)}`,
        `INSERT INTO investments (id, name, symbol, asset_class, currency, current_price, interest_rate,
           is_active, price_provider, notes, created_at, updated_at) VALUES
          (1, 'ACME Corp', 'ACME', 'stock', 'USD', vision_numeric('150.50', 18, 6), NULL,
           1, 'manual', 'usd stock', '${SEED_TIME}', '${SEED_TIME}'),
          (2, 'City Loft', NULL, 'real_estate', 'EUR', vision_numeric('250000', 18, 6), NULL,
           1, 'manual', NULL, '${SEED_TIME}', '${SEED_TIME}')`,
        `INSERT INTO portfolio_transactions (id, investment_id, type, date, amount, units, price_per_unit,
           fees, taxes, currency, fx_rate_to_eur, note, account_id, created_at, updated_at) VALUES
          (1, 1, 'buy', '2024-01-10', vision_numeric('1000', 18, 4), vision_numeric('10', 18, 8),
           vision_numeric('100', 18, 6), vision_numeric('1.5', 18, 4), vision_numeric('0', 18, 4), 'USD',
           vision_numeric('0.9', 20, 10), 'initial buy', 1, '${SEED_TIME}', '${SEED_TIME}'),
          (2, 1, 'dividend', '2024-03-01', vision_numeric('12.25', 18, 4), NULL, NULL,
           vision_numeric('0', 18, 4), vision_numeric('0', 18, 4), 'USD', NULL, NULL, 1,
           '${SEED_TIME}', '${SEED_TIME}'),
          (3, 2, 'rent_income', '2024-02-01', vision_numeric('950.40', 18, 4), NULL, NULL,
           vision_numeric('0', 18, 4), vision_numeric('0', 18, 4), 'EUR', NULL, 'february rent', NULL,
           '${SEED_TIME}', '${SEED_TIME}'),
          (4, 1, 'sell', '2024-05-20', vision_numeric('600', 18, 4), vision_numeric('4', 18, 8),
           vision_numeric('150', 18, 6), vision_numeric('2', 18, 4), vision_numeric('0', 18, 4), 'USD',
           vision_numeric('0.92', 20, 10), 'partial exit', 2, '${SEED_TIME}', '${SEED_TIME}'),
          (5, 1, 'gift', '2024-06-15', vision_numeric('0', 18, 4), vision_numeric('2', 18, 8),
           vision_numeric('0', 18, 6), vision_numeric('0', 18, 4), vision_numeric('0', 18, 4), 'USD',
           NULL, 'inherited shares', 1, '${SEED_TIME}', '${SEED_TIME}')`,
      ],
      now: "2026-11-26T12:00:00.000Z",
      steps: [
        {
          operationId: "getInvestmentTransactions",
          method: "GET",
          path: "/api/investments/1/transactions",
        },
        {
          operationId: "createInvestmentTransaction",
          method: "POST",
          path: "/api/investments/1/transactions",
          body: {
            type: "buy",
            date: "2024-07-01",
            amount: "750",
            units: "5",
            price_per_unit: "150",
            fees: 2.5,
            currency: "usd",
            note: "july top-up",
            account_id: 2,
          },
        },
        {
          operationId: "createInvestmentTransaction",
          method: "POST",
          path: "/api/investments/1/transactions",
          body: {
            type: "dividend",
            date: "2024-07-02",
            amount: 3.75,
            dividend_amount_convention: "gross",
          },
        },
        {
          operationId: "createInvestmentTransaction",
          method: "POST",
          path: "/api/investments/2/transactions",
          body: {
            type: "rent_income",
            date: "2024-03-01",
            amount: "1000",
            is_recurring: true,
            recurrence_interval: "monthly",
            recurrence_end_date: "2024-12-31",
          },
        },
        {
          operationId: "createInvestmentTransaction",
          method: "POST",
          path: "/api/investments/1/transactions",
          body: { type: "buy" },
        },
        {
          operationId: "createInvestmentTransaction",
          method: "POST",
          path: "/api/investments/1/transactions",
          body: {},
        },
        {
          operationId: "createInvestmentTransaction",
          method: "POST",
          path: "/api/investments/1/transactions",
          body: { type: "buy", date: "2024-07-03", amount: "abc" },
        },
        {
          operationId: "createInvestmentTransaction",
          method: "POST",
          path: "/api/investments/1/transactions",
          body: {
            type: "buy",
            date: "2024-07-03",
            amount: "10",
            currency: "euro",
          },
        },
        {
          operationId: "createInvestmentTransaction",
          method: "POST",
          path: "/api/investments/1/transactions",
          body: {
            type: "buy",
            date: "2024-07-03",
            amount: "10",
            account_id: "0x10",
          },
        },
        {
          operationId: "createInvestmentTransaction",
          method: "POST",
          path: "/api/investments/1/transactions",
          body: {
            type: "buy",
            date: "2024-07-03",
            amount: "10",
            account_id: 999,
          },
        },
        {
          operationId: "createInvestmentTransaction",
          method: "POST",
          path: "/api/investments/1/transactions",
          body: { type: "bonus", date: "2024-07-03", amount: "10" },
        },
        {
          operationId: "createInvestmentTransaction",
          method: "POST",
          path: "/api/investments/1/transactions",
          body: { type: "buy", date: "2024-13-45", amount: "10" },
        },
        {
          operationId: "createInvestmentTransaction",
          method: "POST",
          path: "/api/investments/999/transactions",
          body: { type: "buy", date: "2024-07-03", amount: "10" },
        },
        {
          operationId: "getInvestments",
          method: "GET",
          path: "/api/investments?asset_class=stock",
        },
        {
          operationId: "getBulkPortfolioTransactions",
          method: "GET",
          path: "/api/investments/transactions?investment_ids=1,2&limit=50",
        },
        {
          operationId: "updatePortfolioTransaction",
          method: "PATCH",
          path: "/api/investments/transactions/2",
          body: { note: "withholding included" },
        },
        {
          operationId: "updatePortfolioTransaction",
          method: "PATCH",
          path: "/api/investments/transactions/2",
          body: { currency: "" },
        },
        {
          operationId: "updatePortfolioTransaction",
          method: "PATCH",
          path: "/api/investments/transactions/2",
          body: { currency: "usd", date: "2024-03-02" },
        },
        {
          operationId: "updatePortfolioTransaction",
          method: "PATCH",
          path: "/api/investments/transactions/3",
          body: { account_id: null },
        },
        {
          operationId: "updatePortfolioTransaction",
          method: "PATCH",
          path: "/api/investments/transactions/3",
          body: { account_id: "0x10" },
        },
        {
          operationId: "updatePortfolioTransaction",
          method: "PATCH",
          path: "/api/investments/transactions/3",
          body: { account_id: 3 },
        },
        {
          operationId: "updatePortfolioTransaction",
          method: "PATCH",
          path: "/api/investments/transactions/999",
          body: { note: "nothing" },
        },
        {
          operationId: "updatePortfolioTransaction",
          method: "PATCH",
          path: "/api/investments/transactions/abc",
          body: { note: "nothing" },
        },
        {
          operationId: "deletePortfolioTransaction",
          method: "DELETE",
          path: "/api/investments/transactions/12abc",
        },
        {
          operationId: "deletePortfolioTransaction",
          method: "DELETE",
          path: "/api/investments/transactions/4",
        },
        {
          operationId: "deletePortfolioTransaction",
          method: "DELETE",
          path: "/api/investments/transactions/4",
        },
        {
          operationId: "getInvestmentTransactions",
          method: "GET",
          path: "/api/investments/1/transactions?limit=2&offset=1",
        },
        {
          operationId: "bulkRetagPortfolioTransactions",
          method: "PUT",
          path: "/api/investments/transactions/broker",
          body: {
            transaction_ids: [1, 2],
            from_account_id: 1,
            to_account_id: 2,
            idempotency_key: "0f0e0d0c-1a2b-4c3d-9e8f-aabbccddeeff",
          },
        },
        {
          operationId: "bulkRetagPortfolioTransactions",
          method: "PUT",
          path: "/api/investments/transactions/broker",
          body: {
            transaction_ids: [1, 2],
            from_account_id: 1,
            to_account_id: 2,
            idempotency_key: "0f0e0d0c-1a2b-4c3d-9e8f-aabbccddeef1",
          },
        },
        {
          operationId: "bulkRetagPortfolioTransactions",
          method: "PUT",
          path: "/api/investments/transactions/broker",
          body: {
            transaction_ids: [1, 2],
            from_account_id: 2,
            to_account_id: 1,
            idempotency_key: "0f0e0d0c-1a2b-4c3d-9e8f-aabbccddeef2",
          },
        },
        {
          operationId: "bulkRetagPortfolioTransactions",
          method: "PUT",
          path: "/api/investments/transactions/broker",
          body: {
            transaction_ids: [1, 1],
            from_account_id: 2,
            to_account_id: 1,
            idempotency_key: "0f0e0d0c-1a2b-4c3d-9e8f-aabbccddeef3",
          },
        },
        {
          operationId: "bulkRetagPortfolioTransactions",
          method: "PUT",
          path: "/api/investments/transactions/broker",
          body: {
            transaction_ids: [],
            from_account_id: null,
            to_account_id: 1,
            idempotency_key: "0f0e0d0c-1a2b-4c3d-9e8f-aabbccddeef4",
          },
        },
        {
          operationId: "bulkRetagPortfolioTransactions",
          method: "PUT",
          path: "/api/investments/transactions/broker",
          body: {
            transaction_ids: [1],
            from_account_id: null,
            to_account_id: 1,
          },
        },
        {
          operationId: "bulkRetagPortfolioTransactions",
          method: "PUT",
          path: "/api/investments/transactions/broker",
          body: {
            transaction_ids: [999],
            from_account_id: 1,
            to_account_id: 2,
            idempotency_key: "0f0e0d0c-1a2b-4c3d-9e8f-aabbccddeef5",
          },
        },
        {
          operationId: "bulkRetagPortfolioTransactions",
          method: "PUT",
          path: "/api/investments/transactions/broker",
          body: {
            transaction_ids: [1],
            from_account_id: 1,
            to_account_id: 999,
            idempotency_key: "0f0e0d0c-1a2b-4c3d-9e8f-aabbccddeef6",
          },
        },
        {
          operationId: "getInvestmentTransactions",
          method: "GET",
          path: "/api/investments/1/transactions?type=dividend",
        },
        {
          operationId: "getInvestmentTransactions",
          method: "GET",
          path: "/api/investments/2/transactions?limit=5",
        },
      ],
    },
    "exposure-mutations": {
      router: { module: "investments.ts", mountPath: "/api/investments" },
      now: "2026-11-27T12:00:00.000Z",
      seed: [
        `INSERT INTO accounts (id, name, display_name, institution, currency, type, liquidity_class, spendable,
           in_net_worth, tax_wrapper, owner, multi_currency_cash, has_cash_sleeve, funding_account_id, is_active,
           closed_at, created_at, updated_at, import_identity) VALUES
          (1, 'Bolero', 'Bolero brokerage', 'Bolero', 'EUR', 'brokerage', 'liquid', 1, 1, 'none', 'me', 0, 1, NULL, 1, NULL,
           '${SEED_TIME}', '${SEED_TIME}', '00000000-0000-4000-8000-00000000bb01')`,
        `INSERT INTO exchange_rates (currency_code, rate_to_eur, rate_date, is_latest, fetched_at, updated_at) VALUES
          ${RATE_ROW("USD", "0.9163", "2026-11-01", 1)},
          ${RATE_ROW("USD", "0.9150", "2024-01-09", 0)},
          ${RATE_ROW("USD", "0.9180", "2024-05-19", 0)}`,
        `INSERT INTO investments (id, name, symbol, asset_class, currency, current_price, interest_rate,
           is_active, price_provider, notes, created_at, updated_at) VALUES
          (1, 'ACME Corp', 'ACME', 'stock', 'USD', vision_numeric('150.50', 18, 6), NULL,
           1, 'manual', 'usd stock', '${SEED_TIME}', '${SEED_TIME}'),
          (2, 'Euro Fund', 'EFUND', 'etf', 'EUR', vision_numeric('12', 18, 6), NULL,
           1, 'manual', 'etf with a holdings document', '${SEED_TIME}', '${SEED_TIME}'),
          (3, 'Steady Works', NULL, 'stock', 'EUR', vision_numeric('104', 18, 6), NULL,
           1, 'manual', NULL, '${SEED_TIME}', '${SEED_TIME}'),
          (4, 'City Loft', NULL, 'real_estate', 'EUR', vision_numeric('250000', 18, 6), NULL,
           1, 'manual', NULL, '${SEED_TIME}', '${SEED_TIME}')`,
        `INSERT INTO portfolio_transactions (id, investment_id, type, date, amount, units, price_per_unit,
           fees, taxes, currency, fx_rate_to_eur, note, account_id, created_at, updated_at) VALUES
          (1, 1, 'buy', '2024-01-10', vision_numeric('1000', 18, 4), vision_numeric('10', 18, 8),
           vision_numeric('100', 18, 6), vision_numeric('1.5', 18, 4), vision_numeric('0', 18, 4), 'USD',
           vision_numeric('0.915', 20, 10), 'initial buy', 1, '${SEED_TIME}', '${SEED_TIME}'),
          (2, 1, 'dividend', '2024-03-01', vision_numeric('12.25', 18, 4), NULL, NULL,
           vision_numeric('0', 18, 4), vision_numeric('0', 18, 4), 'USD', NULL, NULL, 1,
           '${SEED_TIME}', '${SEED_TIME}'),
          (3, 1, 'sell', '2024-05-20', vision_numeric('600', 18, 4), vision_numeric('4', 18, 8),
           vision_numeric('150', 18, 6), vision_numeric('2', 18, 4), vision_numeric('0', 18, 4), 'USD',
           vision_numeric('0.918', 20, 10), 'partial exit', 1, '${SEED_TIME}', '${SEED_TIME}'),
          (4, 1, 'gift', '2024-06-15', vision_numeric('0', 18, 4), vision_numeric('2', 18, 8),
           vision_numeric('0', 18, 6), vision_numeric('0', 18, 4), vision_numeric('0', 18, 4), 'USD',
           NULL, 'inherited shares', 1, '${SEED_TIME}', '${SEED_TIME}'),
          (5, 2, 'buy', '2024-02-01', vision_numeric('1200', 18, 4), vision_numeric('100', 18, 8),
           vision_numeric('12', 18, 6), vision_numeric('0', 18, 4), vision_numeric('0', 18, 4), 'EUR',
           NULL, 'etf position', 1, '${SEED_TIME}', '${SEED_TIME}'),
          (6, 3, 'buy', '2024-04-02', vision_numeric('500', 18, 4), vision_numeric('5', 18, 8),
           vision_numeric('100', 18, 6), vision_numeric('0', 18, 4), vision_numeric('0', 18, 4), 'EUR',
           NULL, 'steady works', 1, '${SEED_TIME}', '${SEED_TIME}'),
          (7, 4, 'buy', '2023-11-05', vision_numeric('250000', 18, 4), vision_numeric('1', 18, 8),
           vision_numeric('250000', 18, 6), vision_numeric('500', 18, 4), vision_numeric('0', 18, 4), 'EUR',
           NULL, 'the loft', 1, '${SEED_TIME}', '${SEED_TIME}')`,
        // `listExposureSources` orders by (issuer_name, id), and the steps below store
        // classifications that share a name (the byName reuse of `issuerIdFor`). Their ids
        // must not come from `gen_random_uuid()`, or the row order — and with it the corpus
        // replay — would re-roll on every run (ADR-270 rule: make ties deterministic).
        `INSERT INTO portfolio_exposure_classifications (id, investment_id, identifier_type, identifier_value,
           identifier_exchange, issuer_id, issuer_name, sector, issuer_country_code, source_label, origin,
           created_at, updated_at) VALUES
          ('11111111-1111-4111-8111-111111111111', 1, NULL, NULL, NULL,
           'seed-issuer-acme', 'Seeded ACME Direct', 'Seed Industrials', 'US', 'seed import', 'import',
           '${SEED_TIME}', '${SEED_TIME}'),
          ('22222222-2222-4222-8222-222222222222', NULL, 'ticker', 'acme', NULL,
           'seed-issuer-acme-map', 'Seeded ACME Fund Map', NULL, NULL, 'seed import', 'import',
           '${SEED_TIME}', '${SEED_TIME}'),
          ('33333333-3333-4333-8333-333333333333', 3, NULL, NULL, NULL,
           'seed-issuer-steady', 'Seeded Steady Works', NULL, NULL, 'seed import', 'import',
           '${SEED_TIME}', '${SEED_TIME}')`,
      ],
      steps: [
        {
          operationId: "getPortfolioExposure",
          method: "GET",
          path: "/api/investments/exposure",
        },
        {
          operationId: "getPortfolioExposure",
          method: "GET",
          path: "/api/investments/exposure?currency=usd",
        },
        {
          operationId: "getPortfolioExposure",
          method: "GET",
          path: "/api/investments/exposure?currency=12",
        },
        {
          operationId: "getPortfolioExposure",
          method: "GET",
          path: "/api/investments/exposure?currency=usd&currency=EUR",
        },
        {
          operationId: "getPortfolioExposureClassifications",
          method: "GET",
          path: "/api/investments/exposure/classifications",
        },
        {
          operationId: "upsertPortfolioExposureSources",
          method: "PUT",
          path: "/api/investments/exposure/sources",
          body: EXPOSURE_BUNDLE_A,
        },
        {
          operationId: "upsertPortfolioExposureSources",
          method: "PUT",
          path: "/api/investments/exposure/sources",
          body: EXPOSURE_BUNDLE_A,
        },
        {
          operationId: "getPortfolioExposure",
          method: "GET",
          path: "/api/investments/exposure",
        },
        {
          operationId: "getPortfolioExposure",
          method: "GET",
          path: "/api/investments/exposure?currency=usd",
        },
        {
          operationId: "getPortfolioExposureClassifications",
          method: "GET",
          path: "/api/investments/exposure/classifications",
        },
        {
          operationId: "savePortfolioExposureClassifications",
          method: "PUT",
          path: "/api/investments/exposure/classifications",
          body: {
            set: [
              {
                investmentId: 3,
                issuerName: "  ACME   Inc ",
                sector: "Industrials",
              },
            ],
            clear: [],
          },
        },
        {
          operationId: "upsertPortfolioExposureSources",
          method: "PUT",
          path: "/api/investments/exposure/sources",
          body: EXPOSURE_BUNDLE_B,
        },
        {
          operationId: "getPortfolioExposure",
          method: "GET",
          path: "/api/investments/exposure",
        },
        {
          operationId: "getPortfolioExposureClassifications",
          method: "GET",
          path: "/api/investments/exposure/classifications",
        },
        {
          operationId: "savePortfolioExposureClassifications",
          method: "PUT",
          path: "/api/investments/exposure/classifications",
          body: {
            set: [
              { investmentId: 4, issuerName: "Loft BV" },
              { investmentId: 4, issuerName: "Again" },
            ],
            clear: [],
          },
        },
        {
          operationId: "savePortfolioExposureClassifications",
          method: "PUT",
          path: "/api/investments/exposure/classifications",
          body: { set: [{ investmentId: 999, issuerName: "Ghost" }] },
        },
        {
          operationId: "upsertPortfolioExposureSources",
          method: "PUT",
          path: "/api/investments/exposure/sources",
          body: {
            classifications: [
              { issuerId: "x", issuerName: "X", sourceLabel: "s" },
            ],
            fundDocuments: [],
          },
        },
        {
          operationId: "upsertPortfolioExposureSources",
          method: "PUT",
          path: "/api/investments/exposure/sources",
          body: {
            classifications: [
              {
                investmentId: 1,
                issuerId: "one",
                issuerName: "One",
                sourceLabel: "s",
              },
              {
                investmentId: 1,
                issuerId: "two",
                issuerName: "Two",
                sourceLabel: "s",
              },
            ],
            fundDocuments: [],
          },
        },
        {
          operationId: "upsertPortfolioExposureSources",
          method: "PUT",
          path: "/api/investments/exposure/sources",
          body: {
            classifications: [],
            fundDocuments: [
              {
                investmentId: 4,
                shareClassIdentifier: {
                  type: "ticker",
                  value: "CITY",
                  exchange: "XBRU",
                },
                document: {
                  ...EXPOSURE_FUND_DOCUMENT,
                  fund: {
                    name: "City",
                    identifiers: [
                      { type: "ticker", value: "CITY", exchange: "XBRU" },
                    ],
                  },
                  shareClass: {
                    ...EXPOSURE_FUND_DOCUMENT.shareClass,
                    name: "City",
                    identifiers: [
                      { type: "ticker", value: "CITY", exchange: "XBRU" },
                    ],
                  },
                },
              },
            ],
          },
        },
        {
          operationId: "upsertPortfolioExposureSources",
          method: "PUT",
          path: "/api/investments/exposure/sources",
          body: {
            classifications: [],
            fundDocuments: [
              {
                investmentId: 2,
                shareClassIdentifier: {
                  type: "ticker",
                  value: "OTHER",
                  exchange: "XBRU",
                },
                document: EXPOSURE_FUND_DOCUMENT,
              },
            ],
          },
        },
        {
          operationId: "upsertPortfolioExposureSources",
          method: "PUT",
          path: "/api/investments/exposure/sources",
          body: {
            classifications: [
              {
                investmentId: 999,
                issuerId: "x",
                issuerName: "X",
                sourceLabel: "s",
              },
            ],
            fundDocuments: [],
          },
        },
        {
          operationId: "upsertPortfolioExposureSources",
          method: "PUT",
          path: "/api/investments/exposure/sources",
          body: {
            classifications: [
              {
                identifier: { type: "isin", value: "US123" },
                issuerId: "x",
                issuerName: "X",
                sourceLabel: "s",
              },
            ],
            fundDocuments: [],
          },
        },
        {
          operationId: "upsertPortfolioExposureSources",
          method: "PUT",
          path: "/api/investments/exposure/sources",
          body: { classifications: [], fundDocuments: [], unknownKey: true },
        },
        {
          operationId: "savePortfolioExposureClassifications",
          method: "PUT",
          path: "/api/investments/exposure/classifications",
          body: { set: [], clear: [1, 3], unknown: 1 },
        },
        {
          operationId: "savePortfolioExposureClassifications",
          method: "PUT",
          path: "/api/investments/exposure/classifications",
          body: { set: [], clear: [1, 3] },
        },
        {
          operationId: "getPortfolioExposureClassifications",
          method: "GET",
          path: "/api/investments/exposure/classifications",
        },
        {
          operationId: "getInvestment",
          method: "GET",
          path: "/api/investments/1",
        },
        {
          operationId: "getInvestment",
          method: "GET",
          path: "/api/investments/99",
        },
        {
          operationId: "getInvestment",
          method: "GET",
          path: "/api/investments/0",
        },
        {
          operationId: "getInvestment",
          method: "GET",
          path: "/api/investments/abc",
        },
      ],
    },
    "portfolio-parsers-mutations": {
      router: {
        module: "portfolioImportRoutes.ts",
        mountPath: "/api/portfolio/import",
      },
      seed: [
        `INSERT INTO custom_parser_configs (id, name, kind, config_json, created_at, updated_at) VALUES
          (1, 'Bolero trades', 'portfolio', vision_jsonb('{"dateColumn":"Datum","symbolColumn":"Symbool","nameColumn":"Naam","typeColumn":"Type","unitsColumn":"Aantal","amountColumn":"Bedrag","feesColumn":"Kosten","currencyColumn":"Munt","defaultAssetClass":"stock","number_format":"decimal_comma","encoding":"latin1","skipRows":1}'), '${SEED_TIME}', '${SEED_TIME}'),
          (2, 'Degiro positions', 'portfolio', vision_jsonb('{"dateColumn":"Date","nameColumn":"Product","defaultAssetClass":"etf","number_format":"auto","skipRows":0}'), '${SEED_TIME}', '${SEED_TIME}')`,
      ],
      steps: [
        portfolioParserList(),
        portfolioParserCreate({
          name: "  Key trade  ",
          config: PORTFOLIO_PARSER_CONFIG,
        }),
        portfolioParserCreate({
          name: "Bolero trades",
          config: PORTFOLIO_PARSER_CONFIG,
        }),
        portfolioParserCreate({
          name: "No symbol or name",
          config: {
            ...PORTFOLIO_PARSER_CONFIG,
            symbolColumn: "",
            nameColumn: " ",
          },
        }),
        portfolioParserCreate({
          name: "Bad asset class",
          config: { ...PORTFOLIO_PARSER_CONFIG, defaultAssetClass: "stamps" },
        }),
        portfolioParserCreate({
          name: "Bad encoding",
          config: { ...PORTFOLIO_PARSER_CONFIG, encoding: "bogus" },
        }),
        portfolioParserCreate({
          name: "Bad number format",
          config: { ...PORTFOLIO_PARSER_CONFIG, number_format: "dot" },
        }),
        portfolioParserCreate({
          name: "Bad transfer account",
          config: {
            ...PORTFOLIO_PARSER_CONFIG,
            transferDestinationAccountId: "1e3",
          },
        }),
        portfolioParserCreate({
          name: "Bad yield policy",
          config: { ...PORTFOLIO_PARSER_CONFIG, yieldBasisPolicy: "fifo" },
        }),
        portfolioParserCreate({
          name: "Missing date column",
          config: { symbolColumn: "Symbol", defaultAssetClass: "stock" },
        }),
        portfolioParserCreate({ name: "No config" }),
        portfolioParserCreate({ name: 7, config: PORTFOLIO_PARSER_CONFIG }),
        portfolioParserCreate({ name: "", config: PORTFOLIO_PARSER_CONFIG }),
        portfolioParserCreate({ config: PORTFOLIO_PARSER_CONFIG }),
        portfolioParserCreate({ name: "   ", config: PORTFOLIO_PARSER_CONFIG }),
        portfolioParserCreate({
          name: "Extra keys kept",
          config: { ...PORTFOLIO_PARSER_CONFIG, futureKey: "kept" },
        }),
        portfolioParserCreate([]),
        portfolioParserList(),
        portfolioParserUpdate("1", { name: "Bolero renamed" }),
        portfolioParserUpdate("1", {
          config: { ...PORTFOLIO_PARSER_CONFIG, encoding: "utf-8" },
        }),
        portfolioParserUpdate("1", {}),
        portfolioParserUpdate("999", { name: "Ghost" }),
        portfolioParserUpdate("abc", { name: "Bad id" }),
        portfolioParserUpdate("1.5", { name: "Bad id" }),
        portfolioParserUpdate("1e3", { name: "Bad id" }),
        portfolioParserUpdate("-1", { name: "Bad id" }),
        portfolioParserUpdate("0", { name: "Bad id" }),
        portfolioParserUpdate("1", { name: "Degiro positions" }),
        portfolioParserUpdate("1", { name: 5 }),
        portfolioParserUpdate("1", { name: "  ", config: [] }),
        portfolioParserUpdate("1", {
          config: {
            dateColumn: "D",
            nameColumn: "N",
            defaultAssetClass: "stock",
          },
        }),
        portfolioParserUpdate("1", {
          config: { ...PORTFOLIO_PARSER_CONFIG, skipRows: "abc" },
        }),
        portfolioParserUpdate("1", {
          config: { ...PORTFOLIO_PARSER_CONFIG, defaultAssetClass: "stamps" },
        }),
        portfolioParserList(),
        portfolioParserDelete("1"),
        portfolioParserDelete("1"),
        portfolioParserDelete("999"),
        portfolioParserDelete("abc"),
        portfolioParserDelete("2.5"),
        portfolioParserDelete("bogus"),
        portfolioParserList(),
      ],
    },
    "portfolio-batches-mutations": {
      router: {
        module: "portfolioImportRoutes.ts",
        mountPath: "/api/portfolio/import",
      },
      seed: [
        `INSERT INTO accounts (id, name, display_name, institution, currency, type, liquidity_class, spendable,
           in_net_worth, tax_wrapper, owner, multi_currency_cash, has_cash_sleeve, funding_account_id, is_active,
           closed_at, created_at, updated_at, import_identity) VALUES
          (1, 'Bolero', 'Bolero brokerage', 'Bolero', 'EUR', 'brokerage', 'liquid', 1, 1, 'none', 'me', 0, 1, NULL, 1, NULL,
           '${SEED_TIME}', '${SEED_TIME}', '00000000-0000-4000-8000-00000000bb01'),
          (2, 'Spending', NULL, NULL, 'EUR', 'checking', 'liquid', 1, 1, 'none', 'me', 0, 1, NULL, 1, NULL,
           '${SEED_TIME}', '${SEED_TIME}', '00000000-0000-4000-8000-00000000bb02')`,
        `INSERT INTO investments (id, name, symbol, asset_class, currency, current_price, interest_rate,
           is_active, price_provider, notes, created_at, updated_at) VALUES
          (1, 'ACME Corp', 'ACME', 'stock', 'USD', vision_numeric('150.50', 18, 6), NULL,
           1, 'manual', 'usd stock', '${SEED_TIME}', '${SEED_TIME}'),
          (2, 'Euro Fund', 'EFUND', 'etf', 'EUR', vision_numeric('12', 18, 6), NULL,
           1, 'manual', NULL, '${SEED_TIME}', '${SEED_TIME}')`,
        `INSERT INTO portfolio_import_batches (id, adapter_name, source_filename, source_size_bytes,
           default_asset_class, default_type, status, rows_total, rows_imported, rows_duplicate, rows_error,
           error_summary, started_at, completed_at, account_id, is_brokerage) VALUES
          (1, 'Keytrade custom', 'keytrade.csv', 312, 'stock', 'buy', 'awaiting_review', 5, 0, 0, 1, NULL,
           '2026-10-05T10:00:00.000000Z', NULL, 1, 1),
          (2, 'Bolero adapter', 'bolero.csv', 8, 'etf', 'dividend', 'complete', 2, 2, 0, 0, NULL,
           '2026-09-05T10:00:00.000000Z', '2026-09-05T10:00:05.000000Z', 1, 1),
          (3, 'Degiro', 'degiro.csv', 10, 'stock', 'buy', 'staging', 10, 0, 0, 0, NULL,
           '2026-10-06T10:00:00.000000Z', NULL, 1, 1),
          (4, 'Aborted One', 'aborted.csv', 4, 'stock', 'buy', 'aborted', 4, 0, 0, 4, 'could not parse the header',
           '2026-08-05T10:00:00.000000Z', '2026-08-05T10:00:01.000000Z', 1, 1),
          (5, 'Mixed Bag', 'mixed.csv', 6, 'stock', 'buy', 'complete_with_errors', 6, 4, 1, 1, 'one row had no instrument',
           '2026-07-05T10:00:00.000000Z', '2026-07-05T10:00:08.000000Z', NULL, 1),
          (6, 'Wrong Account', 'wrong.csv', 2, 'stock', 'buy', 'awaiting_review', 2, 0, 0, 0, NULL,
           '2026-06-05T10:00:00.000000Z', NULL, 2, 1)`,
        `INSERT INTO portfolio_import_staging_rows (id, batch_id, row_index, status, tx_date, type,
           type_raw, symbol_raw, name_raw, units, price_per_unit, amount, fees, taxes, currency, note,
           match_source, error_message, resolved_investment_id, route, created_at, updated_at) VALUES
          (1, 1, 1, 'matched', '2026-10-01', 'buy', 'BUY', 'ACME', NULL, vision_numeric('10', 18, 8),
           vision_numeric('100', 18, 6), vision_numeric('1000', 18, 4), vision_numeric('1.5', 18, 4),
           vision_numeric('0', 18, 4), 'EUR', 'first buy', 'symbol', NULL, 1, 'portfolio',
           '2026-10-05T10:00:01.000000Z', '2026-10-05T10:00:01.000000Z'),
          (2, 1, 2, 'matched', '2026-10-02', 'dividend', 'DIV', NULL, 'Euro Fund', NULL, NULL,
           vision_numeric('12.25', 18, 4), vision_numeric('0', 18, 4), vision_numeric('0', 18, 4), 'EUR',
           'quarterly dividend', 'name_exact', NULL, 2, 'portfolio',
           '2026-10-05T10:00:02.000000Z', '2026-10-05T10:00:02.000000Z'),
          (3, 1, 3, 'error', '2026-10-03', 'buy', 'BUY', 'NOBODY', 'Nobody AG', vision_numeric('1', 18, 8),
           vision_numeric('42', 18, 6), vision_numeric('42', 18, 4), vision_numeric('0', 18, 4),
           vision_numeric('0', 18, 4), 'EUR', NULL, NULL,
           'unresolved instrument — pick or create a holding', NULL, 'portfolio',
           '2026-10-05T10:00:03.000000Z', '2026-10-05T10:00:03.000000Z'),
          (4, 1, 4, 'matched', '2026-10-04', 'interest', 'INT', NULL, NULL, NULL, NULL,
           vision_numeric('50', 18, 4), vision_numeric('0', 18, 4), vision_numeric('0', 18, 4), 'EUR',
           'cash interest', NULL, NULL, NULL, 'cash',
           '2026-10-05T10:00:04.000000Z', '2026-10-05T10:00:04.000000Z'),
          (5, 1, 5, 'duplicate', '2026-10-05', 'sell', 'SELL', 'ACME', NULL, vision_numeric('2', 18, 8),
           vision_numeric('150', 18, 6), vision_numeric('300', 18, 4), vision_numeric('0', 18, 4),
           vision_numeric('0', 18, 4), 'EUR', 'seen before', 'symbol', NULL, 1, 'portfolio',
           '2026-10-05T10:00:05.000000Z', '2026-10-05T10:00:05.000000Z')`,
      ],
      steps: [
        portfolioBatches(),
        portfolioBatches("?limit=2&offset=1"),
        portfolioBatches("?limit=abc&offset=-5"),
        portfolioBatches("?limit=500"),
        portfolioBatches("?limit=1&offset=999"),
        portfolioBatch("1"),
        portfolioBatch("999"),
        portfolioBatch("abc"),
        portfolioBatch("0"),
        portfolioBatch("1.5"),
        portfolioBatchesPreview("1"),
        portfolioBatchesPreview("6"),
        portfolioBatchesPreview("3"),
        portfolioBatchesPreview("999"),
        portfolioBatchesPreview("abc"),
        portfolioBatchesDelete("4"),
        portfolioBatchesDelete("3"),
        portfolioBatchesDelete("5"),
        portfolioBatch("5"),
        portfolioBatchesDelete("999"),
        portfolioBatchesDelete("abc"),
        portfolioBatchesDelete("0"),
        portfolioBatches(),
      ],
    },
    "portfolio-overrides-mutations": {
      router: {
        module: "portfolioImportRoutes.ts",
        mountPath: "/api/portfolio/import",
      },
      seed: [
        `INSERT INTO accounts (id, name, display_name, institution, currency, type, liquidity_class, spendable,
           in_net_worth, tax_wrapper, owner, multi_currency_cash, has_cash_sleeve, funding_account_id, is_active,
           closed_at, created_at, updated_at, import_identity) VALUES
          (1, 'Bolero', 'Bolero brokerage', 'Bolero', 'EUR', 'brokerage', 'liquid', 1, 1, 'none', 'me', 0, 1, NULL, 1, NULL,
           '${SEED_TIME}', '${SEED_TIME}', '00000000-0000-4000-8000-00000000bb01')`,
        `INSERT INTO investments (id, name, symbol, asset_class, currency, current_price, interest_rate,
           is_active, price_provider, notes, created_at, updated_at) VALUES
          (1, 'ACME Corp', 'ACME', 'stock', 'USD', vision_numeric('150.50', 18, 6), NULL,
           1, 'manual', 'usd stock', '${SEED_TIME}', '${SEED_TIME}'),
          (2, 'Euro Fund', 'EFUND', 'etf', 'EUR', vision_numeric('12', 18, 6), NULL,
           1, 'manual', NULL, '${SEED_TIME}', '${SEED_TIME}')`,
        `INSERT INTO portfolio_import_batches (id, adapter_name, source_filename, source_size_bytes,
           default_asset_class, default_type, status, rows_total, rows_imported, rows_duplicate, rows_error,
           error_summary, started_at, completed_at, account_id, is_brokerage, custom_config) VALUES
          (1, 'Keytrade custom', 'keytrade.csv', 312, 'stock', 'buy', 'awaiting_review', 5, 0, 0, 1, NULL,
           '2026-10-05T10:00:00.000000Z', NULL, 1, 1, NULL),
          (2, 'Bolero adapter', 'bolero.csv', 208, 'stock', 'buy', 'complete_with_errors', 4, 0, 0, 3, NULL,
           '2026-09-05T10:00:00.000000Z', NULL, 1, 1, NULL),
          (3, 'Degiro', 'degiro.csv', 10, 'etf', 'buy', 'complete', 1, 1, 0, 0, NULL,
           '2026-09-05T10:00:00.000000Z', '2026-09-05T10:00:05.000000Z', 1, 1, NULL),
          (4, 'No class', 'noclass.csv', 4, NULL, 'buy', 'awaiting_review', 1, 0, 0, 0, NULL,
           '2026-10-06T10:00:00.000000Z', NULL, 1, 1, NULL),
          (5, 'Kinesis', 'kinesis.csv', 6, 'stock', 'buy', 'awaiting_review', 1, 0, 0, 0, NULL,
           '2026-10-07T10:00:00.000000Z', NULL, 1, 1,
           vision_jsonb('{"format":"kinesis_transaction_history"}')),
          (6, 'Odd rows', 'odd.csv', 6, 'stock', 'buy', 'awaiting_review', 3, 0, 0, 0, NULL,
           '2026-10-08T10:00:00.000000Z', NULL, 1, 1, NULL),
          (7, 'Stamps', 'stamps.csv', 2, 'stock', 'buy', 'awaiting_review', 1, 0, 0, 0, NULL,
           '2026-10-09T10:00:00.000000Z', NULL, 1, 1, NULL),
          (8, 'Currencies', 'currencies.csv', 4, 'stock', 'buy', 'awaiting_review', 2, 0, 0, 0, NULL,
           '2026-10-10T10:00:00.000000Z', NULL, 1, 1, NULL)`,
        `INSERT INTO portfolio_import_staging_rows (id, batch_id, row_index, status, tx_date, type,
           type_raw, symbol_raw, name_raw, units, price_per_unit, amount, fees, taxes, currency, note,
           match_source, error_message, resolved_investment_id, route, user_override_investment_id,
           created_at, updated_at) VALUES
          (1, 1, 1, 'matched', '2026-10-01', 'buy', 'BUY', 'ACME', NULL, vision_numeric('10', 18, 8),
           vision_numeric('100', 18, 6), vision_numeric('1000', 18, 4), vision_numeric('1.5', 18, 4),
           vision_numeric('0', 18, 4), 'EUR', 'first buy', 'symbol', NULL, 1, 'portfolio', NULL,
           '2026-10-05T10:00:01.000000Z', '2026-10-05T10:00:01.000000Z'),
          (2, 1, 2, 'matched', '2026-10-02', 'dividend', 'DIV', NULL, 'Euro Fund', NULL, NULL,
           vision_numeric('12.25', 18, 4), vision_numeric('0', 18, 4), vision_numeric('0', 18, 4), 'EUR',
           'quarterly dividend', 'name_exact', NULL, 2, 'portfolio', NULL,
           '2026-10-05T10:00:02.000000Z', '2026-10-05T10:00:02.000000Z'),
          (3, 1, 3, 'matched', '2026-10-03', 'interest', 'INT', NULL, NULL, NULL, NULL,
           vision_numeric('50', 18, 4), vision_numeric('0', 18, 4), vision_numeric('0', 18, 4), 'EUR',
           'cash interest', NULL, NULL, NULL, 'cash', NULL,
           '2026-10-05T10:00:03.000000Z', '2026-10-05T10:00:03.000000Z'),
          (4, 1, 4, 'duplicate', '2026-10-04', 'sell', 'SELL', 'ACME', NULL, vision_numeric('2', 18, 8),
           vision_numeric('150', 18, 6), vision_numeric('300', 18, 4), vision_numeric('0', 18, 4),
           vision_numeric('0', 18, 4), 'EUR', 'seen before', 'symbol', NULL, 1, 'portfolio', NULL,
           '2026-10-05T10:00:04.000000Z', '2026-10-05T10:00:04.000000Z'),
          (5, 1, 5, 'error', '2026-10-05', 'buy', 'BUY', 'BROKE', 'Broken AG', vision_numeric('1', 18, 8),
           vision_numeric('7', 18, 6), vision_numeric('7', 18, 4), vision_numeric('0', 18, 4),
           vision_numeric('0', 18, 4), 'EUR', NULL, NULL, 'row failed its amount check', NULL, 'portfolio',
           NULL, '2026-10-05T10:00:05.000000Z', '2026-10-05T10:00:05.000000Z'),
          (6, 2, 1, 'error', '2026-09-01', 'buy', 'BUY', 'NOBODY', 'Nobody AG', vision_numeric('1', 18, 8),
           vision_numeric('42', 18, 6), vision_numeric('42', 18, 4), vision_numeric('0', 18, 4),
           vision_numeric('0', 18, 4), 'EUR', NULL, NULL, 'unresolved instrument — pick or create a holding',
           NULL, 'portfolio', NULL,
           '2026-09-05T10:00:01.000000Z', '2026-09-05T10:00:01.000000Z'),
          (7, 2, 2, 'matched', '2026-09-02', 'dividend', 'DIV', NULL, 'Euro Fund', NULL, NULL,
           vision_numeric('3.5', 18, 4), vision_numeric('0', 18, 4), vision_numeric('0', 18, 4), 'EUR',
           'quarterly dividend', 'name_exact', NULL, 2, 'portfolio', NULL,
           '2026-09-05T10:00:02.000000Z', '2026-09-05T10:00:02.000000Z'),
          (8, 3, 1, 'matched', '2026-09-03', 'buy', 'BUY', 'DONE', 'Done Fund', vision_numeric('4', 18, 8),
           vision_numeric('5', 18, 6), vision_numeric('20', 18, 4), vision_numeric('0', 18, 4),
           vision_numeric('0', 18, 4), 'EUR', NULL, 'symbol', NULL, 1, 'portfolio', NULL,
           '2026-09-05T10:00:03.000000Z', '2026-09-05T10:00:03.000000Z'),
          (9, 4, 1, 'matched', '2026-10-06', 'buy', 'BUY', 'NOPRICE', 'No Price Ltd', vision_numeric('1', 18, 8),
           NULL, vision_numeric('1', 18, 4), vision_numeric('0', 18, 4), vision_numeric('0', 18, 4), 'EUR',
           NULL, 'symbol', NULL, NULL, 'portfolio', NULL,
           '2026-10-06T10:00:01.000000Z', '2026-10-06T10:00:01.000000Z'),
          (10, 5, 1, 'matched', '2026-10-07', 'buy', 'BUY', 'kau', 'Kinesis Gold', vision_numeric('2', 18, 8),
           vision_numeric('60', 18, 6), vision_numeric('120', 18, 4), vision_numeric('0', 18, 4),
           vision_numeric('0', 18, 4), 'gbp', NULL, 'symbol', NULL, NULL, 'portfolio', NULL,
           '2026-10-07T10:00:01.000000Z', '2026-10-07T10:00:01.000000Z'),
          (11, 6, 1, 'matched', '2026-10-08', 'interest', 'INT', '', ' ', NULL, NULL,
           vision_numeric('9', 18, 4), vision_numeric('0', 18, 4), vision_numeric('0', 18, 4), 'EUR',
           'blank identity', NULL, NULL, NULL, 'portfolio', NULL,
           '2026-10-08T10:00:01.000000Z', '2026-10-08T10:00:01.000000Z'),
          (12, 6, 2, 'matched', '2026-10-08', 'buy', 'BUY', ' acme ', 'ACME duplicate',
           vision_numeric('1', 18, 8), vision_numeric('3', 18, 6), vision_numeric('3', 18, 4),
           vision_numeric('0', 18, 4), vision_numeric('0', 18, 4), 'EUR', NULL, 'symbol', NULL, NULL,
           'portfolio', NULL, '2026-10-08T10:00:02.000000Z', '2026-10-08T10:00:02.000000Z'),
          (13, 6, 3, 'matched', '2026-10-08', 'buy', 'BUY', 'PRESET', 'Preset Holding',
           vision_numeric('1', 18, 8), vision_numeric('2', 18, 6), vision_numeric('2', 18, 4),
           vision_numeric('0', 18, 4), vision_numeric('0', 18, 4), 'EUR', NULL, 'symbol', NULL, NULL,
           'portfolio', 2, '2026-10-08T10:00:03.000000Z', '2026-10-08T10:00:03.000000Z'),
          (14, 7, 1, 'matched', '2026-10-09', 'buy', 'BUY', 'STAMP', 'Stamps', vision_numeric('1', 18, 8),
           vision_numeric('4', 18, 6), vision_numeric('4', 18, 4), vision_numeric('0', 18, 4),
           vision_numeric('0', 18, 4), 'EUR', NULL, 'symbol', NULL, NULL, 'portfolio', NULL,
           '2026-10-09T10:00:01.000000Z', '2026-10-09T10:00:01.000000Z'),
          (15, 8, 1, 'matched', '2026-10-10', 'buy', 'BUY', 'BRANDNEW', 'Brand New Co',
           vision_numeric('1', 18, 8), vision_numeric('8', 18, 6), vision_numeric('8', 18, 4),
           vision_numeric('0', 18, 4), vision_numeric('0', 18, 4), 'eu', NULL, 'symbol', NULL, NULL,
           'portfolio', NULL, '2026-10-10T10:00:01.000000Z', '2026-10-10T10:00:01.000000Z'),
          (16, 8, 2, 'matched', '2026-10-10', 'buy', 'BUY', '', 'Usd Co', vision_numeric('2', 18, 8),
           vision_numeric('6', 18, 6), vision_numeric('12', 18, 4), vision_numeric('0', 18, 4),
           vision_numeric('0', 18, 4), 'Usd', NULL, 'name_exact', NULL, NULL, 'portfolio', NULL,
           '2026-10-10T10:00:02.000000Z', '2026-10-10T10:00:02.000000Z'),
          (17, 2, 3, 'error', '2026-09-03', 'buy', 'BUY', 'LONE', 'Lone Wolf AG', vision_numeric('1', 18, 8),
           vision_numeric('11', 18, 6), vision_numeric('11', 18, 4), vision_numeric('0', 18, 4),
           vision_numeric('0', 18, 4), 'EUR', NULL, NULL, 'unresolved instrument — pick or create a holding',
           NULL, 'portfolio', NULL,
           '2026-09-05T10:00:03.000000Z', '2026-09-05T10:00:03.000000Z'),
          (18, 2, 4, 'error', '2026-09-04', 'buy', 'BUY', 'LONE2', 'Lone Wolf Two AG',
           vision_numeric('1', 18, 8), vision_numeric('13', 18, 6), vision_numeric('13', 18, 4),
           vision_numeric('0', 18, 4), vision_numeric('0', 18, 4), 'EUR', NULL, NULL,
           'unresolved instrument — pick or create a holding', NULL, 'portfolio', NULL,
           '2026-09-05T10:00:04.000000Z', '2026-09-05T10:00:04.000000Z')`,
      ],
      steps: asRecorded([
        portfolioOverrideRows("1", { row_ids: [1], investment_id: 1 }),
        portfolioOverrideRows("1", { row_ids: [2], investment_id: 2 }),
        portfolioBatchesPreview("1"),
        portfolioOverrideRows("1", { row_ids: [3], investment_id: 1 }),
        portfolioOverrideRows("1", { row_ids: [4], investment_id: 1 }),
        portfolioOverrideRows("1", { row_ids: [5], investment_id: 1 }),
        portfolioOverrideRows("1", { row_ids: [1, 999], investment_id: 1 }),
        portfolioOverrideRows("1", { row_ids: [1], investment_id: 999 }),
        portfolioOverrideRows("3", { row_ids: [8], investment_id: 1 }),
        portfolioOverrideRows("999", { row_ids: [1], investment_id: 1 }),
        portfolioOverrideRows("1", {}),
        portfolioOverrideRows("1", { row_ids: [] }),
        portfolioOverrideRows("1", { row_ids: "1", investment_id: 1 }),
        portfolioOverrideRows("1", { row_ids: [1, "abc"], investment_id: 1 }),
        portfolioOverrideRows("1", { row_ids: [1, 1], investment_id: 1 }),
        portfolioOverrideRows("1", { row_ids: [1] }),
        portfolioOverrideRows("1", {
          row_ids: [1],
          investment_id: 1,
          create_new: true,
        }),
        portfolioOverrideRows("1", { row_ids: [1], create_new: false }),
        portfolioOverrideRows("1", { row_ids: [1], investment_id: "abc" }),
        portfolioOverrideRows("1", { row_ids: [1], investment_id: 0 }),
        portfolioOverrideRows("1", { row_ids: [1], investment_id: null }),
        portfolioOverrideRows("1", {
          row_ids: [1],
          investment_id: 1,
          extra: "kept",
        }),
        portfolioOverrideRows("1", {
          row_ids: Array.from({ length: 5001 }, (_, index) => index + 1),
          investment_id: 1,
        }),
        portfolioOverrideRows("1", { row_ids: [], create_new: false }),
        portfolioOverrideRows("abc", { row_ids: [1], investment_id: 1 }),
        portfolioOverrideRows("2", { row_ids: [6], create_new: true }),
        portfolioBatchesPreview("2"),
        portfolioOverrideRows("2", { row_ids: [6], create_new: true }),
        portfolioOverrideRows("2", { row_ids: [7], investment_id: 1 }),
        portfolioOverrideRows("4", { row_ids: [9], create_new: true }),
        portfolioOverrideRows("5", { row_ids: [10], create_new: true }),
        portfolioOverrideRows("6", { row_ids: [11], create_new: true }),
        portfolioOverrideRows("6", { row_ids: [12], create_new: true }),
        portfolioOverrideRows("7", { row_ids: [14], create_new: true }),
        portfolioOverrideRows("8", { row_ids: [15], create_new: true }),
        portfolioOverrideRows("8", { row_ids: [16], create_new: true }),
        portfolioBatchesPreview("8"),
        portfolioOverrideRow("1", "1", { investment_id: 2 }),
        portfolioOverrideRow("1", "1", {}),
        portfolioOverrideRow("1", "1", { investment_id: null }),
        portfolioOverrideRow("1", "1", { investment_id: "abc" }),
        portfolioOverrideRow("1", "1", { investment_id: 0 }),
        portfolioOverrideRow("2", "7", { investment_id: 2 }),
        portfolioOverrideRow("2", "17", { investment_id: 1 }),
        portfolioOverrideRow("2", "18", { create_new: true }),
        portfolioBatch("2"),
        portfolioOverrideRow("999", "1", { investment_id: 1 }),
        portfolioOverrideRow("1", "999", { investment_id: 1 }),
        portfolioOverrideRow("1", "3", { investment_id: 1 }),
        portfolioOverrideRow("4", "9", { create_new: true }),
        portfolioOverrideRow("6", "12", { create_new: true }),
        portfolioOverrideRow("6", "13", { create_new: true }),
        portfolioOverrideRow("2", "7", { create_new: "true" }),
        portfolioOverrideRow("2", "7", { create_new: 1 }),
        portfolioOverrideRow("1", "1", { create_new: true, investment_id: 5 }),
        portfolioOverrideRow("2", "6", {}),
        portfolioBatchesPreview("2"),
        portfolioOverrideRow("abc", "1", { investment_id: 1 }),
        portfolioOverrideRow("1", "1.5", { investment_id: 1 }),
        portfolioOverrideRow("1", "1", "x"),
        portfolioOverrideRow("1", "1", [1]),
        portfolioOverrideRow("1", "1", 5),
        portfolioOverrideRow("1", "1", true),
        portfolioOverrideRows("1", 5),
        portfolioOverrideRows("1", [1]),
        portfolioOverrideRows("1", "x"),
        portfolioBatches(),
        ...(() => {
          const random = new Random(0x8a15);
          const steps: ParityStep[] = [];
          const batchIds = [
            "1",
            "2",
            "4",
            "5",
            "6",
            "7",
            "8",
            "999",
            "0",
            "-3",
            "abc",
            "1e3",
            "2.5",
            "0001",
          ];
          const rowIds = [
            "1",
            "2",
            "3",
            "6",
            "7",
            "17",
            "18",
            "999",
            "0",
            "-1",
            "abc",
            "2.5",
            "0002",
            "9007199254740991",
            "9007199254740992",
          ];
          const investmentIds: unknown[] = [
            null,
            1,
            2,
            3,
            999,
            0,
            -1,
            "1",
            "abc",
            [],
            {},
            true,
            false,
            3.5,
            1e15,
            2147483648,
          ];
          // A sentinel for "the key is absent": Random.pick cannot hand out undefined.
          const createNews: unknown[] = [
            true,
            false,
            null,
            "true",
            1,
            "__absent__",
          ];
          const rowIdSets: unknown[] = [
            [],
            [1],
            [2, 7],
            [6, "x"],
            [999],
            [0],
            "1",
            1,
            [1, 1],
            [1, 2, 3.5],
            [null],
            [true],
          ];
          for (let i = 0; i < 330; i++) {
            const roll = random.next();
            const id = random.pick(batchIds);
            if (roll < 0.4) {
              const rowIdSet = random.pick(rowIdSets);
              const createNew = random.pick(createNews);
              const body: Record<string, unknown> = { row_ids: rowIdSet };
              if (createNew === "__absent__") {
                body.investment_id = random.pick(investmentIds);
              } else {
                body.create_new = createNew;
              }
              steps.push(
                portfolioOverrideRows(
                  id,
                  random.chance(0.15) ? mutate(random, body) : body,
                ),
              );
            } else if (roll < 0.85) {
              const rowId = random.pick(rowIds);
              const body: Record<string, unknown> = {};
              if (random.chance(0.5)) {
                body.investment_id = random.pick(investmentIds);
              }
              const createNew = random.pick(createNews);
              if (random.chance(0.3) && createNew !== "__absent__") {
                body.create_new = createNew;
              }
              steps.push(
                portfolioOverrideRow(
                  id,
                  rowId,
                  random.chance(0.15) ? mutate(random, body) : body,
                ),
              );
            } else {
              steps.push(portfolioBatchesPreview(random.pick(batchIds)));
            }
            if (random.chance(0.08)) steps.push(portfolioBatch("2"));
          }
          steps.push(portfolioBatchesPreview("2"));
          return steps;
        })(),
      ]),
    },
    "portfolio-reconciliation-mutations": {
      router: {
        module: "portfolioImportRoutes.ts",
        mountPath: "/api/portfolio/import",
      },
      seed: [
        `INSERT INTO accounts (id, name, display_name, institution, currency, type, liquidity_class, spendable,
           in_net_worth, tax_wrapper, owner, multi_currency_cash, has_cash_sleeve, funding_account_id, is_active,
           closed_at, created_at, updated_at, import_identity) VALUES
          (1, 'Bolero', 'Bolero brokerage', 'Bolero', 'EUR', 'brokerage', 'liquid', 1, 1, 'none', 'me', 0, 1, NULL, 1, NULL,
           '${SEED_TIME}', '${SEED_TIME}', '00000000-0000-4000-8000-00000000bc01'),
          (2, 'Second Broker', 'Second brokerage', 'Second', 'EUR', 'brokerage', 'liquid', 1, 1, 'none', 'me', 0, 1, NULL, 1, NULL,
           '${SEED_TIME}', '${SEED_TIME}', '00000000-0000-4000-8000-00000000bc02')`,
        `INSERT INTO recipients (id, name, normalized_name, created_at, updated_at) VALUES
          (1, 'Cash Recipient', 'cash recipient', '${SEED_TIME}', '${SEED_TIME}')`,
        `INSERT INTO investments (id, name, symbol, asset_class, currency, current_price, interest_rate,
           is_active, price_provider, notes, created_at, updated_at) VALUES
          (1, 'Recon Asset', 'RECONTEST', 'stock', 'EUR', vision_numeric('100', 18, 6), NULL,
           1, 'manual', 'reconciliation asset', '${SEED_TIME}', '${SEED_TIME}'),
          (2, 'Other Asset', 'OTHER', 'stock', 'EUR', vision_numeric('20', 18, 6), NULL,
           1, 'manual', NULL, '${SEED_TIME}', '${SEED_TIME}')`,
        `INSERT INTO portfolio_import_batches (id, adapter_name, source_filename, source_size_bytes,
           default_asset_class, default_type, status, rows_total, rows_imported, rows_duplicate, rows_error,
           error_summary, started_at, completed_at, account_id, is_brokerage, custom_config) VALUES
          (1, 'generic_csv', 'generic.csv', 200, 'stock', 'buy', 'awaiting_review', 6, 0, 0, 0, NULL,
           '2026-01-20T10:00:00.000000Z', NULL, 1, 1, NULL),
          (2, 'nexo_pro_spot_history', 'nexo.csv', 100, 'crypto', 'buy', 'awaiting_review', 1, 0, 0, 0, NULL,
           '2026-01-20T10:00:00.000000Z', NULL, 1, 1,
           vision_jsonb('{"format":"nexo_pro_spot_history"}')),
          (3, 'nexo_pro_spot_history', 'nexo-old.csv', 100, 'crypto', 'buy', 'complete', 2, 2, 0, 0, NULL,
           '2026-01-02T10:00:00.000000Z', '2026-01-02T10:00:05.000000Z', 1, 1,
           vision_jsonb('{"format":"nexo_pro_spot_history"}')),
          (4, 'saxo_transaction_history', 'saxo.csv', 120, 'stock', 'buy', 'complete', 2, 1, 1, 0, NULL,
           '2026-01-03T10:00:00.000000Z', '2026-01-03T10:00:05.000000Z', 1, 1,
           vision_jsonb('{"format":"saxo_transaction_history"}')),
          (5, 'generic_csv', 'custody.csv', 80, 'stock', 'buy', 'awaiting_review', 2, 0, 0, 0, NULL,
           '2026-01-20T10:00:00.000000Z', NULL, 1, 1,
           vision_jsonb('{"transfer_destination_account_id":2,"yield_basis_policy":"zero"}')),
          (9, 'generic_csv', 'custody-old.csv', 80, 'stock', 'buy', 'complete', 2, 2, 0, 0, NULL,
           '2026-01-14T10:00:00.000000Z', '2026-01-14T10:00:05.000000Z', 1, 1, NULL)`,
        `INSERT INTO portfolio_import_staging_rows (id, batch_id, row_index, status, tx_date, type, type_raw, symbol_raw, name_raw, units, price_per_unit, amount, fees, taxes, currency, note, raw_data, match_source, resolved_investment_id, route, source_transaction_id, source_record_hash, dedup_fingerprint, dedup_fingerprint_version, dedup_occurrence, asset_transfer_details, asset_adjustment_details, committed_txn_id, created_at, updated_at) VALUES\n          (1, 1, 1, 'matched', '2026-01-11', 'buy', 'BUY', 'RECONTEST', 'Recon Asset', vision_numeric('5', 18, 8), vision_numeric('100', 18, 6), vision_numeric('499.9', 18, 4), vision_numeric('0.1', 18, 4), vision_numeric('0', 18, 4), 'EUR', 'nearby buy', 'synthetic row 1', 'symbol', 1, 'portfolio', 'GEN-1', '${"1".repeat(64)}', '${"2".repeat(64)}', 1, 1, NULL, NULL, NULL, '2026-01-20T10:00:01.000000Z', '2026-01-20T10:00:01.000000Z'),\n          (2, 1, 2, 'matched', '2026-01-05', 'buy', 'BUY', 'RECONTEST', NULL, vision_numeric('2', 18, 8), vision_numeric('100', 18, 6), vision_numeric('200', 18, 4), vision_numeric('0', 18, 4), vision_numeric('0', 18, 4), 'EUR', 'already committed', 'synthetic row 2', 'symbol', 1, 'portfolio', 'GEN-2', '${"3".repeat(64)}', '${"a".repeat(64)}', 1, 1, NULL, NULL, NULL, '2026-01-20T10:00:02.000000Z', '2026-01-20T10:00:02.000000Z'),\n          (3, 1, 3, 'matched', '2026-01-12', 'interest', 'INT', NULL, NULL, NULL, NULL, vision_numeric('100', 18, 4), vision_numeric('0', 18, 4), vision_numeric('0', 18, 4), 'EUR', 'cash interest', 'synthetic row 3', NULL, NULL, 'cash', 'GEN-3', NULL, NULL, NULL, NULL, NULL, NULL, NULL, '2026-01-20T10:00:03.000000Z', '2026-01-20T10:00:03.000000Z'),\n          (4, 1, 4, 'matched', '2026-01-06', 'interest', 'INT', NULL, NULL, NULL, NULL, vision_numeric('50', 18, 4), vision_numeric('0', 18, 4), vision_numeric('0', 18, 4), 'EUR', 'cash already in ledger', 'synthetic row 4', NULL, NULL, 'cash', 'GEN-4', NULL, '${"d".repeat(64)}', 1, 1, NULL, NULL, NULL, '2026-01-20T10:00:04.000000Z', '2026-01-20T10:00:04.000000Z'),\n          (5, 1, 5, 'matched', '2026-02-01', 'buy', 'BUY', 'RECONTEST', NULL, vision_numeric('1', 18, 8), vision_numeric('10', 18, 6), vision_numeric('10', 18, 4), vision_numeric('0', 18, 4), vision_numeric('0', 18, 4), 'EUR', 'fresh buy', 'synthetic row 5', 'symbol', 1, 'portfolio', 'GEN-5', '${"4".repeat(64)}', '${"5".repeat(64)}', 1, 1, NULL, NULL, NULL, '2026-01-20T10:00:05.000000Z', '2026-01-20T10:00:05.000000Z'),\n          (6, 1, 6, 'matched', '2026-01-04', 'buy', 'BUY', 'RECONTEST', NULL, vision_numeric('1', 18, 8), vision_numeric('100', 18, 6), vision_numeric('100', 18, 4), vision_numeric('0', 18, 4), vision_numeric('0', 18, 4), 'EUR', 'saxo repeat', 'synthetic row 6', 'symbol', 1, 'portfolio', 'SAXO-3', '${"6".repeat(64)}', '${"6".repeat(64)}', 1, 1, NULL, NULL, NULL, '2026-01-20T10:00:06.000000Z', '2026-01-20T10:00:06.000000Z'),\n          (7, 2, 1, 'matched', '2026-01-03', 'buy', 'BUY', 'BTC', 'Bitcoin', vision_numeric('3', 18, 8), vision_numeric('100', 18, 6), vision_numeric('300', 18, 4), vision_numeric('0', 18, 4), vision_numeric('0', 18, 4), 'EUR', 'pro spot', 'pro synthetic row 7', 'symbol', 1, 'portfolio', 'nexo-pro:spot:order:1', '${"7".repeat(64)}', '${"7".repeat(64)}', 1, 1, NULL, NULL, NULL, '2026-01-20T10:00:07.000000Z', '2026-01-20T10:00:07.000000Z'),\n          (8, 3, 1, 'committed', '2026-01-01', 'buy', 'BUY', 'BTC', 'Bitcoin', vision_numeric('1', 18, 8), vision_numeric('100', 18, 6), vision_numeric('100', 18, 4), vision_numeric('0', 18, 4), vision_numeric('0', 18, 4), 'EUR', 'old pro buy', 'old pro row 8', 'symbol', 1, 'portfolio', 'nexo-pro:spot:order:0', '${"8".repeat(64)}', '${"8".repeat(64)}', 1, 1, NULL, NULL, '8', '2026-01-20T10:00:08.000000Z', '2026-01-20T10:00:08.000000Z'),\n          (9, 3, 2, 'committed', '2026-01-02', 'sell', 'SELL', 'BTC', 'Bitcoin', vision_numeric('1', 18, 8), vision_numeric('110', 18, 6), vision_numeric('110', 18, 4), vision_numeric('0', 18, 4), vision_numeric('0', 18, 4), 'EUR', 'old pro sell', 'old pro row 9', 'symbol', 1, 'portfolio', 'nexo-pro:spot:order:0s', '${"9".repeat(64)}', '${"9".repeat(64)}', 1, 1, NULL, NULL, '9', '2026-01-20T10:00:09.000000Z', '2026-01-20T10:00:09.000000Z'),\n          (10, 4, 1, 'committed', '2026-01-04', 'buy', 'BUY', 'RECONTEST', 'Recon Asset', vision_numeric('1', 18, 8), vision_numeric('100', 18, 6), vision_numeric('100', 18, 4), vision_numeric('0', 18, 4), vision_numeric('0', 18, 4), 'EUR', 'saxo committed', 'saxo row 10', 'symbol', 1, 'portfolio', 'SAXO-3', '${"c".repeat(64)}', '${"c".repeat(64)}', 1, 1, NULL, NULL, '3', '2026-01-20T10:00:10.000000Z', '2026-01-20T10:00:10.000000Z'),\n          (11, 4, 2, 'duplicate', '2026-01-05', 'buy', 'BUY', 'RECONTEST', 'Recon Asset', vision_numeric('2', 18, 8), vision_numeric('100', 18, 6), vision_numeric('200', 18, 4), vision_numeric('0', 18, 4), vision_numeric('0', 18, 4), 'EUR', 'saxo settled elsewhere', 'saxo row 11', 'symbol', 1, 'portfolio', 'SAXO-4', '${"b".repeat(64)}', '${"b".repeat(64)}', 1, 1, NULL, NULL, NULL, '2026-01-20T10:00:11.000000Z', '2026-01-20T10:00:11.000000Z'),\n          (51, 5, 1, 'matched', '2026-02-01', NULL, 'TRANSFER OUT', 'OTHER', 'Other Asset', vision_numeric('1', 18, 8), NULL, NULL, NULL, NULL, 'EUR', 'custody transfer', 'custody row 51', 'symbol', 2, 'asset_transfer', 'CUSTODY-51', '${"5".repeat(64)}', '${"0".repeat(64)}', 1, 1, '{"direction":"out","feeUnits":"0.00000000","receivedUnits":"1.00000000"}', NULL, NULL, '2026-01-20T10:00:51.000000Z', '2026-01-20T10:00:51.000000Z'),\n          (52, 5, 2, 'matched', '2026-02-02', NULL, 'YIELD REVERSAL', 'OTHER', 'Other Asset', vision_numeric('1', 18, 8), NULL, NULL, NULL, NULL, 'EUR', 'yield reversal', 'custody row 52', 'symbol', 2, 'asset_adjustment', 'CUSTODY-52', '${"2".repeat(64)}', '${"3".repeat(64)}', 1, 1, NULL, '{"kind":"yield_reversal","basisPolicy":"zero_yield_only","accountId":2}', NULL, '2026-01-20T10:00:52.000000Z', '2026-01-20T10:00:52.000000Z'),\n          (90, 9, 1, 'committed', '2026-01-15', NULL, 'TRANSFER OUT', 'OTHER', 'Other Asset', vision_numeric('1', 18, 8), NULL, NULL, NULL, NULL, 'EUR', 'old custody transfer', 'old custody row 90', 'symbol', 2, 'asset_transfer', 'CUSTODY-90', '${"f".repeat(64)}', '${"f".repeat(64)}', 1, 1, '{"direction":"out","feeUnits":"0.00000000","receivedUnits":"1.00000000"}', NULL, '100', '2026-01-14T10:00:30.000000Z', '2026-01-14T10:00:30.000000Z'),\n          (91, 9, 2, 'committed', '2026-01-16', NULL, 'YIELD REVERSAL', 'OTHER', 'Other Asset', vision_numeric('1', 18, 8), NULL, NULL, NULL, NULL, 'EUR', 'old yield reversal', 'old custody row 91', 'symbol', 2, 'asset_adjustment', 'CUSTODY-91', '${"e".repeat(64)}', '${"e".repeat(64)}', 1, 1, NULL, '{"kind":"yield_reversal","basisPolicy":"zero_yield_only","accountId":2}', '200', '2026-01-14T10:00:31.000000Z', '2026-01-14T10:00:31.000000Z')`,
        `INSERT INTO portfolio_transactions (id, investment_id, type, date, amount, units, price_per_unit,
           fees, taxes, currency, note, account_id, import_batch_id, dividend_amount_convention,
           source_record_hash, dedup_fingerprint, dedup_fingerprint_version, created_at, updated_at) VALUES
          (1, 1, 'buy', '2026-01-10', vision_numeric('500', 18, 4), vision_numeric('5', 18, 8),
           vision_numeric('100', 18, 6), vision_numeric('0', 18, 4), vision_numeric('0', 18, 4), 'EUR',
           'Original manual note', NULL, NULL, 'unknown', NULL, NULL, NULL,
           '${SEED_TIME}', '${SEED_TIME}'),
          (2, 1, 'buy', '2026-01-05', vision_numeric('200', 18, 4), vision_numeric('2', 18, 8),
           vision_numeric('100', 18, 6), vision_numeric('0', 18, 4), vision_numeric('0', 18, 4), 'EUR',
           'committed earlier', 1, 4, 'unknown', NULL, '${"a".repeat(64)}', 1,
           '${SEED_TIME}', '${SEED_TIME}'),
          (3, 1, 'buy', '2026-01-04', vision_numeric('100', 18, 4), vision_numeric('1', 18, 8),
           vision_numeric('100', 18, 6), vision_numeric('0', 18, 4), vision_numeric('0', 18, 4), 'EUR',
           'saxo committed', 1, 4, 'unknown', '${"c".repeat(64)}', '${"c".repeat(64)}', 1,
           '${SEED_TIME}', '${SEED_TIME}'),
          (4, 2, 'buy', '2026-01-02', vision_numeric('200', 18, 4), vision_numeric('10', 18, 8),
           vision_numeric('20', 18, 6), vision_numeric('0', 18, 4), vision_numeric('0', 18, 4), 'EUR',
           'custody base', 1, NULL, 'unknown', NULL, NULL, NULL,
           '${SEED_TIME}', '${SEED_TIME}')`,
        `INSERT INTO portfolio_asset_transfers (id, investment_id, source_account_id, destination_account_id,
           date, units, fee_units, fee_basis_allocations, import_batch_id, staging_row_id, source_record_hash,
           dedup_fingerprint, dedup_fingerprint_version, created_at) VALUES
          (100, 2, 1, 2, '2026-01-15', vision_numeric('1', 18, 8), vision_numeric('0', 18, 8),
           vision_jsonb('{}'), 9, 90, '${"f".repeat(64)}', '${"f".repeat(64)}', 1, '${SEED_TIME}')`,
        `INSERT INTO portfolio_asset_adjustments (id, investment_id, account_id, date, units, adjustment_kind,
           basis_policy, basis_allocations, import_batch_id, staging_row_id, source_record_hash,
           dedup_fingerprint, dedup_fingerprint_version, created_at) VALUES
          (200, 2, 2, '2026-01-16', vision_numeric('1', 18, 8), 'yield_reversal', 'zero_yield_only',
           vision_jsonb('{}'), 9, 91, '${"e".repeat(64)}', '${"e".repeat(64)}', 1, '${SEED_TIME}')`,
        `INSERT INTO transactions (id, date, amount, currency, memo, recipient_id, account_id, is_active,
           dedup_fingerprint, dedup_fingerprint_version, created_at, updated_at) VALUES
          (30, '2026-01-12', vision_numeric('100', 18, 4), 'EUR', 'manual cash', 1, 1, 1, NULL, NULL,
           '${SEED_TIME}', '${SEED_TIME}'),
          (31, '2026-01-06', vision_numeric('50', 18, 4), 'EUR', 'imported cash', 1, 1, 1,
           '${"d".repeat(64)}', 1, '${SEED_TIME}', '${SEED_TIME}')`,
        `INSERT INTO portfolio_import_reconciliation_journal (id, batch_id, staging_row_id, transaction_id,
           "action", policy, before_data, after_data, created_at) VALUES
          (1, 4, 10, 3, 'adopt', 'exact',
           vision_jsonb('{"snapshot":{"dedup_fingerprint":"${"c".repeat(64)}","dedup_fingerprint_version":1}}'),
           vision_jsonb('{"ledgerKind":"cash","proof":{"original":{"batchId":4}}}'),
           '${SEED_TIME}')`,
      ],
      steps: asRecorded([
        portfolioReconciliationPreview({ batch_ids: [1] }),
        portfolioReconciliationPreview({
          batch_ids: [1],
          adopt_policy: "preserve_existing",
        }),
        portfolioReconciliationPreview({
          batch_ids: [1],
          adopt_policy: "prefer_source",
        }),
        portfolioReconciliationPreview({
          batch_ids: [1],
          batch_policies: [{ batch_id: 1, adopt_policy: "prefer_source" }],
        }),
        portfolioReconciliationPreview({
          batch_ids: [1],
          row_choices: [{ batch_id: 1, row_id: 1, choice: "keep_both" }],
        }),
        portfolioReconciliationPreview({
          batch_ids: [1],
          row_choices: [{ batch_id: 1, row_id: 1, choice: "same_transaction" }],
        }),
        portfolioReconciliationPreview({ batch_ids: [2] }),
        portfolioReconciliationPreview({ batch_ids: [2, 1] }),
        portfolioReconciliationPreview({ batch_ids: [3] }),
        portfolioReconciliationPreview({ batch_ids: [4] }),
        portfolioReconciliationPreview({ batch_ids: [5] }),
        portfolioReconciliationPreview({ batch_ids: [1, 2, 5] }),
        portfolioReconciliationPreview({ batch_ids: [999] }),
        portfolioReconciliationPreview({ batch_ids: [1, 999] }),
        portfolioReconciliationPreview({ batch_ids: [] }),
        portfolioReconciliationPreview({ batch_ids: [1, 1] }),
        portfolioReconciliationPreview({
          batch_ids: Array.from({ length: 101 }, (_, index) => index + 1),
        }),
        portfolioReconciliationPreview({ batch_ids: [0] }),
        portfolioReconciliationPreview({ batch_ids: [-1] }),
        portfolioReconciliationPreview({ batch_ids: ["1"] }),
        portfolioReconciliationPreview({ batch_ids: [1.5] }),
        portfolioReconciliationPreview({ batch_ids: 1 }),
        portfolioReconciliationPreview({
          batch_ids: [1],
          adopt_policy: "maybe",
        }),
        portfolioReconciliationPreview({
          batch_ids: [1],
          batch_policies: [{ batch_id: 1, adopt_policy: "maybe" }],
        }),
        portfolioReconciliationPreview({
          batch_ids: [1],
          batch_policies: [{ batch_id: 999, adopt_policy: "prefer_source" }],
        }),
        portfolioReconciliationPreview({
          batch_ids: [1],
          batch_policies: [{ batch_id: 1 }],
        }),
        portfolioReconciliationPreview({
          batch_ids: [1],
          row_choices: [{ batch_id: 1, row_id: 1, choice: "maybe" }],
        }),
        portfolioReconciliationPreview({
          batch_ids: [1],
          row_choices: [{ batch_id: 1, choice: "keep_both" }],
        }),
        portfolioReconciliationPreview({
          batch_ids: [1],
          row_choices: [{ batch_id: 999, row_id: 1, choice: "keep_both" }],
        }),
        portfolioReconciliationPreview({ batch_ids: [1], unknown_key: true }),
        portfolioReconciliationPreview({}),
        portfolioReconciliationPreview([1]),
        portfolioReconciliationPreview("x"),
        ...(() => {
          const random = new Random(0x9b21);
          const steps: ParityStep[] = [];
          const batchIdSets: unknown[] = [
            [],
            [1],
            [2],
            [5],
            [1, 2],
            [1, 2, 3, 4, 5, 9],
            [1, 1],
            [999, 1],
            [0],
            ["1"],
            [1.5],
            1,
            null,
          ];
          const adoptPolicies: unknown[] = [
            "__absent__",
            "preserve_existing",
            "prefer_source",
            "maybe",
            null,
            1,
          ];
          const policies: unknown[] = [
            "__absent__",
            [],
            [{ batch_id: 1, adopt_policy: "prefer_source" }],
            [{ batch_id: 2, adopt_policy: "preserve_existing" }],
            [{ batch_id: 999, adopt_policy: "prefer_source" }],
            [{ batch_id: 1, adopt_policy: "maybe" }],
            [{ batch_id: 1 }],
            [{ adopt_policy: "prefer_source" }],
            "x",
          ];
          const choices: unknown[] = [
            "__absent__",
            [],
            [{ batch_id: 1, row_id: 1, choice: "keep_both" }],
            [{ batch_id: 1, row_id: 1, choice: "same_transaction" }],
            [{ batch_id: 1, row_id: 2, choice: "keep_both" }],
            [{ batch_id: 1, row_id: 1, choice: "maybe" }],
            [{ batch_id: 1, row_id: 999, choice: "keep_both" }],
            [{ batch_id: 1, choice: "keep_both" }],
            "x",
          ];
          for (let i = 0; i < 240; i++) {
            const body: Record<string, unknown> = {
              batch_ids: random.pick(batchIdSets),
            };
            const policy = random.pick(adoptPolicies);
            if (policy !== "__absent__") body.adopt_policy = policy;
            const batchPolicies = random.pick(policies);
            if (batchPolicies !== "__absent__")
              body.batch_policies = batchPolicies;
            const rowChoices = random.pick(choices);
            if (rowChoices !== "__absent__") body.row_choices = rowChoices;
            steps.push(
              portfolioReconciliationPreview(
                random.chance(0.2) ? mutate(random, body) : body,
              ),
            );
          }
          steps.push(portfolioReconciliationPreview({ batch_ids: [1, 2, 5] }));
          return steps;
        })(),
      ]),
    },
    "portfolio-commit-mutations": {
      router: {
        module: "portfolioImportRoutes.ts",
        mountPath: "/api/portfolio/import",
      },
      // Commits write their own timestamps; the area records on the fixed clock
      // the replay runs on.
      now: "2026-11-20T12:00:00.000Z",
      seed: [
        `INSERT INTO accounts (id, name, display_name, institution, currency, type, liquidity_class, spendable,
         in_net_worth, tax_wrapper, owner, multi_currency_cash, has_cash_sleeve, funding_account_id, is_active,
         closed_at, created_at, updated_at, import_identity) VALUES
        (1, 'Bolero', 'Bolero brokerage', 'Bolero', 'EUR', 'brokerage', 'liquid', 1, 1, 'none', 'me', 0, 1, NULL, 1, NULL,
         '${SEED_TIME}', '${SEED_TIME}', '00000000-0000-4000-8000-00000000bc01'),
        (2, 'Second Broker', 'Second brokerage', 'Second', 'EUR', 'brokerage', 'liquid', 1, 1, 'none', 'me', 0, 1, NULL, 1, NULL,
         '${SEED_TIME}', '${SEED_TIME}', '00000000-0000-4000-8000-00000000bc02')`,

        `INSERT INTO recipients (id, name, normalized_name, created_at, updated_at) VALUES
        (1, 'Cash Recipient', 'cash recipient', '${SEED_TIME}', '${SEED_TIME}')`,

        `INSERT INTO investments (id, name, symbol, asset_class, currency, current_price, interest_rate,
         is_active, price_provider, notes, created_at, updated_at) VALUES
        (1, 'Recon Asset', 'RECONTEST', 'stock', 'EUR', vision_numeric('100', 18, 6), NULL,
         1, 'manual', 'reconciliation asset', '${SEED_TIME}', '${SEED_TIME}'),
        (2, 'Other Asset', 'OTHER', 'stock', 'EUR', vision_numeric('20', 18, 6), NULL,
         1, 'manual', NULL, '${SEED_TIME}', '${SEED_TIME}')`,

        `INSERT INTO portfolio_import_batches (id, adapter_name, source_filename, source_size_bytes,
         default_asset_class, default_type, status, rows_total, rows_imported, rows_duplicate, rows_error,
         error_summary, started_at, completed_at, account_id, is_brokerage, custom_config) VALUES
        (1, 'generic_csv', 'generic.csv', 200, 'stock', 'buy', 'awaiting_review', 6, 0, 0, 0, NULL,
         '2026-01-20T10:00:00.000000Z', NULL, 1, 1, NULL),
        (2, 'nexo_pro_spot_history', 'nexo.csv', 100, 'crypto', 'buy', 'awaiting_review', 1, 0, 0, 0, NULL,
         '2026-01-20T10:00:00.000000Z', NULL, 1, 1,
         vision_jsonb('{"format":"nexo_pro_spot_history"}')),
        (3, 'nexo_pro_spot_history', 'nexo-old.csv', 100, 'crypto', 'buy', 'complete', 2, 2, 0, 0, NULL,
         '2026-01-02T10:00:00.000000Z', '2026-01-02T10:00:05.000000Z', 1, 1,
         vision_jsonb('{"format":"nexo_pro_spot_history"}')),
        (4, 'saxo_transaction_history', 'saxo.csv', 120, 'stock', 'buy', 'complete', 2, 1, 1, 0, NULL,
         '2026-01-03T10:00:00.000000Z', '2026-01-03T10:00:05.000000Z', 1, 1,
         vision_jsonb('{"format":"saxo_transaction_history"}')),
        (5, 'generic_csv', 'custody.csv', 80, 'stock', 'buy', 'awaiting_review', 2, 0, 0, 0, NULL,
         '2026-01-20T10:00:00.000000Z', NULL, 1, 1,
         vision_jsonb('{"transfer_destination_account_id":2,"yield_basis_policy":"zero"}')),
        (9, 'generic_csv', 'custody-old.csv', 80, 'stock', 'buy', 'complete', 2, 2, 0, 0, NULL,
         '2026-01-14T10:00:00.000000Z', '2026-01-14T10:00:05.000000Z', 1, 1, NULL)`,

        `INSERT INTO portfolio_import_staging_rows (id, batch_id, row_index, status, tx_date, type, type_raw, symbol_raw, name_raw, units, price_per_unit, amount, fees, taxes, currency, note, raw_data, match_source, resolved_investment_id, route, source_transaction_id, source_record_hash, dedup_fingerprint, dedup_fingerprint_version, dedup_occurrence, asset_transfer_details, asset_adjustment_details, committed_txn_id, created_at, updated_at) VALUES\n          (1, 1, 1, 'matched', '2026-01-11', 'buy', 'BUY', 'RECONTEST', 'Recon Asset', vision_numeric('5', 18, 8), vision_numeric('100', 18, 6), vision_numeric('499.9', 18, 4), vision_numeric('0.1', 18, 4), vision_numeric('0', 18, 4), 'EUR', 'nearby buy', 'synthetic row 1', 'symbol', 1, 'portfolio', 'GEN-1', '${"1".repeat(64)}', '${"2".repeat(64)}', 1, 1, NULL, NULL, NULL, '2026-01-20T10:00:01.000000Z', '2026-01-20T10:00:01.000000Z'),\n          (2, 1, 2, 'matched', '2026-01-05', 'buy', 'BUY', 'RECONTEST', NULL, vision_numeric('2', 18, 8), vision_numeric('100', 18, 6), vision_numeric('200', 18, 4), vision_numeric('0', 18, 4), vision_numeric('0', 18, 4), 'EUR', 'already committed', 'synthetic row 2', 'symbol', 1, 'portfolio', 'GEN-2', '${"3".repeat(64)}', '${"a".repeat(64)}', 1, 1, NULL, NULL, NULL, '2026-01-20T10:00:02.000000Z', '2026-01-20T10:00:02.000000Z'),\n          (3, 1, 3, 'matched', '2026-01-12', 'interest', 'INT', NULL, NULL, NULL, NULL, vision_numeric('100', 18, 4), vision_numeric('0', 18, 4), vision_numeric('0', 18, 4), 'EUR', 'cash interest', 'synthetic row 3', NULL, NULL, 'cash', 'GEN-3', NULL, NULL, NULL, NULL, NULL, NULL, NULL, '2026-01-20T10:00:03.000000Z', '2026-01-20T10:00:03.000000Z'),\n          (4, 1, 4, 'matched', '2026-01-06', 'interest', 'INT', NULL, NULL, NULL, NULL, vision_numeric('50', 18, 4), vision_numeric('0', 18, 4), vision_numeric('0', 18, 4), 'EUR', 'cash already in ledger', 'synthetic row 4', NULL, NULL, 'cash', 'GEN-4', NULL, '${"d".repeat(64)}', 1, 1, NULL, NULL, NULL, '2026-01-20T10:00:04.000000Z', '2026-01-20T10:00:04.000000Z'),\n          (5, 1, 5, 'matched', '2026-02-01', 'buy', 'BUY', 'RECONTEST', NULL, vision_numeric('1', 18, 8), vision_numeric('10', 18, 6), vision_numeric('10', 18, 4), vision_numeric('0', 18, 4), vision_numeric('0', 18, 4), 'EUR', 'fresh buy', 'synthetic row 5', 'symbol', 1, 'portfolio', 'GEN-5', '${"4".repeat(64)}', '${"5".repeat(64)}', 1, 1, NULL, NULL, NULL, '2026-01-20T10:00:05.000000Z', '2026-01-20T10:00:05.000000Z'),\n          (6, 1, 6, 'matched', '2026-01-04', 'buy', 'BUY', 'RECONTEST', NULL, vision_numeric('1', 18, 8), vision_numeric('100', 18, 6), vision_numeric('100', 18, 4), vision_numeric('0', 18, 4), vision_numeric('0', 18, 4), 'EUR', 'saxo repeat', 'synthetic row 6', 'symbol', 1, 'portfolio', 'SAXO-3', '${"6".repeat(64)}', '${"6".repeat(64)}', 1, 1, NULL, NULL, NULL, '2026-01-20T10:00:06.000000Z', '2026-01-20T10:00:06.000000Z'),\n          (7, 2, 1, 'matched', '2026-01-03', 'buy', 'BUY', 'BTC', 'Bitcoin', vision_numeric('3', 18, 8), vision_numeric('100', 18, 6), vision_numeric('300', 18, 4), vision_numeric('0', 18, 4), vision_numeric('0', 18, 4), 'EUR', 'pro spot', 'pro synthetic row 7', 'symbol', 1, 'portfolio', 'nexo-pro:spot:order:1', '${"7".repeat(64)}', '${"7".repeat(64)}', 1, 1, NULL, NULL, NULL, '2026-01-20T10:00:07.000000Z', '2026-01-20T10:00:07.000000Z'),\n          (8, 3, 1, 'committed', '2026-01-01', 'buy', 'BUY', 'BTC', 'Bitcoin', vision_numeric('1', 18, 8), vision_numeric('100', 18, 6), vision_numeric('100', 18, 4), vision_numeric('0', 18, 4), vision_numeric('0', 18, 4), 'EUR', 'old pro buy', 'old pro row 8', 'symbol', 1, 'portfolio', 'nexo-pro:spot:order:0', '${"8".repeat(64)}', '${"8".repeat(64)}', 1, 1, NULL, NULL, '8', '2026-01-20T10:00:08.000000Z', '2026-01-20T10:00:08.000000Z'),\n          (9, 3, 2, 'committed', '2026-01-02', 'sell', 'SELL', 'BTC', 'Bitcoin', vision_numeric('1', 18, 8), vision_numeric('110', 18, 6), vision_numeric('110', 18, 4), vision_numeric('0', 18, 4), vision_numeric('0', 18, 4), 'EUR', 'old pro sell', 'old pro row 9', 'symbol', 1, 'portfolio', 'nexo-pro:spot:order:0s', '${"9".repeat(64)}', '${"9".repeat(64)}', 1, 1, NULL, NULL, '9', '2026-01-20T10:00:09.000000Z', '2026-01-20T10:00:09.000000Z'),\n          (10, 4, 1, 'committed', '2026-01-04', 'buy', 'BUY', 'RECONTEST', 'Recon Asset', vision_numeric('1', 18, 8), vision_numeric('100', 18, 6), vision_numeric('100', 18, 4), vision_numeric('0', 18, 4), vision_numeric('0', 18, 4), 'EUR', 'saxo committed', 'saxo row 10', 'symbol', 1, 'portfolio', 'SAXO-3', '${"c".repeat(64)}', '${"c".repeat(64)}', 1, 1, NULL, NULL, '3', '2026-01-20T10:00:10.000000Z', '2026-01-20T10:00:10.000000Z'),\n          (11, 4, 2, 'duplicate', '2026-01-05', 'buy', 'BUY', 'RECONTEST', 'Recon Asset', vision_numeric('2', 18, 8), vision_numeric('100', 18, 6), vision_numeric('200', 18, 4), vision_numeric('0', 18, 4), vision_numeric('0', 18, 4), 'EUR', 'saxo settled elsewhere', 'saxo row 11', 'symbol', 1, 'portfolio', 'SAXO-4', '${"b".repeat(64)}', '${"b".repeat(64)}', 1, 1, NULL, NULL, NULL, '2026-01-20T10:00:11.000000Z', '2026-01-20T10:00:11.000000Z'),\n          (51, 5, 1, 'matched', '2026-02-01', NULL, 'TRANSFER OUT', 'OTHER', 'Other Asset', vision_numeric('1', 18, 8), NULL, NULL, NULL, NULL, 'EUR', 'custody transfer', 'custody row 51', 'symbol', 2, 'asset_transfer', 'CUSTODY-51', '${"5".repeat(64)}', '${"0".repeat(64)}', 1, 1, '{"direction":"out","feeUnits":"0.00000000","receivedUnits":"1.00000000"}', NULL, NULL, '2026-01-20T10:00:51.000000Z', '2026-01-20T10:00:51.000000Z'),\n          (52, 5, 2, 'matched', '2026-02-02', NULL, 'YIELD REVERSAL', 'OTHER', 'Other Asset', vision_numeric('1', 18, 8), NULL, NULL, NULL, NULL, 'EUR', 'yield reversal', 'custody row 52', 'symbol', 2, 'asset_adjustment', 'CUSTODY-52', '${"2".repeat(64)}', '${"3".repeat(64)}', 1, 1, NULL, '{"kind":"yield_reversal","basisPolicy":"zero_yield_only","accountId":2}', NULL, '2026-01-20T10:00:52.000000Z', '2026-01-20T10:00:52.000000Z'),\n          (90, 9, 1, 'committed', '2026-01-15', NULL, 'TRANSFER OUT', 'OTHER', 'Other Asset', vision_numeric('1', 18, 8), NULL, NULL, NULL, NULL, 'EUR', 'old custody transfer', 'old custody row 90', 'symbol', 2, 'asset_transfer', 'CUSTODY-90', '${"f".repeat(64)}', '${"f".repeat(64)}', 1, 1, '{"direction":"out","feeUnits":"0.00000000","receivedUnits":"1.00000000"}', NULL, '100', '2026-01-14T10:00:30.000000Z', '2026-01-14T10:00:30.000000Z'),\n          (91, 9, 2, 'committed', '2026-01-16', NULL, 'YIELD REVERSAL', 'OTHER', 'Other Asset', vision_numeric('1', 18, 8), NULL, NULL, NULL, NULL, 'EUR', 'old yield reversal', 'old custody row 91', 'symbol', 2, 'asset_adjustment', 'CUSTODY-91', '${"e".repeat(64)}', '${"e".repeat(64)}', 1, 1, NULL, '{"kind":"yield_reversal","basisPolicy":"zero_yield_only","accountId":2}', '200', '2026-01-14T10:00:31.000000Z', '2026-01-14T10:00:31.000000Z')`,

        `INSERT INTO portfolio_transactions (id, investment_id, type, date, amount, units, price_per_unit,
         fees, taxes, currency, note, account_id, import_batch_id, dividend_amount_convention,
         source_record_hash, dedup_fingerprint, dedup_fingerprint_version, created_at, updated_at) VALUES
        (1, 1, 'buy', '2026-01-10', vision_numeric('500', 18, 4), vision_numeric('5', 18, 8),
         vision_numeric('100', 18, 6), vision_numeric('0', 18, 4), vision_numeric('0', 18, 4), 'EUR',
         'Original manual note', NULL, NULL, 'unknown', NULL, NULL, NULL,
         '${SEED_TIME}', '${SEED_TIME}'),
        (2, 1, 'buy', '2026-01-05', vision_numeric('200', 18, 4), vision_numeric('2', 18, 8),
         vision_numeric('100', 18, 6), vision_numeric('0', 18, 4), vision_numeric('0', 18, 4), 'EUR',
         'committed earlier', 1, 4, 'unknown', NULL, '${"a".repeat(64)}', 1,
         '${SEED_TIME}', '${SEED_TIME}'),
        (3, 1, 'buy', '2026-01-04', vision_numeric('100', 18, 4), vision_numeric('1', 18, 8),
         vision_numeric('100', 18, 6), vision_numeric('0', 18, 4), vision_numeric('0', 18, 4), 'EUR',
         'saxo committed', 1, 4, 'unknown', '${"c".repeat(64)}', '${"c".repeat(64)}', 1,
         '${SEED_TIME}', '${SEED_TIME}'),
        (4, 2, 'buy', '2026-01-02', vision_numeric('200', 18, 4), vision_numeric('10', 18, 8),
         vision_numeric('20', 18, 6), vision_numeric('0', 18, 4), vision_numeric('0', 18, 4), 'EUR',
         'custody base', 1, NULL, 'unknown', NULL, NULL, NULL,
         '${SEED_TIME}', '${SEED_TIME}')`,

        `INSERT INTO portfolio_asset_transfers (id, investment_id, source_account_id, destination_account_id,
         date, units, fee_units, fee_basis_allocations, import_batch_id, staging_row_id, source_record_hash,
         dedup_fingerprint, dedup_fingerprint_version, created_at) VALUES
        (100, 2, 1, 2, '2026-01-15', vision_numeric('1', 18, 8), vision_numeric('0', 18, 8),
         vision_jsonb('{}'), 9, 90, '${"f".repeat(64)}', '${"f".repeat(64)}', 1, '${SEED_TIME}')`,

        `INSERT INTO portfolio_asset_adjustments (id, investment_id, account_id, date, units, adjustment_kind,
         basis_policy, basis_allocations, import_batch_id, staging_row_id, source_record_hash,
         dedup_fingerprint, dedup_fingerprint_version, created_at) VALUES
        (200, 2, 2, '2026-01-16', vision_numeric('1', 18, 8), 'yield_reversal', 'zero_yield_only',
         vision_jsonb('{}'), 9, 91, '${"e".repeat(64)}', '${"e".repeat(64)}', 1, '${SEED_TIME}')`,

        `INSERT INTO transactions (id, date, amount, currency, memo, recipient_id, account_id, is_active,
         dedup_fingerprint, dedup_fingerprint_version, created_at, updated_at) VALUES
        (30, '2026-01-12', vision_numeric('100', 18, 4), 'EUR', 'manual cash', 1, 1, 1, NULL, NULL,
         '${SEED_TIME}', '${SEED_TIME}'),
        (31, '2026-01-06', vision_numeric('50', 18, 4), 'EUR', 'imported cash', 1, 1, 1,
         '${"d".repeat(64)}', 1, '${SEED_TIME}', '${SEED_TIME}')`,

        `INSERT INTO portfolio_import_reconciliation_journal (id, batch_id, staging_row_id, transaction_id,
         "action", policy, before_data, after_data, created_at) VALUES
        (1, 4, 10, 3, 'adopt', 'exact',
         vision_jsonb('{"snapshot":{"dedup_fingerprint":"${"c".repeat(64)}","dedup_fingerprint_version":1}}'),
         vision_jsonb('{"ledgerKind":"cash","proof":{"original":{"batchId":4}}}'),
         '${SEED_TIME}')`,

        `INSERT INTO portfolio_import_batches (id, adapter_name, source_filename, source_size_bytes,
           default_asset_class, default_type, status, rows_total, rows_imported, rows_duplicate, rows_error,
           error_summary, started_at, completed_at, account_id, is_brokerage, custom_config) VALUES
          (6, 'saxo_transaction_history', 'broken.csv', 40, 'stock', 'buy', 'awaiting_review', 1, 0, 0, 0, NULL,
           '2026-01-21T10:00:00.000000Z', NULL, 1, 1, NULL),
          (7, 'generic_csv', 'clean.csv', 30, 'stock', 'buy', 'awaiting_review', 1, 0, 0, 0, NULL,
           '2026-01-22T10:00:00.000000Z', NULL, 1, 1, NULL)`,
        `INSERT INTO portfolio_import_staging_rows (id, batch_id, row_index, status, tx_date, type,
           type_raw, symbol_raw, name_raw, units, price_per_unit, amount, fees, taxes, currency, note,
           raw_data, match_source, error_message, resolved_investment_id, route, source_transaction_id,
           source_record_hash, created_at, updated_at) VALUES
          (60, 6, 1, 'error', '2026-01-18', 'buy', 'BUY', 'MYSTERY', 'Mystery AG', vision_numeric('1', 18, 8),
           vision_numeric('7', 18, 6), vision_numeric('7', 18, 4), vision_numeric('0', 18, 4),
           vision_numeric('0', 18, 4), 'EUR', 'unresolved holding', 'commit synthetic row 60', NULL,
           'unresolved instrument \u2014 pick or create a holding', NULL, 'portfolio', 'BROKEN-60',
           '${"1".repeat(64)}', '2026-01-21T10:00:01.000000Z', '2026-01-21T10:00:01.000000Z'),
          (70, 7, 1, 'matched', '2026-03-01', 'buy', 'BUY', 'RECONTEST', 'Recon Asset', vision_numeric('3', 18, 8),
           vision_numeric('25', 18, 6), vision_numeric('75', 18, 4), vision_numeric('0', 18, 4),
           vision_numeric('0', 18, 4), 'EUR', 'clean buy', 'commit synthetic row 70', 'symbol', NULL,
           1, 'portfolio', 'CLEAN-70', '${"7".repeat(64)}',
           '2026-01-22T10:00:01.000000Z', '2026-01-22T10:00:01.000000Z')`,
      ],
      steps: asRecorded([
        // Rejections that leave the scope untouched.
        portfolioBatchCommit("3"),
        portfolioBatchCommit("9"),
        portfolioBatchCommit("999"),
        portfolioBatchCommit("abc"),
        portfolioBatchCommit("0"),
        portfolioBatchCommit("1", { account_id: 999 }),
        portfolioBatchCommit("1", { account_id: "abc" }),
        portfolioBatchCommit("1", { account_id: 0 }),
        portfolioBatchCommit("1", { account_id: "1e3" }),
        portfolioBatchCommit("3", 5),
        portfolioBatchCommit("3", "x"),
        portfolioBatchCommit("3", [1]),
        portfolioBatchCommit("3", true),
        // The generic batch through the canonical commit pipeline.
        portfolioBatchCommit("1"),
        portfolioBatchCommit("1"),
        portfolioBatch("1"),
        portfolioBatchesPreview("1"),
        // The maintained adapter batch, switched to another account first.
        portfolioBatchCommit("2", { account_id: 2 }),
        portfolioBatchCommit("2"),
        portfolioBatch("2"),
        // The maintained batch with an unresolved row: repair, then commit.
        portfolioBatchCommit("6"),
        portfolioBatchCommit("6", { adopt_policy: "prefer_source" }),
        portfolioOverrideRow("6", "60", { create_new: true }),
        portfolioBatchCommit("6"),
        portfolioBatch("6"),
        // The custody-shaped batch through the pipeline route.
        portfolioBatchCommit("5"),
        portfolioBatchCommit("5"),
        portfolioBatch("5"),
        // The reviewed-scope commit of a clean batch, then its recommit.
        portfolioReconciliationCommit({ batch_ids: [7] }),
        portfolioReconciliationCommit({ batch_ids: [7] }),
        portfolioBatch("7"),
        // The reviewed-scope commit on the still-reviewable error batches.
        portfolioReconciliationCommit({
          batch_ids: [5],
          batch_policies: [{ batch_id: 5, adopt_policy: "prefer_source" }],
          row_choices: [{ batch_id: 5, row_id: 51, choice: "keep_both" }],
        }),
        portfolioReconciliationCommit({ batch_ids: [5] }),
        portfolioBatch("5"),
        portfolioReconciliationCommit({ batch_ids: [1] }),
        portfolioReconciliationCommit({ batch_ids: [1, 5] }),
        portfolioReconciliationCommit({ batch_ids: [4, 999] }),
        portfolioReconciliationCommit({ batch_ids: [1, 4] }),
        portfolioReconciliationCommit({ batch_ids: [] }),
        portfolioReconciliationCommit({ batch_ids: [0] }),
        portfolioReconciliationCommit({ batch_ids: [-1] }),
        portfolioReconciliationCommit({ batch_ids: ["1"] }),
        portfolioReconciliationCommit({ batch_ids: [1.5] }),
        portfolioReconciliationCommit({ batch_ids: 1 }),
        portfolioReconciliationCommit({ batch_ids: [1, 1] }),
        portfolioReconciliationCommit({
          batch_ids: Array.from({ length: 101 }, (_, index) => index + 1),
        }),
        portfolioReconciliationCommit(5),
        portfolioReconciliationCommit("x"),
        portfolioReconciliationCommit([1]),
        portfolioReconciliationCommit(true),
      ]),
    },
    "portfolio-uploads-mutations": {
      router: {
        module: "portfolioImportRoutes.ts",
        mountPath: "/api/portfolio/import",
      },
      // The pipeline stamps NOW() as it stages, validates and commits; the
      // area records on the fixed clock the replay runs on.
      now: "2026-11-20T12:00:00.000Z",
      seed: [
        `INSERT INTO accounts (id, name, display_name, institution, currency, type, liquidity_class, spendable,
         in_net_worth, tax_wrapper, owner, multi_currency_cash, has_cash_sleeve, funding_account_id, is_active,
         closed_at, created_at, updated_at, import_identity) VALUES
        (1, 'Test Broker', 'Test brokerage', 'Test Broker', 'EUR', 'brokerage', 'liquid', 1, 1, 'none', 'me', 0, 1, NULL, 1, NULL,
         '${SEED_TIME}', '${SEED_TIME}', '00000000-0000-4000-8000-00000000ba01'),
        (2, 'Piggy Bank', 'Piggy savings', 'Piggy', 'EUR', 'savings', 'liquid', 1, 1, 'none', 'me', 0, 0, NULL, 1, NULL,
         '${SEED_TIME}', '${SEED_TIME}', '00000000-0000-4000-8000-00000000ba02')`,

        `INSERT INTO investments (id, name, symbol, asset_class, currency, current_price, interest_rate,
         is_active, price_provider, notes, created_at, updated_at) VALUES
        (1, 'Test Stock', 'TSTK', 'stock', 'EUR', vision_numeric('100', 18, 6), NULL,
         1, 'manual', 'upload match asset', '${SEED_TIME}', '${SEED_TIME}'),
        (2, 'Second Fund', 'FUND', 'etf', 'EUR', vision_numeric('50', 18, 6), NULL,
         1, 'manual', NULL, '${SEED_TIME}', '${SEED_TIME}')`,
      ],
      steps: [
        // ── config validation (no batch is created) ──
        csvUploadStep(
          "portfolioImportCsvCustom",
          "/api/portfolio/import/csv/custom",
          {
            filename: "empty-config.csv",
            content: UPLOAD_CSV,
            fields: {},
          },
        ),
        csvUploadStep(
          "portfolioImportCsvCustom",
          "/api/portfolio/import/csv/custom",
          {
            filename: "no-mapping.csv",
            content: UPLOAD_CSV,
            fields: { default_asset_class: "stock" },
          },
        ),
        csvUploadStep(
          "portfolioImportCsvCustom",
          "/api/portfolio/import/csv/custom",
          {
            filename: "bad-separator.csv",
            content: UPLOAD_CSV,
            fields: { ...UPLOAD_FIELDS, separator: ";;" },
          },
        ),
        csvUploadStep(
          "portfolioImportCsvCustom",
          "/api/portfolio/import/csv/custom",
          {
            filename: "bad-skip.csv",
            content: UPLOAD_CSV,
            fields: { ...UPLOAD_FIELDS, skip_rows: "-1" },
          },
        ),
        csvUploadStep(
          "portfolioImportCsvCustom",
          "/api/portfolio/import/csv/custom",
          {
            filename: "bad-type.csv",
            content: UPLOAD_CSV,
            fields: { ...UPLOAD_FIELDS, default_type: "notatype" },
          },
        ),
        csvUploadStep(
          "portfolioImportCsvCustom",
          "/api/portfolio/import/csv/custom",
          {
            filename: "bad-class.csv",
            content: UPLOAD_CSV,
            fields: { ...UPLOAD_FIELDS, default_asset_class: "stamps" },
          },
        ),
        csvUploadStep(
          "portfolioImportCsvCustom",
          "/api/portfolio/import/csv/custom",
          {
            filename: "bad-encoding.csv",
            content: UPLOAD_CSV,
            fields: { ...UPLOAD_FIELDS, encoding: "bogus" },
          },
        ),
        csvUploadStep(
          "portfolioImportCsvCustom",
          "/api/portfolio/import/csv/custom",
          {
            filename: "bad-number-format.csv",
            content: UPLOAD_CSV,
            fields: { ...UPLOAD_FIELDS, number_format: "dot" },
          },
        ),
        csvUploadStep(
          "portfolioImportCsvCustom",
          "/api/portfolio/import/csv/custom",
          {
            filename: "bad-symbols.csv",
            content: UPLOAD_CSV,
            fields: { ...UPLOAD_FIELDS, included_symbols: "!!!,OK1" },
          },
        ),
        csvUploadStep(
          "portfolioImportCsvCustom",
          "/api/portfolio/import/csv/custom",
          {
            filename: "bad-format.csv",
            content: UPLOAD_CSV,
            fields: { ...UPLOAD_FIELDS, portfolio_format: "bogus" },
          },
        ),

        // ── brokerage and custody account validation ──
        csvUploadStep(
          "portfolioImportCsvCustom",
          "/api/portfolio/import/csv/custom",
          {
            filename: "saxo-no-brokerage.csv",
            content: UPLOAD_CSV,
            fields: {
              ...UPLOAD_FIELDS,
              portfolio_format: "saxo_transaction_history",
            },
          },
        ),
        csvUploadStep(
          "portfolioImportCsvCustom",
          "/api/portfolio/import/csv/custom",
          {
            filename: "brokerage-no-account.csv",
            content: UPLOAD_CSV,
            fields: { ...UPLOAD_FIELDS, is_brokerage: "true" },
          },
        ),
        csvUploadStep(
          "portfolioImportCsvCustom",
          "/api/portfolio/import/csv/custom",
          {
            filename: "brokerage-savings.csv",
            content: UPLOAD_CSV,
            fields: { ...UPLOAD_FIELDS, is_brokerage: "true", account_id: "2" },
          },
        ),
        csvUploadStep(
          "portfolioImportCsvCustom",
          "/api/portfolio/import/csv/custom",
          {
            filename: "brokerage-missing-account.csv",
            content: UPLOAD_CSV,
            fields: {
              ...UPLOAD_FIELDS,
              is_brokerage: "true",
              account_id: "999",
            },
          },
        ),
        csvUploadStep(
          "portfolioImportCsvCustom",
          "/api/portfolio/import/csv/custom",
          {
            filename: "same-transfer-account.csv",
            content: UPLOAD_CSV,
            fields: {
              ...UPLOAD_FIELDS,
              is_brokerage: "true",
              account_id: "1",
              transfer_destination_account_id: "1",
            },
          },
        ),
        csvUploadStep(
          "portfolioImportCsvCustom",
          "/api/portfolio/import/csv/custom",
          {
            filename: "coerced-transfer-account.csv",
            content: UPLOAD_CSV,
            fields: {
              ...UPLOAD_FIELDS,
              transfer_destination_account_id: "1e3",
            },
          },
        ),
        csvUploadStep(
          "portfolioImportCsvCustom",
          "/api/portfolio/import/csv/custom",
          {
            filename: "ghost-transfer-account.csv",
            content: UPLOAD_CSV,
            fields: {
              ...UPLOAD_FIELDS,
              transfer_destination_account_id: "999",
            },
          },
        ),

        // ── file-type validation ──
        {
          operationId: "portfolioImportCsvCustom",
          method: "POST",
          path: "/api/portfolio/import/csv/custom",
          multipart: {
            fields: { ...UPLOAD_FIELDS },
            files: [
              {
                name: "file",
                filename: "notes.txt",
                contentType: "text/plain",
                base64: Buffer.from("not a csv", "utf8").toString("base64"),
              },
            ],
          },
        },
        {
          operationId: "portfolioImportCsvCustom",
          method: "POST",
          path: "/api/portfolio/import/csv/custom",
          multipart: {
            fields: { ...UPLOAD_FIELDS },
            files: [
              {
                name: "file",
                filename: "book.csv",
                contentType: "text/csv",
                base64: Buffer.concat([
                  Buffer.from([0x50, 0x4b, 0x03, 0x04]),
                  Buffer.from(" not a workbook", "utf8"),
                ]).toString("base64"),
              },
            ],
          },
        },
        csvUploadStep(
          "portfolioImportCsvCustom",
          "/api/portfolio/import/csv/custom",
          {
            filename: "empty.csv",
            content: "",
            fields: { ...UPLOAD_FIELDS },
          },
        ),
        {
          operationId: "portfolioImportCsvCustom",
          method: "POST",
          path: "/api/portfolio/import/csv/custom",
          multipart: {
            fields: { ...UPLOAD_FIELDS },
            files: [],
          },
        },

        // ── one-shot imports ──
        csvUploadStep(
          "portfolioImportCsvCustom",
          "/api/portfolio/import/csv/custom",
          {
            filename: "clean.csv",
            content: UPLOAD_CSV,
            fields: { ...UPLOAD_FIELDS },
          },
        ),
        csvUploadStep(
          "portfolioImportCsvCustom",
          "/api/portfolio/import/csv/custom",
          {
            filename: "clean.csv",
            content: UPLOAD_CSV,
            fields: { ...UPLOAD_FIELDS },
          },
        ),
        csvUploadStep(
          "portfolioImportCsvCustom",
          "/api/portfolio/import/csv/custom",
          {
            filename: "unknown-symbol.csv",
            content: UNKNOWN_SYMBOL_CSV,
            fields: { ...UPLOAD_FIELDS },
          },
        ),
        csvUploadStep(
          "portfolioImportCsvCustom",
          "/api/portfolio/import/csv/custom",
          {
            filename: "name-exact.csv",
            content: NAME_EXACT_CSV,
            fields: { ...UPLOAD_FIELDS },
          },
        ),
        csvUploadStep(
          "portfolioImportCsvCustom",
          "/api/portfolio/import/csv/custom",
          {
            filename: "underdetermined.csv",
            content: UNDERDETERMINED_CSV,
            fields: { ...UPLOAD_FIELDS },
          },
        ),
        csvUploadStep(
          "portfolioImportCsvCustom",
          "/api/portfolio/import/csv/custom",
          {
            filename: "filtered.csv",
            content: TWO_SYMBOL_CSV,
            fields: { ...UPLOAD_FIELDS, included_symbols: "TSTK" },
          },
        ),
        csvUploadStep(
          "portfolioImportCsvCustom",
          "/api/portfolio/import/csv/custom",
          {
            filename: "semicolon.csv",
            content: SEMICOLON_CSV,
            fields: {
              ...UPLOAD_FIELDS,
              separator: ";",
              skip_rows: "1",
            },
          },
        ),

        // ── the SSE stream: the pre-SSE rejections (the heartbeat padding after
        // the committed headers is timing-dependent, so success streams record
        // only their committed padding, like the bank import corpus) ──
        csvUploadStep(
          "portfolioImportCsvStream",
          "/api/portfolio/import/csv/stream",
          {
            filename: "stream-bad-config.csv",
            content: UPLOAD_CSV,
            fields: { default_asset_class: "stock" },
          },
        ),
        csvUploadStep(
          "portfolioImportCsvStream",
          "/api/portfolio/import/csv/stream",
          {
            filename: "stream-missing-account.csv",
            content: UPLOAD_CSV,
            fields: {
              ...UPLOAD_FIELDS,
              is_brokerage: "true",
              account_id: "999",
            },
          },
        ),
        csvUploadStep(
          "portfolioImportCsvStream",
          "/api/portfolio/import/csv/stream",
          {
            filename: "notes.txt",
            content: "not a csv",
            fields: { ...UPLOAD_FIELDS },
          },
        ),
      ],
    },
    "portfolio-rollback-mutations": {
      router: {
        module: "portfolioImportRoutes.ts",
        mountPath: "/api/portfolio/import",
      },
      // Adoptions, restores and the abort stamp NOW(); the area records on
      // the fixed clock the replay runs on.
      now: "2026-11-20T12:00:00.000Z",
      seed: [
        `INSERT INTO accounts (id, name, display_name, institution, currency, type, liquidity_class, spendable,
         in_net_worth, tax_wrapper, owner, multi_currency_cash, has_cash_sleeve, funding_account_id, is_active,
         closed_at, created_at, updated_at, import_identity) VALUES
        (1, 'Roll Broker', 'Roll brokerage', 'Roll', 'EUR', 'brokerage', 'liquid', 1, 1, 'none', 'me', 0, 1, NULL, 1, NULL,
         '${SEED_TIME}', '${SEED_TIME}', '00000000-0000-4000-8000-00000000bd01')`,

        `INSERT INTO recipients (id, name, normalized_name, created_at, updated_at) VALUES
        (1, 'Cash Recipient', 'cash recipient', '${SEED_TIME}', '${SEED_TIME}')`,

        `INSERT INTO investments (id, name, symbol, asset_class, currency, current_price, interest_rate,
         is_active, price_provider, notes, created_at, updated_at) VALUES
        (1, 'Roll Asset', 'ROLLTEST', 'stock', 'EUR', vision_numeric('100', 18, 6), NULL,
         1, 'manual', 'rollback adoption asset', '${SEED_TIME}', '${SEED_TIME}')`,

        `INSERT INTO portfolio_import_batches (id, adapter_name, source_filename, source_size_bytes,
         default_asset_class, default_type, status, rows_total, rows_imported, rows_duplicate, rows_error,
         error_summary, started_at, completed_at, account_id, is_brokerage, custom_config) VALUES
        (1, 'generic_csv', 'repeat.csv', 100, 'stock', 'buy', 'awaiting_review', 2, 0, 0, 0, NULL,
         '2026-01-20T10:00:00.000000Z', NULL, 1, 1, NULL),
        (3, 'generic_csv', 'stale.csv', 60, 'stock', 'buy', 'complete', 1, 1, 0, 0, NULL,
         '2026-01-20T11:00:00.000000Z', '2026-01-20T11:00:05.000000Z', 1, 1, NULL),
        (4, 'generic_csv', 'stale-cash.csv', 40, 'stock', 'buy', 'complete', 1, 1, 0, 0, NULL,
         '2026-01-20T12:00:00.000000Z', '2026-01-20T12:00:05.000000Z', 1, 1, NULL),
        (5, 'generic_csv', 'running.csv', 10, 'stock', 'buy', 'pending', 1, 0, 0, 0, NULL,
         '2026-01-20T13:00:00.000000Z', NULL, 1, 1, NULL)`,

        `INSERT INTO portfolio_import_staging_rows (id, batch_id, row_index, status, tx_date, type, type_raw, symbol_raw, name_raw, units, price_per_unit, amount, fees, taxes, currency, note, raw_data, match_source, resolved_investment_id, route, source_transaction_id, source_record_hash, dedup_fingerprint, dedup_fingerprint_version, dedup_occurrence, asset_transfer_details, asset_adjustment_details, committed_txn_id, created_at, updated_at) VALUES
          (1, 1, 1, 'matched', '2026-01-10', 'buy', 'BUY', 'ROLLTEST', 'Roll Asset', vision_numeric('5', 18, 8), vision_numeric('100', 18, 6), vision_numeric('500', 18, 4), vision_numeric('0', 18, 4), vision_numeric('0', 18, 4), 'EUR', 'repeat buy', 'rollback row 1', 'symbol', 1, 'portfolio', 'ROLL-1', '${"1".repeat(64)}', '${"2".repeat(64)}', 1, 1, NULL, NULL, NULL, '2026-01-20T10:00:01.000000Z', '2026-01-20T10:00:01.000000Z'),
          (2, 1, 2, 'matched', '2026-01-12', 'interest', 'INT', NULL, NULL, NULL, NULL, vision_numeric('100', 18, 4), vision_numeric('0', 18, 4), vision_numeric('0', 18, 4), 'EUR', 'repeat interest', 'rollback row 2', NULL, NULL, 'cash', 'CASH-1', '${"3".repeat(64)}', '${"4".repeat(64)}', 1, 1, NULL, NULL, NULL, '2026-01-20T10:00:02.000000Z', '2026-01-20T10:00:02.000000Z'),
          (31, 3, 1, 'committed', '2026-02-01', 'buy', 'BUY', 'ROLLTEST', 'Roll Asset', vision_numeric('3', 18, 8), vision_numeric('100', 18, 6), vision_numeric('300', 18, 4), vision_numeric('0', 18, 4), vision_numeric('0', 18, 4), 'EUR', 'stale adoption source', 'rollback row 31', 'symbol', 1, 'portfolio', 'STALE-31', '${"5".repeat(64)}', '${"6".repeat(64)}', 1, 1, NULL, NULL, '5', '2026-01-20T11:00:01.000000Z', '2026-01-20T11:00:01.000000Z'),
          (41, 4, 1, 'committed', '2026-02-02', 'interest', 'INT', NULL, NULL, NULL, NULL, vision_numeric('50', 18, 4), vision_numeric('0', 18, 4), vision_numeric('0', 18, 4), 'EUR', 'stale cash source', 'rollback row 41', NULL, NULL, 'cash', 'STALE-41', '${"7".repeat(64)}', '${"8".repeat(64)}', 1, 1, NULL, NULL, '35', '2026-01-20T12:00:01.000000Z', '2026-01-20T12:00:01.000000Z')`,

        `INSERT INTO portfolio_transactions (id, investment_id, type, date, amount, units, price_per_unit,
         fees, taxes, currency, note, account_id, import_batch_id, dividend_amount_convention,
         source_record_hash, dedup_fingerprint, dedup_fingerprint_version, created_at, updated_at) VALUES
        (1, 1, 'buy', '2026-01-10', vision_numeric('500', 18, 4), vision_numeric('5', 18, 8),
         vision_numeric('100', 18, 6), vision_numeric('0', 18, 4), vision_numeric('0', 18, 4), 'EUR',
         'manual buy', NULL, NULL, 'unknown', NULL, NULL, NULL,
         '${SEED_TIME}', '${SEED_TIME}'),
        (5, 1, 'buy', '2026-02-01', vision_numeric('300', 18, 4), vision_numeric('3', 18, 8),
         vision_numeric('100', 18, 6), vision_numeric('0', 18, 4), vision_numeric('0', 18, 4), 'EUR',
         'stale adopted buy', 1, 3, 'unknown', '${"5".repeat(64)}', '${"6".repeat(64)}', 1,
         '${SEED_TIME}', '${SEED_TIME}')`,

        `INSERT INTO transactions (id, date, amount, currency, memo, recipient_id, account_id, is_active,
         dedup_fingerprint, dedup_fingerprint_version, created_at, updated_at) VALUES
        (30, '2026-01-12', vision_numeric('100', 18, 4), 'EUR', 'manual interest', 1, 1, 1, NULL, NULL,
         '${SEED_TIME}', '${SEED_TIME}'),
        (35, '2026-02-02', vision_numeric('50', 18, 4), 'EUR', 'stale adopted cash', 1, 1, 1, NULL, NULL,
         '${SEED_TIME}', '${SEED_TIME}')`,

        // A legacy adoption receipt whose after-image no longer matches the
        // portfolio transaction: rollback must refuse with a review conflict.
        `INSERT INTO portfolio_import_reconciliation_journal (id, batch_id, staging_row_id, transaction_id,
         "action", policy, before_data, after_data, created_at) VALUES
        (10, 3, 31, 5, 'adopt', 'exact',
         vision_jsonb('{"id":5,"investment_id":1,"type":"buy","date":"2026-02-01","amount":"300.0000","units":"3.00000000","price_per_unit":"100.000000","fees":"0.0000","taxes":"0.0000","currency":"EUR","fx_rate_to_eur":null,"account_id":null,"note":"manual source","dividend_amount_convention":"unknown","is_recurring":false,"recurrence_interval":null,"recurrence_end_date":null,"import_batch_id":null,"source_record_hash":null,"dedup_fingerprint":null,"dedup_fingerprint_version":null,"income_recognition_role":"standard"}'),
         vision_jsonb('{"id":5,"investment_id":1,"type":"buy","date":"2026-02-01","amount":"300.0000","units":"3.00000000","price_per_unit":"100.000000","fees":"0.0000","taxes":"0.0000","currency":"EUR","fx_rate_to_eur":null,"account_id":1,"note":"changed after image","dividend_amount_convention":"unknown","is_recurring":false,"recurrence_interval":null,"recurrence_end_date":null,"import_batch_id":"3","source_record_hash":"${"5".repeat(64)}","dedup_fingerprint":"${"6".repeat(64)}","dedup_fingerprint_version":1,"income_recognition_role":"standard"}'),
         '${SEED_TIME}')`,

        // A legacy IBKR cash adoption receipt whose after-image no longer
        // matches the ledger row: rollback must refuse with a cash conflict.
        `INSERT INTO portfolio_import_reconciliation_journal (id, batch_id, staging_row_id, transaction_id,
         "action", policy, before_data, after_data, created_at) VALUES
        (11, 4, 41, 35, 'adopt', 'exact',
         vision_jsonb('{"ledgerKind":"cash","version":1,"snapshot":{"id":35,"date":"2026-02-02","amount":"50.0000","currency":"EUR","memo":"stale adopted cash","comment":null,"balance":null,"account_id":1,"recipient_id":1,"recipient_bank_account_id":null,"is_active":true,"import_batch_id":null,"source_record_hash":null,"dedup_fingerprint":null,"dedup_fingerprint_version":null},"proof":{"kind":"cash_adoption","version":1,"sourceBindings":[{"id":41,"batch_id":4,"account_id":1,"custom_config":null,"staging":{}}]}}'),
         vision_jsonb('{"ledgerKind":"cash","version":1,"snapshot":{"id":35,"date":"2026-02-02","amount":"60.0000","currency":"EUR","memo":"stale adopted cash","comment":null,"balance":null,"account_id":1,"recipient_id":1,"recipient_bank_account_id":null,"is_active":true,"import_batch_id":null,"source_record_hash":"${"7".repeat(64)}","dedup_fingerprint":"${"8".repeat(64)}","dedup_fingerprint_version":1},"proof":{"kind":"cash_adoption","version":1,"sourceBindings":[{"id":41,"batch_id":4,"account_id":1,"custom_config":null,"staging":{}}]}}'),
         '${SEED_TIME}')`,
      ],
      steps: asRecorded([
        // The plan that adopts a manual portfolio transaction and a manual
        // cash transaction, then the commit that writes both receipts.
        portfolioReconciliationPreview({
          batch_ids: [1],
          adopt_policy: "preserve_existing",
        }),
        portfolioReconciliationCommit({
          batch_ids: [1],
          adopt_policy: "preserve_existing",
        }),
        portfolioBatch("1"),
        // The deep rollback: both receipts restore, both rows reset, aborted.
        portfolioBatchesDelete("1"),
        portfolioBatch("1"),
        portfolioBatchesDelete("1"),
        // Legacy receipts whose images no longer match: rollback refuses.
        portfolioBatchesDelete("3"),
        portfolioBatchesDelete("4"),
        portfolioBatchesDelete("5"),
        portfolioBatchesDelete("999"),
        portfolioReconciliationCommit({ batch_ids: [1] }),
      ]),
    },
    "portfolio-repairs-mutations": {
      router: {
        module: "portfolioImportRoutes.ts",
        mountPath: "/api/portfolio/import",
      },
      // The repair restore stamps NOW(); the area records on the fixed clock
      // the replay runs on.
      now: "2026-11-20T12:00:00.000Z",
      seed: [
        `INSERT INTO accounts (id, name, display_name, institution, currency, type, liquidity_class, spendable,
         in_net_worth, tax_wrapper, owner, multi_currency_cash, has_cash_sleeve, funding_account_id, is_active,
         closed_at, created_at, updated_at, import_identity) VALUES
        (1, 'Repair Broker', 'Repair brokerage', 'Repair', 'EUR', 'brokerage', 'liquid', 1, 1, 'none', 'me', 0, 1, NULL, 1, NULL,
         '${SEED_TIME}', '${SEED_TIME}', '00000000-0000-4000-8000-00000000be01')`,

        `INSERT INTO investments (id, name, symbol, asset_class, currency, current_price, interest_rate,
         is_active, price_provider, notes, created_at, updated_at) VALUES
        (1, 'Repair Asset', 'REPAIRSTEST', 'stock', 'EUR', vision_numeric('60', 18, 6), NULL,
         1, 'manual', 'repair asset', '${SEED_TIME}', '${SEED_TIME}')`,

        // The legacy manual buy a pre-ADR-236 repair kept (preserve_existing).
        `INSERT INTO portfolio_transactions (id, investment_id, type, date, amount, units, price_per_unit,
         fees, taxes, currency, note, account_id, import_batch_id, dividend_amount_convention,
         created_at, updated_at) VALUES
        (10, 1, 'buy', '2026-03-01', vision_numeric('300', 18, 4), vision_numeric('5', 18, 8),
         vision_numeric('60', 18, 6), vision_numeric('0', 18, 4), vision_numeric('0', 18, 4), 'EUR',
         'legacy manual buy', 1, NULL, 'unknown',
         '2026-01-06T09:00:00.000000Z', '2026-01-06T09:00:00.000000Z')`,

        // The original import the repair settled: its staging row was reset to a
        // duplicate with a cleared pointer, its counters moved to rows_duplicate.
        `INSERT INTO portfolio_import_batches (id, adapter_name, source_filename, source_size_bytes,
         default_asset_class, default_type, status, rows_total, rows_imported, rows_duplicate, rows_error,
         error_summary, started_at, completed_at, account_id, is_brokerage, custom_config) VALUES
        (8, 'generic_csv', 'repair-original.csv', 60, 'stock', 'buy', 'complete', 1, 0, 1, 0, NULL,
         '2026-01-08T10:00:00.000000Z', '2026-01-08T10:00:05.000000Z', 1, 1, NULL),
        (9, 'generic_csv', 'repair-batch.csv', 60, 'stock', 'buy', 'complete', 1, 0, 1, 0, NULL,
         '2026-01-09T11:00:00.000000Z', '2026-01-09T11:00:05.000000Z', 1, 1, NULL),
        (6, 'generic_csv', 'repair-stale.csv', 60, 'stock', 'buy', 'complete', 1, 0, 1, 0, NULL,
         '2026-01-07T12:00:00.000000Z', '2026-01-07T12:00:05.000000Z', 1, 1, NULL)`,

        `INSERT INTO portfolio_import_staging_rows (id, batch_id, row_index, status, tx_date, type, type_raw, symbol_raw, name_raw, units, price_per_unit, amount, fees, taxes, currency, note, raw_data, match_source, resolved_investment_id, route, source_transaction_id, source_record_hash, dedup_fingerprint, dedup_fingerprint_version, dedup_occurrence, committed_txn_id, created_at, updated_at) VALUES
          (80, 8, 1, 'duplicate', '2026-03-01', 'buy', 'BUY', 'REPAIRSTEST', 'Repair Asset', vision_numeric('5', 18, 8), vision_numeric('60', 18, 6), vision_numeric('300', 18, 4), vision_numeric('0', 18, 4), vision_numeric('0', 18, 4), 'EUR', 'imported copy', 'repair row 80', 'symbol', 1, 'portfolio', 'REP-80', '${"e".repeat(64)}', '${"f".repeat(64)}', 1, 1, NULL, '2026-01-08T10:00:01.000000Z', '2026-01-08T10:00:01.000000Z'),
          (91, 9, 1, 'duplicate', '2026-03-01', 'buy', 'BUY', 'REPAIRSTEST', 'Repair Asset', vision_numeric('5', 18, 8), vision_numeric('60', 18, 6), vision_numeric('300', 18, 4), vision_numeric('0', 18, 4), vision_numeric('0', 18, 4), 'EUR', 'settled duplicate', 'repair row 91', 'symbol', 1, 'portfolio', 'REP-91', '${"1".repeat(64)}', '${"2".repeat(64)}', 1, 1, NULL, '2026-01-09T11:00:01.000000Z', '2026-01-09T11:00:01.000000Z'),
          (61, 6, 1, 'duplicate', '2026-03-01', 'buy', 'BUY', 'REPAIRSTEST', 'Repair Asset', vision_numeric('5', 18, 8), vision_numeric('60', 18, 6), vision_numeric('300', 18, 4), vision_numeric('0', 18, 4), vision_numeric('0', 18, 4), 'EUR', 'stale repair row', 'repair row 61', 'symbol', 1, 'portfolio', 'REP-61', '${"3".repeat(64)}', '${"4".repeat(64)}', 1, 1, NULL, '2026-01-07T12:00:01.000000Z', '2026-01-07T12:00:01.000000Z')`,

        // The applied repair receipt: both images built with the SQL snapshot
        // expressions the restore compares against, so validation passes.
        `INSERT INTO portfolio_import_duplicate_repair_journal (id, batch_id, staging_row_id,
         original_import_batch_id, legacy_transaction_id, imported_transaction_id, "action", policy,
         before_data, after_data, created_at)
         SELECT 20, 9, 91, 8, 10, 20, 'repair', 'preserve_existing',
           vision_jsonb(json_object(
             'legacy', json(json_set(portfolio_income_transaction_snapshot(t.id, t.investment_id, t.type, t.date, t.amount, t.units, t.price_per_unit, t.fees, t.taxes, t.currency, t.fx_rate_to_eur, t.account_id, t.note, t.dividend_amount_convention, t.is_recurring, t.recurrence_interval, t.recurrence_end_date, t.import_batch_id, t.source_record_hash, t.dedup_fingerprint, t.dedup_fingerprint_version, t.income_recognition_role), '$.created_at', t.created_at, '$.updated_at', t.updated_at)),
             'imported', json('{"id":20,"investment_id":1,"type":"buy","date":"2026-03-01","amount":"300.0000","units":"5.00000000","price_per_unit":"60.000000","fees":"0.0000","taxes":"0.0000","currency":"EUR","fx_rate_to_eur":null,"account_id":1,"note":"imported copy","dividend_amount_convention":"unknown","is_recurring":false,"recurrence_interval":null,"recurrence_end_date":null,"import_batch_id":"8","source_record_hash":"${"e".repeat(64)}","dedup_fingerprint":"${"f".repeat(64)}","dedup_fingerprint_version":1,"income_recognition_role":"standard","created_at":"2026-01-08T10:00:04.000000Z","updated_at":"2026-01-08T10:00:04.000000Z"}'),
             'originalBatch', (SELECT json(vision_jsonb(json_set(json_object('id', CAST(b.id AS TEXT), 'adapter_name', b.adapter_name, 'source_filename', b.source_filename, 'source_size_bytes', CAST(b.source_size_bytes AS TEXT), 'custom_config', json(b.custom_config), 'default_asset_class', b.default_asset_class, 'default_type', b.default_type, 'status', b.status, 'rows_total', b.rows_total, 'rows_imported', 1, 'rows_duplicate', 0, 'rows_error', b.rows_error, 'error_summary', b.error_summary, 'started_at', b.started_at, 'completed_at', b.completed_at, 'account_id', b.account_id, 'is_brokerage', json(iif(b.is_brokerage, 'true', 'false'))), '$.rows_imported', 1, '$.rows_duplicate', 0))) FROM portfolio_import_batches b WHERE b.id = 8),
             'originalStaging', (SELECT json_group_array(json(vision_jsonb(json_set(json_object('id', CAST(s.id AS TEXT), 'batch_id', CAST(s.batch_id AS TEXT), 'row_index', s.row_index, 'status', s.status, 'tx_date', s.tx_date, 'type_raw', s.type_raw, 'type', s.type, 'symbol_raw', s.symbol_raw, 'name_raw', s.name_raw, 'units', s.units, 'price_per_unit', s.price_per_unit, 'amount', s.amount, 'fees', s.fees, 'taxes', s.taxes, 'currency', s.currency, 'fx_rate_to_eur', s.fx_rate_to_eur, 'note', s.note, 'raw_data', s.raw_data, 'resolved_investment_id', s.resolved_investment_id, 'user_override_investment_id', s.user_override_investment_id, 'match_source', s.match_source, 'match_similarity', CASE WHEN s.match_similarity = CAST(s.match_similarity AS INTEGER) THEN CAST(s.match_similarity AS INTEGER) ELSE s.match_similarity END, 'committed_txn_id', s.committed_txn_id, 'error_message', s.error_message, 'created_at', s.created_at, 'route', s.route, 'updated_at', s.updated_at, 'source_transaction_id', s.source_transaction_id, 'source_account_identity', s.source_account_identity, 'dedup_occurrence', s.dedup_occurrence, 'source_record_hash', s.source_record_hash, 'dedup_fingerprint', s.dedup_fingerprint, 'dedup_fingerprint_version', s.dedup_fingerprint_version, 'asset_transfer_details', json(s.asset_transfer_details), 'asset_adjustment_details', json(s.asset_adjustment_details)), '$.status', 'committed', '$.committed_txn_id', 20)))) FROM portfolio_import_staging_rows s WHERE s.id = 80)
           )),
           vision_jsonb(json_object(
             'legacy', json(json_set(portfolio_income_transaction_snapshot(t.id, t.investment_id, t.type, t.date, t.amount, t.units, t.price_per_unit, t.fees, t.taxes, t.currency, t.fx_rate_to_eur, t.account_id, t.note, t.dividend_amount_convention, t.is_recurring, t.recurrence_interval, t.recurrence_end_date, t.import_batch_id, t.source_record_hash, t.dedup_fingerprint, t.dedup_fingerprint_version, t.income_recognition_role), '$.created_at', t.created_at, '$.updated_at', t.updated_at)),
             'imported', json('null'),
             'originalBatch', (SELECT json(vision_jsonb(json_object('id', CAST(b.id AS TEXT), 'adapter_name', b.adapter_name, 'source_filename', b.source_filename, 'source_size_bytes', CAST(b.source_size_bytes AS TEXT), 'custom_config', json(b.custom_config), 'default_asset_class', b.default_asset_class, 'default_type', b.default_type, 'status', b.status, 'rows_total', b.rows_total, 'rows_imported', b.rows_imported, 'rows_duplicate', b.rows_duplicate, 'rows_error', b.rows_error, 'error_summary', b.error_summary, 'started_at', b.started_at, 'completed_at', b.completed_at, 'account_id', b.account_id, 'is_brokerage', json(iif(b.is_brokerage, 'true', 'false'))))) FROM portfolio_import_batches b WHERE b.id = 8),
             'originalStaging', (SELECT json_group_array(json(vision_jsonb(json_object('id', CAST(s.id AS TEXT), 'batch_id', CAST(s.batch_id AS TEXT), 'row_index', s.row_index, 'status', s.status, 'tx_date', s.tx_date, 'type_raw', s.type_raw, 'type', s.type, 'symbol_raw', s.symbol_raw, 'name_raw', s.name_raw, 'units', s.units, 'price_per_unit', s.price_per_unit, 'amount', s.amount, 'fees', s.fees, 'taxes', s.taxes, 'currency', s.currency, 'fx_rate_to_eur', s.fx_rate_to_eur, 'note', s.note, 'raw_data', s.raw_data, 'resolved_investment_id', s.resolved_investment_id, 'user_override_investment_id', s.user_override_investment_id, 'match_source', s.match_source, 'match_similarity', CASE WHEN s.match_similarity = CAST(s.match_similarity AS INTEGER) THEN CAST(s.match_similarity AS INTEGER) ELSE s.match_similarity END, 'committed_txn_id', s.committed_txn_id, 'error_message', s.error_message, 'created_at', s.created_at, 'route', s.route, 'updated_at', s.updated_at, 'source_transaction_id', s.source_transaction_id, 'source_account_identity', s.source_account_identity, 'dedup_occurrence', s.dedup_occurrence, 'source_record_hash', s.source_record_hash, 'dedup_fingerprint', s.dedup_fingerprint, 'dedup_fingerprint_version', s.dedup_fingerprint_version, 'asset_transfer_details', json(s.asset_transfer_details), 'asset_adjustment_details', json(s.asset_adjustment_details))))) FROM portfolio_import_staging_rows s WHERE s.id = 80)
           )),
           '${SEED_TIME}'
           FROM portfolio_transactions t WHERE t.id = 10`,

        // A stale repair receipt whose legacy after-image no longer matches the
        // transaction: rollback must refuse with a review conflict.
        `INSERT INTO portfolio_import_duplicate_repair_journal (id, batch_id, staging_row_id,
         original_import_batch_id, legacy_transaction_id, imported_transaction_id, "action", policy,
         before_data, after_data, created_at) VALUES
        (21, 6, 61, 8, 10, 20, 'repair', 'preserve_existing',
         vision_jsonb('{"legacy":{"id":10,"investment_id":1,"type":"buy","date":"2026-03-01","amount":"300.0000","units":"5.00000000","price_per_unit":"60.000000","fees":"0.0000","taxes":"0.0000","currency":"EUR","fx_rate_to_eur":null,"account_id":1,"note":"legacy manual buy","dividend_amount_convention":"unknown","is_recurring":false,"recurrence_interval":null,"recurrence_end_date":null,"import_batch_id":null,"source_record_hash":null,"dedup_fingerprint":null,"dedup_fingerprint_version":null,"income_recognition_role":"standard","created_at":"2026-01-06T09:00:00.000000Z","updated_at":"2026-01-06T09:00:00.000000Z"},"imported":{"id":20,"investment_id":1,"type":"buy","date":"2026-03-01","amount":"300.0000","units":"5.00000000","price_per_unit":"60.000000","fees":"0.0000","taxes":"0.0000","currency":"EUR","fx_rate_to_eur":null,"account_id":1,"note":"imported copy","dividend_amount_convention":"unknown","is_recurring":false,"recurrence_interval":null,"recurrence_end_date":null,"import_batch_id":"8","source_record_hash":null,"dedup_fingerprint":null,"dedup_fingerprint_version":null,"income_recognition_role":"standard","created_at":"2026-01-08T10:00:04.000000Z","updated_at":"2026-01-08T10:00:04.000000Z"},"originalBatch":{"id":"8"},"originalStaging":[]}'),
         vision_jsonb('{"legacy":{"id":10,"investment_id":1,"type":"buy","date":"2026-03-01","amount":"300.0000","units":"5.00000000","price_per_unit":"60.000000","fees":"0.0000","taxes":"0.0000","currency":"EUR","fx_rate_to_eur":null,"account_id":1,"note":"changed legacy image","dividend_amount_convention":"unknown","is_recurring":false,"recurrence_interval":null,"recurrence_end_date":null,"import_batch_id":null,"source_record_hash":null,"dedup_fingerprint":null,"dedup_fingerprint_version":null,"income_recognition_role":"standard","created_at":"2026-01-06T09:00:00.000000Z","updated_at":"2026-01-06T09:00:00.000000Z"},"imported":null,"originalBatch":{"id":"8"},"originalStaging":[]}'),
         '${SEED_TIME}')`,
      ],
      steps: asRecorded([
        // The deep repair rollback: the imported copy returns, the staging row
        // and its batch counters restore, the legacy row is rewritten.
        portfolioBatchesDelete("9"),
        portfolioBatchesDelete("9"),
        // The stale receipt: rollback refuses until the import is reviewed again.
        portfolioBatchesDelete("6"),
      ]),
    },
    "portfolio-figures-mutations": {
      router: { module: "info.ts", mountPath: "/api/info" },
      // The summary's computed_at, the performance window's end date and the
      // net-worth walk all stamp NOW()/today; the area records on the fixed
      // clock the replay runs on.
      now: "2026-06-15T09:00:00.000Z",
      seed: [
        `INSERT INTO accounts (id, name, display_name, institution, currency, type, liquidity_class, spendable,
         in_net_worth, tax_wrapper, owner, multi_currency_cash, has_cash_sleeve, funding_account_id, is_active,
         closed_at, created_at, updated_at, import_identity) VALUES
        (1, 'Figure Broker', 'Figure brokerage', 'Figure', 'EUR', 'brokerage', 'liquid', 1, 1, 'none', 'me', 0, 1, NULL, 1, NULL,
         '${SEED_TIME}', '${SEED_TIME}', '00000000-0000-4000-8000-00000000c001'),
        (2, 'Dollar Broker', 'Dollar brokerage', 'Dollar', 'USD', 'brokerage', 'liquid', 1, 1, 'none', 'me', 0, 1, NULL, 1, NULL,
         '${SEED_TIME}', '${SEED_TIME}', '00000000-0000-4000-8000-00000000c002'),
        (3, 'Coin Wallet', 'Coin wallet', 'Coin', 'EUR', 'wallet', 'liquid', 0, 1, 'none', 'me', 0, 0, NULL, 1, NULL,
         '${SEED_TIME}', '${SEED_TIME}', '00000000-0000-4000-8000-00000000c003')`,

        `INSERT INTO investments (id, name, symbol, asset_class, currency, current_price, interest_rate,
         is_active, price_provider, notes, created_at, updated_at) VALUES
        (1, 'Figure Stock', 'FIG', 'stock', 'EUR', vision_numeric('50', 18, 6), NULL,
         1, 'manual', 'figures asset', '${SEED_TIME}', '${SEED_TIME}'),
        (2, 'Dollar Corp', 'DLC', 'stock', 'USD', vision_numeric('120', 18, 6), NULL,
         1, 'manual', NULL, '${SEED_TIME}', '${SEED_TIME}'),
        (3, 'Old Fund', 'OLDF', 'etf', 'EUR', vision_numeric('20', 18, 6), NULL,
         0, 'manual', 'archived holding', '${SEED_TIME}', '${SEED_TIME}')`,

        `INSERT INTO portfolio_transactions (id, investment_id, type, date, amount, units, price_per_unit,
         fees, taxes, currency, note, account_id, import_batch_id, dividend_amount_convention,
         created_at, updated_at) VALUES
        (1, 1, 'buy', '2026-01-02', vision_numeric('450', 18, 4), vision_numeric('10', 18, 8),
         vision_numeric('45', 18, 6), vision_numeric('0', 18, 4), vision_numeric('0', 18, 4), 'EUR',
         'figure buy', 1, NULL, 'unknown', '${SEED_TIME}', '${SEED_TIME}'),
        (2, 2, 'buy', '2026-01-03', vision_numeric('240', 18, 4), vision_numeric('2', 18, 8),
         vision_numeric('120', 18, 6), vision_numeric('0', 18, 4), vision_numeric('0', 18, 4), 'USD',
         'dollar buy', 2, NULL, 'unknown', '${SEED_TIME}', '${SEED_TIME}'),
        (3, 1, 'dividend', '2026-02-01', vision_numeric('5', 18, 4), NULL, NULL,
         vision_numeric('0', 18, 4), vision_numeric('0', 18, 4), 'EUR',
         'figure dividend', 1, NULL, 'net', '${SEED_TIME}', '${SEED_TIME}'),
        (4, 1, 'sell', '2026-03-01', vision_numeric('100', 18, 4), vision_numeric('2', 18, 8),
         vision_numeric('50', 18, 6), vision_numeric('0', 18, 4), vision_numeric('0', 18, 4), 'EUR',
         'figure sell', 1, NULL, 'unknown', '${SEED_TIME}', '${SEED_TIME}'),
        (5, 3, 'buy', '2026-01-04', vision_numeric('200', 18, 4), vision_numeric('10', 18, 8),
         vision_numeric('20', 18, 6), vision_numeric('0', 18, 4), vision_numeric('0', 18, 4), 'EUR',
         'archived buy', 1, NULL, 'unknown', '${SEED_TIME}', '${SEED_TIME}')`,

        `INSERT INTO recipients (id, name, normalized_name, created_at, updated_at) VALUES
        (1, 'Opening Payee', 'opening payee', '${SEED_TIME}', '${SEED_TIME}')`,

        `INSERT INTO transactions (id, date, amount, currency, memo, recipient_id, account_id, is_active,
         created_at, updated_at) VALUES
        (30, '2026-01-05', vision_numeric('1000', 18, 4), 'EUR', 'opening cash', 1, 1, 1,
         '${SEED_TIME}', '${SEED_TIME}'),
        (31, '2026-01-05', vision_numeric('500', 18, 4), 'USD', 'opening dollars', 1, 2, 1,
         '${SEED_TIME}', '${SEED_TIME}')`,

        `INSERT INTO exchange_rates (currency_code, rate_to_eur, rate_date, is_latest, fetched_at, updated_at) VALUES
          ${RATE_ROW("USD", "0.9163", "2026-01-02", 1)}`,

        `INSERT INTO portfolio_performance_snapshots (snapshot_date, invested, value,
         stocks_etfs_value, crypto_value, metals_value, cash_value, gain_loss, return_pct,
         inflation_adjusted_value, cumulative_inflation, real_return_pct, currency, computed_at,
         stocks_etfs_invested, crypto_invested, metals_invested, value_fx_neutral) VALUES
        ('2026-01-02', vision_numeric('450', 18, 6), vision_numeric('500', 18, 6),
         vision_numeric('500', 18, 6), vision_numeric('0', 18, 6), vision_numeric('0', 18, 6),
         vision_numeric('0', 18, 6), vision_numeric('50', 18, 6), vision_numeric('11.1111', 10, 4),
         vision_numeric('495', 18, 6), vision_numeric('1.0100', 10, 4), vision_numeric('10.0000', 10, 4),
         'EUR', '2026-01-02T22:00:00.000000Z', vision_numeric('450', 18, 6),
         vision_numeric('0', 18, 6), vision_numeric('0', 18, 6), vision_numeric('500.00', 18, 2)),
        ('2026-02-02', vision_numeric('660', 18, 6), vision_numeric('720', 18, 6),
         vision_numeric('720', 18, 6), vision_numeric('0', 18, 6), vision_numeric('0', 18, 6),
         vision_numeric('0', 18, 6), vision_numeric('60', 18, 6), vision_numeric('9.0909', 10, 4),
         vision_numeric('700', 18, 6), vision_numeric('1.0200', 10, 4), vision_numeric('7.0000', 10, 4),
         'EUR', '2026-02-02T22:00:00.000000Z', vision_numeric('660', 18, 6),
         vision_numeric('0', 18, 6), vision_numeric('0', 18, 6), vision_numeric('720.00', 18, 2)),
        ('2026-03-02', vision_numeric('660', 18, 6), vision_numeric('750', 18, 6),
         vision_numeric('750', 18, 6), vision_numeric('0', 18, 6), vision_numeric('0', 18, 6),
         vision_numeric('0', 18, 6), vision_numeric('90', 18, 6), vision_numeric('13.6364', 10, 4),
         vision_numeric('735', 18, 6), vision_numeric('1.0300', 10, 4), vision_numeric('11.0000', 10, 4),
         'EUR', '2026-03-02T22:00:00.000000Z', vision_numeric('660', 18, 6),
         vision_numeric('0', 18, 6), vision_numeric('0', 18, 6), vision_numeric('750.00', 18, 2))`,

        `INSERT INTO portfolio_broker_snapshots (snapshot_date, currency, account_key, account_id,
         account_name, value, invested, gain_loss, computed_at) VALUES
        ('2026-01-02', 'EUR', 'account:1', 1, 'Figure Broker', vision_numeric('500', 18, 2),
         vision_numeric('450', 18, 2), vision_numeric('50', 18, 2), '2026-01-02T22:00:00.000000Z'),
        ('2026-01-02', 'EUR', 'account:2', 2, 'Dollar Broker', vision_numeric('220', 18, 2),
         vision_numeric('220', 18, 2), vision_numeric('0', 18, 2), '2026-01-02T22:00:00.000000Z'),
        ('2026-01-02', 'EUR', 'unassigned', NULL, 'Unassigned', vision_numeric('30', 18, 2),
         vision_numeric('30', 18, 2), vision_numeric('0', 18, 2), '2026-01-02T22:00:00.000000Z')`,

        `INSERT INTO portfolio_snapshot_accounts (snapshot_date, currency, account_key, value, computed_at) VALUES
        ('2026-01-02', 'EUR', 'account:1', vision_numeric('500', 18, 2), '2026-01-02T22:00:00.000000Z'),
        ('2026-01-02', 'EUR', 'account:2', vision_numeric('220', 18, 2), '2026-01-02T22:00:00.000000Z'),
        ('2026-02-02', 'EUR', 'account:1', vision_numeric('720', 18, 2), '2026-02-02T22:00:00.000000Z')`,
      ],
      steps: asRecorded([
        {
          operationId: "getPortfolioSummary",
          method: "GET",
          path: "/api/info/portfolio-summary",
        },
        {
          operationId: "getPortfolioSummary",
          method: "GET",
          path: "/api/info/portfolio-summary?active=false",
        },
        {
          operationId: "getPortfolioSummary",
          method: "GET",
          path: "/api/info/portfolio-summary?target_currency=USD",
        },
        {
          operationId: "getPortfolioSummary",
          method: "GET",
          path: "/api/info/portfolio-summary?target_currency=XYZ",
        },
        {
          operationId: "getPortfolioPerformance",
          method: "GET",
          path: "/api/info/portfolio-performance",
        },
        {
          operationId: "getPortfolioPerformance",
          method: "GET",
          path: "/api/info/portfolio-performance?period=1y",
        },
        {
          operationId: "getPortfolioPerformance",
          method: "GET",
          path: "/api/info/portfolio-performance?period=bogus",
        },
        {
          operationId: "getPortfolioPerformanceByBroker",
          method: "GET",
          path: "/api/info/portfolio-performance/by-broker",
        },
        {
          operationId: "getPortfolioPerformanceByBroker",
          method: "GET",
          path: "/api/info/portfolio-performance/by-broker?from=2026-01-01&to=2026-02-01",
        },
        {
          operationId: "getPortfolioPerformanceByBroker",
          method: "GET",
          path: "/api/info/portfolio-performance/by-broker?from=2026-02-31",
        },
        {
          operationId: "getNetWorth",
          method: "GET",
          path: "/api/info/net-worth",
        },
        {
          operationId: "getNetWorth",
          method: "GET",
          path: "/api/info/net-worth?limit=2&offset=1",
        },
        {
          operationId: "getNetWorth",
          method: "GET",
          path: "/api/info/net-worth?limit=0",
        },
        {
          operationId: "getNetWorth",
          method: "GET",
          path: "/api/info/net-worth?target_currency=USD",
        },
        {
          operationId: "getNetWorthByAccount",
          method: "GET",
          path: "/api/info/net-worth/by-account",
        },
      ]),
    },
    "account-totals-mutations": {
      router: { module: "accounts.ts", mountPath: "/api/accounts" },
      // The balance partitions are read as of today and the holdings leg runs the
      // portfolio summary, whose computed_at stamps now(): the area records on
      // the fixed clock the replay runs on.
      now: "2026-06-15T09:00:00.000Z",
      seed: [
        `INSERT INTO recipients (id, name, normalized_name, created_at, updated_at) VALUES
        (1, 'Shop', 'shop', '${SEED_TIME}', '${SEED_TIME}')`,

        `INSERT INTO accounts (id, name, display_name, institution, currency, type, liquidity_class, spendable,
         in_net_worth, tax_wrapper, owner, multi_currency_cash, has_cash_sleeve, funding_account_id, is_active,
         closed_at, created_at, updated_at, import_identity) VALUES
        (1, 'Alpha Checking', 'Alpha', 'KBC', 'EUR', 'checking', 'liquid', 1, 1, 'none', 'me', 0, 1, NULL, 1, NULL,
         '${SEED_TIME}', '${SEED_TIME}', '00000000-0000-4000-8000-00000000aa11'),
        (2, 'Beta Savings', NULL, NULL, 'USD', 'savings', 'semi_liquid', 0, 1, 'none', 'joint', 1, 1, NULL, 1, NULL,
         '${SEED_TIME}', '${SEED_TIME}', '00000000-0000-4000-8000-00000000aa12'),
        (3, 'Gamma Broker', 'Gamma brokerage', 'Bolero', 'EUR', 'brokerage', 'liquid', 1, 1, 'tax_advantaged', 'me', 0, 1, NULL, 1, NULL,
         '${SEED_TIME}', '${SEED_TIME}', '00000000-0000-4000-8000-00000000aa13'),
        (4, 'Delta Coins', NULL, 'Delta', 'EUR', 'crypto_exchange', 'liquid', 0, 1, 'none', 'me', 0, 0, NULL, 1, NULL,
         '${SEED_TIME}', '${SEED_TIME}', '00000000-0000-4000-8000-00000000aa14'),
        (5, 'Epsilon Loan', NULL, NULL, 'EUR', 'liability', 'illiquid', 0, 1, 'none', 'me', 0, 1, NULL, 1, NULL,
         '${SEED_TIME}', '${SEED_TIME}', '00000000-0000-4000-8000-00000000aa15'),
        (6, 'Zeta Archived', NULL, NULL, 'EUR', 'checking', 'liquid', 1, 0, 'none', 'partner', 0, 1, NULL, 0,
         '2025-02-01T08:00:00.000000Z', '${SEED_TIME}', '${SEED_TIME}', '00000000-0000-4000-8000-00000000aa16'),
        (7, 'Eta Off', NULL, NULL, 'EUR', 'checking', 'liquid', 1, 0, 'none', 'me', 0, 1, NULL, 1, NULL,
         '${SEED_TIME}', '${SEED_TIME}', '00000000-0000-4000-8000-00000000aa17')`,

        // JPY is stored at 0, so `loadLatestRatesToEur` leaves it out and its
        // partition counts as unconverted; CHF and SEK have no row at all.
        `INSERT INTO exchange_rates (currency_code, rate_to_eur, rate_date, is_latest, fetched_at, updated_at) VALUES
        ${RATE_ROW("USD", "0.9", "2026-01-02", 1)},
        ${RATE_ROW("JPY", "0", "2026-01-02", 1)}`,

        `INSERT INTO transactions (id, date, amount, currency, balance, recipient_id, account_id, is_active, bank_sequence,
         created_at, updated_at) VALUES
        (1, '2026-01-05', vision_numeric('100', 18, 4), 'EUR', NULL, 1, 1, 1, NULL, '${SEED_TIME}', '${SEED_TIME}'),
        (2, '2026-01-10', vision_numeric('-20.125', 18, 4), 'EUR', vision_numeric('1000', 18, 4), 1, 1, 1, NULL,
         '${SEED_TIME}', '${SEED_TIME}'),
        (3, '2026-01-03', vision_numeric('250.5', 18, 4), 'USD', NULL, 1, 2, 1, NULL, '${SEED_TIME}', '${SEED_TIME}'),
        (4, '2026-01-04', vision_numeric('12', 18, 4), 'CHF', NULL, 1, 2, 1, NULL, '${SEED_TIME}', '${SEED_TIME}'),
        (5, '2026-01-05', vision_numeric('8', 18, 4), 'JPY', NULL, 1, 2, 1, NULL, '${SEED_TIME}', '${SEED_TIME}'),
        (6, '2026-01-06', vision_numeric('0', 18, 4), 'SEK', NULL, 1, 2, 1, NULL, '${SEED_TIME}', '${SEED_TIME}'),
        (7, '2026-01-07', vision_numeric('300', 18, 4), 'EUR', vision_numeric('300', 18, 4), 1, 3, 1, NULL,
         '${SEED_TIME}', '${SEED_TIME}'),
        (8, '2026-01-08', vision_numeric('40', 18, 4), 'EUR', vision_numeric('40', 18, 4), 1, 4, 1, NULL,
         '${SEED_TIME}', '${SEED_TIME}'),
        (9, '2026-01-09', vision_numeric('-1500', 18, 4), 'EUR', vision_numeric('-1500', 18, 4), 1, 5, 1, NULL,
         '${SEED_TIME}', '${SEED_TIME}'),
        (10, '2026-01-10', vision_numeric('60', 18, 4), 'EUR', vision_numeric('60', 18, 4), 1, 6, 1, NULL,
         '${SEED_TIME}', '${SEED_TIME}'),
        (11, '2026-01-11', vision_numeric('25', 18, 4), 'EUR', vision_numeric('25', 18, 4), 1, 7, 1, NULL,
         '${SEED_TIME}', '${SEED_TIME}')`,

        // The holdings leg: an active stock on the brokerage account and a fund
        // on the crypto exchange, plus an unassigned contribution the summary
        // computes but the totals ignore.
        `INSERT INTO investments (id, name, symbol, asset_class, currency, current_price, interest_rate,
         is_active, price_provider, notes, created_at, updated_at) VALUES
        (1, 'Alpha Stock', 'ALPH', 'stock', 'EUR', vision_numeric('55', 18, 6), NULL,
         1, 'manual', NULL, '${SEED_TIME}', '${SEED_TIME}'),
        (2, 'Delta Fund', 'DLT', 'etf', 'EUR', vision_numeric('21', 18, 6), NULL,
         1, 'manual', NULL, '${SEED_TIME}', '${SEED_TIME}')`,

        `INSERT INTO portfolio_transactions (id, investment_id, type, date, amount, units, price_per_unit,
         fees, taxes, currency, note, account_id, import_batch_id, dividend_amount_convention,
         created_at, updated_at) VALUES
        (1, 1, 'buy', '2026-02-01', vision_numeric('450', 18, 4), vision_numeric('10', 18, 8),
         vision_numeric('45', 18, 6), vision_numeric('0', 18, 4), vision_numeric('0', 18, 4), 'EUR',
         'broker buy', 3, NULL, 'unknown', '${SEED_TIME}', '${SEED_TIME}'),
        (2, 2, 'buy', '2026-02-02', vision_numeric('100', 18, 4), vision_numeric('5', 18, 8),
         vision_numeric('20', 18, 6), vision_numeric('0', 18, 4), vision_numeric('0', 18, 4), 'EUR',
         'coin buy', 4, NULL, 'unknown', '${SEED_TIME}', '${SEED_TIME}'),
        (3, 1, 'dividend', '2026-03-01', vision_numeric('5', 18, 4), NULL, NULL,
         vision_numeric('0', 18, 4), vision_numeric('0', 18, 4), 'EUR',
         'stock dividend', 3, NULL, 'net', '${SEED_TIME}', '${SEED_TIME}'),
        (4, 1, 'sell', '2026-04-01', vision_numeric('55', 18, 4), vision_numeric('1', 18, 8),
         vision_numeric('55', 18, 6), vision_numeric('0', 18, 4), vision_numeric('0', 18, 4), 'EUR',
         'stock sell', 3, NULL, 'unknown', '${SEED_TIME}', '${SEED_TIME}'),
        (5, 2, 'buy', '2026-02-03', vision_numeric('40', 18, 4), vision_numeric('2', 18, 8),
         vision_numeric('20', 18, 6), vision_numeric('0', 18, 4), vision_numeric('0', 18, 4), 'EUR',
         'unassigned buy', NULL, NULL, 'unknown', '${SEED_TIME}', '${SEED_TIME}')`,
      ],
      steps: asRecorded(accountTotalsSteps),
    },
    aggregations: {
      router: { module: "aggregations.ts", mountPath: "/api/aggregations" },
      // The P20 aggregation reads: every route of the area beside bank-balances
      // (which keeps its own corpus). The ledger spans several months and two
      // currencies with stored rates plus one without, so the per-date
      // conversion paths and the unconverted tally both run. The clock is the
      // bank-balances one (2026-06-15), and no provider answers, so a missing
      // historical rate stays missing on both sides.
      now: "2026-06-15T09:00:00.000Z",
      fetch: {},
      seed: [
        `INSERT INTO accounts (id, name, institution, currency, type, liquidity_class, spendable,
         in_net_worth, tax_wrapper, owner, multi_currency_cash, has_cash_sleeve, funding_account_id, is_active,
         closed_at, created_at, updated_at, import_identity) VALUES
        (1, 'Bank One', 'KBC', 'EUR', 'checking', 'liquid', 1, 1, 'none', 'me', 0, 1, NULL, 1, NULL,
         '${SEED_TIME}', '${SEED_TIME}', '00000000-0000-4000-8000-000000000a01'),
        (2, 'Bank Two', 'ING', 'USD', 'checking', 'liquid', 1, 1, 'none', 'partner', 1, 1, NULL, 1, NULL,
         '${SEED_TIME}', '${SEED_TIME}', '00000000-0000-4000-8000-000000000a02')`,

        `INSERT INTO exchange_rates (currency_code, rate_to_eur, rate_date, is_latest, fetched_at, updated_at) VALUES
        ${RATE_ROW("USD", "0.85", "2025-11-01", 0)},
        ${RATE_ROW("USD", "0.9", "2026-05-01", 1)},
        ${RATE_ROW("GBP", "1.2", "2026-05-01", 1)}`,

        `INSERT INTO categories (id, general, detail, name, path_name, hierarchy_only, legacy_compatible, is_active, created_at, updated_at) VALUES
        (1, 'Income', '', 'Income', 'Income', 1, 0, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (2, 'Food', '', 'Food', 'Food', 1, 0, 1, '${SEED_TIME}', '${SEED_TIME}'),
        (3, 'Home', '', 'Home', 'Home', 1, 0, 1, '${SEED_TIME}', '${SEED_TIME}')`,

        `INSERT INTO recipients (id, name, normalized_name, default_category_id, primary_recipient_id, created_at, updated_at) VALUES
        (1, 'Grocer', 'grocer', 2, NULL, '${SEED_TIME}', '${SEED_TIME}'),
        (2, 'Power Co', 'power co', 3, NULL, '${SEED_TIME}', '${SEED_TIME}'),
        (3, 'Grocer Alias', 'grocer alias', NULL, 1, '${SEED_TIME}', '${SEED_TIME}')`,

        `INSERT INTO tags (id, slug, color, is_active, created_at, updated_at) VALUES
        (1, 'holiday', '#00aaff', 1, '${SEED_TIME}', '${SEED_TIME}'),
        (2, 'business', NULL, 1, '${SEED_TIME}', '${SEED_TIME}')`,

        `INSERT INTO transactions (id, date, amount, currency, recipient_id, account_id, category_id,
         is_active, is_transfer, bank_sequence, created_at, updated_at) VALUES
        (1, '2026-01-05', vision_numeric('2000', 18, 4), 'EUR', 2, 1, 1, 1, 0, NULL, '${SEED_TIME}', '${SEED_TIME}'),
        (2, '2026-01-06', vision_numeric('-60.25', 18, 4), 'EUR', 1, 1, 2, 1, 0, NULL, '${SEED_TIME}', '${SEED_TIME}'),
        (3, '2026-02-03', vision_numeric('-55', 18, 4), 'EUR', 1, 1, 2, 1, 0, NULL, '${SEED_TIME}', '${SEED_TIME}'),
        (4, '2026-02-20', vision_numeric('-90', 18, 4), 'USD', 2, 2, 3, 1, 0, NULL, '${SEED_TIME}', '${SEED_TIME}'),
        (5, '2026-03-07', vision_numeric('-70.10', 18, 4), 'EUR', 3, 1, 2, 1, 0, NULL, '${SEED_TIME}', '${SEED_TIME}'),
        (6, '2026-04-02', vision_numeric('-45', 18, 4), 'GBP', 1, 2, NULL, 1, 0, NULL, '${SEED_TIME}', '${SEED_TIME}'),
        (7, '2026-04-25', vision_numeric('-80', 18, 4), 'CHF', 2, 2, NULL, 1, 0, NULL, '${SEED_TIME}', '${SEED_TIME}'),
        (8, '2026-05-05', vision_numeric('-65', 18, 4), 'EUR', 1, 1, 2, 1, 0, NULL, '${SEED_TIME}', '${SEED_TIME}'),
        (9, '2026-05-28', vision_numeric('-120', 18, 4), 'EUR', 2, 1, 3, 1, 0, NULL, '${SEED_TIME}', '${SEED_TIME}'),
        (10, '2026-06-10', vision_numeric('-40', 18, 4), 'EUR', 1, 1, 2, 1, 0, NULL, '${SEED_TIME}', '${SEED_TIME}'),
        (11, '2026-06-14', vision_numeric('500', 18, 4), 'EUR', 2, 1, 1, 1, 0, NULL, '${SEED_TIME}', '${SEED_TIME}'),
        (12, '2026-06-14', vision_numeric('-500', 18, 4), 'EUR', 1, 2, NULL, 1, 1, NULL, '${SEED_TIME}', '${SEED_TIME}'),
        (13, '2025-12-30', vision_numeric('-100', 18, 4), 'EUR', 2, 1, 3, 1, 0, NULL, '${SEED_TIME}', '${SEED_TIME}')`,

        `INSERT INTO transaction_tags (transaction_id, tag_id) VALUES
        (2, 1), (3, 1), (5, 2), (8, 1), (10, 2)`,

        `INSERT INTO planned_transactions (id, planned_date, amount, currency, recipient_id, account_id,
         is_active, is_executed, created_at, updated_at) VALUES
        (1, '2026-06-20', vision_numeric('-30', 18, 4), 'EUR', 1, 1, 1, 0, '${SEED_TIME}', '${SEED_TIME}'),
        (2, '2026-07-05', vision_numeric('-25', 18, 4), 'USD', 2, 2, 1, 0, '${SEED_TIME}', '${SEED_TIME}')`,

        `INSERT INTO mv_monthly_summary (month_start, month, year, currency, transaction_count,
         total_income, total_spending, net_amount, category_id, category_id_key, category_name)
        SELECT date_trunc('month', t.date), date_part('month', t.date), date_part('year', t.date), t.currency,
               count(*),
               dec_sum(CASE WHEN dec_sign(t.amount) >= 0 THEN t.amount ELSE 0 END),
               dec_sum(CASE WHEN dec_sign(t.amount) < 0 THEN t.amount ELSE 0 END),
               dec_sum(t.amount),
               c.id, COALESCE(c.id, -1), COALESCE(c.path_name, 'UNCATEGORISED')
        FROM transactions t
        LEFT JOIN recipients r ON t.recipient_id = r.id
        LEFT JOIN recipients pr ON r.primary_recipient_id = pr.id
        LEFT JOIN categories c ON COALESCE(t.category_id, r.default_category_id, pr.default_category_id) = c.id
        WHERE t.is_active = 1 AND t.is_transfer = 0
        GROUP BY date_trunc('month', t.date), date_part('month', t.date), date_part('year', t.date),
                 t.currency, c.id, COALESCE(c.path_name, 'UNCATEGORISED')`,
      ],
      steps: [
        {
          operationId: "getMonthlySummary",
          method: "GET",
          path: "/api/aggregations/monthly-summary",
        },
        {
          operationId: "getMonthlySummary",
          method: "GET",
          path: "/api/aggregations/monthly-summary?currency=USD",
        },
        {
          operationId: "getMonthlySummary",
          method: "GET",
          path: "/api/aggregations/monthly-summary?all_time=true",
        },
        {
          operationId: "getMonthlySummary",
          method: "GET",
          path: "/api/aggregations/monthly-summary?start_date=2026-02-01&end_date=2026-04-30",
        },
        {
          operationId: "getMonthlySummary",
          method: "GET",
          path: "/api/aggregations/monthly-summary?excluded_category_ids=2",
        },
        {
          operationId: "getMonthlySummary",
          method: "GET",
          path: "/api/aggregations/monthly-summary?excluded_recipient_ids=1&excluded_category_ids=2,3",
        },
        {
          operationId: "getMonthlySummary",
          method: "GET",
          path: "/api/aggregations/monthly-summary?start=2026-01-01",
        },
        {
          operationId: "getMonthlySummary",
          method: "GET",
          path: "/api/aggregations/monthly-summary?start_date=2026-13-01",
        },
        {
          operationId: "getMonthlySummary",
          method: "GET",
          path: "/api/aggregations/monthly-summary?start_date=2026-05-01&end_date=2026-02-01",
        },
        {
          operationId: "getMonthlySummary",
          method: "GET",
          path: "/api/aggregations/monthly-summary?excluded_category_ids=abc",
        },
        {
          operationId: "getAverageVsCurrent",
          method: "GET",
          path: "/api/aggregations/average-vs-current",
        },
        {
          operationId: "getAverageVsCurrent",
          method: "GET",
          path: "/api/aggregations/average-vs-current?currency=usd",
        },
        {
          operationId: "getRecipientInsights",
          method: "GET",
          path: "/api/aggregations/recipient-insights",
        },
        {
          operationId: "getRecipientInsights",
          method: "GET",
          path: "/api/aggregations/recipient-insights?currency=USD&excluded_category_ids=3",
        },
        {
          operationId: "getRecipientInsights",
          method: "GET",
          path: "/api/aggregations/recipient-insights?start_date=2026-03-01&end_date=2026-06-30",
        },
        {
          operationId: "getRecipientInsights",
          method: "GET",
          path: "/api/aggregations/recipient-insights?excluded_recipient_ids=3",
        },
        {
          operationId: "getCategoryPivot",
          method: "GET",
          path: "/api/aggregations/category-pivot",
        },
        {
          operationId: "getCategoryPivot",
          method: "GET",
          path: "/api/aggregations/category-pivot?currency=USD&start_date=2026-02-01",
        },
        {
          operationId: "getCategoryPivot",
          method: "GET",
          path: "/api/aggregations/category-pivot?excluded_category_ids=2&excluded_recipient_ids=1",
        },
        {
          operationId: "getRecipientByYear",
          method: "GET",
          path: "/api/aggregations/recipient-by-year",
        },
        {
          operationId: "getRecipientByYear",
          method: "GET",
          path: "/api/aggregations/recipient-by-year?end_date=2026-05-31",
        },
        {
          operationId: "getRecipientPivot",
          method: "GET",
          path: "/api/aggregations/recipient-pivot",
        },
        {
          operationId: "getRecipientPivot",
          method: "GET",
          path: "/api/aggregations/recipient-pivot?bucket=yearly",
        },
        {
          operationId: "getRecipientPivot",
          method: "GET",
          path: "/api/aggregations/recipient-pivot?recipient_ids=1,3",
        },
        {
          operationId: "getRecipientPivot",
          method: "GET",
          path: "/api/aggregations/recipient-pivot?recipient_ids=99&excluded_recipient_ids=2",
        },
        {
          operationId: "getRecipientPivot",
          method: "GET",
          path: "/api/aggregations/recipient-pivot?recipient_ids=abc",
        },
        {
          operationId: "getRecipientPivot",
          method: "GET",
          path: "/api/aggregations/recipient-pivot?start_date=2026-04-01&bucket=yearly",
        },
        {
          operationId: "getTagPivot",
          method: "GET",
          path: "/api/aggregations/tag-pivot",
        },
        {
          operationId: "getTagPivot",
          method: "GET",
          path: "/api/aggregations/tag-pivot?all=1",
        },
        {
          operationId: "getTagPivot",
          method: "GET",
          path: "/api/aggregations/tag-pivot?all=true&bucket=yearly",
        },
        {
          operationId: "getTagPivot",
          method: "GET",
          path: "/api/aggregations/tag-pivot?tag_ids=1&currency=USD",
        },
        {
          operationId: "getTagPivot",
          method: "GET",
          path: "/api/aggregations/tag-pivot?all_tags=1",
        },
        {
          operationId: "getTagPivot",
          method: "GET",
          path: "/api/aggregations/tag-pivot?tag_ids=0",
        },
        {
          operationId: "getSankey",
          method: "GET",
          path: "/api/aggregations/sankey",
        },
        {
          operationId: "getSankey",
          method: "GET",
          path: "/api/aggregations/sankey?year=2026",
        },
        {
          operationId: "getSankey",
          method: "GET",
          path: "/api/aggregations/sankey?year=1999&currency=USD",
        },
        {
          operationId: "getSankey",
          method: "GET",
          path: "/api/aggregations/sankey?year=abc",
        },
        {
          operationId: "getSankey",
          method: "GET",
          path: "/api/aggregations/sankey?year=2026&excluded_category_ids=2",
        },
        {
          operationId: "getSankey",
          method: "GET",
          path: "/api/aggregations/sankey?year=2030",
        },
      ],
    },
    forecast: {
      router: { module: "aggregations.ts", mountPath: "/api/aggregations" },
      // The three P20 forecast routes. The methods call runs its backtest and
      // writes the MC cache and the accuracy rows, so the corpus covers the
      // cache-hit path and the accuracy route's grouping in the same recording.
      // The clock matches the aggregations area; the seed reuses its ledger
      // shape (a year of daily-ish history in two rated currencies).
      now: "2026-06-15T09:00:00.000Z",
      fetch: {},
      seed: [
        `INSERT INTO recipients (id, name, normalized_name, created_at, updated_at) VALUES
        (1, 'Grocer', 'grocer', '${SEED_TIME}', '${SEED_TIME}'),
        (2, 'Power Co', 'power co', '${SEED_TIME}', '${SEED_TIME}')`,
        `INSERT INTO accounts (id, name, institution, currency, type, liquidity_class, spendable,
         in_net_worth, tax_wrapper, owner, multi_currency_cash, has_cash_sleeve, funding_account_id, is_active,
         closed_at, created_at, updated_at, import_identity) VALUES
        (1, 'Bank One', 'KBC', 'EUR', 'checking', 'liquid', 1, 1, 'none', 'me', 0, 1, NULL, 1, NULL,
         '${SEED_TIME}', '${SEED_TIME}', '00000000-0000-4000-8000-000000000f01'),
        (2, 'Bank Two', 'ING', 'USD', 'checking', 'liquid', 1, 1, 'none', 'me', 1, 1, NULL, 1, NULL,
         '${SEED_TIME}', '${SEED_TIME}', '00000000-0000-4000-8000-000000000f02')`,
        `INSERT INTO exchange_rates (currency_code, rate_to_eur, rate_date, is_latest, fetched_at, updated_at) VALUES
        ${RATE_ROW("USD", "0.85", "2025-11-01", 0)},
        ${RATE_ROW("USD", "0.9", "2026-05-01", 1)}`,
        `INSERT INTO transactions (id, date, amount, currency, recipient_id, account_id, category_id,
         is_active, is_transfer, bank_sequence, created_at, updated_at) VALUES
        (1, '2026-01-05', vision_numeric('2000', 18, 4), 'EUR', 2, 1, NULL, 1, 0, NULL, '${SEED_TIME}', '${SEED_TIME}'),
        (2, '2026-01-20', vision_numeric('-60.25', 18, 4), 'EUR', 1, 1, NULL, 1, 0, NULL, '${SEED_TIME}', '${SEED_TIME}'),
        (3, '2026-02-05', vision_numeric('-55', 18, 4), 'EUR', 1, 1, NULL, 1, 0, NULL, '${SEED_TIME}', '${SEED_TIME}'),
        (4, '2026-02-20', vision_numeric('-90', 18, 4), 'USD', 2, 2, NULL, 1, 0, NULL, '${SEED_TIME}', '${SEED_TIME}'),
        (5, '2026-03-07', vision_numeric('-70.10', 18, 4), 'EUR', 2, 1, NULL, 1, 0, NULL, '${SEED_TIME}', '${SEED_TIME}'),
        (6, '2026-04-02', vision_numeric('-45', 18, 4), 'USD', 1, 2, NULL, 1, 0, NULL, '${SEED_TIME}', '${SEED_TIME}'),
        (7, '2026-05-05', vision_numeric('-65', 18, 4), 'EUR', 1, 1, NULL, 1, 0, NULL, '${SEED_TIME}', '${SEED_TIME}'),
        (8, '2026-05-28', vision_numeric('-120', 18, 4), 'EUR', 2, 1, NULL, 1, 0, NULL, '${SEED_TIME}', '${SEED_TIME}'),
        (9, '2026-06-02', vision_numeric('-40', 18, 4), 'EUR', 1, 1, NULL, 1, 0, NULL, '${SEED_TIME}', '${SEED_TIME}'),
        (10, '2026-06-10', vision_numeric('600', 18, 4), 'EUR', 2, 1, NULL, 1, 0, NULL, '${SEED_TIME}', '${SEED_TIME}'),
        (11, '2026-06-14', vision_numeric('-500', 18, 4), 'EUR', 1, 2, NULL, 1, 1, NULL, '${SEED_TIME}', '${SEED_TIME}')`,
        `INSERT INTO planned_transactions (id, planned_date, amount, currency, recipient_id, account_id,
         is_active, is_executed, created_at, updated_at) VALUES
        (1, '2026-06-20', vision_numeric('-30', 18, 4), 'EUR', 1, 1, 1, 0, '${SEED_TIME}', '${SEED_TIME}'),
        (2, '2026-07-05', vision_numeric('-25', 18, 4), 'USD', 2, 2, 1, 0, '${SEED_TIME}', '${SEED_TIME}')`,
      ],
      steps: [
        {
          operationId: "getCashflowForecastMethods",
          method: "GET",
          path: "/api/aggregations/cashflow-forecast-methods",
        },
        {
          operationId: "getCashflowForecastMethods",
          method: "GET",
          path: "/api/aggregations/cashflow-forecast-methods",
        },
        {
          operationId: "getCashflowForecastMethods",
          method: "GET",
          path: "/api/aggregations/cashflow-forecast-methods?include_breakdown=true",
        },
        {
          operationId: "getCashflowForecastMethods",
          method: "GET",
          path: "/api/aggregations/cashflow-forecast-methods?mc_paths=50&mc_percentiles=25&mc_percentiles=75&include_backtest=false",
        },
        {
          operationId: "getCashflowForecastMethods",
          method: "GET",
          path: "/api/aggregations/cashflow-forecast-methods?history_months=6&include_planned=1&currency=USD",
        },
        {
          operationId: "getCashflowForecastMethods",
          method: "GET",
          path: "/api/aggregations/cashflow-forecast-methods?excluded_category_ids=abc",
        },
        {
          operationId: "getCashflowForecastRolling",
          method: "GET",
          path: "/api/aggregations/cashflow-forecast-rolling?days_back=30&days_forward=30",
        },
        {
          operationId: "getCashflowForecastRolling",
          method: "GET",
          path: "/api/aggregations/cashflow-forecast-rolling?mc_paths=500&mc_percentiles=25&mc_percentiles=75&days_back=20&days_forward=20",
        },
        {
          operationId: "getCashflowForecastRolling",
          method: "GET",
          path: "/api/aggregations/cashflow-forecast-rolling?mc_paths=500&mc_percentiles=25&mc_percentiles=75&days_back=20&days_forward=20",
        },
        {
          operationId: "getCashflowForecastRolling",
          method: "GET",
          path: "/api/aggregations/cashflow-forecast-rolling?days_back=10&days_forward=10",
        },
        {
          operationId: "getCashflowForecastRolling",
          method: "GET",
          path: "/api/aggregations/cashflow-forecast-rolling?days_back=60&days_forward=20",
        },
        {
          operationId: "getCashflowForecastRolling",
          method: "GET",
          path: "/api/aggregations/cashflow-forecast-rolling?include_backtest=true&mc_paths=20&days_back=5&days_forward=5",
        },
        {
          operationId: "getCashflowForecastAccuracy",
          method: "GET",
          path: "/api/aggregations/cashflow-forecast-accuracy",
        },
        {
          operationId: "getCashflowForecastAccuracy",
          method: "GET",
          path: "/api/aggregations/cashflow-forecast-accuracy?limit_months=1",
        },
      ],
    },
    "bank-balances": {
      router: { module: "aggregations.ts", mountPath: "/api/aggregations" },
      // The headline partitions anchor on today and the 12-month history grid
      // ends on it; meta.computedAt stamps now(): the area records on the fixed
      // clock the replay runs on. No provider answers: every outbound fetch
      // fails like an unreachable host, so the conversion runs on the stored
      // rates alone and a missing historical rate stays missing (the Swift
      // replay serves the same).
      now: "2026-06-15T09:00:00.000Z",
      fetch: {},
      seed: [
        `INSERT INTO recipients (id, name, normalized_name, created_at, updated_at) VALUES
        (1, 'Shop', 'shop', '${SEED_TIME}', '${SEED_TIME}')`,

        `INSERT INTO accounts (id, name, display_name, institution, currency, type, liquidity_class, spendable,
         in_net_worth, tax_wrapper, owner, multi_currency_cash, has_cash_sleeve, funding_account_id, is_active,
         closed_at, created_at, updated_at, import_identity) VALUES
        (1, 'Bank One', 'Bank one', 'KBC', 'EUR', 'checking', 'liquid', 1, 1, 'none', 'me', 0, 1, NULL, 1, NULL,
         '${SEED_TIME}', '${SEED_TIME}', '00000000-0000-4000-8000-00000000bb01'),
        (2, 'Bank Two', NULL, 'ING', 'USD', 'savings', 'semi_liquid', 0, 1, 'none', 'joint', 1, 1, NULL, 1, NULL,
         '${SEED_TIME}', '${SEED_TIME}', '00000000-0000-4000-8000-00000000bb02'),
        (4, 'Closed Bank', NULL, NULL, 'EUR', 'checking', 'liquid', 1, 0, 'none', 'me', 0, 1, NULL, 1, NULL,
         '${SEED_TIME}', '${SEED_TIME}', '00000000-0000-4000-8000-00000000bb04'),
        (5, 'Coin Wallet', NULL, NULL, 'EUR', 'wallet', 'liquid', 0, 1, 'none', 'me', 0, 0, NULL, 1, NULL,
         '${SEED_TIME}', '${SEED_TIME}', '00000000-0000-4000-8000-00000000bb05'),
        (6, 'Credit Loan', NULL, NULL, 'EUR', 'liability', 'illiquid', 0, 1, 'none', 'me', 0, 1, NULL, 1, NULL,
         '${SEED_TIME}', '${SEED_TIME}', '00000000-0000-4000-8000-00000000bb06')`,

        // USD has a latest rate and a short history, so the chart's conversion
        // varies with the day; CHF has no row, so its partition stays
        // unconverted and is counted.
        `INSERT INTO exchange_rates (currency_code, rate_to_eur, rate_date, is_latest, fetched_at, updated_at) VALUES
        ${RATE_ROW("USD", "0.85", "2026-02-01", 0)},
        ${RATE_ROW("USD", "0.9", "2026-05-01", 1)}`,

        `INSERT INTO transactions (id, date, amount, currency, balance, recipient_id, account_id, is_active, bank_sequence,
         created_at, updated_at) VALUES
        -- Bank One: activity before the 12-month grid (the opening row), a stamp
        -- inside it, quiet months, a day-cluster around a stamp, and a
        -- future-dated row that must not enter any figure.
        (1, '2024-11-05', vision_numeric('100', 18, 4), 'EUR', vision_numeric('100', 18, 4), 1, 1, 1, NULL,
         '${SEED_TIME}', '${SEED_TIME}'),
        (2, '2024-12-24', vision_numeric('-15.5', 18, 4), 'EUR', vision_numeric('84.5', 18, 4), 1, 1, 1, NULL,
         '${SEED_TIME}', '${SEED_TIME}'),
        (3, '2025-08-01', vision_numeric('-20', 18, 4), 'EUR', vision_numeric('64.5', 18, 4), 1, 1, 1, NULL,
         '${SEED_TIME}', '${SEED_TIME}'),
        (4, '2025-08-01', vision_numeric('5.25', 18, 4), 'EUR', NULL, 1, 1, 1, NULL,
         '${SEED_TIME}', '${SEED_TIME}'),
        (5, '2026-04-10', vision_numeric('-9.99', 18, 4), 'EUR', NULL, 1, 1, 1, NULL,
         '${SEED_TIME}', '${SEED_TIME}'),
        (6, '2026-06-15', vision_numeric('12', 18, 4), 'EUR', NULL, 1, 1, 1, NULL,
         '${SEED_TIME}', '${SEED_TIME}'),
        (7, '2026-09-01', vision_numeric('700', 18, 4), 'EUR', NULL, 1, 1, 1, NULL,
         '${SEED_TIME}', '${SEED_TIME}'),
        (8, '2026-03-01', vision_numeric('3', 18, 4), 'EUR', NULL, 1, 1, 0, NULL,
         '${SEED_TIME}', '${SEED_TIME}'),
        -- Bank Two: a USD partition with a rate and a CHF partition without
        -- one, plus an EUR row beside them.
        -- Bank Two: a USD partition with a rate and a CHF partition without
        -- one, plus an EUR row beside them; its activity stays inside the
        -- window's last days so the corpus stays small (Bank One above
        -- carries the long-history paths).
        (9, '2026-06-09', vision_numeric('250', 18, 4), 'USD', vision_numeric('250', 18, 4), 1, 2, 1, NULL,
         '${SEED_TIME}', '${SEED_TIME}'),
        (10, '2026-06-11', vision_numeric('-30.75', 18, 4), 'USD', NULL, 1, 2, 1, NULL,
         '${SEED_TIME}', '${SEED_TIME}'),
        (11, '2026-06-12', vision_numeric('45', 18, 4), 'CHF', vision_numeric('45', 18, 4), 1, 2, 1, NULL,
         '${SEED_TIME}', '${SEED_TIME}'),
        (12, '2026-06-13', vision_numeric('10', 18, 4), 'EUR', NULL, 1, 2, 1, NULL,
         '${SEED_TIME}', '${SEED_TIME}')`,

        `INSERT INTO account_statement_balances (account_id, currency, balance, balance_date) VALUES
        (1, 'EUR', vision_numeric('64.75', 18, 4), '2026-06-10'),
        (2, 'USD', vision_numeric('215', 18, 4), '2026-06-05'),
        (2, 'CHF', vision_numeric('45', 18, 4), '2026-06-05')`,
      ],
      steps: asRecorded(bankBalancesHandWritten),
    },
    "bank-balances-mutations": {
      router: { module: "aggregations.ts", mountPath: "/api/aggregations" },
      // The mutations twin keeps the same fixed clock and the empty provider
      // map; its ledger only reaches back a few days, so the seeded random
      // queries stay small while the hand-written corpus above covers the
      // long-history paths (the 12-month answers are too large to replay
      // hundreds of times).
      now: "2026-06-15T09:00:00.000Z",
      fetch: {},
      seed: [
        `INSERT INTO recipients (id, name, normalized_name, created_at, updated_at) VALUES
        (1, 'Shop', 'shop', '${SEED_TIME}', '${SEED_TIME}')`,

        `INSERT INTO accounts (id, name, display_name, institution, currency, type, liquidity_class, spendable,
         in_net_worth, tax_wrapper, owner, multi_currency_cash, has_cash_sleeve, funding_account_id, is_active,
         closed_at, created_at, updated_at, import_identity) VALUES
        (1, 'Bank One', 'Bank one', 'KBC', 'EUR', 'checking', 'liquid', 1, 1, 'none', 'me', 0, 1, NULL, 1, NULL,
         '${SEED_TIME}', '${SEED_TIME}', '00000000-0000-4000-8000-00000000bc01'),
        (2, 'Bank Two', NULL, 'ING', 'USD', 'savings', 'semi_liquid', 0, 1, 'none', 'joint', 1, 1, NULL, 1, NULL,
         '${SEED_TIME}', '${SEED_TIME}', '00000000-0000-4000-8000-00000000bc02'),
        (4, 'Closed Bank', NULL, NULL, 'EUR', 'checking', 'liquid', 1, 0, 'none', 'me', 0, 1, NULL, 1, NULL,
         '${SEED_TIME}', '${SEED_TIME}', '00000000-0000-4000-8000-00000000bc04')`,

        // USD converts at the day's own rate inside the short window; CHF has
        // no row, so its partition stays unconverted and is counted.
        `INSERT INTO exchange_rates (currency_code, rate_to_eur, rate_date, is_latest, fetched_at, updated_at) VALUES
        ${RATE_ROW("USD", "0.85", "2026-06-01", 0)},
        ${RATE_ROW("USD", "0.9", "2026-06-12", 1)}`,

        `INSERT INTO transactions (id, date, amount, currency, balance, recipient_id, account_id, is_active, bank_sequence,
         created_at, updated_at) VALUES
        (1, '2026-06-12', vision_numeric('100', 18, 4), 'EUR', vision_numeric('100', 18, 4), 1, 1, 1, NULL,
         '${SEED_TIME}', '${SEED_TIME}'),
        (2, '2026-06-13', vision_numeric('-9.99', 18, 4), 'EUR', NULL, 1, 1, 1, NULL,
         '${SEED_TIME}', '${SEED_TIME}'),
        (3, '2026-06-15', vision_numeric('12', 18, 4), 'EUR', NULL, 1, 1, 1, NULL,
         '${SEED_TIME}', '${SEED_TIME}'),
        (4, '2026-09-01', vision_numeric('700', 18, 4), 'EUR', NULL, 1, 1, 1, NULL,
         '${SEED_TIME}', '${SEED_TIME}'),
        (5, '2026-06-01', vision_numeric('3', 18, 4), 'EUR', NULL, 1, 1, 0, NULL,
         '${SEED_TIME}', '${SEED_TIME}'),
        (6, '2026-06-12', vision_numeric('250', 18, 4), 'USD', vision_numeric('250', 18, 4), 1, 2, 1, NULL,
         '${SEED_TIME}', '${SEED_TIME}'),
        (7, '2026-06-13', vision_numeric('-30.75', 18, 4), 'USD', NULL, 1, 2, 1, NULL,
         '${SEED_TIME}', '${SEED_TIME}'),
        (8, '2026-06-14', vision_numeric('45', 18, 4), 'CHF', vision_numeric('45', 18, 4), 1, 2, 1, NULL,
         '${SEED_TIME}', '${SEED_TIME}'),
        (9, '2026-06-15', vision_numeric('10', 18, 4), 'EUR', NULL, 1, 2, 1, NULL,
         '${SEED_TIME}', '${SEED_TIME}')`,

        `INSERT INTO account_statement_balances (account_id, currency, balance, balance_date) VALUES
        (1, 'EUR', vision_numeric('90.01', 18, 4), '2026-06-10'),
        (2, 'USD', vision_numeric('215', 18, 4), '2026-06-05'),
        (2, 'CHF', vision_numeric('45', 18, 4), '2026-06-05')`,
      ],
      steps: asRecorded(bankBalancesSteps),
    },
    "prices-mutations": {
      router: { module: "investments.ts", mountPath: "/api/investments" },
      now: "2026-11-26T12:00:00.000Z",
      seed: [
        `INSERT INTO accounts (id, name, display_name, institution, currency, type, liquidity_class, spendable,
           in_net_worth, tax_wrapper, owner, multi_currency_cash, has_cash_sleeve, funding_account_id, is_active,
           closed_at, created_at, updated_at, import_identity) VALUES
          (1, 'Bolero', 'Bolero brokerage', 'Bolero', 'EUR', 'brokerage', 'liquid', 1, 1, 'none', 'me', 0, 1, NULL, 1, NULL,
           '${SEED_TIME}', '${SEED_TIME}', '00000000-0000-4000-8000-00000000bb01')`,
        `INSERT INTO exchange_rates (currency_code, rate_to_eur, rate_date, is_latest, fetched_at, updated_at) VALUES
          ${RATE_ROW("USD", "0.9163", "2025-01-02", 1)}`,
        `INSERT INTO investments (id, name, symbol, asset_class, currency, current_price, interest_rate,
           is_active, price_provider, price_provider_id, price_provider_latest_url, price_provider_latest_path,
           notes, created_at, updated_at) VALUES
          (1, 'ACME Corp', 'ACME', 'stock', 'USD', vision_numeric('150.50', 18, 6), NULL,
           1, 'yahoo', NULL, NULL, NULL, 'yahoo quote stub', '${SEED_TIME}', '${SEED_TIME}'),
          (2, 'Custom Fund', NULL, 'stock', 'EUR', vision_numeric('40', 18, 6), NULL,
           1, 'custom', NULL, 'http://example.com/prices/latest.json', 'data.price',
           'custom json stub', '${SEED_TIME}', '${SEED_TIME}'),
          (3, 'City Loft', NULL, 'real_estate', 'EUR', vision_numeric('250000', 18, 6), NULL,
           1, 'manual', NULL, NULL, NULL, NULL, '${SEED_TIME}', '${SEED_TIME}'),
          (4, 'Quiet Holdings', 'QUIET', 'stock', 'USD', NULL, NULL,
           1, 'yahoo', NULL, NULL, NULL, 'falls back to stored history', '${SEED_TIME}', '${SEED_TIME}')`,
        `INSERT INTO asset_price_history (investment_id, price_date, close_price, source, fetched_at, updated_at) VALUES
          (4, '2026-11-20', vision_numeric('77.25', 18, 6), 'provider',
           '2026-11-20T22:00:00.000000Z', '2026-11-20T22:00:00.000000Z'),
          (4, '2026-11-23', vision_numeric('78.5', 18, 6), 'provider',
           '2026-11-23T22:00:00.000000Z', '2026-11-23T22:00:00.000000Z')`,
      ],
      fetch: {
        "http://example.com/prices/latest.json": {
          status: 200,
          body: JSON.stringify({ data: { price: 42.5 }, asof: "2026-11-26" }),
        },
        // The yahoo batch quote fails deterministically (its spec fetch is not
        // stubbed), so the per-symbol chart fallback supplies the live quote.
        "https://query2.finance.yahoo.com/v8/finance/chart/ACME?useYfid=true&interval=1d&includePrePost=false&events=div%7Csplit%7Cearn&lang=en-US&period1=1795262400&period2=1795694400":
          {
            status: 200,
            body: JSON.stringify(CHART_ACME_RECENT),
          },
        "https://query2.finance.yahoo.com/v8/finance/chart/ACME?useYfid=true&interval=1d&includePrePost=false&events=div%7Csplit%7Cearn&lang=en-US&period1=1637971200&period2=1795737600":
          {
            status: 200,
            body: JSON.stringify(CHART_ACME_WINDOW),
          },
      },
      steps: [
        {
          operationId: "listInvestmentProviders",
          method: "GET",
          path: "/api/investments/providers",
        },
        {
          operationId: "refreshInvestmentPrices",
          method: "POST",
          path: "/api/investments/refresh-prices",
        },
        {
          operationId: "refreshInvestmentPrices",
          method: "POST",
          path: "/api/investments/refresh-prices",
        },
        {
          operationId: "getInvestmentPriceHistory",
          method: "GET",
          path: "/api/investments/1/price-history",
        },
        {
          operationId: "getInvestmentPriceHistory",
          method: "GET",
          path: "/api/investments/1/price-history?db_only=false",
        },
        {
          operationId: "getInvestmentPriceHistory",
          method: "GET",
          path: "/api/investments/1/price-history",
        },
        {
          operationId: "getInvestmentPriceHistory",
          method: "GET",
          path: "/api/investments/4/price-history?db_only=true",
        },
        {
          operationId: "getInvestmentPriceHistory",
          method: "GET",
          path: "/api/investments/4/price-history?db_only=false&from_ms=1794787200000",
        },
        {
          operationId: "getInvestmentPriceHistory",
          method: "GET",
          path: "/api/investments/2/price-history?db_only=false",
        },
        {
          operationId: "getInvestmentPriceHistory",
          method: "GET",
          path: "/api/investments/999/price-history",
        },
      ],
    },
    "importBatches-mutations": {
      ...importBatchesArea,
      steps: asRecorded(batchSteps),
    },
    "importReview-mutations": {
      ...importReviewArea,
      steps: asRecorded(reviewSteps),
    },
    "importUploads-mutations": {
      ...importUploadsArea,
      // The interleaved batch reads show `NOW()` timestamps the uploads write, so the
      // area records on the fixed clock the replay runs on.
      now: "2026-11-20T12:00:00.000Z",
      steps: asRecorded(uploadSteps),
    },
    "aiConversations-mutations": {
      ...aiConversationsArea,
      // The create and rename answers carry `now()` timestamps, so the area records on
      // the fixed clock the replay runs on, byte-identical on every re-record.
      now: "2026-06-15T09:00:00.000Z",
      steps: asRecorded(conversationSteps),
    },
    "aiModels-mutations": {
      ...aiModelsArea,
      // The residency hints and the reads run against the same stubbed loopback Ollama
      // for every step, unlike the hand-written corpus's per-step stubs.
      fetch: {
        "http://127.0.0.1:11434/api/tags": {
          status: 200,
          body: JSON.stringify({
            models: [
              {
                name: "llama3.1:8b",
                size: 1024,
                modified_at: "2025-02-01T10:00:00.000Z",
                details: {
                  family: "llama",
                  parameter_size: "8.0B",
                  quantization_level: "Q4_K_M",
                },
              },
              { name: "nomic-embed-text" },
            ],
          }),
        },
        "http://127.0.0.1:11434/api/ps": {
          status: 200,
          body: JSON.stringify({
            models: [{ name: "llama3.1:8b", model: "llama3.1:8b" }],
          }),
        },
        "http://127.0.0.1:11434/api/show": {
          status: 200,
          body: JSON.stringify({
            model_info: {
              "general.architecture": "llama",
              "llama.block_count": 32,
              "llama.context_length": 131072,
              "llama.embedding_length": 4096,
              "llama.attention.head_count": 32,
              "llama.attention.head_count_kv": 8,
              "llama.attention.key_length": 128,
              "llama.attention.value_length": 128,
            },
          }),
        },
        "http://127.0.0.1:11434/api/chat": {
          status: 200,
          body: JSON.stringify({ done: true }),
        },
      },
      steps: asRecorded(aiModelsSteps),
    },
    "aiChat-mutations": {
      ...aiChatArea,
      // One plain completion stub serves every valid turn of the run: no step replaces
      // the map, so no step runs the tool loop. The corpus never reads or retries a
      // conversation after a fresh turn, so the rows a turn appends under the fixed
      // clock are never ordered against each other.
      fetch: {
        "http://127.0.0.1:11434/api/chat": {
          status: 200,
          body: JSON.stringify({
            message: { role: "assistant", content: "Here is the summary." },
            done: true,
            eval_count: 12,
            prompt_eval_count: 34,
          }),
        },
      },
      steps: asRecorded(aiChatSteps),
    },
    "aiResearchDocuments-mutations": {
      ...aiResearchDocumentsArea,
      steps: asRecorded(researchDocumentSteps),
    },
    "aiResearch-mutations": {
      ...aiResearchArea,
      steps: asRecorded(investigationSteps),
    },
    "adminDatabase-mutations": {
      ...adminDatabaseArea,
      // The categories edit schedules the debounced view refresh, which fires mid-recording
      // on a wall-clock timer. Without seeded summary rows the refresh (over no transactions)
      // leaves the views as they were, so its timing cannot change a recorded answer.
      seed: adminDatabaseArea.seed.filter(
        (statement) => !statement.includes("INSERT INTO mv_monthly_summary"),
      ),
      steps: asRecorded(adminDbSteps),
    },
    "adminProviders-mutations": {
      ...adminProvidersArea,
      steps: asRecorded(adminProbeSteps),
    },
  };
}

Object.assign(AREAS, mutationAreas());

interface RecordedStep extends ParityStep {
  status: number;
  response: unknown;
  /** Present on the step when the route set headers (shared with the step itself). */
  headers?: Record<string, string>;
}

/** Drops `meta.requestId`, and `meta` itself when nothing else is in it. */
function withoutRequestId(body: unknown): unknown {
  if (typeof body !== "object" || body === null || Array.isArray(body))
    return body;
  const { meta, ...rest } = body as { meta?: Record<string, unknown> };
  if (meta === undefined) return rest;
  const { requestId: _requestId, ...otherMeta } = meta;
  return Object.keys(otherMeta).length > 0
    ? { ...rest, meta: otherMeta }
    : rest;
}

/** The parts of the backend's route-test helpers the recorder uses. */
interface AgentRequest extends PromiseLike<{
  status: number;
  body: unknown;
  headers: Record<string, string | string[] | undefined>;
  text?: string | undefined;
}> {
  set(name: string, value: string): AgentRequest;
  send(body: string): AgentRequest;
  /** `httpAgent`'s multipart helpers: a text field and a file part. */
  field(name: string, value: string | number | boolean | Buffer): AgentRequest;
  attach(
    name: string,
    file: Buffer,
    options: { filename: string; contentType?: string | undefined },
  ): AgentRequest;
}
type Agent = Record<
  "get" | "post" | "put" | "patch" | "delete",
  (url: string) => AgentRequest
>;
interface RouteAppModule {
  createRouteApp: (
    router: unknown,
    options: { mountPath: string; isProduction: () => boolean },
  ) => unknown;
}
interface HttpAgentModule {
  httpAgent: (app: unknown) => Agent;
}

async function recordArea(
  name: string,
  area: ParityArea,
): Promise<RecordedStep[]> {
  // Before any backend module loads, so a today-dependent area records the same day on
  // every run (the recorder's answer to a corpus that only passes on the recording day).
  if (area.now !== undefined) {
    const { setSystemTime } = await import("bun:test");
    setSystemTime(new Date(area.now));
  }
  // Before any backend module loads its settings (the AI client reads OLLAMA_URL once).
  for (const [key, value] of Object.entries(area.env ?? {})) {
    process.env[key] = value;
  }
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), `vision-parity-${name}-`));
  const file = path.join(dir, "vision.sqlite3");
  // Before any backend module loads its settings.
  process.env.VISION_DATABASE_PATH = file;
  // Written upload files (the attachments storage) land beside the throwaway database,
  // never in the repo's checkout.
  process.env.ATTACHMENTS_DIR = path.join(dir, "attachments");
  process.env.NODE_ENV = "test";
  process.env.APP_TIMEZONE = "Europe/Brussels";
  // The routes' rate limiters guard a network listener; the in-process Swift backend has
  // none (ADR-270), so a long corpus must not record their 429s.
  process.env.VISION_DEV = "true";
  let stubs = area.fetch ?? {};
  if (
    area.fetch !== undefined ||
    area.steps.some((step) => step.fetch !== undefined)
  ) {
    globalThis.fetch = (input: string | URL | Request) => {
      const url =
        typeof input === "string"
          ? input
          : input instanceof URL
            ? input.href
            : input.url;
      const stub = stubs[url];
      if (stub === undefined)
        return Promise.reject(new TypeError(`fetch failed: ${url}`));
      return Promise.resolve(new Response(stub.body, { status: stub.status }));
    };
  }
  const { runMigrations } =
    await import("../apps/node-backend/src/database/migrate.ts");
  await runMigrations(file, { skipBackup: true });
  const { openDatabase } =
    await import("../apps/node-backend/src/database/connection.ts");
  const seedDb = openDatabase(file, "writer");
  for (const statement of area.seed) seedDb.exec(statement);
  seedDb.close();

  // The test helpers and routers load by path: routeApp.ts also holds vitest helpers,
  // which this script's program does not type.
  const backendModule = (...parts: string[]) =>
    repoPath("apps/node-backend", ...parts);
  const { createRouteApp } = (await import(
    backendModule("tests/helpers/routeApp.ts")
  )) as RouteAppModule;
  const { httpAgent } = (await import(
    backendModule("tests/helpers/httpAgent.ts")
  )) as HttpAgentModule;
  const { default: router } = (await import(
    backendModule("src/routes", area.router.module)
  )) as {
    default: unknown;
  };
  // The packaged backend runs in production, which masks 5xx messages.
  const agent = httpAgent(
    createRouteApp(router, {
      mountPath: area.router.mountPath,
      isProduction: () => true,
    }),
  );
  const { todayAppDateString } = (await import(
    backendModule("src/lib/timezone.ts")
  )) as {
    todayAppDateString: () => string;
  };
  const recorded: RecordedStep[] = [];
  for (const step of area.steps) {
    if (step.fetch !== undefined) stubs = step.fetch;
    const method = step.method.toLowerCase() as
      "get" | "post" | "put" | "patch" | "delete";
    const request = agent[method](step.path);
    if (step.multipart !== undefined) {
      for (const [name, value] of Object.entries(step.multipart.fields ?? {}))
        request.field(name, value);
      for (const file of step.multipart.files)
        request.attach(file.name, Buffer.from(file.base64, "base64"), {
          filename: file.filename,
          contentType: file.contentType,
        });
    } else if ("body" in step)
      request
        .set("Content-Type", "application/json")
        .send(JSON.stringify(step.body));
    const res = await request;
    const today = todayAppDateString();
    // UUIDs the caller sent (path, query, body) are fixed by the corpus, so an answer
    // that echoes one must echo it exactly; only server-generated UUIDs are masked.
    const callerUuids = new Set(
      (JSON.stringify([step.path, step.body ?? null]).match(UUID_RE) ?? []).map(
        (uuid) => uuid.toLowerCase(),
      ),
    );
    // A streamed file answer (the exports' text/csv and x-ndjson) never parses into
    // `res.body` — its raw text is the answer the corpus must hold; everything
    // else round-trips the parsed body 1:1, and a 204 keeps recording `{}`.
    const rawContentType = res.headers["content-type"];
    const contentType = Array.isArray(rawContentType)
      ? (rawContentType[0] ?? "")
      : (rawContentType ?? "");
    const text = res.text ?? "";
    const isTextAnswer =
      (contentType.startsWith("text/") || contentType.includes("ndjson")) &&
      text.length > 0;
    // A streamed file answer (the exports' text/csv and x-ndjson, and an attachment
    // download's raw bytes) never parses into `res.body` — its raw bytes (base64, for a
    // binary download) are the answer the corpus must hold.
    const response = Buffer.isBuffer(res.body)
      ? { buffer: res.body.toString("base64") }
      : isTextAnswer
        ? // An SSE answer holds the server-generated ids of the rows the turn
          // persisted; they are masked exactly like a JSON answer's, while the
          // exports' plain text keeps recording verbatim.
          contentType.startsWith("text/event-stream")
          ? text.replace(UUID_RE, (uuid) =>
              callerUuids.has(uuid.toLowerCase()) ? uuid : UUID_TOKEN,
            )
          : text
        : (JSON.parse(
            JSON.stringify(
              withoutRequestId(res.body),
              (_key, value: unknown) => {
                if (typeof value !== "string") return value;
                const withoutUuid = value.replace(UUID_RE, (uuid) =>
                  callerUuids.has(uuid.toLowerCase()) ? uuid : UUID_TOKEN,
                );
                return withoutUuid === today ? TODAY_TOKEN : withoutUuid;
              },
            ),
          ) as unknown);
    // Headers the route set itself (execute's `Idempotent-Replay`), not the envelope's.
    const replay = res.headers["idempotent-replay"];
    const headers: Record<string, string> | undefined =
      replay === undefined
        ? undefined
        : { "Idempotent-Replay": String(replay) };
    recorded.push({
      ...step,
      status: res.status,
      response,
      ...(headers && { headers }),
    });
  }
  fs.rmSync(dir, { recursive: true, force: true });
  return recorded;
}

/** The corpus file of one area: the seed and the recorded steps. */
function corpusText(area: ParityArea, steps: RecordedStep[]): string {
  const corpus = {
    generatedBy: "bun run native:parity",
    seed: area.seed,
    fetch: area.fetch,
    now: area.now,
    steps,
  };
  return `${JSON.stringify(corpus, null, 2)}\n`;
}

/**
 * Each area records in its own process: the backend reads its database path
 * once, when its settings module first loads.
 */
async function main(): Promise<void> {
  const args = process.argv.slice(2);
  if (args[0] === "--record") {
    const name = args[1] ?? "";
    const area = AREAS[name];
    if (area === undefined) throw new Error(`unknown parity area: ${name}`);
    const steps = await recordArea(name, area);
    fs.mkdirSync(PARITY_DIR, { recursive: true });
    fs.writeFileSync(
      path.join(PARITY_DIR, `${name}.json`),
      corpusText(area, steps),
    );
    console.log(`${name}: ${steps.length} steps`);
    // The routers' modules keep timers and connections open.
    process.exit(0);
  }
  for (const name of Object.keys(AREAS)) {
    if (args.length > 0 && !args.includes(name)) continue;
    const child = spawnSync(
      process.execPath,
      [fileURLToPath(import.meta.url), "--record", name],
      {
        cwd: REPO_ROOT,
        stdio: "inherit",
      },
    );
    if (child.status !== 0) throw new Error(`recording ${name} failed`);
  }
}

if (isEntrypoint(import.meta)) await main();

// ── portfolioImportProbe fixtures ──

function probeSaxoHeader(): string[] {
  return [
    "Transactiedatum",
    "Rekening-ID",
    "Transactie-ID",
    "Transactietype",
    "Acties",
    "Boekingsbedrag",
    "Instrumentsymbool",
    "Instrumentvaluta",
  ];
}
function probeKinesisHeader(): string[] {
  return [
    "DateTime",
    "HIN",
    "Currency_Code",
    "Transaction_Type",
    "Transaction_ID",
    "Order_ID",
    "Starting_Balance",
    "Closing_Balance",
  ];
}
function probeNexoHeader(): string[] {
  return [
    "Transaction",
    "Type",
    "Input Currency",
    "Input Amount",
    "Output Currency",
    "Output Amount",
    "USD Equivalent",
    "Date / Time (UTC)",
  ];
}
function probeNexoProHeader(): string[] {
  return [
    "id",
    "timestamp",
    "pair",
    "side",
    "type",
    "executedPrice",
    "filledAmount",
    "tradingFee",
    "feeCurrency",
    "status",
    "orderId",
  ];
}

/** UTF-8 bytes of a text file. */
function utf8Bytes(text: string): number[] {
  return Array.from(Buffer.from(text, "utf8"));
}

/** An XLSX workbook written by SheetJS (the backend's own dependency), sheet by sheet. */
function probeWorkbook(sheets: [string, unknown[][]][]): number[] {
  const require = createRequire(repoPath("apps/node-backend/package.json"));
  // The scripts workspace does not depend on SheetJS: the backend's own copy writes the
  // fixtures, resolved from the backend's package at run time (no import edge to check).
  const sheetJs = "xlsx";
  const XLSX = require(sheetJs) as {
    utils: {
      book_new(): unknown;
      aoa_to_sheet(rows: unknown[][]): unknown;
      book_append_sheet(workbook: unknown, sheet: unknown, name: string): void;
    };
    write(workbook: unknown, options: Record<string, unknown>): unknown;
  };
  const workbook = XLSX.utils.book_new();
  for (const [name, rows] of sheets)
    XLSX.utils.book_append_sheet(workbook, XLSX.utils.aoa_to_sheet(rows), name);
  const buffer = XLSX.write(workbook, {
    type: "buffer",
    bookType: "xlsx",
    compression: true,
  }) as Buffer;
  return Array.from(buffer);
}

/** One probe request: the file part (absent for none) and the text fields. */
function probeStep(
  file:
    | { bytes: number[]; filename: string; contentType?: string; name?: string }
    | undefined,
  fields: Record<string, string> = {},
): ParityStep {
  return {
    operationId: "probePortfolioImport",
    method: "POST",
    path: "/api/portfolio/import/probe",
    multipart: {
      fields,
      files:
        file === undefined
          ? []
          : [
              {
                name: file.name ?? "file",
                filename: file.filename,
                contentType: file.contentType ?? "text/csv",
                base64: Buffer.from(file.bytes).toString("base64"),
              },
            ],
    },
  };
}

function probeCsv(
  text: string,
  fields: Record<string, string> = {},
  filename = "statement.csv",
): ParityStep {
  return probeStep({ bytes: utf8Bytes(text), filename }, fields);
}

function portfolioProbeSteps(): ParityStep[] {
  const lines = (rows: string[][], separator = ",", end = "\n") =>
    rows.map((row) => row.join(separator)).join(end) + end;
  const kinesis = lines([
    probeKinesisHeader(),
    ["2024-01-01", "K1", "EUR", "Deposit", "t1", "o1", "0", "1"],
    ["2024-01-02", "K1", "EUR", "Deposit", "t2", "o2", "1", "2"],
    ["2024-01-03", " K2 ", "EUR", "Deposit", "t3", "o3", "2", "3"],
    ["2024-01-04", "", "EUR", "Deposit", "t4", "o4", "3", "4"],
    ["2024-01-05"],
  ]);
  const saxo = lines(
    [
      probeSaxoHeader(),
      ["2024-01-01", "SAXO-1", "1", "Trade", "Buy", "-100", "AAPL", "USD"],
      ["2024-01-02", "SAXO-2", "2", "Trade", "Sell", "100", "AAPL", "USD"],
      ["2024-01-03", "SAXO-1", "3", "Cash", "Deposit", "50", "", "EUR"],
    ],
    ";",
  );
  // A preview cut inside an open quote: the record crosses PEEK_BYTES.
  const long = `a,b,c\n${"1,2,3\n".repeat(2729)}"open quoted field that ${"x".repeat(200)} ends late",2,3\n4,5,6\n`;
  const latin1 = [...textBytes("Naam;Bedrag\nCaf"), 0xe9, ...textBytes(";1\n")];
  const cp1252 = [
    ...textBytes("Name,Amount\nEuro "),
    0x80,
    ...textBytes(",1\n"),
  ];
  const invalidUtf8 = [...textBytes("a,b\n"), 0xff, 0xfe, ...textBytes(",2\n")];
  const steps: ParityStep[] = [
    // Detection: each maintained statement, by its header signature.
    probeCsv(
      "Transaction History,Header,Date,Symbol,Transaction Type,Quantity\nTransaction History,Data,2024-01-01,AAPL,Buy,1\n",
    ),
    probeCsv(kinesis),
    probeCsv(
      lines([
        probeNexoHeader(),
        ["t1", "Deposit", "EUR", "1", "EUR", "1", "1", "2024-01-01 00:00:00"],
      ]),
    ),
    probeCsv(
      lines([
        probeNexoProHeader(),
        [
          "1",
          "2024",
          "BTC/EUR",
          "buy",
          "market",
          "1",
          "1",
          "0",
          "EUR",
          "done",
          "o",
        ],
      ]),
    ),
    probeCsv(saxo),
    probeCsv(saxo, { separator: ";" }),
    // Two signatures, a signature with padding, none at all.
    probeCsv(lines([probeKinesisHeader(), probeNexoHeader()])),
    probeCsv(lines([probeNexoHeader().map((field) => ` ${field} `)])),
    probeCsv(lines([["Transaction History", "Header", "Date", "Symbol"]])),
    probeCsv("a,b\n1,2\n"),
    // Separator sniffing and explicit separators.
    probeCsv("a;b;c\n1;2;3\n"),
    probeCsv("a\tb\tc\n1\t2\t3\n"),
    probeCsv("a|b\n1|2\n"),
    probeCsv("a,b;c;d\n1,2;3;4\n"),
    probeCsv("\n\n  \na;b\n1;2\n"),
    probeCsv("a;b;c\n1;2;3\n", { separator: "," }),
    probeCsv("a\tb\n1\t2\n", { separator: "\t" }),
    probeCsv("a,b\n1,2\n", { separator: "x" }),
    probeCsv("a,b\n1,2\n", { separator: "" }),
    // Encodings.
    probeStep({ bytes: latin1, filename: "latin.csv" }),
    probeStep({ bytes: latin1, filename: "latin.csv" }, { encoding: "latin1" }),
    probeStep(
      { bytes: latin1, filename: "latin.csv" },
      { encoding: "ISO-8859-1" },
    ),
    probeStep(
      { bytes: cp1252, filename: "cp.csv" },
      { encoding: "windows-1252" },
    ),
    probeStep({ bytes: invalidUtf8, filename: "bad.csv" }),
    probeCsv("a,b\n1,2\n", { encoding: "utf-16" }),
    probeCsv("a,b\n1,2\n", { encoding: "" }),
    probeCsv("a,b\n1,2\n", { encoding: " UTF8 " }),
    probeCsv("﻿a,b\n1,2\n"),
    probeCsv("café,b\nü,2\n"),
    // skipRows.
    probeCsv("title\na,b\n1,2\n", { skipRows: "1" }),
    probeCsv("a,b\n1,2\n", { skipRows: "5" }),
    probeCsv("a,b\n1,2\n", { skipRows: "0" }),
    probeCsv("a,b\n1,2\n", { skipRows: "007" }),
    probeCsv("a,b\n1,2\n", { skipRows: "abc" }),
    probeCsv("a,b\n1,2\n", { skipRows: "-1" }),
    probeCsv("a,b\n1,2\n", { skipRows: "1234567" }),
    probeCsv("a,b\n1,2\n", { skipRows: "" }),
    probeCsv("a,b\n1,2\n", {
      skipRows: "1.5",
      separator: "?",
      encoding: "ebcdic",
    }),
    probeCsv("t\r\nt2\ra,b\n1,2\n", { skipRows: "2" }),
    // The preview's records: trimmed fields, uneven rows, the five-row cap, quotes.
    probeCsv(" a , b \n 1 , 2 \n3\n4,5,6\n7,8\n9,10\n11,12\n13,14\n15,16\n"),
    probeCsv('a,b\n"x, y",2\n"say ""hi""",3\n'),
    probeCsv('a,b\n"unclosed,2\n3,4\n'),
    probeCsv('a,b\nx"y,2\n'),
    probeCsv('a,b\n"x"y,2\n'),
    probeCsv("a,b\r\n1,2\n3,4\r5,6\r\n"),
    probeCsv("a,b\n\n\n1,2\n"),
    probeCsv(long),
    probeCsv(""),
    probeCsv("\n\n"),
    // The upload boundary.
    probeStep(undefined, { separator: ";" }),
    probeStep({
      bytes: utf8Bytes("a,b\n"),
      filename: "notes.pdf",
      contentType: "application/pdf",
    }),
    probeStep({
      bytes: utf8Bytes("a,b\n"),
      filename: "statement.csv",
      name: "upload",
    }),
    probeStep({
      bytes: utf8Bytes("a,b\n1,2\n"),
      filename: "STATEMENT.CSV",
      contentType: "text/plain",
    }),
    probeStep({
      bytes: utf8Bytes("a,b\n1,2\n"),
      filename: "statement.csv",
      contentType: "application/octet-stream",
    }),
    // XLSX: the Saxo workbook is the one detection, by its single matching sheet.
    probeStep({
      bytes: probeWorkbook([
        [
          "Transacties",
          [
            probeSaxoHeader(),
            ["2024-01-01", "SAXO-9", "1", "Trade", "Buy", "-1", "AAPL", "USD"],
            ["2024-01-02", 4711, "2", "Trade", "Buy", "-1", "AAPL", "USD"],
          ],
        ],
      ]),
      filename: "saxo.xlsx",
      contentType: "application/octet-stream",
    }),
    probeStep({
      bytes: probeWorkbook([
        ["Info", [["Saxo export"], ["generated", true]]],
        [
          "Transacties",
          [
            probeSaxoHeader(),
            ["2024-01-01", "SAXO-9", "1", "Trade", "Buy", "-1", "AAPL", "USD"],
          ],
        ],
      ]),
      filename: "Saxo.XLSX",
      contentType: "application/octet-stream",
    }),
    probeStep({
      bytes: probeWorkbook([
        [
          "A",
          [
            probeSaxoHeader(),
            ["2024-01-01", "S1", "1", "Trade", "Buy", "-1", "AAPL", "USD"],
          ],
        ],
        [
          "B",
          [
            probeSaxoHeader(),
            ["2024-01-01", "S2", "1", "Trade", "Buy", "-1", "AAPL", "USD"],
          ],
        ],
      ]),
      filename: "two.xlsx",
      contentType: "application/octet-stream",
    }),
    probeStep({
      bytes: probeWorkbook([
        [
          "Kinesis",
          [
            probeKinesisHeader(),
            ["2024-01-01", "K1", "EUR", "Deposit", "t", "o", "0", "1"],
          ],
        ],
      ]),
      filename: "kinesis.xlsx",
      contentType: "application/octet-stream",
    }),
    probeStep({
      bytes: probeWorkbook([
        [
          "Sheet1",
          [
            ["a", "b"],
            [1, 2],
          ],
        ],
      ]),
      filename: "plain.xlsx",
      contentType: "application/octet-stream",
    }),
    probeStep(
      {
        bytes: probeWorkbook([
          [
            "Sheet1",
            [
              ["a", "b"],
              [1, 2],
            ],
          ],
        ]),
        filename: "plain.xlsx",
        contentType: "application/octet-stream",
      },
      { separator: ";", skipRows: "2" },
    ),
    // An .xlsx name over CSV bytes, a truncated archive, a ZIP without a workbook.
    probeStep({
      bytes: utf8Bytes(saxo),
      filename: "saxo.xlsx",
      contentType: "application/octet-stream",
    }),
    probeStep({
      bytes: [0x50, 0x4b, 0x03, 0x04, ...textBytes("truncated archive")],
      filename: "broken.xlsx",
      contentType: "application/octet-stream",
    }),
    probeStep({
      bytes: probeWorkbook([["Sheet1", [["a"]]]]).slice(0, 200),
      filename: "cut.xlsx",
      contentType: "application/octet-stream",
    }),
  ];
  return steps;
}

/** One `generateNativeReportPDF` request: `POST /api/reports/<type>` with a JSON body. */
function reportStep(type: string, body?: unknown): ParityStep {
  return {
    operationId: "generateNativeReportPDF",
    method: "POST",
    path: `/api/reports/${type}`,
    ...(body === undefined ? {} : { body }),
  };
}

/**
 * The reports area: every report type with its default sections and period, subsets,
 * exclusions, the four period kinds, a theme, another currency, the annual tax inputs, and
 * the body schema's failures.
 */
function reportSteps(): ParityStep[] {
  const theme = {
    primary: "158 62% 32%",
    chart1: "12 80% 50.5%",
    surface: "0 0% 100%",
    mode: "dark",
  };
  return [
    reportStep("financial", {}),
    reportStep("financial", {
      currency: "USD",
      sections: ["executiveSummary", "categoryBreakdown", "topRecipients"],
      excludedCategoryIds: [22],
      excludedRecipientIds: [5],
      theme,
    }),
    reportStep("financial", {
      period: { kind: "ytd" },
      sections: ["plannedOutlook", "bogus", "categoryBreakdown", "plannedOutlook"],
    }),
    reportStep("financial", {
      period: { kind: "custom", from: "2026-06-30", to: "2026-01-01" },
      sections: ["executiveSummary", "categoryBreakdown"],
    }),
    reportStep("financial", { period: { kind: "year", year: 2025 } }),
    reportStep("financial", {
      period: { kind: "rolling", months: 3 },
      sections: ["cashflowTrend", "bankBalances", "rollingAverages"],
      currency: "GBP",
    }),
    reportStep("financial", { sections: ["bogus", "constructor"] }),
    reportStep("portfolio", {}),
    reportStep("portfolio", {
      period: { kind: "custom", from: "2026-01-01", to: "2026-06-30" },
      sections: ["dividendIncome", "performanceTrend"],
    }),
    reportStep("portfolio", { currency: "USD", sections: ["portfolioExecutiveSummary", "topHoldings"] }),
    reportStep("portfolio", {
      period: { kind: "year", year: 2024 },
      sections: ["portfolioAllocation", "assetClassDetail", "portfolioExecutiveSummary"],
    }),
    reportStep("tax", {}),
    reportStep("tax", {
      period: { kind: "year", year: 2026 },
      taxProfile: { filingStatus: "single", region: "flanders", taxYear: 2026 },
      precomputedPIT: {
        taxableIncome: 42000,
        totalTax: 13250.5,
        brackets: [
          { label: "0 - 16,320", rate: 0.25, taxableIncome: 16320, taxAmount: 4080 },
          { label: "16,320 - 28,800", rate: 0.4, taxableIncome: 12480, taxAmount: 4992 },
        ],
      },
      precomputedHousehold: {
        assessmentMode: "joint",
        legalBasis: "WIB 92 art. 126",
        quotient: { applied: true, transfer: 1200, fromPartnerId: "A", toPartnerId: "B", benefit: 310.25 },
        partners: [
          { partnerId: "A", grossIncome: 52000, taxableIncome: 40800, totalPIT: 12000 },
          { partnerId: "B", grossIncome: 8000, taxableIncome: 1200, totalPIT: 1250.5 },
        ],
      },
    }),
    reportStep("tax", {
      period: { kind: "year", year: 2025 },
      taxProfile: { taxYear: 2026 },
      precomputedPIT: { totalTax: 1 },
    }),
    reportStep("tax", { period: { kind: "year", year: 2023 }, currency: "USD" }),
    reportStep("tax", {
      period: { kind: "custom", from: "2025-11-01", to: "2026-03-31" },
      sections: ["taxMonthlyTrend", "feeBreakdown", "taxByAssetClass", "topInvestmentsByCost"],
      theme: { mode: "light", accent: "200 50% 40%" },
    }),
    reportStep("other", {}),
    reportStep("financial"),
    reportStep("financial", []),
    reportStep("financial", { period: "x" }),
    reportStep("financial", { period: {} }),
    reportStep("portfolio", { period: { kind: "rolling" } }),
    reportStep("portfolio", { period: { kind: "rolling", months: 0 } }),
    reportStep("portfolio", { period: { kind: "rolling", months: 1.5 } }),
    reportStep("tax", { period: { kind: "custom", from: "x" } }),
    reportStep("tax", { period: { kind: "year", year: "2026" } }),
    reportStep("financial", {
      currency: "eur",
      sections: "x",
      theme: { primary: "red", mode: "dim" },
    }),
    reportStep("financial", { excludedCategoryIds: [0, "a", 2147483648] }),
    reportStep("tax", { taxProfile: { taxYear: 1.5 }, precomputedPIT: { brackets: [{ rate: "x" }] } }),
    reportStep("tax", { precomputedHousehold: { assessmentMode: "x", partners: [] } }),
    reportStep("tax", {
      precomputedHousehold: {
        assessmentMode: "joint",
        partners: [
          { partnerId: "A", grossIncome: 1, taxableIncome: 1, totalPIT: 1 },
          { partnerId: "A", grossIncome: 1, taxableIncome: 1, totalPIT: 1 },
        ],
      },
    }),
    reportStep("tax", { household: {} }),
  ];
}
