import Foundation

/// The SSRF guard of `apps/node-backend/src/lib/urlSafety.ts`: a URL the backend fetches on a
/// user's behalf may only be http(s), carry no credentials, and every host literal or resolved
/// DNS address must be public.
enum URLSafety {
    /// `BlockedUrlError`.
    struct Blocked: Error, Sendable {
        let message: String
    }

    /// `ALLOWED_PROTOCOLS`.
    private static let allowedProtocols: Set<String> = ["http", "https"]

    /// `parseIpv4Octets` + `isOctetQuad`: four integers 0–255, nil otherwise.
    private static func ipv4Octets(_ ip: String) -> [Int]? {
        let raw = ip.split(separator: ".", omittingEmptySubsequences: false).compactMap { Int($0) }
        guard ip.split(separator: ".", omittingEmptySubsequences: false).count == 4,
            raw.count == 4
        else { return nil }
        let octets = raw
        guard octets.allSatisfy({ $0 >= 0 && $0 <= 255 }) else { return nil }
        return octets
    }

    /// Only digits, and no leading zero. The system reads `0177` as octal 127, so an address with
    /// such a part would be checked as one host and reached as another.
    private static func isPlainOctet(_ part: Substring) -> Bool {
        part.utf8.allSatisfy { (UInt8(ascii: "0")...UInt8(ascii: "9")).contains($0) }
            && (part.utf8.count == 1 || part.utf8.first != UInt8(ascii: "0"))
    }

    /// `isBlockedIpv4` — unparseable fails closed.
    static func isBlockedIPv4(_ ip: String) -> Bool {
        guard let o = ipv4Octets(ip), ip.split(separator: ".").allSatisfy(isPlainOctet) else { return true }
        let a = o[0]
        let b = o[1]
        if a == 0 { return true }
        if a == 10 { return true }
        if a == 127 { return true }
        if a == 169 && b == 254 { return true }
        if a == 172 && (16...31).contains(b) { return true }
        if a == 192 && b == 168 { return true }
        if a == 100 && (64...127).contains(b) { return true }
        if a >= 224 { return true }  // multicast, reserved and broadcast
        return false
    }

    /// `net.isIP` as a kind: 4, 6 or 0 (not an IP literal). A valid IPv4 is four dotted integers;
    /// an IPv6 contains at least one `:`.
    static func ipKind(_ host: String) -> Int {
        if ipv4Octets(host) != nil { return 4 }
        if host.contains(":") { return 6 }
        return 0
    }

    /// `isBlockedIpv6` — loopback, unspecified, IPv4-mapped, ULA and link-local are blocked.
    /// The rules apply to the parsed 16 bytes, so every spelling of one address (`::1`,
    /// `0:0:0:0:0:0:0:1`, `::ffff:7f00:1`, upper case) gets the same answer. An address that
    /// does not parse fails closed.
    static func isBlockedIPv6(_ ip: String) -> Bool {
        let addr = ip.split(separator: "%", omittingEmptySubsequences: false).first.map(String.init) ?? ""
        guard let bytes = ipv6Bytes(addr) else { return true }
        let head = bytes[0..<10].allSatisfy { $0 == 0 }
        // ::/128 unspecified and ::1/128 loopback.
        if head && bytes[10] == 0 && bytes[11] == 0 && bytes[12] == 0 && bytes[13] == 0 && bytes[14] == 0
            && bytes[15] <= 1
        {
            return true
        }
        // ::ffff:0:0/96 IPv4-mapped: the embedded IPv4 address decides.
        if head && bytes[10] == 0xff && bytes[11] == 0xff {
            return isBlockedIPv4("\(bytes[12]).\(bytes[13]).\(bytes[14]).\(bytes[15])")
        }
        // 64:ff9b::/96 NAT64 and 2002::/16 6to4 also carry an IPv4 address, which decides.
        if bytes[0..<12].elementsEqual([0x00, 0x64, 0xff, 0x9b, 0, 0, 0, 0, 0, 0, 0, 0]) {
            return isBlockedIPv4("\(bytes[12]).\(bytes[13]).\(bytes[14]).\(bytes[15])")
        }
        if bytes[0] == 0x20 && bytes[1] == 0x02 {
            return isBlockedIPv4("\(bytes[2]).\(bytes[3]).\(bytes[4]).\(bytes[5])")
        }
        if bytes[0] == 0xff { return true }  // ff00::/8 multicast
        if bytes[0] & 0xfe == 0xfc { return true }  // fc00::/7 ULA
        if bytes[0] == 0xfe && bytes[1] & 0xc0 == 0x80 { return true }  // fe80::/10 link-local
        return false
    }

    /// `inet_pton(AF_INET6, ...)`: the address's 16 bytes, nil when it is not IPv6 text.
    static func ipv6Bytes(_ text: String) -> [UInt8]? {
        var address = in6_addr()
        guard inet_pton(AF_INET6, text, &address) == 1 else { return nil }
        return withUnsafeBytes(of: &address) { Array($0) }  // lint:allow with-unsafe-bytes inet_pton address bytes copied within the call
    }

    /// `isBlockedAddress` for a literal: not a recognizable IP fails closed.
    static func isBlockedAddress(_ ip: String) -> Bool {
        let kind = ipKind(ip)
        if kind == 4 { return isBlockedIPv4(ip) }
        if kind == 6 { return isBlockedIPv6(ip) }
        return true
    }

    /// `assertPublicHttpUrl(rawUrl)`: throws `Blocked` on any violation, returns the parsed URL.
    /// `resolve` answers the DNS lookup (`dns.lookup(host, { all: true })`).
    static func assertPublicHTTP(
        _ rawURL: String, resolve: @Sendable (String) throws -> [String]
    ) throws -> URLComponents {
        func blocked(_ message: String) -> Blocked { Blocked(message: message) }

        let (url, host, isLiteral) = try checkShape(rawURL)
        if isLiteral { return url }

        let addresses: [String]
        do {
            addresses = try resolve(host)
        } catch {
            throw blocked("DNS resolution failed for host: \(host)")
        }
        guard !addresses.isEmpty else { throw blocked("No DNS records for host: \(host)") }
        for address in addresses where isBlockedAddress(address) {
            throw blocked("Host \(host) resolves to a blocked address: \(address)")
        }
        return url
    }

    /// `assertPublicHttpUrl(rawUrl, { resolveDns: false })`: the scheme, credential and
    /// literal-address checks only; a host name passes without a lookup.
    static func assertPublicHTTPWithoutDNS(_ rawURL: String) throws {
        _ = try checkShape(rawURL)
    }

    /// `new URL(rawUrl)` strips leading and trailing C0 controls and spaces and drops ASCII tab
    /// and newline anywhere before it parses; the message still quotes the raw input.
    static func whatwgInput(_ rawURL: String) -> String {
        var scalars = Array(rawURL.unicodeScalars)
        while let first = scalars.first, first.value <= 0x20 { scalars.removeFirst() }
        while let last = scalars.last, last.value <= 0x20 { scalars.removeLast() }
        scalars.removeAll { $0 == "\t" || $0 == "\n" || $0 == "\r" }
        var text = ""
        text.unicodeScalars.append(contentsOf: scalars)
        return text
    }

    /// The checks before the DNS lookup: the parsed URL, its host, and whether the host is
    /// an IP literal (already checked).
    private static func checkShape(_ rawURL: String) throws -> (URLComponents, String, Bool) {
        func blocked(_ message: String) -> Blocked { Blocked(message: message) }

        guard let url = URLComponents(string: whatwgInput(rawURL)) else { throw blocked("Invalid URL: \(rawURL)") }
        guard let scheme = url.scheme?.lowercased() else { throw blocked("Invalid URL: \(rawURL)") }
        guard allowedProtocols.contains(scheme) else {
            throw blocked("Blocked URL scheme \"\(scheme):\" — only http and https are allowed")
        }
        if url.user != nil || url.password != nil {
            throw blocked("URLs with embedded credentials are blocked")
        }
        guard let host = url.host, !host.isEmpty else { throw blocked("URL has no host") }

        // `URL.hostname` keeps IPv6 brackets only in `host` (percent-encoded form); the literal
        // is the host without them.
        let literal = (host.first == "[") && (host.last == "]")
            ? String(host.dropFirst().dropLast()) : host
        if ipKind(literal) != 0 {
            if isBlockedAddress(literal) {
                throw blocked("Blocked private/loopback address: \(host)")
            }
            return (url, host, true)
        }
        return (url, host, false)
    }
}
