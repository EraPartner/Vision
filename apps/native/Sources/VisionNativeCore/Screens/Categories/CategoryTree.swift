public import Foundation

/// The Categories screen's link path and the filters of a category name's transactions link.
public enum CategoriesScreen: Sendable {
    public static let path = "/categories"

    /// The name link's filters: `category_id` for a leaf, or `category_ids` for a branch's
    /// subtree, with `filter_label=<path>`.
    public static func transactionsFilters(_ node: OpenAPI.CategoryNode, subtreeIds: [CategoryID]) -> TransactionFilters {
        var filters = TransactionFilters()
        if subtreeIds.count == 1 {
            filters.categoryId = node.id
        } else {
            filters.categoryIds = subtreeIds
        }
        filters.filterLabel = CategoryTree.pathLabel(node)
        return filters
    }
}

/// One visible row of the tree: the node, its depth and its visible children's count.
public struct CategoryTreeRow: Equatable, Sendable, Identifiable {
    public let node: OpenAPI.CategoryNode
    public let level: Int
    /// The visible children (`descendants` of the web's row).
    public let childCount: Int

    public var id: CategoryID { node.id }
    /// A branch has a disclosure chevron and its Delete is disabled.
    public var isBranch: Bool { childCount > 0 }

    public init(node: OpenAPI.CategoryNode, level: Int, childCount: Int) {
        self.node = node
        self.level = level
        self.childCount = childCount
    }
}

/// The tree `CategoriesPage` builds from `GET /api/categories/tree`: the visible nodes (all,
/// or the active ones plus their ancestors for context), siblings by name then id, and the
/// flat list of rows under the expanded branches.
public struct CategoryTree: Sendable {
    /// Every node the server returned, active or not.
    public let all: [OpenAPI.CategoryNode]
    /// The nodes the tree shows.
    public let visible: [OpenAPI.CategoryNode]
    private let children: [CategoryID: [OpenAPI.CategoryNode]]
    /// The visible nodes in each node's subtree, the node included.
    private let subtreeCounts: [CategoryID: Int]
    /// The roots, sorted.
    public let roots: [OpenAPI.CategoryNode]

    public init(nodes: [OpenAPI.CategoryNode], showAll: Bool, locale: Locale = Locale(identifier: "en")) {
        all = nodes
        if showAll {
            visible = nodes
        } else {
            // Old data may have an inactive ancestor above an active descendant: keep it as
            // context rather than orphaning the child.
            let kept = Set(nodes.filter(\.isActive).flatMap(\.pathIds))
            visible = nodes.filter { kept.contains($0.id) }
        }
        var map: [CategoryID: [OpenAPI.CategoryNode]] = [:]
        var topLevel: [OpenAPI.CategoryNode] = []
        for node in visible {
            if let parent = node.parentId {
                map[parent, default: []].append(node)
            } else {
                topLevel.append(node)
            }
        }
        let order: (OpenAPI.CategoryNode, OpenAPI.CategoryNode) -> Bool = { left, right in
            let byName = left.name.compare(right.name, locale: locale)
            if byName != .orderedSame { return byName == .orderedAscending }
            return left.id < right.id
        }
        children = map.mapValues { $0.sorted(by: order) }
        var counts: [CategoryID: Int] = [:]
        for node in visible { for id in Set(node.pathIds) { counts[id, default: 0] += 1 } }
        subtreeCounts = counts
        roots = topLevel.sorted(by: order)
    }

    /// `path.join(" / ")`.
    public static func pathLabel(_ node: OpenAPI.CategoryNode) -> String {
        node.path.joined(separator: " / ")
    }

    /// The visible children of a node, sorted.
    public func children(of id: CategoryID) -> [OpenAPI.CategoryNode] {
        children[id] ?? []
    }

    /// The visible nodes with children (Expand all's ids, in visible order).
    public var branchIds: [CategoryID] {
        visible.filter { !(children[$0.id] ?? []).isEmpty }.map(\.id)
    }

    /// Every branch is open (the View menu then offers Collapse all).
    public func allExpanded(_ expanded: Set<CategoryID>) -> Bool {
        let branches = branchIds
        return !branches.isEmpty && branches.allSatisfy { expanded.contains($0) }
    }

    /// The rows in rendered order: each root, and the children of every expanded node.
    public func rows(expanded: Set<CategoryID>) -> [CategoryTreeRow] {
        var result: [CategoryTreeRow] = []
        func walk(_ node: OpenAPI.CategoryNode, _ level: Int) {
            let kids = children(of: node.id)
            result.append(CategoryTreeRow(node: node, level: level, childCount: kids.count))
            guard expanded.contains(node.id) else { return }
            for child in kids { walk(child, level + 1) }
        }
        for root in roots { walk(root, 0) }
        return result
    }

    /// The branch badge: the visible nodes in the subtree, the node included.
    public func subtreeCount(_ id: CategoryID) -> Int {
        subtreeCounts[id] ?? 0
    }

    /// The node and every descendant, active or not (the transactions link's ids).
    public func subtreeIds(_ id: CategoryID) -> [CategoryID] {
        all.filter { $0.pathIds.contains(id) }.map(\.id)
    }

    /// Merge targets: active nodes outside the source's subtree.
    public func mergeTargets(_ source: OpenAPI.CategoryNode) -> [OpenAPI.CategoryNode] {
        all.filter { Self.isMergeTarget($0, for: source) }
    }

    private static func isMergeTarget(_ node: OpenAPI.CategoryNode, for source: OpenAPI.CategoryNode) -> Bool {
        node.isActive && node.id != source.id && !node.pathIds.contains(source.id)
    }

    /// Merge category is enabled while a target exists.
    public func canMerge(_ node: OpenAPI.CategoryNode) -> Bool {
        all.contains { Self.isMergeTarget($0, for: node) }
    }

    /// The Parent select: active nodes, without the edited node and its descendants.
    public func parentOptions(editing node: OpenAPI.CategoryNode?) -> [OpenAPI.CategoryNode] {
        all.filter { candidate in
            // The current parent stays listed when it is inactive, or Edit would show none (A18-5).
            (candidate.isActive || candidate.id == node?.parentId) && (node.map { !candidate.pathIds.contains($0.id) } ?? true)
        }
    }

    /// A node by id among every node.
    public func node(_ id: CategoryID) -> OpenAPI.CategoryNode? {
        all.first { $0.id == id }
    }
}
