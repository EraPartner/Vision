import Foundation

/// The warmup scheduler's decision core (`startup/warmupGates.ts`, extracted from
/// `startup/warmup.ts` so the recorder can import it without the Express-bound warmup
/// module): which holdings can wait for their launch price, and which scheduled tick a Settings
/// network policy allows. The effects — the fetches, the cache clears and writes, the timers —
/// stay with the app wiring; the corpus `parity/plans/warmup.jsonl` (319 scenarios) pins each
/// decision over every provider, policy and offline shape, replayed by `WarmupPlanParityTests`.
enum Warmup {
    // MARK: Policy reading

    /// `policy.sources[key]` through `Boolean()`.
    static func source(_ policy: WireObject, _ key: String) -> Bool {
        guard case .object(let sources)? = policy["sources"] else { return false }
        return sources[key].isTruthy
    }

    /// `policy.priceRefresh` as the Settings string it is.
    private static func priceRefresh(_ policy: WireObject) -> String {
        policy["priceRefresh"]?.stringValue ?? ""
    }

    // MARK: Per-investment rules

    /// `isValidStoredPrice(value)`: `Number(value)` is finite and above zero.
    static func isValidStoredPrice(_ value: WireValue?) -> Bool {
        PriceHistory.isValid(PriceHistory.number(value))
    }

    // MARK: Launch split

    /// `splitStartupPriceRefresh(toRefresh)`: a Kinesis holding with a usable stored price
    /// defers (the Dashboard reads stored prices and does not wait); everything else
    /// refreshes immediately.
    static func splitStartupPriceRefresh(
        _ investments: [PricesArea.Investment]
    ) -> (immediate: [PricesArea.Investment], deferredKinesis: [PricesArea.Investment]) {
        var immediate: [PricesArea.Investment] = []
        var deferredKinesis: [PricesArea.Investment] = []
        for investment in investments {
            if investment.providerOrManual == "kinesis",  // lint:allow string-literal-compare the Kinesis deferral
                let stored = investment.currentPrice, isValidStoredPrice(.number(stored))
            {
                deferredKinesis.append(investment)
            } else {
                immediate.append(investment)
            }
        }
        return (immediate, deferredKinesis)
    }

    // MARK: Policy gates

    /// `startupDataGates(online, policy)`: the startup outbound gates and the logged reason
    /// the launch price work is skipped.
    static func startupDataGates(
        _ online: Bool, _ policy: WireObject
    ) -> (fxOnline: Bool, pricesOnline: Bool, skipReason: String?) {
        let fxOnline = online && source(policy, "exchangeRates")
        let pricesOnline =
            online && source(policy, "marketData")
            && priceRefresh(policy) != "manual"
        let skipReason: String?
        if pricesOnline {
            skipReason = nil
        } else if !online {
            skipReason = "offline"
        } else if !source(policy, "marketData") {
            skipReason = "market data switched off"
        } else {
            skipReason = "automatic price refresh off"
        }
        return (fxOnline, pricesOnline, skipReason)
    }

    /// `exchangeRateTickActions(online, policy)`: the twelve-hour tick's actions in run
    /// order — nothing while offline, the exchange-rate cache and the inflation cache behind
    /// the same interval, each behind its own source switch.
    static func exchangeRateTickActions(_ online: Bool, _ policy: WireObject) -> [String] {
        guard online else { return [] }
        var actions: [String] = []
        if source(policy, "exchangeRates") {
            actions.append("exchange-rates")
        }
        if source(policy, "inflation") {
            actions.append("inflation")
        }
        return actions
    }

    /// `quotesTickAction(online, policy)`: the hourly quote tick's one action — the policy
    /// decides first, then whether the internet is reachable.
    static func quotesTickAction(_ online: Bool, _ policy: WireObject) -> String {
        guard source(policy, "marketData"),
            priceRefresh(policy) != "manual"
        else { return "skip-policy" }
        guard online else { return "skip-offline" }
        return priceRefresh(policy) == "daily"  // lint:allow string-literal-compare the daily setting takes the daily job
            ? "daily" : "refresh"
    }

    /// `startupPriceDispatch(online, policy)`: what the delayed launch price work runs — the
    /// daily job when the refresh setting is daily, the launch work otherwise, nothing when
    /// the gates close it.
    static func startupPriceDispatch(_ online: Bool, _ policy: WireObject) -> String? {
        guard online, source(policy, "marketData"),
            priceRefresh(policy) != "manual"
        else { return nil }
        return priceRefresh(policy) == "daily"  // lint:allow string-literal-compare the daily setting takes the daily job
            ? "daily" : "now"
    }

    /// `dailyPriceRefreshDue(policy)`: the daily price job's first gate — the setting must
    /// still be `daily`.
    static func dailyPriceRefreshDue(_ policy: WireObject) -> Bool {
        priceRefresh(policy) == "daily" && source(policy, "marketData")  // lint:allow string-literal-compare the daily setting takes the daily job
    }

    /// `holdingGapBackfillDue(policy)`: the daily holding-gap backfill is not done (the
    /// hourly tick retries) while market data is switched off or price fetching is manual.
    static func holdingGapBackfillDue(_ policy: WireObject) -> Bool {
        source(policy, "marketData")
            && priceRefresh(policy) != "manual"
    }
}
