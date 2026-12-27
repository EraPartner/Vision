/// What the shell reports to the menu bar each time a menu opens or a key equivalent is pressed.
public struct MenuContext: Equatable, Sendable {
    /// The native shell is on screen and takes input (no launch, restore or graph reload).
    public var isReady: Bool
    /// The palette, Settings, a report, onboarding or a dialog covers the page.
    public var isCovered: Bool
    /// A text field or editor has the keyboard focus.
    public var isEditingText: Bool
    public var path: String
    /// `ThemeMode` of the saved theme.
    public var themeMode: String?
    public var isSidebarVisible: Bool
    /// Money amounts show as dots (ADR-285).
    public var hidesBalances: Bool
    public var canGoBack: Bool
    public var canGoForward: Bool
    /// The page, or the dialog that covers it, has a search field.
    public var canFind: Bool
    public var canPrint: Bool
    public var canCreateReport: Bool
    public var canCheckForUpdates: Bool
    /// The Transaction menu's items the selection allows.
    public var transactionActions: Set<TransactionMenuAction>
    /// The selected transaction is left out of totals, so the item offers to include it.
    public var selectionIsExcluded: Bool

    public init(
        isReady: Bool = false, isCovered: Bool = false, isEditingText: Bool = false, path: String = "",
        themeMode: String? = nil, isSidebarVisible: Bool = true, hidesBalances: Bool = false,
        canGoBack: Bool = false, canGoForward: Bool = false, canFind: Bool = false, canPrint: Bool = false, canCreateReport: Bool = false,
        canCheckForUpdates: Bool = false, transactionActions: Set<TransactionMenuAction> = [],
        selectionIsExcluded: Bool = false
    ) {
        self.isReady = isReady
        self.isCovered = isCovered
        self.isEditingText = isEditingText
        self.path = path
        self.themeMode = themeMode
        self.isSidebarVisible = isSidebarVisible
        self.hidesBalances = hidesBalances
        self.canGoBack = canGoBack
        self.canGoForward = canGoForward
        self.canFind = canFind
        self.canPrint = canPrint
        self.canCreateReport = canCreateReport
        self.canCheckForUpdates = canCheckForUpdates
        self.transactionActions = transactionActions
        self.selectionIsExcluded = selectionIsExcluded
    }
}

/// How one menu item shows: dimmed or not, ticked or not, and a title that follows the state.
public struct MenuItemState: Equatable, Sendable {
    public var isEnabled: Bool
    public var isChecked: Bool
    /// Replaces the item's title, for items that name what they will do.
    public var titleKey: NativeTextKey?

    public init(isEnabled: Bool, isChecked: Bool = false, titleKey: NativeTextKey? = nil) {
        self.isEnabled = isEnabled
        self.isChecked = isChecked
        self.titleKey = titleKey
    }
}

extension ApplicationMenu {
    /// The state of an item the shell performs. Standard AppKit items (Cut, Minimize…) are
    /// validated by whichever object in the responder chain handles them.
    public static func state(of command: MenuCommand, in context: MenuContext) -> MenuItemState {
        let onPage = context.isReady && !context.isCovered
        switch command {
        case .action(let action):
            return state(of: action, in: context)
        case .transaction(let action):
            // ⌘⌫, ⌘E and the like stay with a focused text field.
            return MenuItemState(
                isEnabled: onPage && !context.isEditingText && context.transactionActions.contains(action),
                titleKey: action == .toggleActive && context.selectionIsExcluded ? .menuTransactionInclude : nil)
        case .back: return MenuItemState(isEnabled: onPage && context.canGoBack)
        case .forward: return MenuItemState(isEnabled: onPage && context.canGoForward)
        case .find: return MenuItemState(isEnabled: context.isReady && context.canFind)
        case .print: return MenuItemState(isEnabled: context.canPrint)
        case .createReport: return MenuItemState(isEnabled: onPage && context.canCreateReport)
        case .open, .backUpNow: return MenuItemState(isEnabled: context.isReady)
        case .checkForUpdates: return MenuItemState(isEnabled: context.isReady && context.canCheckForUpdates)
        case .resetZoom, .zoomIn, .zoomOut: return MenuItemState(isEnabled: context.isReady)
        case .openExternal, .importFromDevice, .pageSetup, .about, .showApp, .hide, .hideOthers, .showAll, .quit,
            .closeWindow, .undo, .redo, .cut, .copy, .paste, .pasteAndMatchStyle, .delete, .selectAll, .text, .reload,
            .customizeToolbar, .toggleFullScreen, .minimize, .zoom, .bringAllToFront:
            return MenuItemState(isEnabled: true)
        }
    }

    private static func state(of action: MenuAction, in context: MenuContext) -> MenuItemState {
        switch action.action {
        case .toggleSidebar:
            return MenuItemState(
                isEnabled: context.isReady, titleKey: context.isSidebarVisible ? .menuHideSidebar : .menuShowSidebar)
        case .toggleBalances:
            return MenuItemState(isEnabled: context.isReady, isChecked: context.hidesBalances)
        case .setTheme:
            return MenuItemState(isEnabled: context.isReady, isChecked: action.payload == context.themeMode)
        case .navigate:
            // The tick marks the sidebar's row, so a detail page ticks the list it belongs to.
            let current = NavigationRegistry.matchItem(path: context.path)?.url
            return MenuItemState(isEnabled: context.isReady, isChecked: current != nil && action.payload == current)
        case .newTransaction, .openSettings, .closeSettings, .openPalette, .openShortcuts:
            return MenuItemState(isEnabled: context.isReady)
        }
    }
}
