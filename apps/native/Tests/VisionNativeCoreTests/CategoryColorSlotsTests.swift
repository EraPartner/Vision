import Testing

@testable import VisionNativeCore

@Suite struct CategoryColorSlotsTests {
    /// No two touching slices, the last and the first included, share a colour and shade.
    private func neighboursDiffer(_ slots: [CategoryColorSlots.Slot]) -> Bool {
        guard slots.count > 1 else { return true }
        return slots.indices.allSatisfy { slots[$0] != slots[($0 + 1) % slots.count] }
    }

    @Test func rootsKeepTheirHashedColourWithoutAClash() {
        #expect(CategoryColorSlots.base("Food") == CategoryColorSlots.base(" FOOD "))
        let slots = CategoryColorSlots.ringSlots(roots: ["SHOPPING", "TELECOM", "HEALTH"])
        #expect(slots.map(\.palette) == ["SHOPPING", "TELECOM", "HEALTH"].map(CategoryColorSlots.base))
        #expect(slots.allSatisfy { $0.shade == 0 })
    }

    /// The Demo's top ten: FOOD and FINANCE hash to one colour, as do HOUSING and LEISURE.
    @Test func touchingRootsWithOneHashedColourAreMovedApart() {
        let roots = ["HOUSING", "FINANCE", "FOOD", "SHOPPING", "FOOD", "HOUSING", "TRANSPORT", "FINANCE", "LEISURE",
            "TRANSPORT"]
        #expect(CategoryColorSlots.base("FOOD") == CategoryColorSlots.base("FINANCE"))
        let slots = CategoryColorSlots.ringSlots(roots: roots)
        #expect(neighboursDiffer(slots))
        // FOOD moves; every other root keeps its hashed colour.
        #expect(slots[2].palette != CategoryColorSlots.base("FOOD"))
        #expect(slots[2].palette == slots[4].palette)
        for (index, root) in roots.enumerated() where root != "FOOD" {
            #expect(slots[index].palette == CategoryColorSlots.base(root))
        }
    }

    @Test func consecutiveSlicesOfOneRootAlternateShades() {
        let slots = CategoryColorSlots.ringSlots(roots: ["FOOD", "FOOD", "FOOD", "TELECOM"])
        #expect(slots.map(\.shade) == [0, 1, 0, 0])
        #expect(Set(slots.prefix(3).map(\.palette)).count == 1)
        // A ring of one root with an odd count: the last slice touches the first.
        #expect(CategoryColorSlots.ringSlots(roots: ["FOOD", "FOOD", "FOOD"]).map(\.shade) == [0, 1, 2])
        #expect(CategoryColorSlots.ringSlots(roots: ["FOOD"]) == [.init(palette: CategoryColorSlots.base("FOOD"), shade: 0)])
        #expect(CategoryColorSlots.ringSlots(roots: []).isEmpty)
    }

    /// The Demo's trend lines take the donut's root colours, FOOD's moved one included, and no
    /// two lines match.
    @Test func trendLinesMatchTheDonutAndStayDistinct() {
        let ring = ["HOUSING", "FINANCE", "FOOD", "SHOPPING", "FOOD", "HOUSING", "TRANSPORT", "FINANCE", "LEISURE",
            "TRANSPORT"]
        let donut = CategoryColorSlots.rootPalette(ringRoots: ring)
        let lines = CategoryColorSlots.seriesSlots(
            roots: ["HOUSING", "FINANCE", "FOOD", "SHOPPING", "FOOD"], preferred: donut)
        #expect(lines.map(\.palette) == ["HOUSING", "FINANCE", "FOOD", "SHOPPING", "FOOD"].map { donut[$0] })
        #expect(lines[4].shade == 1)
        #expect(Set(lines.map { "\($0.palette)-\($0.shade)" }).count == lines.count)
        // Without donut colours, two roots that hash alike still get different lines.
        let hashed = CategoryColorSlots.seriesSlots(roots: ["FOOD", "FINANCE"])
        #expect(hashed[0].palette == CategoryColorSlots.base("FOOD"))
        #expect(hashed[1].palette != hashed[0].palette)
    }

    @Test func reorderedRingAndFiveSiblingTrendsKeepOneSwatchPerCategory() {
        let rows = (1...7).map { index in
            StatisticsCategory(
                id: String(index), name: "Item \(index)", categoryIds: [], path: ["Food", "Item \(index)"],
                pathIds: [], values: [:], incomeByOwner: [:])
        }
        let ring = [rows[3], rows[6], rows[0], rows[2], rows[5]]
        let trends = Array(rows.prefix(5))
        let slots = CategoryColorSlots.chartSlots(ring: ring, trends: trends)
        #expect(slots.count == 7)
        #expect(neighboursDiffer(ring.compactMap { slots[$0.id] }))
        let lines = trends.compactMap { slots[$0.id] }
        #expect(Set(lines.map { "\($0.palette)-\($0.shade)" }).count == 5)
        #expect(slots[ring[0].id] == lines[3])
        #expect(slots[ring[2].id] == lines[0])
    }

    @Test func listUsesTheMovedRootHueEvenWhenTheRingStartsWithAnOverflowSibling() {
        let finance = CategoryID(rawValue: 1)
        let food = CategoryID(rawValue: 2)
        let rows = (1...5).map { index in
            StatisticsCategory(
                id: String(index), name: "Item \(index)", categoryIds: [],
                path: [index == 1 ? "FINANCE" : "FOOD", "Item \(index)"],
                pathIds: [index == 1 ? finance : food, CategoryID(rawValue: 10 + index)],
                values: [:], incomeByOwner: [:])
        }
        let ring = [rows[0], rows[4], rows[1], rows[2], rows[3]]
        let slots = CategoryColorSlots.chartSlots(ring: ring, trends: rows)
        let list = CategoryColorSlots.listPalette(ring: ring, trends: rows, slots: slots)
        #expect(list.count == 2)
        #expect(list[finance] == CategoryColorSlots.base("FINANCE"))
        #expect(list[food] != CategoryColorSlots.base("FOOD"))
        #expect(list[food] == slots[rows[1].id]?.palette)
        #expect(list[food] != slots[rows[4].id]?.palette)
    }

    @Test func noRingOfUpToTenSlicesHasMatchingNeighbours() {
        let names = ["FOOD", "FINANCE", "HOUSING", "LEISURE", "TRANSPORT", "INCOME", "SHOPPING", "HEALTH", "TELECOM",
            "TRAVEL", "GIFTS", "PETS"]
        // A fixed linear congruential sequence, so a failure reproduces.
        var state: UInt64 = 0x5DEE_CE66
        func next(_ bound: Int) -> Int {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int((state >> 33) % UInt64(bound))
        }
        for _ in 0..<2_000 {
            let roots = (0...next(10)).map { _ in names[next(names.count)] }
            #expect(neighboursDiffer(CategoryColorSlots.ringSlots(roots: roots)), "\(roots)")
        }
    }
}
