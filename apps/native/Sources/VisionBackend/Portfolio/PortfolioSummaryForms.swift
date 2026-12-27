import Foundation
import VisionNativeCore

/// The two forms of the canonical portfolio summary: the values the screens hold, and the JSON
/// of the wire contract, which only the parity replay and the AI tools read (ADR-292).

extension PortfolioSummaryResponse.Summary {
    /// The holding with the figures it cannot have shown as 0: without a quote its value and
    /// returns, never a -100% loss (Astra audit-102 #31; Tor, 2026-12-13), and without an
    /// exchange rate every converted figure.
    private var shown: Self {
        var out = self
        if valuationUnavailable { for figure in Self.quotedFigures { out[keyPath: figure] = 0 } }
        if rateUnavailable { for figure in Self.convertedFigures { out[keyPath: figure] = 0 } }
        return out
    }

    /// The holding as the screens hold it.
    var screenValue: PortfolioHolding { get throws { try shown.holding } }

    /// The holding in the wire contract.
    var json: [String: JSONValue] { get throws { try shown.fields } }

    private var holding: PortfolioHolding {
        get throws {
            func money(_ value: Double) throws -> Decimal { try ScreenValue.decimal(value) }
            return PortfolioHolding(
                id: identity.id, name: identity.name, symbol: identity.symbol,
                assetClass: .init(rawValue: assetClass), isActive: isActive,
                currency: try ScreenValue.currency(currency),
                originalCurrency: try ScreenValue.currency(originalCurrency), createdAt: identity.createdAt,
                updatedAt: identity.updatedAt, notes: identity.notes, location: identity.location,
                municipality: identity.municipality,
                cadastralIncome: try ScreenValue.decimal(text: identity.cadastralIncome),
                municipalityTaxRate: try ScreenValue.decimal(text: identity.municipalityTaxRate),
                maturityDate: identity.maturityDate, priceProvider: .init(rawValue: identity.priceProvider),
                priceProviderId: identity.priceProviderId, priceUpdatedAt: identity.priceUpdatedAt,
                totalUnits: try money(totalUnits), currentPrice: try money(currentPrice),
                interestRate: try money(interestRate), totalInvested: try money(totalInvested),
                totalBuyCost: try money(totalBuyCost), totalSellProceeds: try money(totalSellProceeds),
                currentValue: try money(currentValue), totalFees: try money(totalFees),
                totalTaxes: try money(totalTaxes), totalDividends: try money(totalDividends),
                totalIncome: try money(totalIncome), avgCostBasis: try money(avgCostBasis),
                realizedGain: try money(realizedGain), unrealizedGain: try money(unrealizedGain),
                totalGain: try money(totalGain), gainLoss: try money(gainLoss),
                gainLossPercent: try money(gainLossPercent), assetGain: try money(assetGain),
                fxGain: try money(fxGain),
                nativeCurrentValue: try ScreenValue.decimal(ifPresent: nativeCurrentValue),
                accruedInterest: try money(accruedInterest),
                projectedAnnualInterest: try money(projectedAnnualInterest),
                totalAppreciation: try money(totalAppreciation), totalInKindIncome: try money(totalInKindIncome),
                usedFallbackRate: usedFallbackRate, fullyAssigned: fullyAssigned, oversold: oversold,
                byAccount: try PortfolioSummaryResponse.aggregateByAccount(contributions),
                nativeCurrentPrice: try money(nativeCurrentPrice),
                nativeAvgCostBasis: try ScreenValue.decimal(ifPresent: nativeAvgCostBasis),
                unrealizedGainPercent: try ScreenValue.decimal(ifPresent: unrealizedGainPercent),
                estimatedMonthlyRent: try ScreenValue.decimal(ifPresent: monthlyRent),
                monthlyRent: try ScreenValue.decimal(ifPresent: monthlyRent),
                feesAndTaxes: try money(feesAndTaxes), propertyReturn: try money(propertyReturn),
                accountTotals: try PortfolioSummaryResponse.aggregateAccountTotals(contributions),
                valuationUnavailable: valuationUnavailable, rateUnavailable: rateUnavailable,
                gainUnavailable: gainUnavailable)
        }
    }

    private var fields: [String: JSONValue] {
        get throws {
            func json(_ value: Double) -> JSONValue { PortfolioSummaryResponse.json(value) }
            func text(_ value: String?) -> JSONValue { value.map(JSONValue.string) ?? .null }
            var body: [String: JSONValue] = [
                "id": .int(id), "name": .string(identity.name), "symbol": text(identity.symbol),
                "asset_class": .string(assetClass), "assetClass": .string(assetClass),
                "is_active": .bool(isActive), "created_at": .string(identity.createdAt),
                "updated_at": .string(identity.updatedAt), "notes": text(identity.notes),
                "location": text(identity.location), "municipality": text(identity.municipality),
                "cadastral_income": text(identity.cadastralIncome),
                "municipality_tax_rate": text(identity.municipalityTaxRate),
                "maturity_date": text(identity.maturityDate), "maturityDate": text(identity.maturityDate),
                "price_provider": .string(identity.priceProvider),
                "price_provider_id": text(identity.priceProviderId),
                "price_provider_url": text(identity.priceProviderUrl),
                "price_provider_latest_url": text(identity.priceProviderLatestUrl),
                "price_provider_latest_path": text(identity.priceProviderLatestPath),
                "price_provider_history_url": text(identity.priceProviderHistoryUrl),
                "price_provider_history_path": text(identity.priceProviderHistoryPath),
                "price_provider_history_ts_path": text(identity.priceProviderHistoryTsPath),
                "price_provider_history_price_path": text(identity.priceProviderHistoryPricePath),
                "price_updated_at": text(identity.priceUpdatedAt),
            ]
            // Two literals, so the compiler checks each in reasonable time.
            let figures: [String: JSONValue] = [
                "currency": .string(currency), "originalCurrency": .string(originalCurrency),
                "nativeCurrentPrice": json(nativeCurrentPrice), "nativeAvgCostBasis": nativeAvgCostBasis.map(json) ?? .null,
                "unrealizedGainPercent": unrealizedGainPercent.map(json) ?? .null,
                // In the summary currency, as `monthlyRent` is; nil when the rent cannot be
                // converted (Astra audit-102 #35). Swift only.
                "estimatedMonthlyRent": monthlyRent.map(json) ?? .null,
                "totalUnits": json(totalUnits), "currentPrice": json(currentPrice),
                "current_price": json(currentPrice), "interestRate": json(interestRate),
                "interest_rate": json(interestRate), "totalInvested": json(totalInvested),
                "totalBuyCost": json(totalBuyCost), "totalSellProceeds": json(totalSellProceeds),
                "currentValue": json(currentValue), "totalFees": json(totalFees),
                "totalTaxes": json(totalTaxes), "totalDividends": json(totalDividends),
                "totalIncome": json(totalIncome), "totalInKindIncome": json(totalInKindIncome),
                "avgCostBasis": json(avgCostBasis), "realizedGain": json(realizedGain),
                "unrealizedGain": json(unrealizedGain), "totalGain": json(totalGain),
                "gainLoss": json(gainLoss), "gainLossPercent": json(gainLossPercent),
                "assetGain": json(assetGain), "fxGain": json(fxGain),
                "nativeCurrentValue": nativeCurrentValue.map(json) ?? .null,
                "usedFallbackRate": .bool(usedFallbackRate), "accruedInterest": json(accruedInterest),
                "projectedAnnualInterest": json(projectedAnnualInterest),
                "totalAppreciation": json(totalAppreciation), "feesAndTaxes": json(feesAndTaxes),
                "propertyReturn": json(propertyReturn), "monthlyRent": monthlyRent.map(json) ?? .null,
                "fullyAssigned": .bool(fullyAssigned), "oversold": .bool(oversold),
                "byAccount": try JSONValue.wire(PortfolioSummaryResponse.aggregateByAccount(contributions)),
                "accountTotals": try JSONValue.wire(
                    PortfolioSummaryResponse.aggregateAccountTotals(contributions)),
            ]
            body.merge(figures) { _, figure in figure }
            if valuationUnavailable { body["valuationUnavailable"] = .bool(true) }
            if rateUnavailable { body["rateUnavailable"] = .bool(true) }
            if gainUnavailable { body["gainUnavailable"] = .bool(true) }
            return body
        }
    }
}

extension PortfolioSummaryResponse.Totals {
    /// The totals as the screens hold them.
    var screenValue: PortfolioTotals {
        get throws {
            func money(_ value: Double) throws -> Decimal { try ScreenValue.decimal(value) }
            return PortfolioTotals(
                totalPortfolioValue: try money(totalPortfolioValue), totalInvested: try money(totalInvested),
                totalGainLoss: try money(totalGainLoss), totalRealizedGain: try money(totalRealizedGain),
                totalUnrealizedGain: try money(totalUnrealizedGain), totalGain: try money(totalGain),
                totalIncome: try money(totalIncome), totalFees: try money(totalFees),
                totalTaxes: try money(totalTaxes), totalAssetGain: try money(totalAssetGain),
                totalFxGain: try money(totalFxGain), totalReturnPct: try money(totalReturnPct),
                totalInKindIncome: try money(totalInKindIncome), usedFallbackRate: usedFallbackRate)
        }
    }

    var json: [String: JSONValue] {
        func json(_ value: Double) -> JSONValue { PortfolioSummaryResponse.json(value) }
        var totals: [String: JSONValue] = [
            "totalPortfolioValue": json(totalPortfolioValue), "totalInvested": json(totalInvested),
            "totalGainLoss": json(totalGainLoss), "totalRealizedGain": json(totalRealizedGain),
            "totalUnrealizedGain": json(totalUnrealizedGain), "totalGain": json(totalGain),
            "totalIncome": json(totalIncome), "totalDividends": json(totalDividends),
            "totalInKindIncome": json(totalInKindIncome), "totalFees": json(totalFees),
            "totalTaxes": json(totalTaxes), "totalAssetGain": json(totalAssetGain),
            "totalFxGain": json(totalFxGain), "totalReturnPct": json(totalReturnPct),
            "usedFallbackRate": .bool(usedFallbackRate),
        ]
        if valuationUnavailableCount > 0 { totals["valuationUnavailableCount"] = .int(valuationUnavailableCount) }
        if gainUnavailableCount > 0 { totals["gainUnavailableCount"] = .int(gainUnavailableCount) }
        return totals
    }
}

extension PortfolioSummaryResponse.Result {
    /// The summary route's answer.
    func answer() throws -> Answer<PortfolioSummaryData> {
        guard let presentation else { throw UnhandledJSError("the summary was built without its presentation") }
        let data = PortfolioSummaryData(
            currency: try ScreenValue.currency(currency), computedAt: presentation.computedAt,
            totals: try totals.screenValue, summaries: try summaries.map { try $0.screenValue },
            byAccount: byAccount, brokerageCashFees: presentation.brokerageCashFees,
            accountTotals: presentation.accountTotals, byAssetClass: presentation.byAssetClass.map(\.model),
            byAssetGroup: presentation.byAssetGroup.map(\.model),
            firstInvestmentDate: presentation.firstInvestmentDate)
        return Answer(value: data, data: try json(presentation))
    }

    private func json(_ presentation: PortfolioSummaryResponse.Presentation) throws -> JSONValue {
        var body: [String: JSONValue] = [
            "currency": .string(currency), "computed_at": .string(presentation.computedAt),
            "totals": .object(totals.json), "summaries": .array(try summaries.map { .object(try $0.json) }),
            "byAccount": try JSONValue.wire(byAccount),
            "accountTotals": try JSONValue.wire(presentation.accountTotals),
            "byAssetClass": .array(try presentation.byAssetClass.map { try $0.json() }),
            "byAssetGroup": .array(try presentation.byAssetGroup.map { try $0.json() }),
            "archivedInKindIncome": .array(presentation.archivedInKindIncome.map { id, amount in
                .object(["id": .int(id.rawValue), "totalInKindIncome": PortfolioSummaryResponse.json(amount)])
            }),
            "brokerageCashFees": try JSONValue.wire(presentation.brokerageCashFees),
        ]
        if let first = presentation.firstInvestmentDate { body["firstInvestmentDate"] = .string(first) }
        if let archived = presentation.archived {
            body["archivedPresentation"] = .array(
                try PortfolioSummaryResponse.archivedPresentation(archived, summaries).map(JSONValue.object))
        }
        return .object(body)
    }
}
