/**
 * Startup warmup tasks.
 *
 * Extracted from main.ts so the boot path stays focused on Express wiring.
 * Runs after the HTTP server is listening; builds the materialized views and
 * populates exchange-rate / inflation / portfolio-snapshot / info caches, then
 * schedules recurring refreshes.
 *
 * All tasks are best-effort: failures are logged and the task is marked
 * 'failed' (not left 'pending'), so /health/detailed still settles out of
 * "warming" — reporting `degraded: true` rather than masking the failure.
 * Each `warmupStatus` flag is tri-state: 'pending' | 'ready' | 'failed'.
 */

import { logger } from "../config/logger.ts";
import {
  createMaterializedViews,
  ensureMaterializedViewIndexes,
  refreshMaterializedViews,
} from "../services/materializedViewService.ts";
import {
  warmCache as warmExchangeRateCache,
  clearMemoryCache as clearExchangeRateCache,
  backfillPortfolioHistoricalRates,
} from "../services/currency/currencyConversionService.ts";
import {
  warmInflationCache,
  clearInflationMemoryCache,
} from "../services/belgianInflationService.ts";
import {
  fetchLivePricesDetailed,
  sanitizePersistedKinesisHistory,
} from "../services/priceProviderService.ts";
import { computeAndStoreSnapshots } from "../services/portfolioPerformanceSnapshotService.ts";
import {
  backfillHistoricalAssetQuotes,
  refreshActiveHoldingQuotes,
  backfillHoldingGaps,
} from "../services/quoteBackfillService.ts";
import { warmInfoCaches } from "../routes/info.ts";
import { backfillTransfersOnce } from "../services/transferReconciliationService.ts";
import { refreshCashflowForecastMc } from "../jobs/refreshCashflowForecastMc.ts";
import * as researchProviderKeyService from "../services/research/researchProviderKeyService.ts";
import { isInternetReachable } from "../lib/network.ts";
import { getNetworkPolicy } from "../lib/networkPolicy.ts";
import { createDailyJob } from "./dailyJobs.ts";
import { pruneOldImportBatches } from "./importBatchPruning.ts";
import { runWarmupPlan, type WarmupStatus } from "./warmupRun.ts";
import {
  hasLivePriceRefreshConfig,
  selectPersistedPrices,
  splitStartupPriceRefresh,
} from "./warmupGates.ts";
import investmentRepository from "../repositories/investmentRepository.ts";
import type { ResolvedPrice } from "../services/priceProviderService.ts";
import { asInvestmentId } from "@vision/types/brands";

export type { WarmupStatus } from "./warmupRun.ts";

export interface RunWarmupTasksArgs {
  warmupStatus: WarmupStatus;
  bootMark?: (phase: string) => () => number;
}

export interface WarmupIntervals {
  exchangeRateRefreshInterval: NodeJS.Timeout;
  quotesRefreshInterval: NodeJS.Timeout;
  cashflowForecastRefreshInterval: NodeJS.Timeout;
  holdingGapBackfillInterval: NodeJS.Timeout;
  startupPriceRefreshTimer: NodeJS.Timeout | null;
}

export { STARTUP_PRICE_REFRESH_DELAY_MS } from "./warmupRun.ts";

function errorMessage(err: unknown): string | undefined {
  return err instanceof Error ? err.message : undefined;
}

async function persistRefreshedPrices(
  prices: Record<number, ResolvedPrice | undefined>,
): Promise<number> {
  const updates = selectPersistedPrices(prices);
  await Promise.all(
    updates.map(async (update): Promise<void> => {
      await investmentRepository.updatePrice(
        asInvestmentId(update.investmentId),
        {
          current_price: update.price,
          price_updated_at: new Date().toISOString(),
        },
      );
    }),
  );

  return updates.length;
}

async function refreshInvestmentPricesOnStartup() {
  const allInvestments = await investmentRepository.getAll({
    limit: 1000,
    active: true,
  });
  const toRefresh = allInvestments.filter(hasLivePriceRefreshConfig);

  if (toRefresh.length === 0) {
    logger.info("No startup investment price refresh needed");
    return;
  }

  const cachedPricesByInvestmentId = Object.fromEntries(
    toRefresh.map((i) => [i.id, Number(i.current_price)]),
  );

  const {
    immediate: immediateRefresh,
    deferredKinesis: deferredKinesisRefresh,
  } = splitStartupPriceRefresh(toRefresh);

  if (immediateRefresh.length > 0) {
    const prices = await fetchLivePricesDetailed(immediateRefresh, {
      cachedPricesByInvestmentId,
    });
    const updated = await persistRefreshedPrices(prices);
    logger.info(
      `Startup immediate investment price refresh completed: ${updated}/${immediateRefresh.length}`,
    );
  } else {
    logger.info(
      "Startup immediate investment price refresh skipped: all configured investments have usable stored prices",
    );
  }

  if (deferredKinesisRefresh.length > 0) {
    logger.info(
      `Startup deferred Kinesis price refresh scheduled for ${deferredKinesisRefresh.length} investment(s)`,
    );
    setTimeout(() => {
      fetchLivePricesDetailed(deferredKinesisRefresh)
        .then((prices) => persistRefreshedPrices(prices))
        .then((updated) => {
          logger.info(
            `Startup deferred Kinesis price refresh completed: ${updated}/${deferredKinesisRefresh.length}`,
          );
        })
        .catch((err: unknown) => {
          logger.error("Startup deferred Kinesis price refresh failed", {
            error: errorMessage(err),
          });
        });
    }, 0);
  }
}
/**
 * Run the full warmup sequence and schedule recurring refreshes.
 *
 * The composition lives in `warmupRun.ts` over injected effects, so the plan-parity
 * recorder can trace it; this passes the real services, timers and daily jobs.
 *
 * Sequencing:
 *  1. Probe internet once. When offline, skip outbound fetches to avoid
 *     per-call timeouts blocking readiness.
 *  2. Kick off independent fire-and-forget warm tasks (materialized-view
 *     create/index/refresh, inflation, Kinesis sanitize).
 *  3. Chain dependent work: exchange-rate warm + FX backfill → portfolio
 *     snapshots → info caches.
 *  4. Start the quote backfill and live-price refresh after
 *     STARTUP_PRICE_REFRESH_DELAY_MS.
 *  5. Schedule recurring intervals (12h FX, 1h quotes, 24h cashflow MC).
 *
 * Settings › Privacy (ADR-271) is read at startup and again on every tick:
 * offline mode skips everything outbound, a switched-off source skips its
 * own refresh, and `priceRefresh` picks hourly, daily or no automatic price
 * fetching (the user's own refresh still works).
 */
export async function runWarmupTasks({
  warmupStatus,
  bootMark,
}: RunWarmupTasksArgs): Promise<WarmupIntervals> {
  const handle = await runWarmupPlan({
    warmupStatus,
    ...(bootMark ? { bootMark } : {}),
    effects: {
      hydrateResearchKeys: () => researchProviderKeyService.hydrate(),
      createMaterializedViews,
      ensureMaterializedViewIndexes,
      backfillTransfersOnce,
      refreshMaterializedViews,
      pruneOldImportBatches,
      isInternetReachable,
      getNetworkPolicy,
      warmExchangeRateCache,
      clearExchangeRateCache,
      warmInflationCache,
      clearInflationMemoryCache,
      backfillPortfolioHistoricalRates,
      sanitizePersistedKinesisHistory,
      computeAndStoreSnapshots,
      warmInfoCaches,
      backfillHistoricalAssetQuotes,
      refreshInvestmentPricesOnStartup,
      refreshActiveHoldingQuotes,
      backfillHoldingGaps,
      refreshCashflowForecastMc,
    },
    scheduler: {
      interval: (_name, ms, tick) => setInterval(tick, ms),
      timeout: (_name, ms, run) => setTimeout(run, ms),
    },
    dailyJobs: {
      priceRefresh: (run) => createDailyJob("price_refresh", run),
      cashflowForecast: (run) => createDailyJob("cashflow_forecast", run),
      holdingGaps: (run) => createDailyJob("holding_gaps", run),
    },
  });
  return {
    exchangeRateRefreshInterval: handle.intervals.exchangeRateRefresh as NodeJS.Timeout,
    quotesRefreshInterval: handle.intervals.quotesRefresh as NodeJS.Timeout,
    cashflowForecastRefreshInterval: handle.intervals
      .cashflowForecastRefresh as NodeJS.Timeout,
    holdingGapBackfillInterval: handle.intervals.holdingGapBackfill as NodeJS.Timeout,
    startupPriceRefreshTimer: handle.intervals
      .startupPriceRefreshTimer as NodeJS.Timeout | null,
  };
}

export { pruneOldImportBatches as __pruneOldImportBatches } from "./importBatchPruning.ts";
