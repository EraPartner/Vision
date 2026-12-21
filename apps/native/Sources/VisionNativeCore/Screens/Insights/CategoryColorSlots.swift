import Foundation

/// Which of the theme's eight chart colours a category gets, and how the donut keeps neighbouring
/// slices apart (#240).
///
/// A root category's colour comes from a hash of its name, so the Categories list, the donut and
/// the trend lines agree. Two roots can hash to the same colour; in the donut that made touching
/// slices read as one (FOOD and FINANCE in the Demo). `ringSlots` keeps every root's hashed colour
/// unless a slice of another root on either side would get the same one, and then moves that
/// root to the nearest free colour. Consecutive slices of one root keep the root's colour and
/// alternate shades instead.
public enum CategoryColorSlots: Sendable {
    public static let paletteCount = 8

    /// One slice's colour: the palette index and the shade, 0 for the full colour and 1 or 2 for
    /// lighter ones.
    public struct Slot: Equatable, Sendable {
        public let palette: Int
        public let shade: Int
        public init(palette: Int, shade: Int) {
            self.palette = palette
            self.shade = shade
        }
    }

    /// The hashed palette index of a root category (Java `String.hashCode` of the trimmed,
    /// uppercased name, the web's `getCategoryColor`).
    public static func base(_ root: String) -> Int {
        var hash: Int32 = 0
        for character in root.trimmingCharacters(in: .whitespaces).uppercased().utf16 {
            hash = hash &* 31 &+ Int32(character)
        }
        return Int(abs(Int64(hash)) % Int64(paletteCount))
    }

    /// Colours for the slices of a ring, in drawing order. `roots` holds each slice's root
    /// category; the last slice touches the first.
    public static func ringSlots(roots: [String]) -> [Slot] {
        let count = roots.count
        guard count > 0 else { return [] }
        let keys = roots.map { $0.trimmingCharacters(in: .whitespaces).uppercased() }
        func neighbours(_ index: Int) -> [Int] {
            guard count > 1 else { return [] }
            return [(index + count - 1) % count, (index + 1) % count]
        }
        // Roots in order of first appearance; each takes its hashed colour unless an already
        // coloured, different root touches one of its slices with that colour.
        var palette: [String: Int] = [:]
        for (index, key) in keys.enumerated() where palette[key] == nil {
            var taken = Set<Int>()
            for slice in keys.indices where keys[slice] == key {
                for other in neighbours(slice) where keys[other] != key {
                    if let colour = palette[keys[other]] { taken.insert(colour) }
                }
            }
            let start = base(roots[index])
            palette[key] = (0..<paletteCount).lazy.map { (start + $0) % paletteCount }
                .first { !taken.contains($0) } ?? start
        }
        // Shades: a slice that follows one of the same root alternates between full and lighter.
        var shades = [Int](repeating: 0, count: count)
        for index in 1..<max(count, 1) where keys[index] == keys[index - 1] {
            shades[index] = shades[index - 1] == 0 ? 1 : 0
        }
        // Around the ring the last slice touches the first; with an odd run of one root they
        // would match, so the last takes the third shade.
        if count > 1, keys[count - 1] == keys[0], shades[count - 1] == shades[0] {
            shades[count - 1] = 2
        }
        return keys.indices.map { Slot(palette: palette[keys[$0]] ?? 0, shade: shades[$0]) }
    }

    /// Each root's colour in a ring, keyed by `key(_:)`, for charts that should match it.
    public static func rootPalette(ringRoots: [String]) -> [String: Int] {
        var palette: [String: Int] = [:]
        for (root, slot) in zip(ringRoots, ringSlots(roots: ringRoots)) where palette[key(root)] == nil {
            palette[key(root)] = slot.palette
        }
        return palette
    }

    /// Colours for series drawn together, such as trend lines, where every series sits next to
    /// every other. A root takes its colour from `preferred` (the donut's), else its hashed one,
    /// unless an earlier, different root already holds it; then the nearest free colour. Series
    /// of one root share its colour in successive shades.
    public static func seriesSlots(roots: [String], preferred: [String: Int] = [:]) -> [Slot] {
        var palette: [String: Int] = [:]
        var used = Set<Int>()
        var shadeCount: [String: Int] = [:]
        return roots.map { root in
            let rootKey = key(root)
            if palette[rootKey] == nil {
                let start = preferred[rootKey] ?? base(root)
                let colour = (0..<paletteCount).lazy.map { (start + $0) % paletteCount }
                    .first { !used.contains($0) } ?? start
                palette[rootKey] = colour
                used.insert(colour)
            }
            let shade = shadeCount[rootKey, default: 0]
            shadeCount[rootKey] = shade + 1
            // A fourth sibling would repeat the last shade exactly. Prefer an
            // unused hue in that case, keeping all five trend lines identifiable.
            if shade >= 3, let free = (0..<paletteCount).first(where: { !used.contains($0) }) {
                used.insert(free)
                return Slot(palette: free, shade: 0)
            }
            return Slot(palette: palette[rootKey] ?? 0, shade: min(shade, 2))
        }
    }

    /// Resolve by category ID, not rank. The donut can be filtered to one year
    /// while the trend still shows the top five across the entire window.
    public static func chartSlots(ring: [StatisticsCategory], trends: [StatisticsCategory]) -> [String: Slot] {
        let roots = ring.map { $0.path.first ?? $0.name }
        let preferred = rootPalette(ringRoots: roots)
        let trendSlots = seriesSlots(roots: trends.map { $0.path.first ?? $0.name }, preferred: preferred)
        var result = Dictionary(uniqueKeysWithValues: zip(trends.map(\.id), trendSlots))
        for (index, row) in ring.enumerated() where result[row.id] == nil {
            let previous = ring[(index + ring.count - 1) % ring.count]
            let next = ring[(index + 1) % ring.count]
            let palette = preferred[key(roots[index])] ?? base(roots[index])
            // At most two already assigned neighbours, so one shade is always free.
            result[row.id] = (0...2).map { Slot(palette: palette, shade: $0) }
                .first { $0 != result[previous.id] && $0 != result[next.id] }
        }
        return result
    }

    /// The first trend of a root carries its primary hue. Later siblings can use
    /// overflow colours. Keep only IDs and hues when the statistics page unloads.
    public static func listPalette(
        ring: [StatisticsCategory], trends: [StatisticsCategory], slots: [String: Slot]
    ) -> [CategoryID: Int] {
        var result: [CategoryID: Int] = [:]
        for row in trends + ring {
            guard let root = row.pathIds.first ?? (row.path.count == 1 ? row.categoryIds.first : nil),
                result[root] == nil, let slot = slots[row.id] else { continue }
            result[root] = slot.palette
        }
        return result
    }

    /// The form roots are compared in: trimmed and uppercased.
    public static func key(_ root: String) -> String {
        root.trimmingCharacters(in: .whitespaces).uppercased()
    }
}
