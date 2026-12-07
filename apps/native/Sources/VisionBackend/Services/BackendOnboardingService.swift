import Foundation
public import VisionNativeCore

/// The native onboarding service of ADR-275: the bank list, the starter categories and the
/// first import served from the in-process areas — typed values in and out, `DomainError`
/// failures, no envelope and no form body.
public struct BackendOnboardingService: NativeOnboardingService {
    private let database: BackendDatabase
    private let views: MaterializedViewRefresher

    public init(dependencies: InProcessBackend.AppDependencies) {
        self.init(database: dependencies.database, views: dependencies.views)
    }

    init(database: BackendDatabase, views: MaterializedViewRefresher) {
        self.database = database
        self.views = views
    }

    public func onboardingAdapters() async throws -> [ImportAdapter] {
        try await call { session in
            try InfoArea.supportedAdapters(session).data
                .decode(OpenAPIOperations.GetSupportedAdapters.Response.self).items
        }
    }

    /// A starter category through the create-or-get rules of `POST /api/categories`.
    public func onboardingCreateCategory(_ category: NativeOnboardingCategory) async throws {
        let general = category.general
        let detail = category.detail
        try await call { (session: BackendSession) throws -> Void in
            let input = try CategoriesArea.legacyCreateBody(
                .object(JSObject([("general", .string(general)), ("detail", .string(detail))])))
            _ = try CategoriesArea.createOrGet(session, input)
        }
    }

    /// The first import of a built-in bank, as `POST /api/import/csv` runs it.
    public func onboardingImport(file: ImportFile, bank: String) async throws -> NativeOnboardingImportReceipt {
        let views = self.views
        return try await call { session in
            try ImportUploadsArea.importCsv(
                session, file: try ImportUploadsArea.uploadedFile(file), bankName: bank, views: views
            ).data.decode(NativeOnboardingImportReceipt.self)
        }
    }

    private func call<Value: Sendable>(_ body: @Sendable (BackendSession) throws -> Value) async throws -> Value {
        do {
            return try await database.run(body)
        } catch let error as BackendHTTPError {
            throw DomainError(error)
        }
    }
}
