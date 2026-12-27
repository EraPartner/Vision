import Foundation

/// A menu or dock action the native shell performs (Electron's `ElectronMenuAction`).
public struct MenuAction: Hashable, Sendable {
    /// `ElectronMenuAction['action']`; the raw value is the Electron action name.
    public enum Kind: String, CaseIterable, Hashable, Sendable {
        case newTransaction = "new-transaction"
        case openSettings = "open-settings"
        case closeSettings = "close-settings"
        case setTheme = "set-theme"
        case navigate
        case toggleSidebar = "toggle-sidebar"
        /// Swift app only (ADR-285).
        case toggleBalances = "toggle-balances"
        case openPalette = "open-palette"
        case openShortcuts = "open-shortcuts"

        /// The answer shows on the page, so the main window comes forward for it.
        public var showsPage: Bool {
            switch self {
            case .newTransaction, .navigate, .toggleSidebar, .openPalette, .openShortcuts: true
            case .openSettings, .closeSettings, .setTheme, .toggleBalances: false
            }
        }
    }

    public let action: Kind
    public let payload: String?

    public init(_ action: Kind, payload: String? = nil) {
        self.action = action
        self.payload = payload
    }

    public static let openSettings = MenuAction(.openSettings)
    public static let closeSettings = MenuAction(.closeSettings)
    public static let openShortcuts = MenuAction(.openShortcuts)
    public static let newTransaction = MenuAction(.newTransaction)
    public static let toggleSidebar = MenuAction(.toggleSidebar)
    public static let toggleBalances = MenuAction(.toggleBalances)
    /// Opens the command palette.
    public static let openPalette = MenuAction(.openPalette)

    public static func navigate(_ path: String) -> MenuAction { MenuAction(.navigate, payload: path) }
    public static func setTheme(_ mode: String) -> MenuAction { MenuAction(.setTheme, payload: mode) }
}

/// What a menu item does. Shell actions go to the native owners (`NativeShellModel`), page
/// commands to the page on screen; the others are standard AppKit actions, sent through the
/// responder chain.
public enum MenuCommand: Hashable, Sendable {
    case action(MenuAction)
    case openExternal(String)
    /// The selected transactions (`TransactionsModel.perform(_:)`).
    case transaction(TransactionMenuAction)
    case back
    case forward
    case find
    case open
    case createReport
    case backUpNow
    /// Import from iPhone or iPad: macOS fills this item with the devices nearby.
    case importFromDevice
    case checkForUpdates
    case pageSetup
    case about
    /// Brings the main window forward, from the menu bar icon.
    case showApp
    case hide
    case hideOthers
    case showAll
    case quit
    case closeWindow
    case undo
    case redo
    case cut
    case copy
    case paste
    case pasteAndMatchStyle
    case delete
    case selectAll
    case text(TextCommand)
    case print
    case reload
    case resetZoom
    case zoomIn
    case zoomOut
    case customizeToolbar
    case toggleFullScreen
    case minimize
    case zoom
    case bringAllToFront
}

/// What macOS does with the text being edited: the submenus at the end of the Edit menu.
public enum TextCommand: CaseIterable, Hashable, Sendable {
    case showSpelling, checkSpelling, checkSpellingWhileTyping
    case showSubstitutions, smartCopyPaste, smartQuotes, smartDashes, smartLinks, textReplacement
    case makeUpperCase, makeLowerCase, capitalize
    case startSpeaking, stopSpeaking
}

public struct KeyModifiers: OptionSet, Hashable, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    public static let command = KeyModifiers(rawValue: 1)
    public static let shift = KeyModifiers(rawValue: 2)
    public static let option = KeyModifiers(rawValue: 4)
    public static let control = KeyModifiers(rawValue: 8)
}

/// An AppKit key equivalent: a lowercase key plus modifiers.
public struct KeyEquivalent: Hashable, Sendable {
    public let key: String
    public let modifiers: KeyModifiers

    public init(_ key: String, _ modifiers: KeyModifiers = .command) {
        self.key = key
        self.modifiers = modifiers
    }

    /// The ⌫ key as AppKit spells it in a key equivalent.
    public static let backspace = "\u{8}"
}

public struct MenuItemModel: Hashable, Sendable {
    public let title: String
    public let command: MenuCommand
    public let keyEquivalent: KeyEquivalent?
    /// A hidden item that only adds a second key equivalent for a visible one.
    public let isHidden: Bool
    /// The SF Symbol before the title, as macOS 26 menus show for app commands.
    public let symbol: String?

    public init(
        _ title: String, _ command: MenuCommand, _ keyEquivalent: KeyEquivalent? = nil, symbol: String? = nil,
        isHidden: Bool = false
    ) {
        self.title = title
        self.command = command
        self.keyEquivalent = keyEquivalent
        self.symbol = symbol
        self.isHidden = isHidden
    }
}

public enum SubmenuRole: Hashable, Sendable {
    case plain
    case services
    /// File › Open Recent; filled each time it opens.
    case recentFiles
    case window
    case help
}

public indirect enum MenuEntry: Hashable, Sendable {
    case item(MenuItemModel)
    /// A line that names the items below it.
    case header(String)
    case separator
    case submenu(title: String, role: SubmenuRole, entries: [MenuEntry])
}

/// The menu bar and the Dock menu. Titles use Apple's own terms in both languages and come from
/// the app's string table; the standard items (Hide, Cut, Minimize…) keep AppKit's actions.
public enum ApplicationMenu: Sendable {
    /// The pages ⌘1 to ⌘9 open, wherever they sit in the Go menu.
    public static let goRoutes: [(path: String, titleKey: String)] = [
        ("/", "nav.home"),
        ("/transactions", "nav.transactions"),
        ("/statistics", "nav.statistics"),
        ("/categories", "nav.categories"),
        ("/recipients", "nav.recipients"),
        ("/import", "nav.importExport"),
        ("/portfolio", "nav.portfolio"),
        ("/portfolio/net-worth", "nav.netWorth"),
        ("/ai-chat", "nav.aiChat"),
    ]

    /// `THEME_MENU_MODES`; the ids match `ThemeMode`.
    public static let themeModes: [(id: String, titleKey: String)] = [
        ("light", "layout.light"),
        ("dark", "layout.dark"),
        ("system", "layout.system"),
        ("schedule", "layout.schedule"),
    ]

    /// - Parameter adminMode: adds the Admin pages to the Go menu, as in the sidebar.
    public static func build(appName: String, strings: ShellStrings, adminMode: Bool = false) -> [MenuEntry] {
        let t = { (key: NativeTextKey) in strings.t(key) }
        return [
            .submenu(title: appName, role: .plain, entries: appMenu(appName: appName, strings: strings)),
            .submenu(title: t(.menuFile), role: .plain, entries: fileMenu(strings)),
            .submenu(title: t(.menuEdit), role: .plain, entries: editMenu(strings)),
            .submenu(title: t(.menuView), role: .plain, entries: viewMenu(strings)),
            .submenu(title: t(.menuGo), role: .plain, entries: goMenu(strings, adminMode: adminMode)),
            .submenu(title: t(.menuTransaction), role: .plain, entries: transactionMenu(strings)),
            .submenu(title: t(.menuWindow), role: .window, entries: windowMenu(strings)),
            .submenu(title: t(.menuHelp), role: .help, entries: helpMenu(strings)),
        ]
    }

    private static func appMenu(appName: String, strings: ShellStrings) -> [MenuEntry] {
        let named = { (key: NativeTextKey) in strings.t(key, ["app": appName]) }
        return [
            .item(MenuItemModel(named(.menuAbout), .about)),
            .item(MenuItemModel(strings.t(.menuCheckForUpdates), .checkForUpdates, symbol: "arrow.down.circle")),
            .separator,
            .item(
                MenuItemModel(
                    strings.t(.menuSettings), .action(.openSettings), KeyEquivalent(","), symbol: "gearshape")),
            .separator,
            .submenu(title: strings.t(.menuServices), role: .services, entries: []),
            .separator,
            .item(MenuItemModel(named(.menuHide), .hide, KeyEquivalent("h"))),
            .item(MenuItemModel(strings.t(.menuHideOthers), .hideOthers, KeyEquivalent("h", [.command, .option]))),
            .item(MenuItemModel(strings.t(.menuShowAll), .showAll)),
            .separator,
            .item(MenuItemModel(named(.menuQuit), .quit, KeyEquivalent("q"))),
        ]
    }

    private static func fileMenu(_ strings: ShellStrings) -> [MenuEntry] {
        let t = { (key: NativeTextKey) in strings.t(key) }
        return [
            .item(
                MenuItemModel(
                    t(.menuNewTransaction), .action(.newTransaction), KeyEquivalent("n"), symbol: "plus")),
            .item(MenuItemModel(t(.menuOpen), .open, KeyEquivalent("o"), symbol: "folder")),
            .submenu(title: t(.menuOpenRecent), role: .recentFiles, entries: []),
            .separator,
            .item(MenuItemModel(t(.menuCloseWindow), .closeWindow, KeyEquivalent("w"))),
            .separator,
            .item(
                MenuItemModel(
                    t(.menuImportCsv), .action(.navigate("/import")), KeyEquivalent("i", [.command, .shift]),
                    symbol: "square.and.arrow.down")),
            .item(MenuItemModel(t(.menuImportFromDevice), .importFromDevice)),
            .item(MenuItemModel(t(.menuCreateReport), .createReport, symbol: "doc.richtext")),
            .item(MenuItemModel(t(.menuBackUpNow), .backUpNow, symbol: "externaldrive.badge.timemachine")),
            .separator,
            .item(MenuItemModel(t(.menuPageSetup), .pageSetup, KeyEquivalent("p", [.command, .shift]))),
            .item(MenuItemModel(t(.menuPrint), .print, KeyEquivalent("p"), symbol: "printer")),
        ]
    }

    private static func editMenu(_ strings: ShellStrings) -> [MenuEntry] {
        let t = { (key: NativeTextKey) in strings.t(key) }
        func text(_ title: NativeTextKey, _ command: TextCommand, _ key: KeyEquivalent? = nil) -> MenuEntry {
            .item(MenuItemModel(t(title), .text(command), key))
        }
        return [
            .item(MenuItemModel(t(.menuUndo), .undo, KeyEquivalent("z"))),
            .item(MenuItemModel(t(.menuRedo), .redo, KeyEquivalent("z", [.command, .shift]))),
            .separator,
            .item(MenuItemModel(t(.menuCut), .cut, KeyEquivalent("x"))),
            .item(MenuItemModel(t(.menuCopy), .copy, KeyEquivalent("c"))),
            .item(MenuItemModel(t(.menuPaste), .paste, KeyEquivalent("v"))),
            .item(
                MenuItemModel(
                    t(.menuPasteAndMatchStyle), .pasteAndMatchStyle, KeyEquivalent("v", [.command, .option, .shift]))),
            .item(MenuItemModel(t(.menuDelete), .delete)),
            .item(MenuItemModel(t(.menuSelectAll), .selectAll, KeyEquivalent("a"))),
            .separator,
            .item(MenuItemModel(t(.menuFind), .find, KeyEquivalent("f"), symbol: "magnifyingglass")),
            .submenu(
                title: t(.menuSpelling), role: .plain,
                entries: [
                    text(.menuShowSpelling, .showSpelling, KeyEquivalent(":")),
                    text(.menuCheckSpelling, .checkSpelling, KeyEquivalent(";")),
                    text(.menuCheckSpellingWhileTyping, .checkSpellingWhileTyping),
                ]),
            .submenu(
                title: t(.menuSubstitutions), role: .plain,
                entries: [
                    text(.menuShowSubstitutions, .showSubstitutions), .separator,
                    text(.menuSmartCopyPaste, .smartCopyPaste), text(.menuSmartQuotes, .smartQuotes),
                    text(.menuSmartDashes, .smartDashes), text(.menuSmartLinks, .smartLinks),
                    text(.menuTextReplacement, .textReplacement),
                ]),
            .submenu(
                title: t(.menuTransformations), role: .plain,
                entries: [
                    text(.menuMakeUpperCase, .makeUpperCase), text(.menuMakeLowerCase, .makeLowerCase),
                    text(.menuCapitalize, .capitalize),
                ]),
            .submenu(
                title: t(.menuSpeech), role: .plain,
                entries: [text(.menuStartSpeaking, .startSpeaking), text(.menuStopSpeaking, .stopSpeaking)]),
        ]
    }

    private static func viewMenu(_ strings: ShellStrings) -> [MenuEntry] {
        let t = { (key: NativeTextKey) in strings.t(key) }
        let appearance: [MenuEntry] = themeModes.map { mode in
            .item(MenuItemModel(strings.t(mode.titleKey), .action(.setTheme(mode.id))))
        }
        return [
            .item(
                MenuItemModel(
                    t(.menuHideSidebar), .action(.toggleSidebar), KeyEquivalent("s", [.command, .control]),
                    symbol: "sidebar.left")),
            .item(
                MenuItemModel(
                    t(.menuHideBalances), .action(.toggleBalances), KeyEquivalent("h", [.command, .shift]),
                    symbol: "eye.slash")),
            .item(MenuItemModel(t(.menuCustomizeToolbar), .customizeToolbar)),
            .submenu(title: t(.menuAppearance), role: .plain, entries: appearance),
            .separator,
            .item(MenuItemModel(t(.menuRefresh), .reload, KeyEquivalent("r"), symbol: "arrow.clockwise")),
            .separator,
            .item(MenuItemModel(t(.menuActualSize), .resetZoom, KeyEquivalent("0"))),
            .item(MenuItemModel(t(.menuZoomIn), .zoomIn, KeyEquivalent("+"), symbol: "plus.magnifyingglass")),
            // Plain ⌘= on layouts where + needs Shift.
            .item(MenuItemModel(t(.menuZoomIn), .zoomIn, KeyEquivalent("="), isHidden: true)),
            .item(MenuItemModel(t(.menuZoomOut), .zoomOut, KeyEquivalent("-"), symbol: "minus.magnifyingglass")),
            .separator,
            .item(
                MenuItemModel(t(.menuEnterFullScreen), .toggleFullScreen, KeyEquivalent("f", [.command, .control]))),
        ]
    }

    /// Back and Forward, then the sidebar: its top pages, one submenu per section, the assistant
    /// and the palette. Every page of the app is reachable from here.
    private static func goMenu(_ strings: ShellStrings, adminMode: Bool) -> [MenuEntry] {
        let digits = Dictionary(uniqueKeysWithValues: goRoutes.enumerated().map { ($1.path, $0 + 1) })
        let page = { (item: NavItem) -> MenuEntry in
            .item(
                MenuItemModel(
                    strings.t(item.titleKey), .action(.navigate(item.url)),
                    digits[item.url].map { KeyEquivalent("\($0)") }, symbol: item.symbol))
        }
        var entries: [MenuEntry] = [
            .item(MenuItemModel(strings.t(.menuBack), .back, KeyEquivalent("["), symbol: "chevron.backward")),
            .item(MenuItemModel(strings.t(.menuForward), .forward, KeyEquivalent("]"), symbol: "chevron.forward")),
            .separator,
        ]
        for section in NavigationRegistry.visibleSections(adminMode: adminMode) {
            if let label = section.labelKey {
                entries.append(
                    .submenu(title: strings.t(label), role: .plain, entries: section.items.map(page)))
            } else {
                entries += section.items.map(page)
            }
        }
        entries += NavigationRegistry.footerItems.map(page)
        entries += [
            .separator,
            .item(
                MenuItemModel(
                    strings.t(.menuSearch), .action(.openPalette), KeyEquivalent("k"), symbol: "magnifyingglass")),
        ]
        return entries
    }

    private static func transactionMenu(_ strings: ShellStrings) -> [MenuEntry] {
        let item = { (key: NativeTextKey, action: TransactionMenuAction, equivalent: KeyEquivalent?) -> MenuEntry in
            .item(MenuItemModel(strings.t(key), .transaction(action), equivalent, symbol: action.symbol))
        }
        return [
            item(.menuTransactionDetails, .details, KeyEquivalent("i")),
            item(.contextMenuQuickLook, .quickLook, KeyEquivalent("y")),
            .separator,
            item(.menuTransactionEdit, .edit, KeyEquivalent("e")),
            item(.menuTransactionCategory, .category, nil),
            item(.menuTransactionPayee, .payee, nil),
            item(.menuTransactionTags, .tags, nil),
            item(.menuTransactionSplit, .split, nil),
            item(.menuTransactionDuplicate, .duplicate, KeyEquivalent("d")),
            item(.menuTransactionExclude, .toggleActive, nil),
            item(.menuTransactionTransfer, .transfer, nil),
            .separator,
            item(.menuTransactionCopy, .copy, KeyEquivalent("c", [.command, .shift])),
            item(.menuTransactionExport, .export, KeyEquivalent("e", [.command, .shift])),
            .separator,
            item(.menuTransactionDelete, .delete, KeyEquivalent(KeyEquivalent.backspace)),
        ]
    }

    private static func windowMenu(_ strings: ShellStrings) -> [MenuEntry] {
        [
            .item(MenuItemModel(strings.t(.menuMinimize), .minimize, KeyEquivalent("m"))),
            .item(MenuItemModel(strings.t(.menuZoom), .zoom)),
            .separator,
            .item(MenuItemModel(strings.t(.menuBringAllToFront), .bringAllToFront)),
        ]
    }

    private static func helpMenu(_ strings: ShellStrings) -> [MenuEntry] {
        [
            .item(MenuItemModel(strings.t(.menuKeyboardShortcuts), .action(.openShortcuts), symbol: "keyboard")),
            .separator,
            .item(MenuItemModel(strings.t(.menuSourceCode), .openExternal(ShellLinks.repository))),
            .item(MenuItemModel(strings.t(.menuDocumentation), .openExternal(ShellLinks.documentation))),
        ]
    }

    /// The Dock icon's menu: what is worth starting without bringing the window forward first.
    /// AppKit adds the open windows and the recent files itself.
    public static func dock(strings: ShellStrings) -> [MenuEntry] {
        [
            .item(MenuItemModel(strings.t(.menuNewTransaction), .action(.newTransaction))),
            .item(MenuItemModel(strings.t(.menuImportCsv), .action(.navigate("/import")))),
            .separator,
            .item(MenuItemModel(strings.t(.navHome), .action(.navigate("/")))),
            .item(MenuItemModel(strings.t(.navTransactions), .action(.navigate("/transactions")))),
            .item(MenuItemModel(strings.t(.navNetWorth), .action(.navigate("/portfolio/net-worth")))),
        ]
    }

    /// Every item with a key equivalent, depth first, for duplicate checks.
    public static func keyEquivalents(_ entries: [MenuEntry]) -> [(title: String, key: KeyEquivalent)] {
        entries.flatMap { entry -> [(title: String, key: KeyEquivalent)] in
            switch entry {
            case .item(let item):
                return item.keyEquivalent.map { [(item.title, $0)] } ?? []
            case .separator, .header:
                return []
            case .submenu(_, _, let children):
                return keyEquivalents(children)
            }
        }
    }
}
