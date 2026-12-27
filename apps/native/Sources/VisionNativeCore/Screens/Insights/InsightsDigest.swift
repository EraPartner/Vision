public import Foundation
import Observation

public struct StatisticsDigest: Decodable, Equatable, Sendable {
    public struct NewSubscription: Decodable, Equatable, Sendable, Identifiable {
        public let recipientId: RecipientID
        public let recipientName: String
        public let latestAmount: Decimal
        public let currency: CurrencyCode
        public let detectedPattern: String
        public let predictedNext: String

        public init(
            recipientId: RecipientID, recipientName: String, latestAmount: Decimal, currency: CurrencyCode,
            detectedPattern: String, predictedNext: String
        ) {
            self.recipientId = recipientId
            self.recipientName = recipientName
            self.latestAmount = latestAmount
            self.currency = currency
            self.detectedPattern = detectedPattern
            self.predictedNext = predictedNext
        }
        /// One payee has a series per currency.
        public var id: String { "\(recipientId.rawValue):\(currency.rawValue)" }
        public var dismissal: JSONValue {
            .object(["kind": .string("subscription_new"), "recipient_id": .int(recipientId.rawValue)])
        }
    }
    public struct PriceChange: Decodable, Equatable, Sendable, Identifiable {
        public let recipientId: RecipientID
        public let recipientName: String
        public let previousAmount: Decimal
        public let newAmount: Decimal
        public let percentChange: Decimal
        public let direction: String
        public let currency: CurrencyCode

        public init(
            recipientId: RecipientID, recipientName: String, previousAmount: Decimal, newAmount: Decimal,
            percentChange: Decimal, direction: String, currency: CurrencyCode
        ) {
            self.recipientId = recipientId
            self.recipientName = recipientName
            self.previousAmount = previousAmount
            self.newAmount = newAmount
            self.percentChange = percentChange
            self.direction = direction
            self.currency = currency
        }
        /// One payee has a series per currency.
        public var id: String { "\(recipientId.rawValue):\(currency.rawValue)" }
        public var dismissal: JSONValue {
            .object(["kind": .string("subscription_price_change"), "recipient_id": .int(recipientId.rawValue)])
        }
    }
    public struct Outlier: Decodable, Equatable, Sendable, Identifiable {
        public let categoryId: CategoryID
        public let categoryName: String
        public let monthKey: String
        public let comparisonEndDay: Int
        public let currentAmount: Decimal
        public let baselineMedian: Decimal
        /// The currency of both amounts.
        public let currency: CurrencyCode?
        public let deviation: Decimal
        public let direction: String

        public init(
            categoryId: CategoryID, categoryName: String, monthKey: String, comparisonEndDay: Int,
            currentAmount: Decimal, baselineMedian: Decimal, currency: CurrencyCode? = nil,
            deviation: Decimal, direction: String
        ) {
            self.categoryId = categoryId
            self.categoryName = categoryName
            self.monthKey = monthKey
            self.comparisonEndDay = comparisonEndDay
            self.currentAmount = currentAmount
            self.baselineMedian = baselineMedian
            self.currency = currency
            self.deviation = deviation
            self.direction = direction
        }
        public var id: String { "\(categoryId.rawValue):\(monthKey)" }
        public var dismissal: JSONValue {
            .object([
                "kind": .string("category_outlier"), "category_id": .int(categoryId.rawValue), "month_key": .string(monthKey),
            ])
        }
    }
    public struct Subscriptions: Decodable, Equatable, Sendable {
        public let new: [NewSubscription]
        public let priceChanges: [PriceChange]

        public init(new: [NewSubscription], priceChanges: [PriceChange]) {
            self.new = new
            self.priceChanges = priceChanges
        }
    }
    public let subscriptionCreep: Subscriptions
    public let categoryOutliers: [Outlier]
    public let cashForecast: OpenAPI.CashForecastInsight?

    public init(
        subscriptionCreep: Subscriptions, categoryOutliers: [Outlier],
        cashForecast: OpenAPI.CashForecastInsight? = nil
    ) {
        self.subscriptionCreep = subscriptionCreep
        self.categoryOutliers = categoryOutliers
        self.cashForecast = cashForecast
    }
    public var findingCount: Int {
        subscriptionCreep.new.count + subscriptionCreep.priceChanges.count + categoryOutliers.count
    }
}

public protocol StatisticsDigestService: Sendable {
    func statisticsDigest() async throws -> StatisticsDigest
    func dismissStatisticsInsight(_ body: JSONValue) async throws
}
extension APIClient: StatisticsDigestService {
    public func statisticsDigest() async throws -> StatisticsDigest {
        try await send(
            InsightRequest<OpenAPIOperations.GetInsightsDigest, StatisticsDigest>(
                OpenAPIOperations.GetInsightsDigest(), query: []))
    }
    public func dismissStatisticsInsight(_ body: JSONValue) async throws {
        _ = try await send(OpenAPIOperations.DismissInsight(body: .unknown(body)))
    }
}

@MainActor
@Observable
public final class StatisticsDigestModel {
    public private(set) var data: StatisticsDigest?
    public private(set) var error: String?
    public private(set) var isLoading = true
    public private(set) var dismissing: Set<String> = []
    public var expanded = false
    @ObservationIgnored private let service: any StatisticsDigestService
    @ObservationIgnored private var loadedAt: Date?
    @ObservationIgnored private var task: Task<Void, Never>?
    public init(service: any StatisticsDigestService) { self.service = service }
    init(printSnapshot value: NativeStatisticsPrintSnapshot) {
        service = APIClient(baseURL: { nil })
        data = value.digest
        error = value.digestError
        expanded = value.digestExpanded
        isLoading = false
    }
    public func load(force: Bool = false) async {
        if !force, let loadedAt, Date().timeIntervalSince(loadedAt) < 30 { return }
        if let task {
            await task.value
            return
        }
        let task = Task { [weak self] in
            guard let self else { return }
            do {
                self.data = try await self.service.statisticsDigest()
                self.error = nil
                self.loadedAt = Date()
            } catch let error as APIError {
                if case .contract = error { self.error = error.localizedDescription }
            } catch {}  // lint:allow discarded-error the last digest stays; the service logs its failure
            self.isLoading = false
        }
        self.task = task
        await task.value
        self.task = nil
    }
    public func dismiss(_ body: JSONValue, key: String) async {
        guard !dismissing.contains(key) else { return }
        dismissing.insert(key)
        do {
            try await service.dismissStatisticsInsight(body)
            await load(force: true)
        } catch { self.error = error.localizedDescription }
        dismissing.remove(key)
    }
}
