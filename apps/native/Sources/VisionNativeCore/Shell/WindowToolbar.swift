/// The buttons of the window toolbar (ADR-294). Back and Forward are there from the start; View ›
/// Customize Toolbar… offers the rest. Each runs a menu bar command and is dimmed when that is.
///
/// The raw value is the item's identifier in the saved toolbar.
public enum WindowToolbarItem: String, CaseIterable, Sendable {
    case back, forward, newTransaction, search, hideBalances, importFile, report, backUp, refresh, print

    public var command: MenuCommand {
        switch self {
        case .back: .back
        case .forward: .forward
        case .newTransaction: .action(.newTransaction)
        case .search: .action(.openPalette)
        case .hideBalances: .action(.toggleBalances)
        case .importFile: .action(.navigate("/import"))
        case .report: .createReport
        case .backUp: .backUpNow
        case .refresh: .reload
        case .print: .print
        }
    }

    /// The side of the page history that the button's menu lists.
    public var history: NativeNavigationHistory.Direction? {
        switch self {
        case .back: .back
        case .forward: .forward
        case .newTransaction, .search, .hideBalances, .importFile, .report, .backUp, .refresh, .print: nil
        }
    }

    private var titleKey: NativeTextKey {
        switch self {
        case .back: .menuBack
        case .forward: .menuForward
        case .newTransaction: .menuNewTransaction
        case .search: .menuSearch
        case .hideBalances: .menuHideBalances
        case .importFile: .menuImportCsv
        case .report: .menuCreateReport
        case .backUp: .menuBackUpNow
        case .refresh: .menuRefresh
        case .print: .menuPrint
        }
    }

    /// The menu title, without the ellipsis a button does not carry.
    public func title(_ strings: ShellStrings) -> String {
        let title = strings.t(titleKey)
        return title.hasSuffix("…") ? String(title.dropLast()) : title
    }

    /// The SF Symbol, which shows the state for the button that switches something.
    public func symbol(in context: MenuContext) -> String {
        switch self {
        case .back: "chevron.backward"
        case .forward: "chevron.forward"
        case .newTransaction: "plus"
        case .search: "magnifyingglass"
        case .hideBalances: context.hidesBalances ? "eye.slash" : "eye"
        case .importFile: "square.and.arrow.down"
        case .report: "doc.richtext"
        case .backUp: "externaldrive.badge.timemachine"
        case .refresh: "arrow.clockwise"
        case .print: "printer"
        }
    }
}
