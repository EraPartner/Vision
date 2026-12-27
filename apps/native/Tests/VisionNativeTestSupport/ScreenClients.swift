public import Foundation
public import VisionNativeCore

// The screens over one client, as the tests of the screens build them.

extension NativeSettingsModel {
    public convenience init(client: APIClient) { self.init(service: client) }
}

extension ResearchDossiersModel {
    public convenience init(client: APIClient) { self.init(service: client) }
}

extension TaxScreens {
    public convenience init(client: APIClient, now: @escaping @Sendable () -> Date = { Date() }) {
        self.init(
            computations: client, dashboard: client, settings: client, widgetService: client,
            deductionService: client,
            categories: client, now: now)
    }
}

extension ResearchChartBuilderModel {
    public convenience init(client: APIClient, store: any ResearchChartLayoutStore = ResearchChartLayoutMemoryStore()) {
        self.init(service: client, store: store)
    }
}

extension ResearchScreens {
    public convenience init(client: APIClient) { self.init(service: client) }
}

extension StatisticsScreens {
    public init(client: APIClient) {
        self.init(
            model: StatisticsModel(service: client), saved: SavedChartsModel(service: client),
            digest: StatisticsDigestModel(service: client))
    }
}

extension AnalysisScreens {
    public convenience init(
        client: APIClient, sqlRead: (@MainActor () async -> Data?)? = nil,
        sqlWrite: (@MainActor (Data) async -> Void)? = nil
    ) {
        self.init(service: client, sqlRead: sqlRead, sqlWrite: sqlWrite)
    }
}

extension PortfolioScreens {
    public convenience init(client: APIClient, now: @escaping @Sendable () -> Date = { Date() }) {
        self.init(service: client, now: now)
    }
}

extension NativeShellNotificationsModel {
    public convenience init(
        client: APIClient, storage: NativeShellNotificationStorage = .unavailable,
        timeZone: TimeZone = .autoupdatingCurrent, now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.init(service: client, storage: storage, timeZone: timeZone, now: now)
    }
}

extension ResearchForecastScreens {
    public convenience init(client: APIClient) { self.init(service: client) }
}
