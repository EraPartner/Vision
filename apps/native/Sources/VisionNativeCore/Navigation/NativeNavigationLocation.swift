public import Foundation

/// A validated router location which preserves the original query spelling. `NativeRoute`
/// remains the decoded screen input; reserializing it must not rewrite saved deep links.
public struct NativeNavigationLocation: Equatable, Sendable {
    public struct Match: Equatable, Sendable {
        public let screen: NativeScreen?
        public let parameters: [String: String]

        /// The supported preview identifier used by native import consumers. The
        /// original matched parameter remains available for the staged error context.
        public var supportedBatchId: Int? {  // lint:allow raw-id route batch number shared by the bank and portfolio import reviews
            parameters["batchId"].flatMap {
                NativeNavigationIdentifier($0).positiveInteger(upTo: 9_007_199_254_740_991)
            }
        }
    }
    public static let home = NativeNavigationLocation("/")!  // lint:allow force-unwrap "/" is the root route, covered by NativeNavigationParameterTests
    public let raw: String
    public let route: NativeRoute

    public init?(_ raw: String) {
        guard let route = NativeRoute(raw) else { return nil }
        self.raw = raw
        let search = raw.firstIndex(of: "?").map { raw[raw.index(after: $0)...] } ?? ""
        self.route = NativeRoute(
            path: route.path,
            query: search.split(separator: "&", omittingEmptySubsequences: true).map { pair in
                let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
                return URLQueryItem(name: Self.decode(parts[0]), value: parts.count > 1 ? Self.decode(parts[1]) : "")
            })
    }

    public var path: String { route.path }

    /// Native-only `matchRoutes` input. Parameters belong to the match, never to a
    /// rewritten pathname: a decoded slash, question mark or hash remains data.
    /// Supported numeric aliases use Number coercion; invalid review query/error
    /// context remains a separate gate in this staged adapter.
    public var match: Match? {
        let original = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        let decoded = original.map { $0.removingPercentEncoding?.replacingOccurrences(of: "/", with: "%2F") }
        var parts = decoded.allSatisfy({ $0 != nil }) ? decoded.compactMap { $0 } : original
        while parts.count > 1, parts.last == "" { parts.removeLast() }
        let lower = (parts.count == 1 ? "/" : parts.joined(separator: "/")).lowercased()
        if let screen = NativeScreen.fixedScreens.first(where: { $0.path.lowercased() == lower }) {
            return Match(screen: screen, parameters: [:])
        }
        if lower == "/owes", TransactionsRoutes.owesIsNative { return Match(screen: .owes, parameters: [:]) }
        let normalized = parts.map { $0.lowercased() }
        // React Router's final parameter replacement is deliberately case-sensitive.
        func parameter(_ index: Int) -> String { parts[index].replacingOccurrences(of: "%2F", with: "/") }
        if parts.count == 3, normalized[1] == "accounts", !parts[2].isEmpty {
            let value = parameter(2)
            let id = AccountID(
                rawValue: NativeNavigationIdentifier(value).positiveInteger(upTo: Int(Int32.max)) ?? 0)
            return Match(screen: .accountDetail(id: id), parameters: ["id": value])
        }
        if parts.count == 4, normalized[1] == "admin", normalized[2] == "db", !parts[3].isEmpty {
            let value = parameter(3)
            return Match(screen: .tableEditor(table: value), parameters: ["table": value])
        }
        if parts.count == 4, normalized[1] == "import", normalized[3] == "review", !parts[2].isEmpty {
            let value = parameter(2)
            let screen = ImportRoutes.reviewIsNative
                ? NativeNavigationIdentifier(value).positiveInteger(upTo: 9_007_199_254_740_991)
                    .map { NativeScreen.importReview(batchId: ImportBatchNumericID(rawValue: $0)) }
                : nil
            return Match(screen: screen, parameters: ["batchId": value])
        }
        if parts.count == 5, normalized[1] == "portfolio", normalized[2] == "import", normalized[4] == "review",
            !parts[3].isEmpty
        {
            let value = parameter(3)
            return Match(
                screen: .portfolioImportReview(batchId: PortfolioImportBatchID(value)), parameters: ["batchId": value])
        }
        return nil
    }

    /// React's retired-page redirect passes `location.search` through unchanged.
    public func replacingPath(_ path: String) -> NativeNavigationLocation? {
        let search = raw.firstIndex(of: "?").map { String(raw[$0...]) } ?? ""
        return NativeNavigationLocation(path + search)
    }

    /// Deliberate query edits follow URLSearchParams, including duplicate deletion and
    /// form serialization. Navigation itself never uses this serializer.
    public func setting(_ name: String, to value: String?) -> NativeNavigationLocation? {
        let next = value.map { route.setting(name, to: $0) } ?? route.removing(name)
        return replacingQuery(next.query)
    }

    public func replacingQuery(_ query: [URLQueryItem]) -> NativeNavigationLocation? {
        let search = query.map { Self.escape($0.name) + "=" + Self.escape($0.value ?? "") }.joined(separator: "&")
        return NativeNavigationLocation(path + (search.isEmpty ? "" : "?" + search))
    }

    private static func escape(_ value: String) -> String {
        value.utf8.map { byte in
            switch byte {
            case 0x20: return "+"
            case 0x30...0x39, 0x41...0x5A, 0x61...0x7A, 0x2A, 0x2D, 0x2E, 0x5F:
                return String(UnicodeScalar(byte))
            default: return String(format: "%%%02X", byte)
            }
        }.joined()
    }

    /// URLSearchParams decodes valid percent bytes independently of malformed escapes,
    /// then replaces invalid UTF-8 rather than rejecting the whole parameter.
    private static func decode(_ value: Substring) -> String {
        let bytes = Array(value.utf8)
        var decoded: [UInt8] = []
        var index = 0
        while index < bytes.count {
            let byte = bytes[index]
            if byte == 0x25, index + 2 < bytes.count,
                let high = hex(bytes[index + 1]), let low = hex(bytes[index + 2])
            {
                decoded.append(high * 16 + low)
                index += 3
            } else {
                decoded.append(byte == 0x2B ? 0x20 : byte)
                index += 1
            }
        }
        return String(decoding: decoded, as: UTF8.self)
    }

    private static func hex(_ byte: UInt8) -> UInt8? {
        switch byte {
        case 0x30...0x39: return byte - 0x30
        case 0x41...0x46: return byte - 0x41 + 10
        case 0x61...0x66: return byte - 0x61 + 10
        default: return nil
        }
    }
}
