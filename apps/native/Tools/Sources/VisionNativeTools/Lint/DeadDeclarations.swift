/// The `dead-declaration` rule: a function, property or type whose name occurs once in the whole
/// tree, at its own declaration. The compiler warns about unused locals only.
///
/// It compares names, not symbols, so it reports too little rather than too much: a name that is
/// also used for something else, or only in a test, counts as used. A comment is not a use.
enum DeadDeclarations {
    struct Declaration: Sendable {
        let name: String
        let hit: NativeLint.Hit
        /// The line of its `lint:allow dead-declaration`, when it has one.
        let allowance: Int?
    }

    /// The names in one file.
    struct Names: Sendable {
        var declarations: [Declaration] = []
        /// How often each identifier occurs outside comments, string interpolations included.
        var uses: [String: Int] = [:]
    }

    /// The wire contract and the string keys: complete by design, whether or not a screen uses them.
    private static let completeByDesign = ["/API/Generated/", "/Localization/Generated/"]

    /// Requirements of system protocols, which the system calls by name.
    private static let calledBySystem = Pattern(
        #"^(?:application|window)[A-Z]|^(?:unownedExecutor|checkIsolated|allKeys|textDidChange|mtkView|validateMenuItem)$"#)

    private static let declaration = Pattern(
        #"\b(?:func|var|let|class|struct|enum|actor|protocol|typealias)\s+`?([A-Za-z_]\w*)"#)
    private static let override = Pattern(#"\boverride\b"#)

    static func names(source: [UInt8], lexed: LexedSource, file: String) -> Names {
        var names = Names()
        count(source, by: 1, into: &names.uses)
        for comment in lexed.comments where !comment.isEmpty { count(comment, by: -1, into: &names.uses) }
        guard RuleScope.of(file) == .app, !completeByDesign.contains(where: file.contains) else { return names }
        for (index, line) in lexed.code.enumerated() {
            let code = String(decoding: line, as: UTF8.self)
            guard !override.test(code) else { continue }
            for name in declaration.captures(code) where !calledBySystem.test(name) {
                names.declarations.append(Declaration(
                    name: name,
                    hit: NativeLint.Hit(rule: deadDeclarationRule, file: file, line: index + 1, text: name),
                    allowance: NativeLint.allowance(lexed, index, deadDeclarationRule)))
            }
        }
        return names
    }

    /// The hits over every file, with the `lint:allow` comments that excused one marked as used.
    static func resolve(_ scans: inout [(file: String, scan: NativeLint.FileScan)]) -> [NativeLint.Hit] {
        var uses: [String: Int] = [:]
        for (_, scan) in scans { uses.merge(scan.names.uses, uniquingKeysWith: +) }
        var hits: [NativeLint.Hit] = []
        for index in scans.indices {
            for declaration in scans[index].scan.names.declarations where uses[declaration.name] == 1 {
                if let allowance = declaration.allowance {
                    scans[index].scan.unusedAllows[allowance] = nil
                } else {
                    hits.append(declaration.hit)
                }
            }
        }
        return hits
    }

    private static func isIdentifier(_ byte: UInt8) -> Bool {
        switch byte {
        case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "A")...UInt8(ascii: "Z"),
            UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "_"), 0x80...:
            true
        default:  // lint:allow switch-default a byte has no exhaustive list of cases
            false
        }
    }

    private static func count(_ text: [UInt8], by amount: Int, into uses: inout [String: Int]) {
        var start: Int?
        for index in 0...text.count {
            if index < text.count, isIdentifier(text[index]) {
                if start == nil { start = index }
            } else if let from = start {
                uses[String(decoding: text[from..<index], as: UTF8.self), default: 0] += amount
                start = nil
            }
        }
    }
}
