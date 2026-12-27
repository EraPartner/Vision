/**
 * The warmup orchestration over injected effects.
 *
 * Extracted from `warmup.ts` so the plan-parity recorder can drive the composition
 * without importing the warmup module's Express-bound effects: every outbound call is
 * an injected effect, every timer an injected scheduler, every daily job an injected
 * factory. `warmup.ts` passes the real ones, so the boot behaviour is unchanged; the
 * recorder passes fixtures that trace the orchestration (`warmup.jsonl`).
 */

import { logger } from "../config/logger.ts";
import { prepareViewsAfterBackfill } from "./prepareViews.ts";
import type { WarmupPolicy } from "./warmupGates.ts";
import {
  dailyPriceRefreshDue,
  exchangeRateTickActions,
  holdingGapBackfillDue,
  quotesTickAction,
  startupDataGates,
  startupPriceDispatch,
} from "./warmupGates.ts";

/**
 * Each value is tri-state: 'pending' | 'ready' | 'failed'. Typed as a plain string
 * index signature to match what main.ts constructs and passes in by reference.
 */
export type WarmupStatus = Record<string, string>;

/** Every outbound call of `runWarmupTasks`, in orchestration order. */
export interface WarmupEffects {
  /** Load Settings-managed research provider API keys into the override map. */
  hydrateResearchKeys(): Promise<number>;
  createMaterializedViews(): Promise<unknown>;
  ensureMaterializedViewIndexes(): Promise<unknown>;
  /** The one-time transfer rewrite; `{ skipped: true }` when it rewrote nothing. */
  backfillTransfersOnce(): Promise<{ skipped?: boolean }>;
  refreshMaterializedViews(): Promise<unknown>;
  pruneOldImportBatches(): Promise<unknown>;
  isInternetReachable(): Promise<boolean>;
  getNetworkPolicy(): Promise<WarmupPolicy>;
  warmExchangeRateCache(): Promise<unknown>;
  clearExchangeRateCache(): void;
  warmInflationCache(options?: { allowExternal?: boolean }): Promise<unknown>;
  clearInflationMemoryCache(): void;
  backfillPortfolioHistoricalRates(): Promise<unknown>;
  sanitizePersistedKinesisHistory(): Promise<unknown>;
  computeAndStoreSnapshots(): Promise<unknown>;
  warmInfoCaches(): Promise<unknown>;
  /** The launch price work; true when every part of it settled fulfilled. */
  backfillHistoricalAssetQuotes(): Promise<unknown>;
  refreshInvestmentPricesOnStartup(): Promise<unknown>;
  refreshActiveHoldingQuotes(): Promise<unknown>;
  backfillHoldingGaps(): Promise<{ failed: number }>;
  refreshCashflowForecastMc(): Promise<{ failed: number }>;
}

/** The timers `runWarmupTasks` schedules. */
export interface WarmupScheduler {
  interval(
    name:
      | "exchangeRateRefresh"
      | "quotesRefresh"
      | "cashflowForecastRefresh"
      | "holdingGapBackfill",
    ms: number,
    tick: () => void,
  ): unknown;
  timeout(name: "startupPriceRefresh", ms: number, run: () => void): unknown;
}

/** The three daily jobs the warmup schedules; the factory returns the tick. */
export interface WarmupDailyJobs {
  priceRefresh(run: () => Promise<boolean>): () => Promise<void>;
  cashflowForecast(run: () => Promise<boolean>): () => Promise<void>;
  holdingGaps(run: () => Promise<boolean>): () => Promise<void>;
}

export interface RunWarmupPlanArgs {
  warmupStatus: WarmupStatus;
  effects: WarmupEffects;
  scheduler: WarmupScheduler;
  dailyJobs: WarmupDailyJobs;
  bootMark?: (phase: string) => () => number;
  /**
   * The semantic event trace the recorder captures, tagged with the chain that
   * produced it ("startup", "views", "prune", "rates", "inflation", "fx",
   * "kinesis", "portfolio", "price", "dailyPrice", "quotes", "forecast",
   * "gaps"): each chain's events answer in causal order, so the trace pins the
   * orchestration without depending on one runtime's interleaving.
   */
  trace?: (chain: string, event: string) => void;
}

/** What `runWarmupTasks` hands back: the interval handles and the awaitable chains. */
export interface WarmupPlanHandle {
  intervals: {
    exchangeRateRefresh: unknown;
    quotesRefresh: unknown;
    cashflowForecastRefresh: unknown;
    holdingGapBackfill: unknown;
    startupPriceRefreshTimer: unknown;
  };
  settle: {
    materializedViewsReady: Promise<void>;
    portfolioWarm: Promise<void>;
    exchangeRateWarm: Promise<void>;
    fxBackfill: Promise<unknown>;
  };
}

const TWELVE_HOURS_MS = 12 * 60 * 60 * 1000;
const ONE_HOUR_MS = 60 * 60 * 1000;
const DAILY_JOB_POLL_MS = 60 * 1000;
/**
 * Outbound quote backfill and live-price refresh wait this long after boot so
 * they do not compete with the first Dashboard load. The Dashboard reads
 * stored prices, so nothing waits on them.
 */
export const STARTUP_PRICE_REFRESH_DELAY_MS = 20 * 1000;

function errorMessage(err: unknown): string | undefined {
  return err instanceof Error ? err.message : undefined;
}

/**
 * Wrap a scheduled async task so a slow run can't overlap the next interval
 * tick — if the previous invocation is still running, this one is skipped.
 *
 * @param name  label used in the skip log line
 */
function withInFlightGuard(name: string, fn: () => Promise<void>): () => void {
  let running = false;
  return () => {
    if (running) {
      logger.debug(
        `Skipping scheduled "${name}" — previous run still in progress`,
      );
      return;
    }
    running = true;
    fn()
      .catch((err: unknown) => {
        logger.error(`Scheduled "${name}" failed`, {
          error: errorMessage(err),
        });
      })
      .finally(() => {
        running = false;
      });
  };
}

/**
 * Run the warmup sequence and schedule the recurring refreshes — the composition
 * `warmup.ts` owns, over injected effects. Sequencing:
 *  1. Probe internet once. When offline, skip outbound fetches.
 *  2. Kick off independent fire-and-forget warm tasks (materialized-view
 *     create/index/refresh, inflation, Kinesis sanitize).
 *  3. Chain dependent work: exchange-rate warm + FX backfill → portfolio
 *     snapshots → info caches.
 *  4. Start the quote backfill and live-price refresh after the delay.
 *  5. Schedule recurring intervals (12h FX, 1h quotes, 60s daily-job polls).
 */
export async function runWarmupPlan({
  warmupStatus,
  effects,
  scheduler,
  dailyJobs,
  bootMark,
  trace,
}: RunWarmupPlanArgs): Promise<WarmupPlanHandle> {
  const event = (chain: string, text: string) => trace?.(chain, text);
  const markPhase = <T>(
    phase: string,
    operation: () => Promise<T>,
  ): Promise<T> => {
    const end = bootMark?.(phase);
    return operation().finally(() => end?.());
  };

  // Load Settings-managed research provider API keys into the in-memory override
  // map so keyed providers reflect Settings on boot.
  try {
    const hydrated = await effects.hydrateResearchKeys();
    logger.info(
      `Hydrated ${hydrated} research provider API key override(s) from settings`,
    );
    event("startup", `hydrate:${hydrated}`);
  } catch (err) {
    logger.warn(
      "Could not hydrate research provider API keys; using env fallback",
      { error: errorMessage(err) },
    );
    event("startup", "hydrate:failed");
  }

  // Finish the one-time transfer rewrite before the initial refresh so the
  // same aggregation covers both normal preparation and upgraded data.
  const materializedViewsReady = prepareViewsAfterBackfill({
    prepare: () => {
      event("viewsPrepare", "mv:create");
      return markPhase("materialized_views_create", () =>
        effects.createMaterializedViews(),
      ).then(() => {
        event("viewsPrepare", "mv:index");
        return markPhase("materialized_views_indexes", () =>
          effects.ensureMaterializedViewIndexes(),
        );
      });
    },
    backfill: () => {
      event("viewsBackfill", "mv:backfill");
      return effects.backfillTransfersOnce();
    },
    refresh: () => {
      event("views", "mv:refresh");
      return markPhase("materialized_views_refresh", () =>
        effects.refreshMaterializedViews(),
      );
    },
    backfillFailed: (error) => {
      logger.error("Internal-transfer backfill failed on startup", {
        error: String(error),
      });
      event("viewsBackfill", "mv:backfill-failed");
    },
    // Serve the previous launch's aggregates for the first screen; the
    // concurrent refresh replaces them without blocking reads.
    readable: () => {
      warmupStatus.materializedViews = "ready";
      event("views", "mv:readable");
      event("views", "status:materializedViews=ready");
    },
  })
    .then(() => {
      warmupStatus.materializedViews = "ready";
      event("views", "status:materializedViews=ready");
    })
    .catch((err: unknown) => {
      warmupStatus.materializedViews = "failed";
      logger.error("Failed to prepare materialized views on startup", {
        error: errorMessage(err),
      });
      event("views", "status:materializedViews=failed");
    });

  // Prune only terminal import staging. Never rejects.
  void effects.pruneOldImportBatches().then(
    () => event("prune", "prune"),
    () => event("prune", "prune"),
  );

  const online = await effects.isInternetReachable();
  event("startup", `online:${online}`);
  const policy = await effects.getNetworkPolicy();
  const { fxOnline, skipReason } = startupDataGates(online, policy);
  if (!online) {
    logger.warn(
      "No internet connectivity detected — skipping external data refresh on startup; using cached/DB data only",
    );
  }

  const exchangeRateWarm = (
    fxOnline
      ? () => {
          event("rates", "warm-exchange-rates");
          return effects.warmExchangeRateCache();
        }
      : () => Promise.resolve()
  )()
    .then(() => {
      warmupStatus.exchangeRates = "ready";
      event("rates", "status:exchangeRates=ready");
    })
    .catch((err: unknown) => {
      warmupStatus.exchangeRates = "failed";
      logger.error("Failed to warm exchange rate cache on startup", {
        error: errorMessage(err),
      });
      event("rates", "status:exchangeRates=failed");
    });

  const allowInflationExternal = online && policy.sources.inflation;
  event(
    "inflation",
    `warm-inflation:${allowInflationExternal ? "external" : "default"}`,
  );
  effects
    .warmInflationCache({ allowExternal: allowInflationExternal })
    .then(() => {
      warmupStatus.inflation = "ready";
      event("inflation", "status:inflation=ready");
    })
    .catch((err: unknown) => {
      warmupStatus.inflation = "failed";
      logger.error("Failed to warm Belgian inflation cache on startup", {
        error: errorMessage(err),
      });
      event("inflation", "status:inflation=failed");
    });

  const fxBackfill = (
    fxOnline
      ? () => {
          event("fx", "fx-backfill");
          return effects.backfillPortfolioHistoricalRates();
        }
      : () => Promise.resolve()
  )().catch((err: unknown) => {
    logger.error(
      "Failed to backfill portfolio historical exchange rates on startup",
      { error: errorMessage(err) },
    );
    event("fx", "fx-backfill-failed");
  });

  effects.sanitizePersistedKinesisHistory().then(
    () => event("kinesis", "kinesis-sanitize"),
    (err: unknown) => {
      logger.error("Failed to sanitize persisted Kinesis history on startup", {
        error: errorMessage(err),
      });
      event("kinesis", "kinesis-sanitize-failed");
    },
  );

  const portfolioWarm = Promise.all([exchangeRateWarm, fxBackfill])
    .then(() => {
      event("portfolio", "snapshots");
      return markPhase("portfolio_snapshots", () =>
        effects.computeAndStoreSnapshots(),
      );
    })
    .then(async () => {
      warmupStatus.portfolioSnapshots = "ready";
      event("portfolio", "status:portfolioSnapshots=ready");
      try {
        await markPhase("info_caches", () => effects.warmInfoCaches());
        warmupStatus.infoCaches = "ready";
        event("portfolio", "status:infoCaches=ready");
      } catch (err) {
        warmupStatus.infoCaches = "failed";
        logger.error("Failed to warm info caches on startup", {
          error: errorMessage(err),
        });
        event("portfolio", "status:infoCaches=failed");
      }
    })
    .catch((err: unknown) => {
      warmupStatus.portfolioSnapshots = "failed";
      warmupStatus.infoCaches = "failed";
      logger.error(
        "Failed to compute portfolio performance snapshots on startup",
        { error: errorMessage(err) },
      );
      event("portfolio", "status:portfolioSnapshots=failed");
      event("portfolio", "status:infoCaches=failed");
    });

  // The launch-time price work: historical backfill plus a live refresh, both at once.
  const runStartupPriceWork = async (): Promise<boolean> => {
    event("price", "price-work");
    const results = await Promise.allSettled([
      effects.backfillHistoricalAssetQuotes().catch((err: unknown) => {
        logger.error("Failed to backfill historical asset quotes on startup", {
          error: errorMessage(err),
        });
        event("price", "price-backfill:failed");
        throw err;
      }),
      effects.refreshInvestmentPricesOnStartup().catch((err: unknown) => {
        logger.error("Failed to refresh investment prices on startup", {
          error: errorMessage(err),
        });
        event("price", "price-refresh:failed");
        throw err;
      }),
    ]);
    return results.every((result) => result.status === "fulfilled");
  };

  const refreshDailyPrices = dailyJobs.priceRefresh(async () => {
    const current = await effects.getNetworkPolicy();
    if (!dailyPriceRefreshDue(current)) return false;
    if (!(await effects.isInternetReachable())) return false;
    const launchOk = await runStartupPriceWork();
    let quotesOk = true;
    try {
      await effects.refreshActiveHoldingQuotes();
    } catch (err) {
      quotesOk = false;
      logger.error("Daily quote refresh failed", { error: errorMessage(err) });
      event("dailyPrice", "quotes-refresh:failed");
    }
    if (quotesOk) event("dailyPrice", "quotes-refresh:ok");
    return launchOk && quotesOk;
  });

  const launchPriceDispatch = startupPriceDispatch(online, policy);
  let startupPriceRefreshTimer: unknown = null;
  if (launchPriceDispatch) {
    startupPriceRefreshTimer = scheduler.timeout(
      "startupPriceRefresh",
      STARTUP_PRICE_REFRESH_DELAY_MS,
      () => {
        if (launchPriceDispatch === "daily") void refreshDailyPrices();
        else void runStartupPriceWork();
      },
    );
  } else {
    logger.info(
      "Skipping startup quote backfill and investment price refresh",
      {
        reason: skipReason,
      },
    );
    event("startup", `timer:none:${skipReason}`);
  }

  const exchangeRateRefresh = scheduler.interval(
    "exchangeRateRefresh",
    TWELVE_HOURS_MS,
    withInFlightGuard("exchange rate refresh", async () => {
      if (!(await effects.isInternetReachable())) {
        logger.debug("Skipping scheduled exchange rate refresh — offline");
        event("fx", "fx-tick:offline");
        return;
      }
      const current = await effects.getNetworkPolicy();
      for (const action of exchangeRateTickActions(true, current)) {
        if (action === "exchange-rates") {
          logger.info("Running scheduled exchange rate refresh...");
          event("fx", "fx-tick:exchange-rates");
          effects.clearExchangeRateCache();
          await effects.warmExchangeRateCache().catch((err: unknown) => {
            logger.error("Scheduled exchange rate refresh failed", {
              error: errorMessage(err),
            });
            event("fx", "fx-tick:exchange-rates-failed");
          });
        } else {
          event("fx", "fx-tick:inflation");
          effects.clearInflationMemoryCache();
          await effects.warmInflationCache().catch((err: unknown) => {
            logger.error("Scheduled Belgian inflation refresh failed", {
              error: errorMessage(err),
            });
            event("fx", "fx-tick:inflation-failed");
          });
        }
      }
    }),
  );

  const quotesRefresh = scheduler.interval(
    "quotesRefresh",
    ONE_HOUR_MS,
    withInFlightGuard("quote refresh", async () => {
      const current = await effects.getNetworkPolicy();
      // The probe only runs once the policy allows a fetch, as before.
      if (quotesTickAction(true, current) === "skip-policy") return;
      const action = quotesTickAction(
        await effects.isInternetReachable(),
        current,
      );
      if (action === "skip-offline") {
        logger.debug("Skipping periodic quote refresh — offline");
        event("quotes", "quotes-tick:offline");
        return;
      }
      if (action === "daily") {
        event("quotes", "quotes-tick:daily");
        await refreshDailyPrices();
        return;
      }
      event("quotes", "quotes-tick:refresh");
      await effects.refreshActiveHoldingQuotes().catch((err: unknown) => {
        logger.error("Periodic quote refresh failed", {
          error: errorMessage(err),
        });
        event("quotes", "quotes-tick:refresh-failed");
      });
    }),
  );

  const refreshDailyForecast = dailyJobs.cashflowForecast(async () => {
    await portfolioWarm;
    const result = await markPhase("cashflow_forecast_job", () =>
      effects.refreshCashflowForecastMc(),
    );
    event("forecast", `forecast:${result.failed}`);
    return result.failed === 0;
  });

  const backfillDailyGaps = dailyJobs.holdingGaps(async () => {
    await portfolioWarm;
    await materializedViewsReady;
    const current = await effects.getNetworkPolicy();
    // Not done (retried hourly) while automatic price fetching is off.
    if (!holdingGapBackfillDue(current)) return false;
    if (!(await effects.isInternetReachable())) return false;
    const result = await effects.backfillHoldingGaps();
    // Always recompute: an earlier attempt may have persisted quotes before
    // failing to persist snapshots, including across a process restart.
    event("gaps", "gaps-snapshots");
    await effects.computeAndStoreSnapshots();
    event("gaps", `gaps:${result.failed}`);
    return result.failed === 0;
  });

  // Catch up once after startup dependencies settle. Timer ticks use the same
  // guard and successful-completion checkpoint, so restarts cannot postpone work.
  void Promise.all([exchangeRateWarm, fxBackfill]).then(() =>
    refreshDailyForecast(),
  );
  void materializedViewsReady.then(() => backfillDailyGaps());
  const cashflowForecastRefresh = scheduler.interval(
    "cashflowForecastRefresh",
    DAILY_JOB_POLL_MS,
    () => void refreshDailyForecast(),
  );
  const holdingGapBackfill = scheduler.interval(
    "holdingGapBackfill",
    DAILY_JOB_POLL_MS,
    () => void backfillDailyGaps(),
  );

  return {
    intervals: {
      exchangeRateRefresh,
      quotesRefresh,
      cashflowForecastRefresh,
      holdingGapBackfill,
      startupPriceRefreshTimer,
    },
    settle: {
      materializedViewsReady,
      portfolioWarm,
      exchangeRateWarm,
      fxBackfill,
    },
  };
}
