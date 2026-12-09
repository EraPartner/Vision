import Foundation

/// The warmup scheduler's decision core (`startup/warmupGates.ts`, extracted from
/// `startup/warmup.ts` so the recorder can import it without the Express-bound warmup
/// module): which investments get a live-price fetch, which fetched prices persist, and
/// which scheduled tick a Settings network policy allows. The effects — the fetches, the
/// cache clears and writes, the timers — stay with the app wiring; the corpus
/// `parity/plans/warmup.jsonl` (331 scenarios) pins each decision over every provider,
/// policy and offline shape, replayed by `WarmupPlanParityTests`.
enum Warmup {
    // MARK: Policy reading

    /// `Boolean(source)`: a policy switch reads through JavaScript truthiness, so a
    /// non-boolean `1`/`0` (as the corpus pins) still decides.
    private static func truthy(_ value: WireValue?) -> Bool {
        switch value {
        case .bool(let flag)?: return flag
        case .number(let number)?: return number != 0 && !number.isNaN
        case .string(let text)?: return !text.isEmpty
        case .array?, .object?: return true
        default: return false
        }
    }

    /// `policy.sources[key]` through `Boolean()`.
    static func source(_ policy: WireObject, _ key: String) -> Bool {
        guard case .object(let sources)? = policy["sources"] else { return false }
        return truthy(sources[key])
    }

    /// `policy.priceRefresh` as the Settings string it is.
    private static func priceRefresh(_ policy: WireObject) -> String {
        policy["priceRefresh"]?.stringValue ?? ""
    }

    // MARK: Per-investment rules

    /// `hasLivePriceRefreshConfig(investment)`: a provider worth a fetch at all — manual
    /// never, custom only with a URL, Yahoo with a symbol or provider id, Kinesis with a
    /// provider id or a configured asset name (lowercased, trimmed), everything else with a
    /// provider id.
    static func hasLivePriceRefreshConfig(_ investment: WireObject) -> Bool {
        guard let provider = investment["price_provider"]?.stringValue,
            !provider.isEmpty, provider != "manual"  // lint:allow string-literal-compare the manual provider never fetches
        else { return false }
        switch provider {
        case "custom":  // lint:allow string-literal-compare the custom provider's URL rule
            return truthy(investment["price_provider_latest_url"])
                || truthy(investment["price_provider_url"])
                || truthy(investment["price_provider_history_url"])
        case "yahoo":  // lint:allow string-literal-compare the Yahoo provider's symbol rule
            return truthy(investment["price_provider_id"]) || truthy(investment["symbol"])
        case "kinesis":  // lint:allow string-literal-compare the Kinesis provider's asset rule
            if truthy(investment["price_provider_id"]) { return true }
            let fallback = truthy(investment["name"]) ? investment["name"] : investment["symbol"]
            let assetName = TextWhitespace.trim(fallback?.stringValue ?? "").lowercased()
            return !assetName.isEmpty && PriceProviders.kinesisAssets[assetName] != nil
        default:
            return truthy(investment["price_provider_id"])
        }
    }

    /// `isValidStoredPrice(value)`: `Number(value)` is finite and above zero.
    static func isValidStoredPrice(_ value: WireValue?) -> Bool {
        PriceHistory.isValid(PriceHistory.number(value))
    }

    // MARK: Launch split and persist filter

    /// `splitStartupPriceRefresh(toRefresh)`: a Kinesis holding with a usable stored price
    /// defers (the Dashboard reads stored prices and does not wait); everything else
    /// refreshes immediately. The cached-price map is built first, last duplicate id wins.
    static func splitStartupPriceRefresh(
        _ rows: [WireValue?]
    ) -> (immediate: [WireValue?], deferredKinesis: [WireValue?]) {
        var cached: [Double: Double] = [:]
        for row in rows {
            guard let investment = row?.objectValue,
                case .number(let id)? = investment["id"]
            else { continue }
            cached[id] = PriceHistory.number(investment["current_price"]) ?? Double.nan
        }
        var immediate: [WireValue?] = []
        var deferredKinesis: [WireValue?] = []
        for row in rows {
            var deferred = false
            if let investment = row?.objectValue,
                investment["price_provider"]?.stringValue == "kinesis",  // lint:allow string-literal-compare the Kinesis deferral
                case .number(let id)? = investment["id"],
                let stored = cached[id],
                isValidStoredPrice(.number(stored))
            {
                deferred = true
            }
            if deferred { deferredKinesis.append(row) } else { immediate.append(row) }
        }
        return (immediate, deferredKinesis)
    }

    /// `selectPersistedPrices(prices)`: the resolved prices that rewrite the investment — a
    /// missing, NaN or cached price does not (a zero or negative one does, as the corpus
    /// pins). The entry order is the JavaScript object's; the price travels as it arrived.
    static func selectPersistedPrices(
        _ prices: WireObject
    ) -> [(investmentId: Int, price: WireValue)] {  // lint:allow raw-id the investment id a price refresh rewrites, as the TypeScript brands it
        var updates: [(Int, WireValue)] = []
        for (key, value) in prices.entries {
            let priceData = value.objectValue ?? WireObject()
            guard let price = priceData["price"], price != .null,
                priceData["source"]?.stringValue != "cached"  // lint:allow string-literal-compare a cached price never rewrites
            else { continue }
            if case .number(let number) = price, number.isNaN { continue }
            updates.append((Int(NumberText.fromString(key)), price))
        }
        return updates.map { (investmentId: $0.0, price: $0.1) }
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
            && priceRefresh(policy) != "manual"  // lint:allow string-literal-compare manual never auto-refreshes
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
            actions.append("exchange-rates")  // lint:allow string-literal-compare the tick's action labels
        }
        if source(policy, "inflation") {
            actions.append("inflation")  // lint:allow string-literal-compare the tick's action labels
        }
        return actions
    }

    /// `quotesTickAction(online, policy)`: the hourly quote tick's one action — the policy
    /// decides first, then whether the internet is reachable.
    static func quotesTickAction(_ online: Bool, _ policy: WireObject) -> String {
        guard source(policy, "marketData"),
            priceRefresh(policy) != "manual"  // lint:allow string-literal-compare manual never auto-refreshes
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
            priceRefresh(policy) != "manual"  // lint:allow string-literal-compare manual never auto-refreshes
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
            && priceRefresh(policy) != "manual"  // lint:allow string-literal-compare manual never auto-refreshes
    }
}
