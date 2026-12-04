#!/usr/bin/env bun
/**
 * Re-records the plan corpus of the Swift backend (ADR-270 decision 5): each line of
 * apps/native/parity/plans/portfolio-import-reconciliation.jsonl holds one input of the
 * pure `buildPortfolioImportReconciliationPlan` and what it answered (or the message it
 * threw). The inputs were captured from the planner's unit tests and from the import
 * pipeline in the database tests, plus mutations of them that reach outcomes those tests
 * do not; columns the planner never reads are left out. This script keeps the inputs and
 * rewrites the answers. The file stays under the repository's 1 MB limit.
 *
 *   bun run native:parity-plans            # rewrite the answers
 *   bun run native:parity-plans -- --check # fail if an answer would change
 *
 * import-interop.jsonl beside it samples the JavaScript behaviours the planner leans on
 * (decimal.js, csv-parse, `Date.parse`, identity text), re-evaluated the same way.
 * analysis-formulas.jsonl holds requests of `evaluateAnalysisFormulas` (captured from the
 * analysis tests, written by hand for the edges, and generated) with its answer or error, and
 * belgian-tax.jsonl holds calls of the Belgian tax engine (packages/shared-utils/src/belgianTax):
 * households for `computeHouseholdTax`, the profile and household conversions, the settings
 * loader, the overview and the portfolio tax dashboard, captured from the engine's tests and
 * generated, thinned to stay under the repository's file-size limit.
 * analysis-sql-rules.jsonl holds analysis SQL (the cases of the executor's tests and generated
 * text) with what `checkAnalysisSql`, `scanSql` and the column-type rules answer.
 * analysis-sandbox.jsonl holds sandbox requests (SQL over small copies with every column
 * kind, hint alias, parameters, limits and the read-only rejections) with the messages the
 * child process answered.
 *
 * forecast.jsonl holds generated calls of the cash-flow forecast methods and of the
 * portfolio projection, with the seeded random draws as 32-bit integers.
 *
 * bank-import.jsonl holds calls of the bank statement adapters (`importPipeline/adapters`)
 * over generated statements, of the format detection and of the helpers the adapters share.
 *
 * portfolio-core.jsonl holds calls of the shared portfolio summary core
 * (packages/shared-utils/src/portfolio.ts): day counts, the weighted-average, FIFO and LIFO
 * cost-basis engines, fixed-income accrued and projected interest, the per-investment summary
 * core with its converted FX track, ADR-108 account partitions, custody transfers and
 * adjustments, the partitioned summary core and account-local oversell deficits — over
 * generated transaction streams, with Decimal fields recorded as decimal text.
 *
 * portfolio-import.jsonl holds calls of the portfolio statement adapters that read CSV: the
 * sample statements of the backend tests and generated ones.
 *
 * workbook.jsonl holds calls of the XLSX reader (`packages/shared-utils/src/xlsx`) on
 * generated documents and archives, of the workbook checks of `portfolioUpload.ts`, and of
 * the Saxo workbook and IBKR funding adapters on generated workbooks.
 *
 * prices.jsonl holds calls of the price layer's rules: history points, provider settings,
 * and the provider strategies over generated provider answers.
 *
 * migrations.jsonl holds calls of the migration runner's rules (`database/migrate.ts`): which
 * files are migrations, what a ledger allows, what a run applies and backs up, the names and
 * pruning of pre-migration copies, the schema fingerprint, and the boolean input.
 *
 * foundations.jsonl samples the shared helpers (money, number rendering, `lib/math.ts`,
 * `lib/timezone.ts`).
 *
 * startup.jsonl holds calls of the background-startup helpers (`startup/dailyJobs.ts`,
 * `startup/prepareViews.ts`): scripted ticks of the daily-job checkpoint over a fake settings
 * store and clock (missed periods, invalid checkpoints, failed reads and runs, the overlap
 * guard), the six prepare/backfill outcome combinations, and seeded mutations of both, with
 * the event trace each produced.
 *
 * inflation.jsonl holds calls of the Belgian inflation service's parsing rules
 * (`services/belgianInflationService.ts`): month-input normalisation, the Statbel and
 * Eurostat index payloads, the generic provider-row flattening (EN/NL/FR key sets), the
 * month-name table, the database month key, the truthiness rule and the range filter, over
 * hand-written provider shapes and generated mutations of them.
 *
 * inflation-rates.jsonl holds scripted scenarios of the Belgian inflation orchestration
 * (`getInflationRates` and `warmInflationCache` of `services/belgianInflationService.ts`)
 * over scratch copies of the migrated schema with scripted fetches, a scripted clock and
 * the real network-policy gate: the memory-cache freshness rule, the `belgian_inflation_rates`
 * read/save with its range bounds and canonical text, the Statbel/Eurostat retries and
 * fallback with the provider-health events, the background refresh's single flight, and the
 * db-only/force-refresh mode splits.
 *
 * snapshots.jsonl holds scripted scenarios of the portfolio performance snapshots
 * (`computeDailySnapshots` + `computeAndStoreSnapshots` of
 * `services/portfolio/snapshotBuilder.ts`) over scratch copies of the migrated schema: the
 * day walk from the first data date to the scripted today over unit and non-unit assets,
 * the sleeve split, the price forward-fill, the FX on-or-before conversion and the FX-neutral
 * cost-weighted series, the inflation compounding, the spike sanitisation, the custody
 * transfer and adjustment partitions, and the atomic replace of the stored rows with its
 * canonical NUMERIC text.
 *
 * fx-backfill.jsonl holds scripted scenarios of the portfolio FX backfill
 * (`backfillPortfolioHistoricalRates` of `services/currency/currencyConversionService.ts`)
 * and the rate fetcher's historical fetch half (`getRateToEurForDate` and
 * `getUnindexedRatesToEurForDates` of `services/currency/rateFetcher.ts`) over scratch
 * copies of the migrated schema with the ECB feeds scripted: the one-time repair against
 * the full history with its flag and tolerance, the missing-pair tier walk (exact row,
 * 90-day feed, full history, prior stored row) with its persistence and unresolved
 * accounting, the transaction stamping with its provenance filters and on-or-before
 * window, the feeds memoised within a run, and the blocked policy.
 *
 * exchange-rates-history.jsonl holds calls of the rate fetcher's historical half
 * (`services/currency/rateFetcher.ts`): the ECB history-document splitter, the date-input
 * normalisation, the on-or-before map walk with its lookback, the stored-row index builder
 * and its binary-search lookup, over hand-written ECB shapes and generated mutations.
 *
 * warmup.jsonl holds calls of the warmup scheduler's decision core
 * (`startup/warmupGates.ts`, extracted from `startup/warmup.ts`): the per-investment live-config
 * rule, the stored-price gate, the launch split and the persist filter, and every policy
 * gate (startup outbound gates and their skip reason, the twelve-hour FX/inflation tick, the
 * hourly quote tick, the launch price dispatch, the two daily jobs' due checks), over each
 * provider and policy shape, offline variants, and generated mutations.
 *
 * warmup-run.jsonl holds full runs of the warmup orchestration (`runWarmupPlan` of
 * `startup/warmupRun.ts`) over scripted effects, a fake scheduler and the real `createDailyJob`
 * over a fixture store: the semantic event trace each run produced — the kickoff order, the
 * status-flag settle, the MV lifecycle with the backfill rewrite, the launch price dispatch,
 * the interval registrations, and every tick's actions, including the daily jobs' checkpoint
 * reads and writes.
 *
 * kinesis-sanitize.jsonl holds runs of the Kinesis history sanitize sweep
 * (`sanitizePersistedKinesisHistory` of `services/prices/priceProviderRegistry.ts`) over
 * scratch copies of the migrated schema: the sweep's counts and the persisted series after
 * it, over kinesis and non-kinesis investments, short and clean series, isolated spikes and
 * multiple investments.
 *
 * import-prune.jsonl holds runs of the startup import-batch retention sweep
 * (`pruneOldImportBatches` of `startup/warmup.ts`) over scratch copies of the migrated
 * schema: the 30-day cutoff boundary, every terminal and non-terminal status, each
 * preservation link of the portfolio sweep (journal, source bindings, income and repair
 * journals, transfers, adjustments, adjustment sources, cash receipts, native detail keys,
 * the annotation route), the swallowed foreign-key rejection of a doubly linked batch, and
 * seeded mutations, with the surviving batch rows of both tables. Each line runs at the
 * epoch-ms instant its op names.
 *
 * The Swift test (VisionBackendTests/PortfolioImportPlanParityTests.swift) builds the same
 * inputs and compares the same projection, ignoring key order. Sets are recorded as arrays
 * and `historySourceIds` as its entries.
 */
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { createRequire } from "node:module";
import { buildPortfolioImportReconciliationPlan } from "../apps/node-backend/src/services/portfolioImportReconciliationService.ts";
import {
  resolveDeployableCash,
  rebalanceDeployment,
} from "../apps/node-backend/src/services/crossWorkspaceAnalytics.ts";
import { projectCommitmentAwareCash } from "../apps/node-backend/src/services/commitmentAwareCash.ts";
import {
  CLASSIC_PORTFOLIOS,
  foldTargetSleeves,
  normalizeWeights,
} from "../apps/node-backend/src/services/portfolio/allocationAnalytics.ts";
import { classifyDeduction } from "../apps/node-backend/src/services/tax/deductionClassifier.ts";
import {
  AnalysisFormulaError,
  evaluateAnalysisFormulas,
} from "../apps/node-backend/src/services/analysisFormulaEngine.ts";
import type { EvaluateAnalysisFormulasInput } from "../apps/node-backend/src/services/analysisFormulaEngine.ts";
import { normalizeIdentityText } from "../apps/node-backend/src/services/importIdentity.ts";
import {
  buildInvestmentSummaryCore,
  buildInvestmentSummaryCorePartitioned,
  calculateAccruedInterest,
  calculateCostBasisByMethod,
  daysBetweenYmd,
  partitionOversellDeficits,
  partitionTxnsByAccount,
  projectedAnnualInterest,
} from "../packages/shared-utils/src/portfolio.ts";
import { projectAssetTransferPartitions } from "../packages/shared-utils/src/portfolioCustody.ts";
import type {
  CostBasisMethod,
  CostBasisTxnLike,
  CustodyLot,
  InvestmentLike,
  InvestmentSummaryCore,
  InvestmentSummaryCoreOptions,
  PartitionedInvestmentSummaryCore,
  ProjectedCustodyTxn,
} from "../packages/shared-utils/src/portfolio.ts";
import {
  addAll,
  numericColumn,
  roundMoney,
  roundToCents,
  toDecimal,
} from "../packages/shared-utils/src/money.ts";
import {
  isRobustNeedle,
  madReturnStats,
  median,
} from "../apps/node-backend/src/lib/math.ts";
import { epochMsToUtcYmd } from "../apps/node-backend/src/lib/dateFormat.ts";
import {
  addDaysYmd,
  appDateStringToUtc,
  differenceInCalendarDaysYmd,
  firstOfMonthYmd,
  toAppDateString,
  toAppTz,
  toUtc,
  ymdToEpochDay,
} from "../apps/node-backend/src/lib/timezone.ts";
import { filesJointly } from "../packages/shared-utils/src/belgianTax/assessment.ts";
import {
  computeHouseholdTax,
  toBelgianTaxCalculation,
} from "../packages/shared-utils/src/belgianTax/household.ts";
import {
  applyProfileV1PatchToHousehold,
  projectHouseholdToProfileV1,
  upgradeProfileV1ToHousehold,
  upgradeSnapshotsV1ToV2,
} from "../packages/shared-utils/src/belgianTax/householdMigration.ts";
import { buildTaxOverview } from "../packages/shared-utils/src/belgianTax/overview.ts";
import { buildPortfolioTaxDashboard } from "../packages/shared-utils/src/belgianTax/portfolioDashboard.ts";
import {
  attributeToPartners,
  householdForRecordedIncome,
} from "../packages/shared-utils/src/belgianTax/recordedIncomeAttribution.ts";
import { loadHouseholdSettings } from "../packages/shared-utils/src/belgianTax/settings.ts";
import { estimateSelfEmployedContributions } from "../packages/shared-utils/src/belgianTax/socialSecurity.ts";
import { getTaxTable } from "../packages/shared-utils/src/belgianTax/constants.ts";
import type { ReconciliationPlanInput } from "../apps/node-backend/src/services/portfolioImportReconciliationService.ts";
import {
  __analysisSqlRules,
  __runSandbox,
  __validateAnalysisSql,
} from "../apps/node-backend/src/services/analysisExecutor.ts";
import type { SandboxRequest } from "../apps/node-backend/src/services/analysisSandbox.ts";
import { scanSql } from "../apps/node-backend/src/database/sqlite/sqlText.ts";
import {
  fnv1aHash,
  gaussian,
  makeRng,
} from "../apps/node-backend/src/services/calculations/forecast/prng.ts";
import { densifyDailyHistory } from "../apps/node-backend/src/services/calculations/forecast/_densify.ts";
import { isBelgianHoliday } from "../apps/node-backend/src/services/calculations/forecast/holidays/be.ts";
import { walkForwardBacktest } from "../apps/node-backend/src/services/calculations/forecast/backtest.ts";
import * as simpleAverage from "../apps/node-backend/src/services/calculations/forecast/methods/simpleAverage.ts";
import * as weightedAverage from "../apps/node-backend/src/services/calculations/forecast/methods/weightedAverage.ts";
import * as ewma from "../apps/node-backend/src/services/calculations/forecast/methods/ewma.ts";
import * as holtWinters from "../apps/node-backend/src/services/calculations/forecast/methods/holtWinters.ts";
import * as prophetLite from "../apps/node-backend/src/services/calculations/forecast/methods/prophetLite.ts";
import * as monteCarloParametric from "../apps/node-backend/src/services/calculations/forecast/methods/monteCarloParametric.ts";
import * as monteCarloBlockBootstrap from "../apps/node-backend/src/services/calculations/forecast/methods/monteCarloBlockBootstrap.ts";
import * as ensemble from "../apps/node-backend/src/services/calculations/forecast/methods/ensemble.ts";
import { runPortfolioForecast } from "../apps/node-backend/src/services/research/projection/portfolioProjection.ts";
import {
  detectBank,
  getAdapter,
} from "../apps/node-backend/src/services/importPipeline/adapters/index.ts";
import type { CustomTransactionParserConfig } from "../apps/node-backend/src/services/importPipeline/adapters/generic.ts";
import {
  canonicalIban,
  decodeCsvBuffer,
  normalizeIsoCurrency,
  parseAmountField,
  parseCommaDecimal,
  parseCsvText,
  parseCustomAmount,
  parseDateFlexibleUtc,
  parseDateWithFormat,
  parseDayMonthYear,
  parseDecimalSafe,
  rawDataForCsvRecord,
  splitCsvLines,
} from "../apps/node-backend/src/services/importPipeline/adapters/_shared.ts";
import {
  cleanKbcRecipientName,
  cleanRecipientName,
  normalizeToUppercase,
} from "../apps/node-backend/src/lib/textNormalization.ts";
import { ValidationError } from "../apps/node-backend/src/middleware/errorHandler.ts";
import {
  createDailyJob,
  type DailyJobStore,
} from "../apps/node-backend/src/startup/dailyJobs.ts";
import { prepareViewsAfterBackfill } from "../apps/node-backend/src/startup/prepareViews.ts";
import { __pruneOldImportBatches as pruneOldImportBatches } from "../apps/node-backend/src/startup/importBatchPruning.ts";
import {
  buildHistoricalRateIndex,
  clearHistoricalCache,
  findRateOnOrBeforeInIndex,
  getUnindexedRatesToEurForDates,
  normalizeDateInput,
  parseEcbHistoricalXml,
  rateOnOrBeforeFromMap,
} from "../apps/node-backend/src/services/currency/rateFetcher.ts";
import { backfillPortfolioHistoricalRates } from "../apps/node-backend/src/services/currency/currencyConversionService.ts";
import { computeAndStoreSnapshots } from "../apps/node-backend/src/services/portfolio/snapshotBuilder.ts";
import { openDatabase } from "../apps/node-backend/src/database/connection.ts";
import { VisionWritePlugin } from "../apps/node-backend/src/database/writePlugin.ts";
import {
  planColumn,
  readsBigint,
  toSqlParams,
  withBigIntInput,
} from "../apps/node-backend/src/database/sqlite/values.ts";
import { db } from "../apps/node-backend/src/database/db.ts";
import type { SQLInputValue } from "node:sqlite";
import type { QueryRunner } from "../apps/node-backend/src/types/rows.ts";
// The backend's own kysely: this script's folder has no dependencies of its own. The
// constructor is the `db` singleton's shape with the connection bound to a scratch file
// instead of the global one, so `pruneOldImportBatches` can take it as its executor.
const requireFromBackend = createRequire(
  repoPath("apps/node-backend/package.json"),
);
const {
  Kysely: KyselyConstructor,
  SqliteAdapter,
  SqliteIntrospector,
  SqliteQueryCompiler,
} = requireFromBackend("kysely") as {
  Kysely: new (options: { dialect: unknown; plugins?: unknown[] }) => unknown;
  SqliteAdapter: new () => unknown;
  SqliteIntrospector: new (kysely: unknown) => unknown;
  SqliteQueryCompiler: new () => unknown;
};
import {
  clearInflationMemoryCache,
  filterRates,
  getInflationRates,
  inflationBackgroundRefresh,
  isTruthy,
  monthKeyFromDatabaseValue,
  normalizeMonthInput,
  normalizeRatesFromEurostatIndexPayload,
  normalizeRatesFromPayload,
  normalizeRatesFromStatbelPayload,
  parseStatbelMonthString,
  warmInflationCache,
} from "../apps/node-backend/src/services/belgianInflationService.ts";
import {
  __resetNetworkGuardForTests,
  installNetworkGuard,
} from "../apps/node-backend/src/lib/networkPolicy.ts";
import { parseWithConfig as parsePortfolioStatement } from "../apps/node-backend/src/services/portfolioImportPipeline/portfolioGenericAdapter.ts";
import type { PortfolioParserConfig } from "../apps/node-backend/src/services/portfolioImportPipeline/portfolioGenericAdapter.ts";
import { normalizeType } from "../apps/node-backend/src/services/portfolioImportPipeline/portfolioTypeNormalizer.ts";
import {
  __isLikelyPortfolioFile,
  detectPortfolioFileFormat,
} from "../apps/node-backend/src/lib/portfolioUpload.ts";
import { detectBankImportFormats } from "../packages/shared-utils/src/bankImportDetection.ts";
import {
  excelSerialToTime,
  isDateFormatTemplate,
  readXlsxWorkbook,
} from "../packages/shared-utils/src/xlsx/workbook.ts";
import { parseXml } from "../packages/shared-utils/src/xlsx/xml.ts";
import {
  assertBoundedWorkbook,
  readIbkrFundingWorkbook,
  readPortfolioWorkbook,
} from "../apps/node-backend/src/lib/portfolioUpload.ts";
import { parseIbkrFundingHistory } from "../apps/node-backend/src/services/portfolioImportPipeline/ibkrFundingHistoryAdapter.ts";
import {
  __toDateOnly,
  countChangedPointPrices,
  dateOnlyToTimestampMs,
  filterPointsByRange,
  isValidPrice,
  needsHistoryRefresh,
  normalizeHistoryPoints,
  toNumber as priceNumber,
} from "../apps/node-backend/src/services/prices/priceCache.ts";
import type {
  PricePoint,
  RawPricePoint,
} from "../apps/node-backend/src/services/prices/priceCache.ts";
import {
  PROVIDERS,
  _parseKinesisTrendlinePoints,
  getHistoricalPriceAt,
  parseCustomHistoryPoints,
  resolveCustomHistoryConfig,
  resolveKinesisConfig,
  resolveYahooSymbol,
  sanitizeKinesisIsolatedSpikes,
  sanitizePersistedKinesisHistory,
} from "../apps/node-backend/src/services/prices/priceProviderRegistry.ts";
import type {
  CustomHistoryConfig,
  InvestmentRow,
} from "../apps/node-backend/src/services/prices/priceProviderRegistry.ts";
import { getYahooClient } from "../apps/node-backend/src/services/prices/yahooClient.ts";
import {
  dailyPriceRefreshDue,
  exchangeRateTickActions,
  hasLivePriceRefreshConfig,
  holdingGapBackfillDue,
  isValidStoredPrice,
  quotesTickAction,
  selectPersistedPrices,
  splitStartupPriceRefresh,
  startupDataGates,
  startupPriceDispatch,
} from "../apps/node-backend/src/startup/warmupGates.ts";
import type { WarmupPolicy } from "../apps/node-backend/src/startup/warmupGates.ts";
import { runWarmupPlan } from "../apps/node-backend/src/startup/warmupRun.ts";
import { DatabaseSync } from "node:sqlite";
import {
  LEDGER_TABLE,
  loadMigrations,
  migrateConnection,
  planMigrations,
  revertLatestMigration,
  runMigrations,
  schemaFingerprint,
  writePreMigrationBackup,
} from "../apps/node-backend/src/database/migrate.ts";
import { booleanInput } from "../apps/node-backend/src/database/sqlite/values.ts";
import {
  assembleReportDocument,
  renderReportSections,
} from "../apps/node-backend/src/services/reports/index.ts";
import type {
  GenerateReportOpts,
  SectionContext,
  ThemeTokens,
} from "../apps/node-backend/src/services/reports/index.ts";
import { buildThemeCss } from "../apps/node-backend/src/services/reports/themeCss.ts";
import {
  __parseRecurrenceStep,
  expandOccurrences,
  fastForwardYmd,
  isValidPattern,
  monthlyOccurrenceFactor,
  nextOccurrenceYmd,
} from "../apps/node-backend/src/lib/calculations/recurrence.ts";
import { matchesTolerance } from "../apps/node-backend/src/lib/plannedMatching.ts";
import { generateLoanRepaymentSchedule } from "../apps/node-backend/src/services/calculations/loanSchedule.ts";
import { isEntrypoint } from "./lib/isEntrypoint.ts";
import { repoPath } from "./lib/nativeCodegen.ts";

// The backend's own csv-parse: this script's folder has no dependencies of its own.
const { parse } = createRequire(repoPath("apps/node-backend/package.json"))(
  "csv-parse/sync",
) as {
  parse: (
    input: string,
    options: { relax_quotes: boolean; relax_column_count: boolean },
  ) => string[][];
};
/** `new Decimal(text)` on the decimal.js the money module configured; `toDecimal` alone reads "" as 0. */
const decimal = (text: string) => {
  if (text === "") throw new Error("[DecimalError] Invalid argument: ");
  return toDecimal(text);
};
/** `Decimal.sum` of that same decimal.js. */
const DecimalSum = toDecimal(0).constructor as unknown as {
  sum: (
    ...values: ReturnType<typeof toDecimal>[]
  ) => ReturnType<typeof toDecimal>;
};
/** decimal.js `ROUND_HALF_UP` and `ROUND_HALF_EVEN`. */
const HALF_UP = 4;
const HALF_EVEN = 6;

const CORPUS = repoPath(
  "apps/native/parity/plans/portfolio-import-reconciliation.jsonl",
);
/** `{ op, r }` lines of the planned-payment helpers: see `evaluatePlanned`. */
const PLANNED = repoPath("apps/native/parity/plans/planned.jsonl");
/** `{ op, r }` lines of the loan schedule generator: see `evaluateLoan`. */
const LOAN = repoPath("apps/native/parity/plans/loan-schedule.jsonl");
/** `{ input, result | error }` lines of `evaluateAnalysisFormulas`. */
const FORMULAS = repoPath("apps/native/parity/plans/analysis-formulas.jsonl");
/** `{ op, r }` lines: see `evaluateFoundation`. */
const FOUNDATIONS = repoPath("apps/native/parity/plans/foundations.jsonl");
/** `{ op, r }` lines: see `evaluate`. */
const TAX = repoPath("apps/native/parity/plans/belgian-tax.jsonl");

const SQL_RULES = repoPath("apps/native/parity/plans/analysis-sql-rules.jsonl");
/** `{ input, messages }` lines: one sandbox request and what the child answered. */
const SANDBOX = repoPath("apps/native/parity/plans/analysis-sandbox.jsonl");
const FORECAST = repoPath("apps/native/parity/plans/forecast.jsonl");
const INTEROP = repoPath("apps/native/parity/plans/import-interop.jsonl");
const BANK_IMPORT = repoPath("apps/native/parity/plans/bank-import.jsonl");
const PRICES = repoPath("apps/native/parity/plans/prices.jsonl");
const MIGRATIONS = repoPath("apps/native/parity/plans/migrations.jsonl");
/** `{ op, r }` lines of the background-startup helpers: see `evaluateStartup`. */
const STARTUP = repoPath("apps/native/parity/plans/startup.jsonl");
/** `{ op, r }` lines of the inflation parsing rules: see `evaluateInflation`. */
const INFLATION = repoPath("apps/native/parity/plans/inflation.jsonl");
/**
 * `{ op, r }` lines of the Belgian inflation orchestration
 * (`getInflationRates` and `warmInflationCache` of
 * `services/belgianInflationService.ts`): see `evaluateInflationRates`.
 */
const INFLATION_RATES = repoPath(
  "apps/native/parity/plans/inflation-rates.jsonl",
);
/**
 * `{ op, r }` lines of the portfolio FX backfill and the rate fetcher's
 * historical fetch half: see `evaluateFxBackfill`.
 */
const FX_BACKFILL = repoPath("apps/native/parity/plans/fx-backfill.jsonl");
/**
 * `{ op, r }` lines of the portfolio performance snapshots
 * (`computeDailySnapshots` and `computeAndStoreSnapshots` of
 * `services/portfolio/snapshotBuilder.ts`): see `evaluateSnapshots`.
 */
const SNAPSHOTS = repoPath("apps/native/parity/plans/snapshots.jsonl");
/** `{ op, r }` lines of the import-batch retention sweep: see `evaluateImportPrune`. */
const IMPORT_PRUNE = repoPath("apps/native/parity/plans/import-prune.jsonl");
/** `{ op, r }` lines of the rate fetcher's historical half: see `evaluateRateHistory`. */
const RATE_HISTORY = repoPath(
  "apps/native/parity/plans/exchange-rates-history.jsonl",
);
/** `{ op, r }` lines of the warmup scheduler's decision core: see `evaluateWarmup`. */
const WARMUP = repoPath("apps/native/parity/plans/warmup.jsonl");
/** `{ op, r }` lines of the warmup orchestration traces: see `evaluateWarmupRun`. */
const WARMUP_RUN = repoPath("apps/native/parity/plans/warmup-run.jsonl");
/** `{ op, r }` lines of the Kinesis history sanitize sweep: see `evaluateKinesisSanitize`. */
const KINESIS_SANITIZE = repoPath(
  "apps/native/parity/plans/kinesis-sanitize.jsonl",
);
const REPORTS = repoPath("apps/native/parity/plans/reports.jsonl");
const WORKBOOK = repoPath("apps/native/parity/plans/workbook.jsonl");
const PORTFOLIO_IMPORT = repoPath(
  "apps/native/parity/plans/portfolio-import.jsonl",
);
/** `{ op, r }` lines of the cross-workspace pure helpers: see `evaluateCrossWorkspace`. */
const CROSS_WORKSPACE = repoPath(
  "apps/native/parity/plans/cross-workspace.jsonl",
);
/** `{ op, r }` lines of the deduction classifier: see `evaluateDeductions`. */
const DEDUCTIONS = repoPath("apps/native/parity/plans/deductions.jsonl");
/** `{ op, r }` lines of the portfolio summary core: see `evaluatePortfolioCore`. */
const PORTFOLIO_CORE = repoPath(
  "apps/native/parity/plans/portfolio-core.jsonl",
);

/** The columns of an adoption image the corpus compares, `null` when missing. */
const IMAGE_COLUMNS = [
  "id",
  "investment_id",
  "type",
  "date",
  "amount",
  "units",
  "price_per_unit",
  "fees",
  "taxes",
  "currency",
  "fx_rate_to_eur",
  "dividend_amount_convention",
  "account_id",
  "note",
  "import_batch_id",
  "source_record_hash",
  "dedup_fingerprint",
  "dedup_fingerprint_version",
] as const;

type Wire = Record<string, unknown> & {
  crossFormat?: Record<string, unknown> & {
    cashFingerprints: string[];
    correctedAliases: string[];
    settledIdentities: string[];
  };
  historySourceIds?: [number, string[]][];
};

function planInput(wire: Wire): ReconciliationPlanInput {
  const context = wire.crossFormat;
  // The recorded rows are wire-shaped (plain ids and currencies), as the tests pass them.
  return {
    ...wire,
    crossFormat: context && {
      ...context,
      cashFingerprints: new Set(context.cashFingerprints),
      correctedAliases: new Set(context.correctedAliases),
      settledIdentities: new Set(context.settledIdentities),
    },
    historySourceIds: wire.historySourceIds && new Map(wire.historySourceIds),
  } as unknown as ReconciliationPlanInput;
}

const image = (snapshot: object) =>
  Object.fromEntries(
    IMAGE_COLUMNS.map((column) => [
      column,
      (snapshot as Record<string, unknown>)[column] ?? null,
    ]),
  );

export function record(wire: Wire): {
  input: Wire;
  result?: unknown;
  error?: string;
} {
  try {
    const answer = buildPortfolioImportReconciliationPlan(planInput(wire));
    return {
      input: wire,
      result: {
        plan: answer.plan,
        adoptions: answer.adoptions.map((adoption) => ({
          rowId: Number(adoption.row.id),
          policy: adoption.policy,
          before: image(adoption.before),
          after: image(adoption.after),
        })),
        settledDuplicates: answer.settledDuplicates.map((row) =>
          Number(row.id),
        ),
        cashAdoptions: answer.cashAdoptions.map((adoption) => ({
          rowId: Number(adoption.row.id),
          decision: adoption.decision,
        })),
      },
    };
  } catch (error) {
    return {
      input: wire,
      error: error instanceof Error ? error.message : String(error),
    };
  }
}

/**
 * One JavaScript behaviour the planner depends on (decimal.js at the money module's
 * settings, csv-parse, `Date.parse`, the identity text rule), evaluated for one input.
 * `"error"` stands for a thrown error.
 */
export function evaluate(op: readonly unknown[]): unknown {
  const [name, ...args] = op;
  const text = (index: number) => String(args[index]);
  try {
    switch (name) {
      case "new": {
        const value = decimal(text(0));
        return value.isFinite() ? value.toFixed() : value.toString();
      }
      case "pow": {
        const power = decimal(text(0)).pow(decimal(text(1)));
        return power.isFinite() ? power.toFixed() : "error";
      }
      case "sqrt":
        return decimal(text(0)).sqrt().toFixed();
      case "sum":
        return DecimalSum.sum(
          ...args.map((_, index) => decimal(text(index))),
        ).toFixed();
      case "text":
        return decimal(text(0)).toString();
      case "fromNumber":
        return toDecimal(Number(args[0])).toFixed();
      case "plus":
        return decimal(text(0))
          .plus(decimal(text(1)))
          .toFixed();
      case "minus":
        return decimal(text(0))
          .minus(decimal(text(1)))
          .toFixed();
      case "times":
        return decimal(text(0))
          .times(decimal(text(1)))
          .toFixed();
      case "div": {
        const quotient = decimal(text(0)).dividedBy(decimal(text(1)));
        return quotient.isFinite() ? quotient.toFixed() : "error";
      }
      case "dp":
        return decimal(text(0))
          .toDecimalPlaces(
            Number(args[1]),
            args[2] === "up" ? HALF_UP : HALF_EVEN,
          )
          .toFixed();
      case "cmp":
        return decimal(text(0)).cmp(decimal(text(1)));
      case "num":
        return String(decimal(text(0)).toNumber());
      case "day":
        return String(Date.parse(`${text(0)}T00:00:00Z`) / 86_400_000);
      case "csv":
        return parse(text(0), {
          relax_quotes: args[1] === true,
          relax_column_count: args[2] === true,
        });
      case "identity":
        return normalizeIdentityText(text(0));
      default:
        throw new Error(`unknown op ${String(name)}`);
    }
  } catch (error) {
    if (
      name === undefined ||
      (error instanceof Error && error.message.startsWith("unknown op"))
    )
      throw error;
    return "error";
  }
}

/**
 * One shared helper the backend builds on (the money helpers, JavaScript number rendering,
 * `lib/math.ts`, `lib/timezone.ts`), evaluated for one input. Numbers travel as text so
 * they stay exact. `"error: …"` stands for a thrown error: the message of a `TypeError`
 * the helper wrote itself, `range` for the engine's `RangeError`.
 */
export function evaluateFoundation(op: readonly unknown[]): unknown {
  const [name, ...args] = op;
  const text = (index: number) => String(args[index]);
  const number = (index: number) => Number(args[index]);
  const numbers = (from: number) => args.slice(from).map(Number);
  try {
    switch (name) {
      case "toFixed":
        return number(0).toFixed(number(1));
      case "toPrecision":
        return number(0).toPrecision(number(1));
      case "round":
        return String(Math.round(number(0)));
      case "roundMoney":
        return String(roundMoney(text(0), number(1)));
      case "roundToCents":
        return roundToCents(text(0)).toFixed();
      case "addAll":
        return addAll(args.map(String)).toFixed();
      case "decimalToFixed":
        return decimal(text(0)).toFixed(
          number(1),
          args[2] === "up" ? HALF_UP : HALF_EVEN,
        );
      case "isInteger":
        return decimal(text(0)).isInteger();
      case "numericColumn": {
        const value = numericColumn(args[0] === null ? null : text(0));
        return value === null || value === undefined ? null : String(value);
      }
      case "median": {
        const value = median(numbers(0));
        return value === undefined ? null : String(value);
      }
      case "returnStatistics": {
        const stats = madReturnStats(numbers(0));
        return [
          stats.medianReturn,
          stats.robustSigma,
          stats.spikeThreshold,
          stats.bridgeThreshold,
          stats.minSpikeMove,
        ].map(String);
      }
      case "needle":
        return isRobustNeedle(
          number(0),
          number(1),
          number(2),
          madReturnStats(numbers(3)),
        );
      case "zoneParts": {
        const parts = toAppTz(new Date(number(0)), text(1));
        return [
          parts.year,
          parts.month,
          parts.day,
          parts.hour,
          parts.minute,
          parts.second,
        ];
      }
      case "zoneInstant":
        return toUtc(
          {
            year: number(1),
            month: number(2),
            day: number(3),
            hour: number(4),
            minute: number(5),
            second: number(6),
          },
          text(0),
        ).getTime();
      case "zoneDay":
        return toAppDateString(new Date(number(0)), text(1));
      case "startOfDay":
        return appDateStringToUtc(text(0), text(1)).getTime();
      case "epochDay":
        return ymdToEpochDay(text(0));
      case "differenceInDays":
        return differenceInCalendarDaysYmd(text(0), text(1));
      case "addDays":
        return addDaysYmd(text(0), number(1));
      case "firstOfMonth":
        return firstOfMonthYmd(text(0), number(1));
      case "utcDay":
        return epochMsToUtcYmd(number(0));
      default:
        throw new Error(`unknown op ${String(name)}`);
    }
  } catch (error) {
    if (error instanceof RangeError) return "error: range";
    if (error instanceof TypeError) return `error: ${error.message}`;
    throw error;
  }
}

/** One formula evaluation: the engine's result, or the error it threw. */
export function recordFormulas(input: unknown): {
  input: unknown;
  result?: unknown;
  error?: unknown;
} {
  try {
    // The recorded inputs are request bodies, which the route passes on as untyped JSON.
    return {
      input,
      result: evaluateAnalysisFormulas(input as EvaluateAnalysisFormulasInput),
    };
  } catch (error) {
    if (error instanceof AnalysisFormulaError)
      return {
        input,
        error: {
          code: error.code,
          message: error.message,
          ...(error.formulaId === null ? {} : { formulaId: error.formulaId }),
        },
      };
    // Any other error is the JavaScript engine's; its message is not part of the contract.
    return {
      input,
      error: { name: error instanceof Error ? error.name : "Error" },
    };
  }
}

/**
 * One call of the Belgian tax engine. The corpus is JSON, so each argument is cast to the
 * type the engine reads it as; an absent optional argument is recorded as null. A `true` in
 * place of the joint-filing check stands for `filesJointly`, and the dashboard's currency
 * conversion is a table of rates (null: no rate known).
 */
export function evaluateTax(op: unknown[]): unknown {
  const [name, a, b, c] = op;
  type Household = Parameters<typeof computeHouseholdTax>[0];
  const optional = (value: unknown): unknown =>
    value === null ? undefined : value;
  const joint = (flag: unknown) => (flag === true ? filesJointly : undefined);
  try {
    switch (name) {
      case "household": {
        const household = a as Household;
        const result = computeHouseholdTax(household);
        return {
          result,
          calculation: toBelgianTaxCalculation(result, household),
        };
      }
      case "upgrade":
        return upgradeProfileV1ToHousehold(a as Household);
      case "upgradeSnapshots":
        return upgradeSnapshotsV1ToV2(
          a as Parameters<typeof upgradeSnapshotsV1ToV2>[0],
        );
      case "project":
        return projectHouseholdToProfileV1(a as Household, joint(b));
      case "patch":
        return applyProfileV1PatchToHousehold(
          a as Household,
          b as Parameters<typeof applyProfileV1PatchToHousehold>[1],
          joint(c),
        );
      case "load":
        return loadHouseholdSettings(
          a as Parameters<typeof loadHouseholdSettings>[0],
        );
      case "overview":
        return buildTaxOverview(
          a as Parameters<typeof buildTaxOverview>[0],
          b as Parameters<typeof buildTaxOverview>[1],
          optional(c) as number | undefined,
        );
      case "attribute":
        return attributeToPartners(
          a as number,
          optional(b) as Parameters<typeof attributeToPartners>[1],
          c as boolean,
        );
      case "recorded":
        return (
          householdForRecordedIncome(
            a as Household | null,
            b as number,
            optional(c) as Parameters<typeof householdForRecordedIncome>[2],
          ) ?? null
        );
      case "selfEmployed":
        return estimateSelfEmployedContributions(
          a as number,
          getTaxTable(b as number),
        );
      case "dashboard": {
        const rates = b as Record<string, number | null | undefined>;
        return buildPortfolioTaxDashboard({
          ...(a as Omit<
            Parameters<typeof buildPortfolioTaxDashboard>[0],
            "convert"
          >),
          convert: (amount, currency) => {
            const rate = rates[currency ?? ""];
            return rate === null || rate === undefined
              ? undefined
              : amount * rate;
          },
        });
      }
      default:
        throw new Error(`unknown op ${String(name)}`);
    }
  } catch (error) {
    if (error instanceof TypeError) return "error: TypeError";
    throw error;
  }
}

/**
 * One call of the analysis SQL rules. A refusal is recorded by its message, which the API
 * returns to the user.
 */
export function evaluateSqlRule(op: unknown[]): unknown {
  const [name, a, b] = op;
  try {
    switch (name) {
      case "check": {
        const sql = __validateAnalysisSql(a, b as string[]);
        return { sql, masked: __analysisSqlRules.maskSql(a as string) };
      }
      case "views":
        return __analysisSqlRules.referencedViews(a as string, b as string[]);
      case "kind":
        return __analysisSqlRules.columnKind(a as string, b as string);
      case "hint":
        return __analysisSqlRules.storedValueHint(a as string);
      case "params":
        return __analysisSqlRules.checkParameters(a);
      case "scan": {
        const scanned = scanSql(a as string);
        return {
          text: scanned.text,
          readOnly: scanned.readOnly,
          multipleStatements: scanned.multipleStatements,
          firstKeyword: scanned.firstKeyword,
        };
      }
      default:
        throw new Error(`unknown SQL rule operation: ${String(name)}`);
    }
  } catch (error) {
    return { error: error instanceof Error ? error.message : String(error) };
  }
}

type DailyHistory = Array<{ date: string; net: number }>;
type ForecastOptions = {
  paths?: number;
  percentiles?: number[];
  seed?: number | string;
  alpha?: number;
};
const FORECAST_METHODS = {
  simple_avg: simpleAverage,
  weighted_avg: weightedAverage,
  ewma,
  holt_winters: holtWinters,
  prophet_lite: prophetLite,
  monte_carlo_parametric: monteCarloParametric,
  monte_carlo_block_bootstrap: monteCarloBlockBootstrap,
};
type ForecastMethodId = keyof typeof FORECAST_METHODS;

/**
 * One call of the cash-flow forecast methods or of the portfolio projection. The random
 * draws are recorded as their 32-bit integers, so the sequence is compared exactly. The
 * projection's dependencies are the recorded summary, snapshots, date and provider data.
 */
export async function evaluateForecast(op: unknown[]): Promise<unknown> {
  const [name, a, b, c, d, e] = op;
  try {
    switch (name) {
      case "hash":
        return fnv1aHash(a as string);
      case "draws": {
        const rng = makeRng(a as number | string);
        return Array.from({ length: b as number }, () => rng() * 0x100000000);
      }
      case "gaussian": {
        const rng = makeRng(a as number | string);
        return Array.from({ length: b as number }, () => gaussian(rng));
      }
      case "densify":
        return densifyDailyHistory(
          a as DailyHistory,
          (b as string | null) ?? undefined,
        );
      case "holiday":
        return isBelgianHoliday(a as string);
      case "method":
        return FORECAST_METHODS[a as ForecastMethodId].forecast({
          history: b as DailyHistory,
          forecastDates: c as string[],
          ...(d as ForecastOptions),
        });
      case "weights":
        return [
          ...ensemble.computeWeights(
            a as Parameters<typeof ensemble.computeWeights>[0],
            b as string[],
          ),
        ];
      case "effective":
        return [
          ...ensemble.effectiveWeights(
            new Map(a as Array<[string, number]>),
            b as string[],
          ),
        ];
      case "ensemble":
        return ensemble.forecast({
          forecastDates: a as string[],
          methodOutputs: b as Parameters<
            typeof ensemble.forecast
          >[0]["methodOutputs"],
          weights: new Map(c as Array<[string, number]>),
        });
      case "backtest":
        return walkForwardBacktest({
          history: a as DailyHistory,
          methods: (b as ForecastMethodId[]).map((id) => ({
            id,
            label: id,
            forecast: FORECAST_METHODS[id].forecast,
          })),
          asOfMonth: c as string,
          windowMonths: d as number,
        });
      case "projection": {
        const providers = (e ?? {}) as Record<
          string,
          Record<string, Record<string, unknown> | undefined> | undefined
        >;
        type Deps = NonNullable<Parameters<typeof runPortfolioForecast>[1]>;
        // The recorded stand-ins carry only the fields the projection reads.
        const deps = {
          getPortfolioSummary: () => Promise.resolve(b),
          getSnapshots: () => Promise.resolve(c),
          today: () => d as string,
          aggregator: {
            fetch: (kind: string, query: { symbol: string }) => {
              const data = providers[query.symbol]?.[kind];
              return Promise.resolve(
                data ? { source: "recorded", data } : { source: "unavailable" },
              );
            },
          },
        } as unknown as Deps;
        return await runPortfolioForecast(
          a as Parameters<typeof runPortfolioForecast>[0],
          deps,
        );
      }
      default:
        throw new Error(`unknown forecast operation: ${String(name)}`);
    }
  } catch (error) {
    return { error: error instanceof Error ? error.name : "Error" };
  }
}

/** A JavaScript number as JSON keeps it: NaN and the infinities by name. */
function numberText(value: number): number | string {
  return Number.isFinite(value) ? value : String(value);
}

/** A parsed date as its day number, `null` when there is none. */
function dayNumber(date: Date | null): number | null {
  return date ? date.getTime() / 86_400_000 : null;
}

/** The failure of a bank import call, by the kind the Swift port tells apart. */
function bankImportFailure(error: unknown): unknown {
  if (error instanceof ValidationError)
    return { error: "validation", message: error.message };
  const code = (error as { code?: unknown } | null)?.code;
  if (typeof code === "string") return { error: "csv", code };
  const message = error instanceof Error ? error.message : "";
  if (message.startsWith("Data contract violated"))
    return { error: "contract" };
  return { error: "failed", message };
}

/**
 * One call of the bank statement adapters or of a helper they share. A statement travels as
 * the base64 of its bytes and is read from a temporary file, as an upload is; dates are
 * recorded as day numbers.
 */
export async function evaluateBankImport(op: unknown[]): Promise<unknown> {
  const [name, a, b, c, d] = op;
  const text = a as string;
  try {
    switch (name) {
      case "bank": {
        const adapter = getAdapter(text);
        if (!adapter) throw new Error(`unknown adapter: ${text}`);
        const directory = fs.mkdtempSync(
          path.join(os.tmpdir(), "vision-bank-parity-"),
        );
        const file = path.join(directory, "statement.csv");
        try {
          fs.writeFileSync(file, Buffer.from(b as string, "base64"));
          const rows = await adapter.parse(
            file,
            (c ?? undefined) as CustomTransactionParserConfig | undefined,
          );
          return {
            rows: rows.map(({ date, ...row }) => ({
              day: dayNumber(date),
              ...row,
            })),
            ...(rows.skipped !== undefined && { skipped: rows.skipped }),
            ...(rows.excluded !== undefined && { excluded: rows.excluded }),
            ...(rows.issues !== undefined && { issues: rows.issues }),
          };
        } finally {
          fs.rmSync(directory, { recursive: true, force: true });
        }
      }
      case "detect":
        return { first: detectBank(text), all: detectBankImportFormats(text) };
      case "adapter":
        return getAdapter(text)?.name ?? null;
      case "records": {
        let skipped = 0;
        const records = parseCsvText<string[] | Record<string, string>>(text, {
          ...(b as Record<string, unknown>),
          on_skip: () => {
            skipped++;
          },
        });
        return {
          records: records.map((record) => ({
            record,
            raw: rawDataForCsvRecord(record),
          })),
          skipped,
        };
      }
      case "decode":
        return decodeCsvBuffer(Buffer.from(text, "base64"), b ?? undefined);
      case "lines":
        return splitCsvLines(text);
      case "decimal":
        return numberText(parseDecimalSafe(text));
      case "commaDecimal":
        return numberText(parseCommaDecimal(text));
      case "amount":
        return numberText(parseAmountField(text));
      case "customAmount":
        return numberText(
          parseCustomAmount(text, b ?? undefined, {
            ...(c !== null && c !== undefined && { rowNumber: c as number }),
            ...(d !== null && d !== undefined && { column: d as string }),
          }),
        );
      case "currency":
        return normalizeIsoCurrency(text);
      case "dayMonthYear":
        return dayNumber(parseDayMonthYear(text));
      case "flexibleDay":
        return dayNumber(parseDateFlexibleUtc(text));
      case "formatDay":
        return dayNumber(parseDateWithFormat(text, b as string));
      case "uppercase":
        return normalizeToUppercase(text);
      case "cleanRecipient":
        return cleanRecipientName(text);
      case "cleanKbcRecipient":
        return cleanKbcRecipientName(text);
      case "iban":
        return canonicalIban(text);
      case "parseInt":
        return numberText(parseInt(text, 10));
      case "parseFloat":
        return numberText(parseFloat(text));
      default:
        throw new Error(`unknown bank import operation: ${String(name)}`);
    }
  } catch (error) {
    if (error instanceof Error && error.message.startsWith("unknown "))
      throw error;
    return bankImportFailure(error);
  }
}

/** Runs `read` over a temporary file holding the bytes a base64 text names. */
async function withStatementFile<T>(
  base64: string,
  read: (file: string) => Promise<T>,
): Promise<T> {
  const directory = fs.mkdtempSync(path.join(os.tmpdir(), "vision-parity-"));
  const file = path.join(directory, "statement");
  try {
    fs.writeFileSync(file, Buffer.from(base64, "base64"));
    return await read(file);
  } finally {
    fs.rmSync(directory, { recursive: true, force: true });
  }
}

/**
 * One call of the portfolio statement adapters (`parseWithConfig`), of the type normaliser
 * or of the upload checks that need no workbook reader. Statements travel as base64 and
 * dates are recorded as day numbers, as for the bank adapters.
 */
export async function evaluatePortfolioImport(op: unknown[]): Promise<unknown> {
  const [name, a, b, c] = op;
  try {
    switch (name) {
      case "portfolio": {
        const rows = await withStatementFile(a as string, (file) =>
          parsePortfolioStatement(file, (b ?? {}) as PortfolioParserConfig),
        );
        return {
          rows: rows.map(({ date, ...row }) => ({
            day: dayNumber(date),
            ...row,
          })),
          ...(rows.skipped !== undefined && { skipped: rows.skipped }),
          ...(rows.sourceColumns !== undefined && {
            sourceColumns: rows.sourceColumns,
          }),
        };
      }
      case "type":
        return normalizeType(a, {
          typeMapping: (b ?? undefined) as Record<string, string> | undefined,
          defaultType: (c ?? undefined) as string | undefined,
        });
      case "format":
        return await withStatementFile(a as string, detectPortfolioFileFormat);
      case "likely":
        return __isLikelyPortfolioFile({
          ...(typeof a === "string" && { originalname: a }),
          ...(typeof b === "string" && { mimetype: b }),
        });
      default:
        throw new Error(`unknown portfolio import operation: ${String(name)}`);
    }
  } catch (error) {
    if (error instanceof Error && error.message.startsWith("unknown "))
      throw error;
    return bankImportFailure(error);
  }
}

/** A workbook cell for the record: a date as its time value, a number as its raw text. */
function workbookCell(cell: unknown): unknown {
  if (cell instanceof Date) return { date: numberText(cell.getTime()) };
  return cell;
}

/** A parsed portfolio statement with its dates as day numbers. */
function portfolioRows(
  rows: Awaited<ReturnType<typeof parsePortfolioStatement>>,
): unknown {
  return {
    rows: rows.map(({ date, ...row }) => ({ day: dayNumber(date), ...row })),
    ...(rows.skipped !== undefined && { skipped: rows.skipped }),
    ...(rows.sourceColumns !== undefined && {
      sourceColumns: rows.sourceColumns,
    }),
  };
}

/**
 * One call of the workbook reader (`packages/shared-utils/src/xlsx`), of the workbook checks
 * of `portfolioUpload.ts`, or of an adapter that reads a workbook. A workbook travels as
 * base64. The IBKR funding workbook is read by SheetJS, which has no Swift port: its call
 * records the sheets SheetJS read, and the Swift adapter starts from those.
 */
export async function evaluateWorkbook(op: unknown[]): Promise<unknown> {
  const [name, a, b] = op;
  const bytes = () => Buffer.from(a as string, "base64");
  try {
    switch (name) {
      case "xml": {
        const events: unknown[] = [];
        try {
          parseXml(a as string, {
            onOpenTag: (tag, attributes) =>
              events.push(["open", tag, Object.entries(attributes)]),
            onCloseTag: (tag) => events.push(["close", tag]),
            onText: (text) => events.push(["text", text]),
          });
        } catch {
          return { error: "invalid", events };
        }
        return { events };
      }
      case "dateFormat":
        return isDateFormatTemplate(a as string);
      case "serial":
        return numberText(
          new Date(excelSerialToTime(Number(a), b === true)).getTime(),
        );
      case "sheets": {
        let sheets;
        try {
          sheets = await readXlsxWorkbook(new Uint8Array(bytes()), {
            trim: b !== false,
            parseNumber: (raw) => ({ type: "number", raw }),
          });
        } catch {
          return { error: "unreadable" };
        }
        return sheets.map(({ sheet, data }) => ({
          sheet,
          data: data.map((row) => row.map(workbookCell)),
        }));
      }
      case "bounded":
        assertBoundedWorkbook(bytes());
        return true;
      case "portfolioWorkbook": {
        const sheets = await withStatementFile(
          a as string,
          readPortfolioWorkbook,
        );
        return sheets.map(({ sheet, data, sourceFileHash }) => ({
          sheet,
          sourceFileHash,
          data: data.map((row) => row.map(workbookCell)),
        }));
      }
      case "saxo":
        return portfolioRows(
          await withStatementFile(a as string, (file) =>
            parsePortfolioStatement(file, {
              format: "saxo_transaction_history",
            }),
          ),
        );
      case "ibkrFunding":
        return await withStatementFile(a as string, async (file) => {
          let sheets;
          try {
            sheets = await readIbkrFundingWorkbook(file);
          } catch (error) {
            return { reader: bankImportFailure(error) };
          }
          let result;
          try {
            result = portfolioRows(await parseIbkrFundingHistory(file));
          } catch (error) {
            result = bankImportFailure(error);
          }
          return { sheets, result };
        });
      default:
        throw new Error(`unknown workbook operation: ${String(name)}`);
    }
  } catch (error) {
    if (error instanceof Error && error.message.startsWith("unknown "))
      throw error;
    return bankImportFailure(error);
  }
}

/** A price point for the record: a non-finite number by name. */
function pricePoints(points: readonly PricePoint[]): unknown {
  return points.map((point) => ({
    timestampMs: numberText(point.timestampMs),
    price: numberText(point.price),
  }));
}

/** `undefined` for the `null` a recorded call carries where a bound is absent. */
function optional<T>(value: T | null | undefined): T | undefined {
  return value ?? undefined;
}

/** Runs a provider strategy with `fetch` answering one JSON payload. */
async function withFetchAnswer<T>(
  payload: unknown,
  run: () => Promise<T>,
): Promise<T> {
  const real = globalThis.fetch;
  globalThis.fetch = () =>
    Promise.resolve(
      new Response(JSON.stringify(payload), {
        headers: { "content-type": "application/json" },
      }),
    );
  try {
    return await run();
  } finally {
    globalThis.fetch = real;
  }
}

/**
 * One call of the price layer's rules (`services/prices`): the history point rules of
 * `priceCache.ts`, the settings and payload readers of `priceProviderRegistry.ts`, and the
 * Binance, Yahoo and Kinesis strategies over a given provider answer (no network: `fetch`
 * and the Yahoo client answer the recorded payload).
 */
export async function evaluatePrices(op: unknown[]): Promise<unknown> {
  const [name, a, b, c] = op;
  const points = a as RawPricePoint[] | null | undefined;
  const range = { fromMs: optional(b as number), toMs: optional(c as number) };
  switch (name) {
    case "normalize":
      try {
        return pricePoints(normalizeHistoryPoints(points));
      } catch {
        return { error: "range" };
      }
    case "filter":
      return pricePoints(filterPointsByRange(a as PricePoint[], range));
    case "refresh":
      try {
        return needsHistoryRefresh(points, range);
      } catch {
        return { error: "range" };
      }
    case "changed":
      return countChangedPointPrices(points, b as RawPricePoint[]);
    case "number":
      return optional(priceNumber(a)) ?? null;
    case "valid":
      return isValidPrice(a);
    case "dateOnly":
      try {
        return __toDateOnly(Number(a)) ?? null;
      } catch {
        return { error: "range" };
      }
    case "noon":
      return numberText(dateOnlyToTimestampMs(a as string));
    case "yahooSymbol":
      return resolveYahooSymbol(a as Partial<InvestmentRow>);
    case "customHistory":
      return resolveCustomHistoryConfig(a as Partial<InvestmentRow>);
    case "kinesis":
      return resolveKinesisConfig(a as Partial<InvestmentRow>);
    case "customPoints":
      return pricePoints(parseCustomHistoryPoints(a, b as CustomHistoryConfig));
    case "spikes":
      return pricePoints(sanitizeKinesisIsolatedSpikes(a as PricePoint[]));
    case "trendline":
      return pricePoints(_parseKinesisTrendlinePoints(a));
    case "priceAt":
      return getHistoricalPriceAt(a as PricePoint[], Number(b)) ?? null;
    case "binance":
      return await withFetchAnswer(a, () => PROVIDERS.binance(b as string[]));
    case "yahoo": {
      const client = await getYahooClient();
      const charts = (c ?? {}) as Record<string, unknown>;
      const real = { quote: client.quote, chart: client.chart };
      Object.assign(client, {
        quote: () => Promise.resolve(a),
        chart: (symbol: string) =>
          Object.hasOwn(charts, symbol)
            ? Promise.resolve(charts[symbol])
            : Promise.reject(new Error("no chart")),
      });
      try {
        return await PROVIDERS.yahoo(b as string[]);
      } finally {
        Object.assign(client, real);
      }
    }
    case "kinesisLive":
      return await withFetchAnswer(b, () =>
        PROVIDERS.kinesis([a as InvestmentRow]),
      );
    default:
      throw new Error(`unknown price operation: ${String(name)}`);
  }
}

type LedgerRows = [number, string, string][];

/** A temporary directory for one call, removed afterwards. */
async function withScratch<T>(
  run: (directory: string) => Promise<T>,
): Promise<T> {
  const directory = fs.mkdtempSync(path.join(os.tmpdir(), "vision-parity-"));
  try {
    return await run(directory);
  } finally {
    fs.rmSync(directory, { recursive: true, force: true });
  }
}

/** Writes the migration files of a call; `null` stands for a missing directory. */
function migrationDirectory(
  root: string,
  files: Record<string, string> | null,
): string {
  const directory = path.join(root, "migrations");
  if (files === null) return directory;
  fs.mkdirSync(directory);
  for (const [name, text] of Object.entries(files))
    fs.writeFileSync(path.join(directory, name), text);
  return directory;
}

/** An in-memory database with the given ledger (`null`: no ledger table) and tables. */
function ledgerDatabase(
  ledger: LedgerRows | null,
  hasObjects: boolean,
): DatabaseSync {
  const db = new DatabaseSync(":memory:");
  if (hasObjects) db.exec("CREATE TABLE parity_existing (x)");
  if (ledger !== null) {
    db.exec(
      `CREATE TABLE ${LEDGER_TABLE} (version INTEGER PRIMARY KEY, name TEXT NOT NULL, sha256 TEXT NOT NULL, applied_at TEXT NOT NULL)`,
    );
    const insert = db.prepare(
      `INSERT INTO ${LEDGER_TABLE} VALUES (?, ?, ?, '2026-01-01T00:00:00.000Z')`,
    );
    for (const row of ledger) insert.run(...row);
  }
  return db;
}

/** Like `atInstant`, holding the pinned clock until an async `run` settles. */
async function atInstantAsync<T>(
  epochMs: number,
  run: () => Promise<T>,
): Promise<T> {
  const RealDate = Date;
  globalThis.Date = new Proxy(RealDate, {
    construct: (target, args: unknown[]) =>
      Reflect.construct(target, args.length === 0 ? [epochMs] : args) as Date,
  });
  try {
    return await run();
  } finally {
    globalThis.Date = RealDate;
  }
}

/** Runs `run` with `new Date()` answering one instant. */
function atInstant<T>(epochMs: number, run: () => T): T {
  const RealDate = Date;
  globalThis.Date = new Proxy(RealDate, {
    construct: (target, args: unknown[]) =>
      Reflect.construct(target, args.length === 0 ? [epochMs] : args) as Date,
  });
  try {
    return run();
  } finally {
    globalThis.Date = RealDate;
  }
}

/** The shared print CSS inside a report document; a recorded document names it instead. */
function reportBaseCss(html: string, theme: ThemeTokens): string {
  const start = `<style>\n${buildThemeCss(theme)}\n`;
  return html.slice(
    html.indexOf(start) + start.length,
    html.indexOf("\n  </style>"),
  );
}

/**
 * One call of the report renderers (`services/reports`) on given data: a report body, a
 * whole document (with the shared CSS written as `<base-css>`), or the shared CSS itself.
 * `nowMs` is the instant the clock reads. A thrown error is recorded as `{ error }`.
 */
export function evaluateReports(op: unknown[]): unknown {
  const [name, ...args] = op;
  try {
    switch (name) {
      case "body":
        return atInstant(args[4] as number, () =>
          renderReportSections(
            args[0] as GenerateReportOpts["type"],
            args[1] as string[],
            args[2],
            args[3] as SectionContext,
          ),
        );
      case "document": {
        const options = args[0] as Parameters<typeof assembleReportDocument>[0];
        const document = atInstant(args[2] as number, () =>
          assembleReportDocument(options, args[1] as string),
        );
        return {
          ...document,
          html: document.html.replace(
            reportBaseCss(document.html, options.theme),
            () => "<base-css>",
          ),
        };
      }
      case "baseCss": {
        const theme: ThemeTokens = {};
        const document = assembleReportDocument(
          {
            type: "financial",
            currency: "EUR",
            period: { kind: "ytd" },
            theme,
            generatedAt: "2026-01-01T12:00:00.000Z",
            pricesAsOf: null,
          },
          "",
        );
        return reportBaseCss(document.html, theme);
      }
      default:
        throw new Error(`Unknown report operation: ${String(name)}`);
    }
  } catch (error) {
    return { error: error instanceof Error ? error.message : String(error) };
  }
}

/**
 * One call of the migration runner's rules (`database/migrate.ts`) or of the boolean input
 * of `sqlite/values.ts`. A thrown error is recorded as `{ error }`, with the temporary
 * directory written as `<dir>`.
 */
export async function evaluateMigrations(op: unknown[]): Promise<unknown> {
  const [name, ...args] = op;
  return withScratch(async (root) => {
    const failure = (error: unknown): { error: string } => ({
      error: (error instanceof Error ? error.message : String(error))
        .split(root)
        .join("<dir>"),
    });
    try {
      switch (name) {
        case "load":
          return {
            migrations: loadMigrations(
              migrationDirectory(
                root,
                args[0] as Record<string, string> | null,
              ),
            ).map((m) => ({
              version: m.version,
              name: m.name,
              sha256: m.sha256,
              down: m.downSql ?? null,
            })),
          };
        case "plan": {
          const [files, ledger, hasObjects] = args as [
            Record<string, string>,
            LedgerRows | null,
            boolean,
          ];
          const db = ledgerDatabase(ledger, hasObjects);
          try {
            return {
              pending: planMigrations(
                db,
                loadMigrations(migrationDirectory(root, files)),
              ).map((m) => m.name),
            };
          } finally {
            db.close();
          }
        }
        case "run": {
          const [files, ledger, hasObjects, target, skipBackup, onDisk] =
            args as [
              Record<string, string>,
              LedgerRows | null,
              boolean,
              number | null,
              boolean,
              boolean,
            ];
          const db = ledgerDatabase(ledger, hasObjects);
          try {
            const result = migrateConnection(
              db,
              onDisk ? path.join(root, "vision.sqlite3") : ":memory:",
              {
                dir: migrationDirectory(root, files),
                skipBackup,
                backupDir: path.join(root, "copies"),
                ...(target === null ? {} : { targetVersion: target }),
              },
            );
            return {
              revision: result.revision ?? null,
              applied: result.applied,
              backup: result.backupFile !== undefined,
            };
          } finally {
            db.close();
          }
        }
        case "revert": {
          const [files, applied] = args as [Record<string, string>, number];
          const dir = migrationDirectory(root, files);
          const file = path.join(root, "vision.sqlite3");
          await runMigrations(file, {
            dir,
            skipBackup: true,
            targetVersion: applied,
          });
          return {
            revision: (await revertLatestMigration(file, { dir })) ?? null,
          };
        }
        case "violations": {
          // The rows SQLite reports for the SQL, and the refusal of a run that leaves them.
          const sql = String(args[0]);
          const probe = new DatabaseSync(":memory:", {
            enableForeignKeyConstraints: false,
          });
          const db = new DatabaseSync(":memory:");
          try {
            probe.exec(sql);
            const rows = (
              probe.prepare("PRAGMA foreign_key_check").all() as {
                table: string;
                rowid: number | null;
                parent: string;
              }[]
            ).map((r) => [r.table, r.rowid, r.parent]);
            let message: string | null = null;
            try {
              migrateConnection(db, ":memory:", {
                dir: migrationDirectory(root, { "0001_parity.sql": sql }),
              });
            } catch (error) {
              message = failure(error).error;
            }
            return { rows, message };
          } finally {
            probe.close();
            db.close();
          }
        }
        case "backup": {
          const [relative, from, to, epochMs] = args as [
            string,
            number,
            number,
            number,
          ];
          const db = new DatabaseSync(":memory:");
          try {
            const target = atInstant(epochMs, () =>
              writePreMigrationBackup(db, path.join(root, relative), from, to),
            );
            return {
              name: path.basename(target),
              directory: path.dirname(target).split(root).join("<dir>"),
            };
          } finally {
            db.close();
          }
        }
        case "prune": {
          const copies = args[0] as [string, number][];
          const directory = path.join(root, "copies");
          fs.mkdirSync(directory);
          for (const [file, modifiedMs] of copies) {
            fs.writeFileSync(path.join(directory, file), "");
            fs.utimesSync(
              path.join(directory, file),
              modifiedMs / 1000,
              modifiedMs / 1000,
            );
          }
          const db = new DatabaseSync(":memory:");
          try {
            const written = path.basename(
              writePreMigrationBackup(
                db,
                path.join(root, "vision.sqlite3"),
                1,
                2,
                directory,
              ),
            );
            return fs
              .readdirSync(directory)
              .filter((file) => file !== written)
              .sort();
          } finally {
            db.close();
          }
        }
        case "fingerprint": {
          const rows = (
            args[0] as [string, string, string, string | null][]
          ).map(([type, objectName, table, sql]) => ({
            type,
            name: objectName,
            tbl_name: table,
            sql,
          }));
          // The function reads four columns of every row; the rows stand in for the query.
          const db = {
            prepare: () => ({ all: () => rows }),
          } as unknown as DatabaseSync;
          return schemaFingerprint(db);
        }
        case "boolean":
          return { value: booleanInput(args[0]) };
        default:
          throw new Error(`unknown migration operation: ${String(name)}`);
      }
    } catch (error) {
      return failure(error);
    }
  });
}

/**
 * One operation of the planned-payment helpers (`lib/calculations/recurrence.ts` and
 * `lib/plannedMatching.ts`): the pattern grammar, its steppers, the horizon expansion,
 * the monthly occurrence factor and the match tolerance. `r` holds the answer, or the
 * message the helper threw.
 */
function evaluatePlanned(op: readonly unknown[]): unknown {
  const [name, ...args] = op;
  const pattern = (index: number): string | null => {
    const value = args[index];
    if (typeof value === "string") return value;
    return null;
  };
  try {
    switch (name) {
      case "step": {
        const step = __parseRecurrenceStep(args[0]);
        return step === undefined
          ? null
          : { unit: step.unit, amount: step.amount };
      }
      case "valid":
        return isValidPattern(args[0]);
      case "next":
        return nextOccurrenceYmd(String(args[0]), pattern(1)) ?? null;
      case "fastForward":
        return fastForwardYmd(String(args[0]), pattern(1), String(args[2]));
      case "factor": {
        const factor = monthlyOccurrenceFactor(pattern(0));
        return factor === undefined ? null : factor.toFixed();
      }
      case "expand":
        return expandOccurrences(
          {
            planned_date: String(args[0]),
            is_recurring: args[1] === true,
            recurrence_pattern: typeof args[2] === "string" ? args[2] : null,
          },
          String(args[3]),
          { maxOccurrences: Number(args[4]) },
        );
      case "match":
        return matchesTolerance(
          args[0] as Parameters<typeof matchesTolerance>[0],
          args[1] as Parameters<typeof matchesTolerance>[1],
        );
      default:
        throw new Error(`unknown planned operation: ${String(name)}`);
    }
  } catch (error) {
    return error instanceof Error ? error.message : String(error);
  }
}

/** A row of the portfolio corpus as Bun keeps it: JSON fields only. */
type PortfolioRow = Record<string, unknown>;

const portfolioOptions = (
  opts: PortfolioRow,
): InvestmentSummaryCoreOptions => ({
  costBasisMethod: opts.costBasisMethod as never,
  todayYmd: (opts.todayYmd ?? "") as string,
  fxMultiplierNow: opts.fxMultiplierNow as never,
});

/** A Decimal field that travels as decimal text becomes a Decimal again. */
const portfolioLegDecimal = (
  value: unknown,
): ReturnType<typeof toDecimal> | undefined =>
  value === undefined ? undefined : toDecimal(value as string | number);

/** The Decimal fields that travel as decimal text become Decimals again. */
function portfolioLegs(rows: PortfolioRow[]): CostBasisTxnLike[] {
  return rows.map(
    (row): CostBasisTxnLike =>
      ({
        ...row,
        transferredBasis: portfolioLegDecimal(row.transferredBasis),
        transferredBasisConv: portfolioLegDecimal(row.transferredBasisConv),
        assetFeeBasis: portfolioLegDecimal(row.assetFeeBasis),
        assetFeeBasisConv: portfolioLegDecimal(row.assetFeeBasisConv),
      }) as CostBasisTxnLike,
  );
}

const portfolioDecimalText = (value: ReturnType<typeof toDecimal>): string =>
  value.toFixed();

/** A lot the custody projection moved, as the Swift test re-reads it. */
function portfolioLotWire(lot: CustodyLot): Record<string, unknown> {
  return {
    units: portfolioDecimalText(lot.units),
    costBasis: portfolioDecimalText(lot.costBasis),
    costBasisConv: portfolioDecimalText(lot.costBasisConv),
    acquiredDate: lot.acquiredDate,
    acquisitionId: Number(lot.acquisitionId),
    acquisitionType: lot.acquisitionType ?? null,
    sourceRecordHash: lot.sourceRecordHash ?? null,
    currency: lot.currency ?? null,
    fxResolved: lot.fxResolved,
  };
}

/** A projected partition row, as the Swift test re-reads it. */
function portfolioLegWire(row: ProjectedCustodyTxn): Record<string, unknown> {
  const lots =
    row.transferredLots === undefined
      ? null
      : row.transferredLots.map(portfolioLotWire);
  const consumedLots =
    row.consumedLots === undefined
      ? null
      : row.consumedLots.map(portfolioLotWire);
  return {
    type: row.type,
    date: row.date,
    id: row.id ?? null,
    accountId:
      row.account_id === undefined || row.account_id === null
        ? null
        : Number(row.account_id),
    units: portfolioDecimalText(toDecimal(row.units)),
    amount: portfolioDecimalText(toDecimal(row.amount)),
    fees: portfolioDecimalText(toDecimal(row.fees)),
    taxes: portfolioDecimalText(toDecimal(row.taxes)),
    transferredBasis:
      row.transferredBasis === undefined
        ? null
        : portfolioDecimalText(row.transferredBasis),
    transferredBasisConv:
      row.transferredBasisConv === undefined
        ? null
        : portfolioDecimalText(row.transferredBasisConv),
    assetFeeBasis:
      row.assetFeeBasis === undefined
        ? null
        : portfolioDecimalText(row.assetFeeBasis),
    assetFeeBasisConv:
      row.assetFeeBasisConv === undefined
        ? null
        : portfolioDecimalText(row.assetFeeBasisConv),
    transferredLots: lots,
    consumedLots,
  };
}

/** One summary core, as the Swift test re-reads it. */
function portfolioCoreWire(
  core: InvestmentSummaryCore,
): Record<string, unknown> {
  const d = (value: ReturnType<typeof toDecimal>) =>
    portfolioDecimalText(value);
  return {
    totalUnits: d(core.totalUnits),
    avgCostBasis: d(core.avgCostBasis),
    totalInvested: d(core.totalInvested),
    totalBuyCost: d(core.totalBuyCost),
    totalSellProceeds: d(core.totalSellProceeds),
    currentValue: d(core.currentValue),
    realizedGain: d(core.realizedGain),
    unrealizedGain: d(core.unrealizedGain),
    totalGain: d(core.totalGain),
    gainLoss: d(core.gainLoss),
    gainLossPercent: d(core.gainLossPercent),
    totalFees: d(core.totalFees),
    totalTaxes: d(core.totalTaxes),
    feeTxnAmount: d(core.feeTxnAmount),
    taxTxnAmount: d(core.taxTxnAmount),
    totalDividends: d(core.totalDividends),
    totalInKindIncome: d(core.totalInKindIncome),
    totalInterestPaid: d(core.totalInterestPaid),
    totalRent: d(core.totalRent),
    totalAppreciation: d(core.totalAppreciation),
    totalIncome: d(core.totalIncome),
    accruedInterest: d(core.accruedInterest),
    projectedAnnualInterest: d(core.projectedAnnualInterest),
    oversold: core.oversold,
    converted: {
      currentValue: d(core.converted.currentValue),
      totalInvested: d(core.converted.totalInvested),
      totalBuyCost: d(core.converted.totalBuyCost),
      totalSellProceeds: d(core.converted.totalSellProceeds),
      avgCostBasis: d(core.converted.avgCostBasis),
      realizedGain: d(core.converted.realizedGain),
      unrealizedGain: d(core.converted.unrealizedGain),
      totalGain: d(core.converted.totalGain),
      gainLoss: d(core.converted.gainLoss),
      gainLossPercent: d(core.converted.gainLossPercent),
      assetGain: d(core.converted.assetGain),
      fxGain: d(core.converted.fxGain),
      totalFees: d(core.converted.totalFees),
      totalTaxes: d(core.converted.totalTaxes),
      totalDividends: d(core.converted.totalDividends),
      totalInKindIncome: d(core.converted.totalInKindIncome),
      totalIncome: d(core.converted.totalIncome),
    },
  };
}

/**
 * One operation of the portfolio summary core
 * (packages/shared-utils/src/portfolio.ts), with the Decimals the core
 * returns recorded as decimal text; the message the core threw, or `null` when
 * the op is unknown.
 */
export function evaluatePortfolioCore(op: readonly unknown[]): unknown {
  try {
    const [name, ...args] = op;
    // JSON.stringify turns an absent array item into null; only a real value is an argument.
    const arg = (index: number): unknown => args[index] ?? undefined;
    const method = (index: number): CostBasisMethod | undefined => {
      const value = arg(index);
      return value === undefined
        ? undefined
        : (value as string as CostBasisMethod);
    };
    switch (name) {
      case "daysBetween":
        return daysBetweenYmd(String(args[0]), String(args[1]));
      case "projected":
        return projectedAnnualInterest(Number(args[0]), Number(args[1]));
      case "accrued":
        return calculateAccruedInterest(
          args[0] as never,
          Number(args[1]),
          Number(args[2]),
          String(args[3]),
        );
      case "costBasis": {
        const tsxns = portfolioLegs(args[0] as PortfolioRow[]);
        const result = calculateCostBasisByMethod(
          tsxns,
          method(1),
          arg(2) === undefined ? {} : { defaultFxMultiplier: args[2] as never },
        );
        return { ...result, _oversold: result._oversold ?? false };
      }
      case "summary":
        return portfolioCoreWire(
          buildInvestmentSummaryCore(
            args[0] as InvestmentLike,
            portfolioLegs(args[1] as PortfolioRow[]),
            portfolioOptions(args[2] as PortfolioRow),
          ),
        );
      case "summaryPartitioned": {
        const result: PartitionedInvestmentSummaryCore =
          buildInvestmentSummaryCorePartitioned(
            args[0] as InvestmentLike,
            args[1] as never,
            portfolioOptions(args[2] as PortfolioRow),
          );
        return {
          core: portfolioCoreWire(result.core),
          partitions: result.partitions.map((partition) => ({
            accountId: partition.accountId,
            contributionKind: partition.contributionKind,
            core: portfolioCoreWire(partition.core),
          })),
          fullyAssigned: result.fullyAssigned,
        };
      }
      case "partition": {
        const streams = partitionTxnsByAccount(
          args[0] as never,
          method(1),
          arg(2) === undefined ? {} : { defaultFxMultiplier: args[2] as never },
        );
        return [...streams.entries()].map(([key, rows]) => [
          key,
          rows.map(portfolioLegWire),
        ]);
      }
      case "custody": {
        const rows = portfolioLegs(args[0] as PortfolioRow[]);
        const streams = projectAssetTransferPartitions(
          rows,
          method(1),
          arg(2) === undefined ? {} : { defaultFxMultiplier: args[2] as never },
        );
        return [...streams.entries()].map(([key, streamRows]) => [
          key,
          streamRows.map(portfolioLegWire),
        ]);
      }
      case "oversell": {
        const deficits = partitionOversellDeficits(args[0] as never);
        return Object.fromEntries([...deficits.entries()]);
      }
      default:
        return null;
    }
  } catch (error) {
    return error instanceof Error ? error.message : String(error);
  }
}

/**
 * One operation of the cross-workspace pure helpers (ADR-098): the deployable-cash
 * floor/clamp and the shortfall-proportional deployment of
 * `services/crossWorkspaceAnalytics.ts`, the end-of-day projection of
 * `services/commitmentAwareCash.ts`, and the sleeve folding, weight normalization
 * and canonical model portfolios of `services/portfolio/allocationAnalytics.ts`.
 * A thrown `RangeError` is recorded as its message.
 */
function evaluateCrossWorkspace(op: readonly unknown[]): unknown {
  const [name, ...args] = op;
  const number = (index: number) => Number(args[index]);
  const weights = (index: number) =>
    Object.fromEntries(
      Object.entries(args[index] as Record<string, unknown>).map(([k, v]) => [
        k,
        Number(v),
      ]),
    );
  try {
    switch (name) {
      case "deployableCash":
        return resolveDeployableCash({
          availableCash: number(0),
          cap: args.length > 1 ? (args[1] as number | null) : undefined,
        });
      case "deployment":
        return rebalanceDeployment({
          actualValues: weights(0),
          targetWeights: weights(1),
          availableCash: number(2),
        });
      case "project":
        return projectCommitmentAwareCash({
          currentCash: number(0),
          reserveFloor: number(1),
          today: String(args[2]),
          horizonEnd: String(args[3]),
          occurrences: args[4] as Array<{ date: string; amount: number }>,
        });
      case "fold":
        return foldTargetSleeves(weights(0));
      case "normalize":
        return normalizeWeights(weights(0));
      case "model": {
        const name = String(args[0]);
        return Object.hasOwn(CLASSIC_PORTFOLIOS, name)
          ? CLASSIC_PORTFOLIOS[name as keyof typeof CLASSIC_PORTFOLIOS]
          : null;
      }
      case "precedes":
        return String(args[0]).localeCompare(String(args[1])) < 0;
      default:
        throw new Error(`unknown cross-workspace operation: ${String(name)}`);
    }
  } catch (error) {
    return error instanceof Error ? error.message : String(error);
  }
}

/**
 * One operation of the loan schedule generator
 * (`services/calculations/loanSchedule.ts`): `["loan", config]` answers the
 * installment table, or the message the generator threw.
 */
function evaluateLoan(op: readonly unknown[]): unknown {
  const [name, ...args] = op;
  if (name !== "loan")
    throw new Error(`unknown loan operation: ${String(name)}`);
  try {
    return generateLoanRepaymentSchedule(args[0] as Record<string, unknown>);
  } catch (error) {
    return error instanceof ValidationError ? error.message : String(error);
  }
}

/**
 * One operation of the deduction classifier (`services/tax/deductionClassifier.ts`):
 * `["classify", general, detail]` answers the deduction type or null.
 */
/**
 * One recorded call of the rate fetcher's historical half, answered by the real TypeScript
 * of `services/currency/rateFetcher.ts`. A `parseHistorical` line splits one ECB history
 * document into per-day rate tables, a `normalizeDate` line coerces a date input, an
 * `onOrBefore` line walks a by-date map looking back at most the given days, a `buildIndex`
 * line groups stored `exchange_rates` rows, and a `findOnOrBefore` line binary-searches a
 * built index. Maps travel as `[key, value]` arrays; a thrown message (the malformed-date
 * walk) is recorded as `{ error }`.
 */
export function evaluateRateHistory(op: unknown[]): unknown {
  const [name, ...args] = op;
  const failure = (error: unknown): { error: string } => ({
    error: error instanceof Error ? error.message : String(error),
  });
  if (name === "parseHistorical") {
    try {
      const byDate = parseEcbHistoricalXml(args[0] as string);
      return [...byDate.entries()].map(([date, rates]) => [
        date,
        Object.entries(rates),
      ]);
    } catch (error) {
      return failure(error);
    }
  }
  if (name === "normalizeDate") {
    return normalizeDateInput(args[0] as string | null) ?? null;
  }
  if (name === "onOrBefore") {
    const [entries, currency, date, lookback] = args as [
      [string, Record<string, number>][],
      string,
      string,
      number | null,
    ];
    const byDate = new Map<string, Record<string, number>>(
      entries.map(([date, rates]) => [date, rates]),
    );
    try {
      return (
        rateOnOrBeforeFromMap(byDate, currency, date, lookback ?? 7) ?? null
      );
    } catch (error) {
      return failure(error);
    }
  }
  if (name === "buildIndex") {
    try {
      const index = buildHistoricalRateIndex(
        (args[0] as Array<Record<string, unknown>>).map((row) => ({
          currency_code: row.currency_code as string,
          rate_date: row.rate_date,
          rate_to_eur: row.rate_to_eur as string,
        })) as Parameters<typeof buildHistoricalRateIndex>[0],
      );
      return [...index.entries()].map(([currency, points]) => [
        currency,
        points.map((point) => [point.date, point.rate]),
      ]);
    } catch (error) {
      return failure(error);
    }
  }
  if (name === "findOnOrBefore") {
    const [entries, currency, date] = args as [
      [string, [string, number][]][],
      string,
      string,
    ];
    const index = new Map(
      entries.map(([currency, points]) => [
        currency,
        points.map(([date, rate]) => ({ date, rate })),
      ]),
    );
    return findRateOnOrBeforeInIndex(index, currency, date) ?? null;
  }
  throw new Error(`unknown rate history operation: ${String(name)}`);
}

/**
 * One call of the warmup scheduler's decision core (`startup/warmupGates.ts`, extracted
 * from `startup/warmup.ts`): the per-investment live-config rule, the stored-price gate, the
 * launch split and the persist filter, and the policy gates of every scheduled tick.
 */
export function evaluateWarmup(op: unknown[]): unknown {
  const [name, ...args] = op;
  const row = (value: unknown): InvestmentRow =>
    value as Parameters<typeof hasLivePriceRefreshConfig>[0];
  const policy = (value: unknown): Parameters<typeof startupDataGates>[1] =>
    value as Parameters<typeof startupDataGates>[1];
  switch (name) {
    case "liveConfig":
      return hasLivePriceRefreshConfig(row(args[0]));
    case "storedPrice":
      return isValidStoredPrice(args[0]);
    case "split": {
      const split = splitStartupPriceRefresh((args[0] as unknown[]).map(row));
      return {
        immediate: split.immediate.map((investment) => investment.id),
        deferredKinesis: split.deferredKinesis.map(
          (investment) => investment.id,
        ),
      };
    }
    case "persist":
      return selectPersistedPrices(
        Object.fromEntries(
          (args[0] as [number, Record<string, unknown> | null][]).map(
            ([id, price]) => [id, price ?? undefined],
          ),
        ) as Parameters<typeof selectPersistedPrices>[0],
      );
    case "gates":
      return startupDataGates(args[0] === true, policy(args[1]));
    case "fxTick":
      return exchangeRateTickActions(args[0] === true, policy(args[1]));
    case "quoteTick":
      return quotesTickAction(args[0] === true, policy(args[1]));
    case "dispatch":
      return startupPriceDispatch(args[0] === true, policy(args[1]));
    case "dailyDue":
      return dailyPriceRefreshDue(policy(args[0]));
    case "gapsDue":
      return holdingGapBackfillDue(policy(args[0]));
  }
  throw new Error(`unknown warmup operation: ${String(name)}`);
}

/**
 * One run of the warmup orchestration (`runWarmupPlan` of `startup/warmupRun.ts`) over
 * scripted effects, a fake scheduler and the real `createDailyJob` over a fixture store,
 * answered with the semantic event trace the composition produced. The script fixes the
 * startup online/policy state, which effects fail, the transfer backfill's `skipped`, the
 * forecast/gap failure counts, the daily checkpoint, and the interval/timer ticks to fire
 * (each tick may override the online/policy state its calls see).
 */
export async function evaluateWarmupRun(script: unknown): Promise<unknown> {
  const given = script as {
    online: boolean;
    policy: WarmupPolicy;
    fail: string[];
    backfillSkipped?: boolean;
    forecastFailed?: number;
    gapsFailed?: number;
    checkpoint?: "fresh" | "stale" | "none" | "reject";
    ticks?: { which: string; online?: boolean; policy?: WarmupPolicy }[];
  };
  const chains = [
    "startup",
    "viewsPrepare",
    "viewsBackfill",
    "views",
    "prune",
    "rates",
    "inflation",
    "fx",
    "kinesis",
    "portfolio",
    "price",
    "dailyPrice",
    "quotes",
    "forecast",
    "gaps",
  ];
  const events = new Map<string, string[]>(chains.map((chain) => [chain, []]));
  const trace = (chain: string, text: string) => {
    const recorded = events.get(chain);
    if (recorded) {
      recorded.push(text);
    } else {
      events.set(chain, [text]);
    }
  };
  const failing = new Set(given.fail);
  const maybe = (name: string, run: () => Promise<unknown>) =>
    failing.has(name) ? Promise.reject(new Error(`fixture: ${name}`)) : run();

  // The scripted reachability/policy state a tick may override while it runs.
  const current = { online: given.online, policy: given.policy };

  const effects = {
    hydrateResearchKeys: () =>
      maybe("hydrate", () => Promise.resolve(3)) as Promise<number>,
    createMaterializedViews: () => maybe("mvCreate", () => Promise.resolve({})),
    ensureMaterializedViewIndexes: () =>
      maybe("mvIndex", () => Promise.resolve({})),
    backfillTransfersOnce: () =>
      maybe("backfillTransfers", () =>
        Promise.resolve({
          skipped: given.backfillSkipped === true ? true : undefined,
        }),
      ) as Promise<{ skipped?: boolean }>,
    refreshMaterializedViews: () =>
      maybe("mvRefresh", () => Promise.resolve({})),
    pruneOldImportBatches: () => maybe("prune", () => Promise.resolve({})),
    isInternetReachable: () => Promise.resolve(current.online),
    getNetworkPolicy: () => Promise.resolve(current.policy),
    warmExchangeRateCache: () => maybe("warmRates", () => Promise.resolve({})),
    clearExchangeRateCache: () => {
      trace("fx", "clear-exchange-rates");
    },
    warmInflationCache: () => maybe("warmInflation", () => Promise.resolve({})),
    clearInflationMemoryCache: () => {
      trace("fx", "clear-inflation");
    },
    backfillPortfolioHistoricalRates: () =>
      maybe("fxBackfill", () => Promise.resolve({})),
    sanitizePersistedKinesisHistory: () =>
      maybe("kinesis", () => Promise.resolve({})),
    computeAndStoreSnapshots: () =>
      maybe("snapshots", () => Promise.resolve({})),
    warmInfoCaches: () => maybe("infoCaches", () => Promise.resolve({})),
    backfillHistoricalAssetQuotes: () =>
      maybe("priceBackfill", () => Promise.resolve({})),
    refreshInvestmentPricesOnStartup: () =>
      maybe("priceRefresh", () => Promise.resolve({})),
    refreshActiveHoldingQuotes: () =>
      maybe("quotesRefresh", () => Promise.resolve({})),
    backfillHoldingGaps: () =>
      maybe("gaps", () =>
        Promise.resolve({ failed: given.gapsFailed ?? 0 }),
      ) as Promise<{ failed: number }>,
    refreshCashflowForecastMc: () =>
      maybe("forecast", () =>
        Promise.resolve({ failed: given.forecastFailed ?? 0 }),
      ) as Promise<{ failed: number }>,
  };

  const timers = new Map<string, { ms: number; fire: () => void }>();
  const scheduler = {
    interval: (name: string, ms: number, tick: () => void) => {
      trace("startup", `interval:${name}=${ms}`);
      timers.set(name, { ms, fire: tick });
      return {};
    },
    timeout: (name: string, ms: number, run: () => void) => {
      trace("startup", `scheduled:${name}=${ms}`);
      timers.set(name, { ms, fire: run });
      return {};
    },
  };

  // The real daily job over a fixture store, so the checkpoint semantics stay in the trace.
  const jobChain = (key: string) =>
    key.endsWith("price_refresh")
      ? "dailyPrice"
      : key.endsWith("cashflow_forecast")
        ? "forecast"
        : "gaps";
  const store = {
    get: (key: string) => {
      trace(jobChain(key), `daily:get:${key}`);
      if (given.checkpoint === "reject")
        return Promise.reject(new Error("fixture: checkpoint"));
      if (given.checkpoint === "fresh") return Promise.resolve(863_000_000);
      if (given.checkpoint === "stale") return Promise.resolve(0);
      return Promise.resolve(undefined);
    },
    set: (key: string, _at: number) => {
      trace(jobChain(key), `daily:set:${key}`);
      return Promise.resolve();
    },
  };
  const dailyJobs = {
    priceRefresh: (run: () => Promise<boolean>) =>
      createDailyJob("price_refresh", run, { store, now: () => 864_000_000 }),
    cashflowForecast: (run: () => Promise<boolean>) =>
      createDailyJob("cashflow_forecast", run, {
        store,
        now: () => 864_000_000,
      }),
    holdingGaps: (run: () => Promise<boolean>) =>
      createDailyJob("holding_gaps", run, { store, now: () => 864_000_000 }),
  };

  const drain = async () => {
    for (let i = 0; i < 8; i += 1)
      await new Promise((resolve) => setTimeout(resolve, 0));
  };

  const handle = await runWarmupPlan({
    warmupStatus: {},
    effects,
    scheduler,
    dailyJobs,
    trace,
  });
  await Promise.all([
    handle.settle.materializedViewsReady,
    handle.settle.portfolioWarm,
    handle.settle.exchangeRateWarm,
    handle.settle.fxBackfill,
  ]);
  await drain();

  for (const tick of given.ticks ?? []) {
    const savedOnline = current.online;
    const savedPolicy = current.policy;
    if (tick.online !== undefined) current.online = tick.online;
    if (tick.policy !== undefined) current.policy = tick.policy;
    const timer = timers.get(tick.which);
    if (timer) {
      timer.fire();
      await drain();
    }
    current.online = savedOnline;
    current.policy = savedPolicy;
  }

  return Object.fromEntries(
    chains.map((chain) => [chain, events.get(chain) ?? []]),
  );
}
/**
 * One recorded run of the startup import-batch retention sweep, answered by the real
 * `pruneOldImportBatches` over a scratch copy of the migrated schema. The op names the
 * epoch-ms instant the sweep runs at; the seed statements are executed with the foreign
 * keys off (as the Swift test's harness seeds), the sweep runs through the backend's own
 * connection pointed at the scratch file, and the answer is the surviving batch rows of
 * both tables, by id.
 */
/**
 * A Kysely executor over a scratch SQLite file, the `db` singleton's shape with the
 * connection bound to the file instead of the global one (the sweep's only dependency
 * on the singleton; `pruneOldImportBatches` takes it as its executor).
 */
function scratchExecutor(file: string): typeof db {
  const sqlite = openDatabase(file);
  // Statements decode their columns exactly as the backend's connection layer does
  // (the row contracts read the driver shapes, dates and NUMERIC text included).
  const prepared = new Map<
    string,
    {
      stmt: ReturnType<DatabaseSync["prepare"]>;
      plan: ReturnType<typeof planColumn>[] | null;
    }
  >();
  const prepareLike = (text: string) => {
    let cached = prepared.get(text);
    if (cached) return cached;
    const stmt = sqlite.prepare(text);
    const columns = stmt.columns();
    stmt.setReturnArrays(true);
    let plan = columns.length > 0 ? columns.map((column) => planColumn(column.name, column.type)) : null;
    if (plan?.some((column) => readsBigint(column.read))) {
      stmt.setReadBigInts(true);
      plan = plan.map((column) => ({ ...column, read: withBigIntInput(column.read) }));
    }
    cached = { stmt, plan };
    prepared.set(text, cached);
    return cached;
  };
  const connection = {
    executeQuery(compiled: {
      sql: string;
      parameters: readonly SQLInputValue[];
      query: { kind: string };
    }): Promise<{ rows: unknown[]; numAffectedRows?: bigint }> {
      const { stmt, plan } = prepareLike(compiled.sql);
      // The connection layer's binding: booleans as 0/1, numbers as REAL, dates
      // as canonical text. (The inflation upsert binds a boolean `is_latest`.)
      const bound = toSqlParams([...compiled.parameters]);
      // Rows whenever the statement has result columns, as the connection layer decides
      // (a raw `sql` read such as hasFxNeutralColumn's pragma is not a SelectQueryNode).
      if (plan) {
        const raw = stmt.all(...bound) as unknown as unknown[][];
        const rows = raw.map((values) => {
          const row: Record<string, unknown> = {};
          for (let c = 0; c < plan.length; c += 1) {
            const column = plan[c] as { key: string; read: (value: unknown) => unknown };
            row[column.key] = column.read(values[c]);
          }
          return row;
        });
        return Promise.resolve({ rows });
      }
      const info = stmt.run(...bound);
      return Promise.resolve({
        rows: [],
        numAffectedRows: BigInt(info.changes),
      });
    },
    streamQuery(): AsyncIterableIterator<{ rows: unknown[] }> {
      throw new Error("Streaming is not supported; use a paged query");
    },
  };
  const driver = {
    init: () => Promise.resolve(),
    acquireConnection: () => Promise.resolve(connection),
    beginTransaction: () => {
      sqlite.exec("BEGIN");
      return Promise.resolve();
    },
    commitTransaction: () => {
      sqlite.exec("COMMIT");
      return Promise.resolve();
    },
    rollbackTransaction: () => {
      sqlite.exec("ROLLBACK");
      return Promise.resolve();
    },
    releaseConnection: () => Promise.resolve(),
    destroy: () => Promise.resolve(),
  };
  return new KyselyConstructor({
    dialect: {
      createAdapter: () => new SqliteAdapter(),
      createDriver: () => driver,
      createIntrospector: (kysely: unknown) => new SqliteIntrospector(kysely),
      createQueryCompiler: () => new SqliteQueryCompiler(),
    },
    // The same write plugin the `db` singleton runs: a value bound to a
    // DECIMAL_TEXT column arrives as canonical text (the inflation upsert
    // binds plain numbers, which the CHECK constraints refuse as they are).
    plugins: [new VisionWritePlugin()],
  }) as typeof db;
}

/**
 * A `QueryRunner` over one scratch SQLite handle: the same statement decode the
 * connection layer applies (planColumn, array mode, bigint readers), so the row
 * contracts read the driver shapes.
 */
function scratchQueryRunner(sqlite: ReturnType<typeof openDatabase>): QueryRunner {
  const prepared = new Map<
    string,
    {
      stmt: ReturnType<typeof sqlite.prepare>;
      plan: ReturnType<typeof planColumn>[] | null;
    }
  >();
  const prepareLike = (text: string) => {
    let cached = prepared.get(text);
    if (cached) return cached;
    const stmt = sqlite.prepare(text);
    const columns = stmt.columns();
    stmt.setReturnArrays(true);
    let plan = columns.length > 0 ? columns.map((column) => planColumn(column.name, column.type)) : null;
    if (plan?.some((column) => readsBigint(column.read))) {
      stmt.setReadBigInts(true);
      plan = plan.map((column) => ({ ...column, read: withBigIntInput(column.read) }));
    }
    cached = { stmt, plan };
    prepared.set(text, cached);
    return cached;
  };
  return {
    query: (text, params) => {
      const { stmt, plan } = prepareLike(text);
      const bound = toSqlParams(params ?? []);
      if (plan) {
        const raw = stmt.all(...bound) as unknown as unknown[][];
        const rows = raw.map((values) => {
          const row: Record<string, unknown> = {};
          for (let c = 0; c < plan.length; c += 1) {
            const column = plan[c] as { key: string; read: (value: unknown) => unknown };
            row[column.key] = column.read(values[c]);
          }
          return row;
        });
        return Promise.resolve({ rows, rowCount: rows.length });
      }
      const info = stmt.run(...bound);
      return Promise.resolve({ rows: [], rowCount: Number(info.changes) });
    },
  };
}

/**
 * One run of the Kinesis history sanitize sweep (`sanitizePersistedKinesisHistory`) over a
 * scratch copy of the migrated schema, answered with the sweep's counts and the persisted
 * series after it (the points the detector moved, written back with their source).
 */
export async function evaluateKinesisSanitize(op: unknown[]): Promise<unknown> {
  const [name, seed] = op as [string, string[]];
  if (name !== "sanitize")
    throw new Error(`unknown kinesis sanitize operation: ${name}`);
  return withScratch(async (root) => {
    const file = path.join(root, "vision.sqlite3");
    await runMigrations(file, {
      dir: repoPath("db/migrations"),
      skipBackup: true,
    });
    const seedConnection = openDatabase(file);
    try {
      seedConnection.exec("PRAGMA foreign_keys = OFF");
      for (const statement of seed) seedConnection.exec(statement);
    } finally {
      seedConnection.close();
    }
    const counts = await sanitizePersistedKinesisHistory(scratchExecutor(file));
    const connection = openDatabase(file);
    try {
      const rows = connection
        .prepare(
          "SELECT investment_id, price_date, close_price, source FROM asset_price_history \
           ORDER BY investment_id, price_date, id",
        )
        .all()
        .map((row) => {
          const typed = row as {
            investment_id: number;
            price_date: string;
            close_price: string | number;
            source: string;
          };
          return [
            typed.investment_id,
            typed.price_date,
            typed.close_price,
            typed.source,
          ];
        });
      return { counts, rows };
    } finally {
      connection.close();
    }
  });
}

export async function evaluateImportPrune(op: unknown[]): Promise<unknown> {
  const [name, baseMs, seed] = op as [string, number, string[]];
  if (name !== "prune")
    throw new Error(`unknown import prune operation: ${name}`);
  return withScratch(async (root) => {
    const file = path.join(root, "vision.sqlite3");
    await runMigrations(file, {
      dir: repoPath("db/migrations"),
      skipBackup: true,
    });
    const seedConnection = openDatabase(file);
    try {
      seedConnection.exec("PRAGMA foreign_keys = OFF");
      for (const statement of seed) seedConnection.exec(statement);
    } finally {
      seedConnection.close();
    }
    await atInstantAsync(baseMs, () =>
      pruneOldImportBatches(scratchExecutor(file)),
    );
    const read = (table: string) => {
      const connection = openDatabase(file);
      try {
        return connection
          .prepare(`SELECT id, status FROM ${table} ORDER BY id`)
          .all()
          .map((row) => [
            (row as { id: number }).id,
            (row as { status: string }).status,
          ]);
      } finally {
        connection.close();
      }
    };
    return {
      import_batches: read("import_batches"),
      portfolio_import_batches: read("portfolio_import_batches"),
    };
  });
}

/**
 * One recorded call of the inflation parsing rules, answered by the real TypeScript of
 * `services/belgianInflationService.ts`. A `month` line normalises any month-like input, a
 * `dbMonth` line renders the database month key of a stored value, a `statbelMonth` line
 * parses Statbel's "January 2024" strings, a `truthy` line answers the loose flag rule, a
 * `normalize`/`statbel`/`eurostat` line normalises one provider payload, and a `filter` line
 * applies the start/end month range.
 */
export function evaluateInflation(op: unknown[]): unknown {
  const [name, ...args] = op;
  switch (name) {
    case "month":
      return normalizeMonthInput(args[0]) ?? null;
    case "dbMonth":
      // A JSON corpus cannot hold the pg driver's Date, only text and epoch numbers.
      return monthKeyFromDatabaseValue(args[0] as Date | string | null) ?? null;
    case "statbelMonth":
      return parseStatbelMonthString(args[0]) ?? null;
    case "truthy":
      return isTruthy(args[0]);
    case "normalize":
      return normalizeRatesFromPayload(args[0]);
    case "statbel":
      return normalizeRatesFromStatbelPayload(args[0]);
    case "eurostat":
      return normalizeRatesFromEurostatIndexPayload(args[0]);
    case "filter": {
      const [rates, start, end] = args as [
        { month: string; monthly_rate: number }[],
        string | null,
        string | null,
      ];
      return filterRates(rates, start ?? undefined, end ?? undefined);
    }
  }
  throw new Error(`unknown inflation operation: ${String(name)}`);
}

/**
 * One scripted scenario of the Belgian inflation orchestration (`getInflationRates` and
 * `warmInflationCache` of `services/belgianInflationService.ts`) over a scratch copy of the
 * migrated schema. The fetch script maps each provider URL to a status/body pair, to a
 * `"fail"` transport error, or to a one-shot `{ hold }` whose answer releases after every
 * call ran (pinning the background refresh's single flight). Each call fixes the clock the
 * memory-cache freshness rule reads and may switch the network policy (`"off"` and
 * `"offline"` install the real guard with that policy). The answer is each call's
 * `{ source, rates }`, the provider-health events in order, the fetch log (one entry per
 * attempt, so the retries and the candidate-URL order read off it), and the persisted
 * `belgian_inflation_rates` rows after the background refresh settled.
 */
export async function evaluateInflationRates(op: unknown[]): Promise<unknown> {
  const [name, seed, givenFetches, givenCalls] = op as [
    string,
    string[],
    Record<string, unknown>,
    unknown[],
  ];
  if (name !== "rates")
    throw new Error(`unknown inflation rates operation: ${name}`);
  return withScratch(async (root) => {
    const file = path.join(root, "vision.sqlite3");
    await runMigrations(file, {
      dir: repoPath("db/migrations"),
      skipBackup: true,
    });
    const seedConnection = openDatabase(file);
    try {
      seedConnection.exec("PRAGMA foreign_keys = OFF");
      for (const statement of seed) seedConnection.exec(statement);
    } finally {
      seedConnection.close();
    }
    const executor = scratchExecutor(file);

    const fetchLog: string[] = [];
    const held: (() => void)[] = [];
    const responses = new Map(
      Object.entries(givenFetches).map(([url, script]) => [url, script]),
    );
    const originalFetch = globalThis.fetch;
    const stubbed = (input: string | URL | Request): Promise<Response> => {
      const url =
        typeof input === "string"
          ? input
          : input instanceof URL
            ? input.href
            : input.url;
      fetchLog.push(url);
      const script = responses.get(url);
      if (script === undefined)
        return Promise.reject(new TypeError(`fetch failed: ${url}`));
      if (script === "fail")
        return Promise.reject(new TypeError(`fetch failed: ${url}`));
      const typed = script as {
        status?: number;
        body?: string;
        hold?: { status: number; body: string };
      };
      if (typed.hold) {
        responses.delete(url);
        const answer = typed.hold;
        return new Promise((resolve) => {
          held.push(() =>
            resolve(new Response(answer.body, { status: answer.status })),
          );
        });
      }
      return Promise.resolve(
        new Response(typed.body ?? "", { status: typed.status ?? 200 }),
      );
    };
    globalThis.fetch = stubbed;
    const health: unknown[][] = [];
    const clock = { now: 0 };
    const deps = {
      executor,
      now: () => clock.now,
      recordProviderSuccess: (provider: string) => {
        health.push([provider, "success", null]);
      },
      recordProviderError: (provider: string, error: unknown) => {
        health.push([
          provider,
          "error",
          error instanceof Error ? error.message : String(error),
        ]);
      },
    };
    try {
      clearInflationMemoryCache();
      const answers: unknown[] = [];
      for (const given of givenCalls) {
        const call = given as {
          kind?: string;
          options?: Record<string, unknown>;
          allowExternal?: boolean;
          nowMs: number;
          policy?: string;
        };
        clock.now = call.nowMs;
        const policy = call.policy;
        if (policy === "off" || policy === "offline") {
          installNetworkGuard(() =>
            Promise.resolve(
              policy === "offline"
                ? { offlineMode: true }
                : { networkInflation: false },
            ),
          );
        } else {
          __resetNetworkGuardForTests(originalFetch);
        }
        globalThis.fetch = stubbed;
        if (call.kind === "warm") {
          answers.push(
            await warmInflationCache(
              { allowExternal: call.allowExternal !== false },
              deps,
            ),
          );
        } else {
          answers.push(await getInflationRates(call.options ?? {}, deps));
        }
      }
      __resetNetworkGuardForTests(originalFetch);
      globalThis.fetch = stubbed;
      for (const release of held) release();
      const background = inflationBackgroundRefresh();
      if (background) await background;
      for (let i = 0; i < 16; i += 1)
        await new Promise((resolve) => setTimeout(resolve, 0));
      const connection = openDatabase(file);
      try {
        const rates = connection
          .prepare(
            "SELECT month_date, monthly_rate, source FROM belgian_inflation_rates ORDER BY month_date",
          )
          .all()
          .map((row) => {
            const typed = row as {
              month_date: string;
              monthly_rate: string | number;
              source: string;
            };
            return [typed.month_date, typed.monthly_rate, typed.source];
          });
        return { calls: answers, health, fetchLog, rates };
      } finally {
        connection.close();
      }
    } finally {
      __resetNetworkGuardForTests(originalFetch);
      globalThis.fetch = originalFetch;
      clearInflationMemoryCache();
    }
  });
}

/**
 * One scripted scenario of the portfolio FX backfill (`backfillPortfolioHistoricalRates` of
 * `services/currency/currencyConversionService.ts`) or of the rate fetcher's set-based
 * resolver (`getUnindexedRatesToEurForDates`), over a scratch copy of the migrated schema.
 * The fetch script maps the ECB feed URLs to status/body pairs or to a `"fail"` transport
 * error; a missing entry fails the same way. A `backfill` call fixes the clock the fetch
 * caches read (the `Date.now` the scenario patches) and may switch the network policy
 * (`"off"` and `"offline"` install the real guard with that policy). The answer is each
 * call's counts, the repair-flag events, the fetch log, the persisted `exchange_rates` rows
 * and the stamped `portfolio_transactions` rows.
 */
export async function evaluateFxBackfill(op: unknown[]): Promise<unknown> {
  const [name, seed, givenFetches, given] = op as [
    string,
    string[],
    Record<string, unknown>,
    unknown,
  ];
  if (name !== "backfill" && name !== "unindexed")
    throw new Error(`unknown fx backfill operation: ${name}`);
  return withScratch(async (root) => {
    const file = path.join(root, "vision.sqlite3");
    await runMigrations(file, {
      dir: repoPath("db/migrations"),
      skipBackup: true,
    });
    const seedConnection = openDatabase(file);
    try {
      seedConnection.exec("PRAGMA foreign_keys = OFF");
      for (const statement of seed) seedConnection.exec(statement);
    } finally {
      seedConnection.close();
    }
    const readConnection = openDatabase(file);
    const executor = scratchExecutor(file);
    const client = scratchQueryRunner(readConnection);

    const fetchLog: string[] = [];
    const stubbed = (input: string | URL | Request): Promise<Response> => {
      const url =
        typeof input === "string"
          ? input
          : input instanceof URL
            ? input.href
            : input.url;
      fetchLog.push(url);
      const script = givenFetches[url];
      if (script === undefined || script === "fail")
        return Promise.reject(new TypeError(`fetch failed: ${url}`));
      const typed = script as { status: number; body: string };
      return Promise.resolve(new Response(typed.body, { status: typed.status }));
    };
    const originalFetch = globalThis.fetch;
    const realDateNow = Date.now;
    const clock = { now: 0 };
    const flag = { value: null as unknown, events: [] as unknown[][] };
    const deps = {
      executor,
      client,
      getRepairFlag: () => {
        flag.events.push(["get", flag.value]);
        return Promise.resolve(flag.value);
      },
      setRepairFlag: () => {
        flag.value = true;
        flag.events.push(["set", true]);
        return Promise.resolve(flag.value);
      },
    };
    const policyOf = (policy: string | undefined) => {
      if (policy === "off" || policy === "offline") {
        installNetworkGuard(() =>
          Promise.resolve(
            policy === "offline"
              ? { offlineMode: true }
              : { networkExchangeRates: false },
          ),
        );
      } else {
        __resetNetworkGuardForTests(originalFetch);
      }
      globalThis.fetch = stubbed;
    };
    const readBack = () => {
      const rates = readConnection
        .prepare(
          "SELECT currency_code, rate_date, rate_to_eur, is_latest FROM exchange_rates ORDER BY currency_code, rate_date",
        )
        .all()
        .map((row) => {
          const typed = row as {
            currency_code: string;
            rate_date: string;
            rate_to_eur: string | number;
            is_latest: number;
          };
          return [
            typed.currency_code,
            typed.rate_date,
            typed.rate_to_eur,
            typed.is_latest,
          ];
        });
      const stamps = readConnection
        .prepare(
          "SELECT id, fx_rate_to_eur FROM portfolio_transactions ORDER BY id",
        )
        .all()
        .map((row) => {
          const typed = row as {
            id: number;
            fx_rate_to_eur: string | number | null;
          };
          return [typed.id, typed.fx_rate_to_eur];
        });
      return { rates, stamps };
    };
    try {
      Date.now = () => clock.now;
      clearHistoricalCache();
      if (name === "unindexed") {
        const givenUnindexed = given as {
          datesByCurrency: [string, string[]][];
          nowMs: number;
          policy?: string;
          save?: boolean;
        };
        clock.now = givenUnindexed.nowMs;
        policyOf(givenUnindexed.policy);
        const resolved = await getUnindexedRatesToEurForDates(
          new Map(givenUnindexed.datesByCurrency),
          { executor, saveFetchedHistoricalRates: givenUnindexed.save ?? true },
        );
        const { rates, stamps } = readBack();
        return {
          resolved: [...resolved.entries()],
          fetchLog,
          rates,
          stamps,
        };
      }
      const calls = given as { nowMs: number; policy?: string; flag?: boolean }[];
      if (calls[0]?.flag === true) flag.value = true;
      const answers: unknown[] = [];
      for (const call of calls) {
        clock.now = call.nowMs;
        policyOf(call.policy);
        answers.push(await backfillPortfolioHistoricalRates(deps));
      }
      const { rates, stamps } = readBack();
      return { calls: answers, flag: flag.events, fetchLog, rates, stamps };
    } finally {
      Date.now = realDateNow;
      __resetNetworkGuardForTests(originalFetch);
      globalThis.fetch = originalFetch;
      clearHistoricalCache();
      readConnection.close();
    }
  });
}

/**
 * One scripted scenario of the portfolio performance snapshots over a scratch copy of the
 * migrated schema. The op names the epoch-ms instant the walk reads as today (its calendar day
 * in the app zone ends the day list), the seed statements and the target currency. The answer
 * is the computed snapshot rows `computeAndStoreSnapshots` returned, the persisted table rows
 * after it (canonical NUMERIC text included), or the message of the first error the walk threw.
 */
export async function evaluateSnapshots(op: unknown[]): Promise<unknown> {
  const [name, baseMs, seed, targetCurrency] = op as [
    string,
    number,
    string[],
    string | undefined,
  ];
  if (name !== "snapshots")
    throw new Error(`unknown snapshots operation: ${name}`);
  return withScratch(async (root) => {
    const file = path.join(root, "vision.sqlite3");
    await runMigrations(file, {
      dir: repoPath("db/migrations"),
      skipBackup: true,
    });
    const seedConnection = openDatabase(file);
    try {
      seedConnection.exec("PRAGMA foreign_keys = OFF");
      for (const statement of seed) seedConnection.exec(statement);
    } finally {
      seedConnection.close();
    }
    const readConnection = openDatabase(file);
    const client = scratchQueryRunner(readConnection);
    const executor = scratchExecutor(file);
    try {
      const stored = await atInstantAsync(baseMs, () =>
        computeAndStoreSnapshots(targetCurrency ?? "EUR", {
          client,
          executor,
        }),
      );
      const table = readConnection
        .prepare(
          "SELECT snapshot_date, invested, value, value_fx_neutral, stocks_etfs_value, crypto_value, metals_value, cash_value, gain_loss, return_pct, inflation_adjusted_value, stocks_etfs_invested, crypto_invested, metals_invested, currency FROM portfolio_performance_snapshots ORDER BY snapshot_date, currency",
        )
        .all()
        .map((row) => {
          const typed = row as Record<string, string | number>;
          return [
            typed.snapshot_date,
            typed.invested,
            typed.value,
            typed.value_fx_neutral,
            typed.stocks_etfs_value,
            typed.crypto_value,
            typed.metals_value,
            typed.cash_value,
            typed.gain_loss,
            typed.return_pct,
            typed.inflation_adjusted_value,
            typed.stocks_etfs_invested,
            typed.crypto_invested,
            typed.metals_invested,
            typed.currency,
          ];
        });
      return { stored, table };
    } catch (error) {
      return {
        error: error instanceof Error ? error.message : String(error),
      };
    } finally {
      readConnection.close();
    }
  });
}

/**
 * One scripted scenario of the background-startup helpers, answered by the real TypeScript
 * (`startup/dailyJobs.ts`, `startup/prepareViews.ts`) over the same fake settings store and
 * clock its unit tests use. A `daily` line drives the checkpoint through tick chains of clock
 * advances and run outcomes (the fourth cell makes the checkpoint read fail), a
 * `daily-overlap` line calls a second tick while the first run is still in flight, and a
 * `prepare` line runs the given prepare/backfill outcome combination. The answer is the event
 * trace (`get`, `get:reject`, `run`, `set:<epoch ms>`, `backfillFailed`, `readable`, `refresh`).
 */
export async function evaluateStartup(op: unknown[]): Promise<unknown> {
  const [name, ...args] = op;
  if (name === "daily" || name === "daily-overlap") {
    const [completedAt, ticks, getFails] =
      name === "daily"
        ? (args as [unknown, [number, boolean | string][], boolean])
        : [args[0], [] as [number, boolean | string][], false];
    let clock = 86_400_000 * 10;
    let stored: unknown = completedAt;
    const events: string[] = [];
    const results = ticks.map(([, result]) => result);
    let runIndex = 0;
    const store: DailyJobStore = {
      get: () => {
        if (getFails) {
          events.push("get:reject");
          return Promise.reject(new Error("database unavailable"));
        }
        events.push("get");
        return Promise.resolve(stored);
      },
      set: (_key, value) => {
        stored = value;
        events.push(`set:${value}`);
        return Promise.resolve();
      },
    };
    if (name === "daily-overlap") {
      let release: ((value: boolean) => void) | undefined;
      const tick = createDailyJob(
        "example",
        () => {
          events.push("run");
          return new Promise<boolean>((resolve) => {
            release = resolve;
          });
        },
        { store, now: () => clock },
      );
      const first = tick();
      await tick();
      await new Promise((resolve) => setTimeout(resolve, 0));
      release?.(true);
      await first;
    } else {
      const tick = createDailyJob(
        "example",
        () => {
          events.push("run");
          const result = results[runIndex] ?? true;
          runIndex += 1;
          return result === "error"
            ? Promise.reject(new Error("failed"))
            : Promise.resolve(result !== false);
        },
        { store, now: () => clock },
      );
      for (const [advance] of ticks) {
        clock += advance;
        await tick();
      }
    }
    return { events };
  }
  if (name === "prepare") {
    const [prepare, backfill] = args as [string, string];
    const events: string[] = [];
    try {
      await prepareViewsAfterBackfill({
        prepare: () =>
          prepare === "reject"
            ? Promise.reject(new Error("prepare failed"))
            : Promise.resolve({}),
        backfill: () => {
          if (backfill === "reject")
            return Promise.reject(new Error("backfill failed"));
          return Promise.resolve({ skipped: backfill === "skipped" });
        },
        refresh: () => {
          events.push("refresh");
          return Promise.resolve();
        },
        backfillFailed: () => events.push("backfillFailed"),
        readable: () => events.push("readable"),
      });
      return { events };
    } catch (error) {
      return {
        events,
        error: error instanceof Error ? error.message : String(error),
      };
    }
  }
  throw new Error(`unknown startup operation: ${String(name)}`);
}

function evaluateDeductions(op: readonly unknown[]): unknown {
  const [name, ...args] = op;
  if (name !== "classify")
    throw new Error(`unknown deduction operation: ${String(name)}`);
  return classifyDeduction(args[0] as string | null, args[1] as string | null);
}

async function rerecordAsync(
  file: string,
  line: (recorded: string) => Promise<unknown>,
  check: boolean,
): Promise<void> {
  const recorded = fs.readFileSync(file, "utf8");
  let next = "";
  for (const text of recorded.split("\n")) {
    if (text !== "") next += `${JSON.stringify(await line(text))}\n`;
  }
  if (!check) fs.writeFileSync(file, next);
  else if (next !== recorded) {
    console.error(`${file} is stale: run \`bun run native:parity-plans\``);
    process.exitCode = 1;
  }
}

function rerecord(
  file: string,
  line: (recorded: string) => unknown,
  check: boolean,
): void {
  const recorded = fs.readFileSync(file, "utf8");
  const next = recorded
    .split("\n")
    .filter((text) => text !== "")
    .map((text) => `${JSON.stringify(line(text))}\n`)
    .join("");
  if (!check) fs.writeFileSync(file, next);
  else if (next !== recorded) {
    console.error(`${file} is stale: run \`bun run native:parity-plans\``);
    process.exitCode = 1;
  }
}

if (isEntrypoint(import.meta)) {
  const check = process.argv.includes("--check");
  rerecord(
    CORPUS,
    (text) => record((JSON.parse(text) as { input: Wire }).input),
    check,
  );
  rerecord(
    FORMULAS,
    (text) => recordFormulas((JSON.parse(text) as { input: unknown }).input),
    check,
  );
  rerecord(
    FOUNDATIONS,
    (text) => {
      const { op } = JSON.parse(text) as { op: unknown[] };
      return { op, r: evaluateFoundation(op) };
    },
    check,
  );
  rerecord(
    TAX,
    (text) => {
      const { op } = JSON.parse(text) as { op: unknown[] };
      return { op, r: evaluateTax(op) };
    },
    check,
  );
  await rerecordAsync(
    SANDBOX,
    async (text) => {
      const { input } = JSON.parse(text) as { input: SandboxRequest };
      return { input, messages: await __runSandbox(input) };
    },
    check,
  );
  rerecord(
    SQL_RULES,
    (text) => {
      const { op } = JSON.parse(text) as { op: unknown[] };
      return { op, r: evaluateSqlRule(op) };
    },
    check,
  );
  await rerecordAsync(
    FORECAST,
    async (text) => {
      const { op } = JSON.parse(text) as { op: unknown[] };
      return { op, r: await evaluateForecast(op) };
    },
    check,
  );
  await rerecordAsync(
    BANK_IMPORT,
    async (text) => {
      const { op } = JSON.parse(text) as { op: unknown[] };
      return { op, r: await evaluateBankImport(op) };
    },
    check,
  );
  await rerecordAsync(
    PORTFOLIO_IMPORT,
    async (text) => {
      const { op } = JSON.parse(text) as { op: unknown[] };
      return { op, r: await evaluatePortfolioImport(op) };
    },
    check,
  );
  await rerecordAsync(
    PRICES,
    async (text) => {
      const { op } = JSON.parse(text) as { op: unknown[] };
      return { op, r: await evaluatePrices(op) };
    },
    check,
  );
  await rerecordAsync(
    MIGRATIONS,
    async (text) => {
      const { op } = JSON.parse(text) as { op: unknown[] };
      return { op, r: await evaluateMigrations(op) };
    },
    check,
  );
  rerecord(
    REPORTS,
    (text) => {
      const { op } = JSON.parse(text) as { op: unknown[] };
      return { op, r: evaluateReports(op) };
    },
    check,
  );
  await rerecordAsync(
    WORKBOOK,
    async (text) => {
      const { op } = JSON.parse(text) as { op: unknown[] };
      return { op, r: await evaluateWorkbook(op) };
    },
    check,
  );
  rerecord(
    INTEROP,
    (text) => {
      const { op } = JSON.parse(text) as { op: unknown[] };
      return { op, r: evaluate(op) };
    },
    check,
  );
  rerecord(
    RATE_HISTORY,
    (text) => {
      const { op } = JSON.parse(text) as { op: unknown[] };
      return { op, r: evaluateRateHistory(op) };
    },
    check,
  );
  rerecord(
    WARMUP,
    (text) => {
      const { op } = JSON.parse(text) as { op: unknown[] };
      return { op, r: evaluateWarmup(op) };
    },
    check,
  );
  await rerecordAsync(
    WARMUP_RUN,
    async (text) => {
      const { op } = JSON.parse(text) as { op: unknown[] };
      return { op, r: await evaluateWarmupRun(op[1]) };
    },
    check,
  );
  await rerecordAsync(
    KINESIS_SANITIZE,
    async (text) => {
      const { op } = JSON.parse(text) as { op: unknown[] };
      return { op, r: await evaluateKinesisSanitize(op) };
    },
    check,
  );
  await rerecordAsync(
    IMPORT_PRUNE,
    async (text) => {
      const { op } = JSON.parse(text) as { op: unknown[] };
      return { op, r: await evaluateImportPrune(op) };
    },
    check,
  );
  rerecord(
    INFLATION,
    (text) => {
      const { op } = JSON.parse(text) as { op: unknown[] };
      return { op, r: evaluateInflation(op) };
    },
    check,
  );
  await rerecordAsync(
    INFLATION_RATES,
    async (text) => {
      const { op } = JSON.parse(text) as { op: unknown[] };
      return { op, r: await evaluateInflationRates(op) };
    },
    check,
  );
  await rerecordAsync(
    FX_BACKFILL,
    async (text) => {
      const { op } = JSON.parse(text) as { op: unknown[] };
      return { op, r: await evaluateFxBackfill(op) };
    },
    check,
  );
  await rerecordAsync(
    SNAPSHOTS,
    async (text) => {
      const { op } = JSON.parse(text) as { op: unknown[] };
      return { op, r: await evaluateSnapshots(op) };
    },
    check,
  );
  rerecord(
    PLANNED,
    (text) => {
      const { op } = JSON.parse(text) as { op: unknown[] };
      return { op, r: evaluatePlanned(op) };
    },
    check,
  );
  rerecord(
    LOAN,
    (text) => {
      const { op } = JSON.parse(text) as { op: unknown[] };
      return { op, r: evaluateLoan(op) };
    },
    check,
  );
  rerecord(
    PORTFOLIO_CORE,
    (text) => {
      const { op } = JSON.parse(text) as { op: unknown[] };
      return { op, r: evaluatePortfolioCore(op) };
    },
    check,
  );
  rerecord(
    CROSS_WORKSPACE,
    (text) => {
      const { op } = JSON.parse(text) as { op: unknown[] };
      return { op, r: evaluateCrossWorkspace(op) };
    },
    check,
  );
  await rerecordAsync(
    STARTUP,
    async (text) => {
      const { op } = JSON.parse(text) as { op: unknown[] };
      return { op, r: await evaluateStartup(op) };
    },
    check,
  );
  rerecord(
    DEDUCTIONS,
    (text) => {
      const { op } = JSON.parse(text) as { op: unknown[] };
      return { op, r: evaluateDeductions(op) };
    },
    check,
  );
}
