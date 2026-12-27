public import Foundation
public import VisionNativeCore

extension APIClient: RecipientsService {
    public func payeePage(_ query: PayeePageQuery, offset: Int, limit: Int) async throws -> PayeePage {
        let list = try await send(
            OpenAPIOperations.GetRecipients(
                limit: limit, offset: offset, search: query.search, active: query.active,
                uncategorized: query.uncategorized, sortBy: query.sortBy, sortDir: query.sortDir))
        return PayeePage(items: list.items, total: list.total)
    }

    public func createPayee(name: String, notes: String?) async throws -> Bool {
        try await send(OpenAPIOperations.CreateRecipient(body: OpenAPI.RecipientCreate(name: name, notes: notes))).created
    }

    public func updatePayee(id: RecipientID, patch: PayeePatch) async throws {
        _ = try await send(PayeePatchRequest(id: id, patch: patch))
    }

    public func deletePayee(id: RecipientID) async throws {
        _ = try await send(OpenAPIOperations.DeleteRecipient(id: id))
    }

    public func mergePayees(primaryId: RecipientID, aliasIds: [RecipientID]) async throws -> PayeeMergeResult {
        try await send(PayeeMergeRequest(primaryId: primaryId, aliasIds: aliasIds))
    }

    public func unmergePayee(id: RecipientID) async throws {
        _ = try await send(OpenAPIOperations.UnmergeRecipient(id: id))
    }

    public func matchRules(recipientId: RecipientID) async throws -> [OpenAPI.RecipientPattern] {
        try await send(OpenAPIOperations.GetRecipientPatterns(id: recipientId)).items
    }

    public func createMatchRule(recipientId: RecipientID, body: MatchRuleBody) async throws {
        _ = try await send(MatchRuleCreateRequest(recipientId: recipientId, body: body))
    }

    public func updateMatchRule(recipientId: RecipientID, patternId: RecipientPatternID, patch: MatchRulePatch) async throws {
        _ = try await send(MatchRulePatchRequest(recipientId: recipientId, patternId: patternId, patch: patch))
    }

    public func deleteMatchRule(recipientId: RecipientID, patternId: RecipientPatternID) async throws {
        _ = try await send(OpenAPIOperations.DeleteRecipientPattern(id: recipientId, patternId: patternId))
    }

    public func previewMatchRule(recipientId: RecipientID, pattern: String, kind: MatchRuleKind, caseSensitive: Bool)
        async throws -> Int
    {
        try await send(
            OpenAPIOperations.PreviewRecipientPattern(
                id: recipientId,
                body: .init(pattern: pattern, patternKind: .init(rawValue: kind.rawValue), caseSensitive: caseSensitive))
        ).matchCount
    }
}

/// `PATCH /api/recipients/{id}` (operationId `updateRecipient`) with `PayeePatch`. The
/// answer is not read (the screen refetches).
public struct PayeePatchRequest: APIOperation {
    public typealias Response = APIEmpty
    public static let operationId = OpenAPIOperations.UpdateRecipient.operationId
    public static let method = OpenAPIOperations.UpdateRecipient.method
    public static let pathTemplate = OpenAPIOperations.UpdateRecipient.pathTemplate

    public let id: RecipientID
    public let patch: PayeePatch

    public init(id: RecipientID, patch: PayeePatch) {
        self.id = id
        self.patch = patch
    }

    public var path: String { OpenAPIOperations.UpdateRecipient(id: id, body: OpenAPI.RecipientUpdate()).path }

    public func encodedBody() throws -> Data? {
        try APIBody.encode(patch)
    }
}

/// `POST /api/recipients/{id}/merge` (operationId `mergeRecipient`): the spec leaves the
/// answer an untyped envelope, so this request reads the fields the notices need.
public struct PayeeMergeRequest: APIOperation {
    public typealias Response = PayeeMergeResult
    public static let operationId = OpenAPIOperations.MergeRecipient.operationId
    public static let method = OpenAPIOperations.MergeRecipient.method
    public static let pathTemplate = OpenAPIOperations.MergeRecipient.pathTemplate

    public let primaryId: RecipientID
    public let aliasIds: [RecipientID]

    public init(primaryId: RecipientID, aliasIds: [RecipientID]) {
        self.primaryId = primaryId
        self.aliasIds = aliasIds
    }

    public var path: String {
        OpenAPIOperations.MergeRecipient(id: primaryId, body: .init(aliasIds: aliasIds)).path
    }

    public func encodedBody() throws -> Data? {
        try APIBody.encode(OpenAPIOperations.MergeRecipient.Body(aliasIds: aliasIds))
    }
}

/// `POST /api/recipients/{id}/patterns` (operationId `createRecipientPattern`) with
/// `MatchRuleBody` (`notes: null` for no note).
public struct MatchRuleCreateRequest: APIOperation {
    public typealias Response = APIEmpty
    public static let operationId = OpenAPIOperations.CreateRecipientPattern.operationId
    public static let method = OpenAPIOperations.CreateRecipientPattern.method
    public static let pathTemplate = OpenAPIOperations.CreateRecipientPattern.pathTemplate

    public let recipientId: RecipientID
    public let body: MatchRuleBody

    public init(recipientId: RecipientID, body: MatchRuleBody) {
        self.recipientId = recipientId
        self.body = body
    }

    public var path: String {
        OpenAPIOperations.CreateRecipientPattern(id: recipientId, body: .init(pattern: body.pattern)).path
    }

    public func encodedBody() throws -> Data? {
        try APIBody.encode(body)
    }
}

/// `PATCH /api/recipients/{id}/patterns/{patternId}` (operationId `updateRecipientPattern`)
/// with `MatchRulePatch`.
public struct MatchRulePatchRequest: APIOperation {
    public typealias Response = APIEmpty
    public static let operationId = OpenAPIOperations.UpdateRecipientPattern.operationId
    public static let method = OpenAPIOperations.UpdateRecipientPattern.method
    public static let pathTemplate = OpenAPIOperations.UpdateRecipientPattern.pathTemplate

    public let recipientId: RecipientID
    public let patternId: RecipientPatternID
    public let patch: MatchRulePatch

    public init(recipientId: RecipientID, patternId: RecipientPatternID, patch: MatchRulePatch) {
        self.recipientId = recipientId
        self.patternId = patternId
        self.patch = patch
    }

    public var path: String {
        OpenAPIOperations.UpdateRecipientPattern(id: recipientId, patternId: patternId, body: .init()).path
    }

    public func encodedBody() throws -> Data? {
        try APIBody.encode(patch)
    }
}
