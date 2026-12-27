import Foundation
import Testing

@testable import VisionNativeCore

@Suite struct ApplicationMenuTests {
    static let english = ShellStrings(
        language: .en,
        table: [
            "menu.about": "About {app}", "menu.checkForUpdates": "Check for Updates…", "menu.settings": "Settings…",
            "menu.hide": "Hide {app}", "menu.hideOthers": "Hide Others", "menu.showAll": "Show All",
            "menu.quit": "Quit {app}", "menu.file": "File", "menu.edit": "Edit", "menu.view": "View", "menu.go": "Go",
            "menu.transaction": "Transaction", "menu.window": "Window", "menu.help": "Help",
            "menu.newTransaction": "New Transaction", "menu.importCsv": "Import CSV…",
            "menu.appearance": "Appearance", "nav.home": "Home", "nav.money": "Money", "layout.light": "Light",
        ])

    private func build(_ strings: ShellStrings = english, adminMode: Bool = false) -> [MenuEntry] {
        ApplicationMenu.build(appName: "Vision Native", strings: strings, adminMode: adminMode)
    }

    private func submenu(_ entries: [MenuEntry], _ title: String) -> [MenuEntry] {
        for entry in entries {
            if case .submenu(let submenuTitle, _, let children) = entry, submenuTitle == title { return children }
        }
        Issue.record("missing submenu \(title)")
        return []
    }

    private func items(_ entries: [MenuEntry]) -> [MenuItemModel] {
        entries.compactMap { entry in
            if case .item(let item) = entry { return item }
            return nil
        }
    }

    /// Every item, submenus included.
    private func allItems(_ entries: [MenuEntry]) -> [MenuItemModel] {
        entries.flatMap { entry -> [MenuItemModel] in
            switch entry {
            case .item(let item): return [item]
            case .submenu(_, _, let children): return allItems(children)
            case .separator, .header: return []
            }
        }
    }

    @Test func topLevelMenusFollowTheMacOrder() {
        let titles = build().compactMap { entry -> String? in
            if case .submenu(let title, _, _) = entry { return title }
            return nil
        }
        #expect(titles == ["Vision Native", "File", "Edit", "View", "Go", "Transaction", "Window", "Help"])
    }

    @Test func appMenuHasTheStandardItems() {
        let app = items(submenu(build(), "Vision Native"))
        #expect(
            app.map(\.title) == [
                "About Vision Native", "Check for Updates…", "Settings…", "Hide Vision Native", "Hide Others",
                "Show All", "Quit Vision Native",
            ])
        #expect(app[2].command == .action(.openSettings))
        #expect(app[2].keyEquivalent == KeyEquivalent(","))
    }

    @Test func fileMenuOpensImportsAndPrints() {
        let file = items(submenu(build(), "File"))
        #expect(
            file.map(\.command) == [
                .action(.newTransaction), .open, .closeWindow, .action(.navigate("/import")), .importFromDevice,
                .createReport, .backUpNow, .pageSetup, .print,
            ])
        #expect(
            file.map(\.keyEquivalent) == [
                KeyEquivalent("n"), KeyEquivalent("o"), KeyEquivalent("w"), KeyEquivalent("i", [.command, .shift]),
                nil, nil, nil, KeyEquivalent("p", [.command, .shift]), KeyEquivalent("p"),
            ])
    }

    @Test func editMenuOffersEveryTextCommandOnce() {
        let commands = allItems(submenu(build(), "Edit")).compactMap { item -> TextCommand? in
            if case .text(let command) = item.command { return command }
            return nil
        }
        #expect(commands == TextCommand.allCases)
    }

    @Test func viewMenuHasTheAppearances() {
        let view = submenu(build(), "View")
        #expect(items(view).first?.command == .action(.toggleSidebar))
        #expect(items(view).first?.keyEquivalent == KeyEquivalent("s", [.command, .control]))
        let appearance = items(submenu(view, "Appearance"))
        #expect(
            appearance.map(\.command)
                == ["light", "dark", "system", "schedule"].map { MenuCommand.action(.setTheme($0)) })
        #expect(appearance.first?.title == "Light")
        #expect(
            items(submenu(build(), "Help")).map(\.command) == [
                .action(.openShortcuts), .openExternal(ShellLinks.repository),
                .openExternal(ShellLinks.documentation),
            ])
    }

    @Test func goMenuReachesEveryPageAndKeepsTheDigits() {
        let go = submenu(build(), "Go")
        #expect(items(go).first?.command == .back)
        #expect(submenu(go, "Money").isEmpty == false)
        let pages = allItems(go).compactMap { item -> (path: String, key: KeyEquivalent?)? in
            guard case .action(let action) = item.command, action.action == .navigate, let path = action.payload
            else { return nil }
            return (path, item.keyEquivalent)
        }
        let listed = NavigationRegistry.sections.flatMap(\.items) + NavigationRegistry.footerItems
        #expect(pages.map(\.path) == listed.map(\.url))
        for (index, route) in ApplicationMenu.goRoutes.enumerated() {
            #expect(pages.first { $0.path == route.path }?.key == KeyEquivalent("\(index + 1)"))
        }
        // The Admin pages come and go with admin mode, as in the sidebar.
        let admin = allItems(submenu(build(adminMode: true), "Go"))
        #expect(admin.count == allItems(go).count + NavigationRegistry.adminSection.items.count)
    }

    /// A toolbar button does what its menu item does, and only that: no command exists without one.
    @Test func everyToolbarButtonRunsAMenuCommand() {
        let menu = allItems(build())
        for button in WindowToolbarItem.allCases {
            #expect(menu.contains { $0.command == button.command }, "\(button.rawValue)")
            #expect(!button.title(Self.english).hasSuffix("…"), "\(button.rawValue)")
        }
        #expect(WindowToolbarItem.hideBalances.symbol(in: MenuContext(hidesBalances: true)) == "eye.slash")
        #expect(WindowToolbarItem.hideBalances.symbol(in: MenuContext()) == "eye")
    }

    @Test func zoomInAlsoAnswersPlainCommandEquals() {
        let view = items(submenu(build(), "View"))
        let zoomIn = view.filter { $0.command == .zoomIn }
        #expect(zoomIn.map(\.keyEquivalent) == [KeyEquivalent("+"), KeyEquivalent("=")])
        #expect(zoomIn.map(\.isHidden) == [false, true])
        #expect(view.filter(\.isHidden).count == 1)
    }

    @Test func keyEquivalentsAreUnique() {
        let keys = ApplicationMenu.keyEquivalents(build(adminMode: true))
        #expect(Set(keys.map(\.key)).count == keys.count)
    }

    @Test func dutchLabelsComeFromTheSameKeys() {
        let dutch = ShellStrings(
            language: .nl,
            table: ["menu.file": "Archief", "menu.newTransaction": "Nieuwe transactie", "menu.window": "Venster"])
        #expect(items(submenu(build(dutch), "Archief")).first?.title == "Nieuwe transactie")
        // A missing translation falls back to the key, like t().
        #expect(items(submenu(build(dutch), "Venster")).first?.title == "menu.minimize")
    }

    @Test func dockMenuOffersTheQuickStarts() {
        let dock = items(ApplicationMenu.dock(strings: Self.english))
        #expect(
            dock.map(\.command) == [
                .action(.newTransaction), .action(.navigate("/import")), .action(.navigate("/")),
                .action(.navigate("/transactions")), .action(.navigate("/portfolio/net-worth")),
            ])
    }
}

@Suite struct MenuStateTests {
    private func ready(_ change: (inout MenuContext) -> Void = { _ in }) -> MenuContext {
        var context = MenuContext(isReady: true, path: "/", themeMode: "dark")
        change(&context)
        return context
    }

    @Test func nothingRunsBeforeTheShellIsReady() {
        let context = MenuContext(canGoBack: true, canFind: true, canCheckForUpdates: true)
        for command: MenuCommand in [
            .action(.newTransaction), .action(.navigate("/import")), .back, .find, .open, .backUpNow, .zoomIn,
        ] {
            #expect(!ApplicationMenu.state(of: command, in: context).isEnabled)
        }
        #expect(ApplicationMenu.state(of: .about, in: context).isEnabled)
        #expect(ApplicationMenu.state(of: .reload, in: context).isEnabled)
    }

    @Test func theThemeAndThePageAreTicked() {
        let context = ready { $0.path = "/categories/12" }
        #expect(ApplicationMenu.state(of: .action(.setTheme("dark")), in: context).isChecked)
        #expect(!ApplicationMenu.state(of: .action(.setTheme("light")), in: context).isChecked)
        #expect(ApplicationMenu.state(of: .action(.navigate("/categories")), in: context).isChecked)
        #expect(!ApplicationMenu.state(of: .action(.navigate("/")), in: context).isChecked)
    }

    @Test func theSidebarItemNamesWhatItDoes() {
        let toggle = MenuCommand.action(.toggleSidebar)
        #expect(ApplicationMenu.state(of: toggle, in: ready()).titleKey == .menuHideSidebar)
        #expect(
            ApplicationMenu.state(of: toggle, in: ready { $0.isSidebarVisible = false }).titleKey == .menuShowSidebar)
    }

    @Test func transactionItemsNeedASelectionAndNoTextField() {
        let delete = MenuCommand.transaction(.delete)
        #expect(!ApplicationMenu.state(of: delete, in: ready()).isEnabled)
        let selected = ready { $0.transactionActions = [.delete, .toggleActive] }
        #expect(ApplicationMenu.state(of: delete, in: selected).isEnabled)
        var typing = selected
        typing.isEditingText = true
        #expect(!ApplicationMenu.state(of: delete, in: typing).isEnabled)
        var covered = selected
        covered.isCovered = true
        #expect(!ApplicationMenu.state(of: delete, in: covered).isEnabled)
        var excluded = selected
        excluded.selectionIsExcluded = true
        #expect(
            ApplicationMenu.state(of: .transaction(.toggleActive), in: excluded).titleKey == .menuTransactionInclude)
    }

    @Test func openedFilesGoWhereTheyBelong() {
        #expect(OpenedFileKind(path: "/x/Export.CSV") == .bankExport)
        #expect(OpenedFileKind(path: "/x/statement.xlsx") == .statement)
        #expect(OpenedFileKind(path: "/x/old.xls") == .statement)
        #expect(OpenedFileKind(path: "/x/vision.visionbak") == .backup)
        #expect(OpenedFileKind(path: "/x/vision.visionbak.enc") == .backup)
        #expect(OpenedFileKind(path: "/x/photo.PNG") == .receipt)
        #expect(OpenedFileKind(path: "/x/invoice.pdf") == .receipt)
        #expect(OpenedFileKind(path: "/x/notes.txt") == nil)
    }
}

@Suite struct ShellStringsTests {
    @Test func languageFollowsTheSettingThenTheSystem() {
        #expect(ShellStrings.resolveLanguage(requested: .string("nl"), preferredLanguages: ["en-GB"]) == .nl)
        #expect(ShellStrings.resolveLanguage(requested: .string("de"), preferredLanguages: ["nl-BE"]) == .nl)
        #expect(ShellStrings.resolveLanguage(requested: nil, preferredLanguages: ["fr-BE", "nl-BE"]) == .en)
        #expect(ShellStrings.resolveLanguage(requested: nil, preferredLanguages: []) == .en)
    }

    @Test func translateSubstitutesAndFallsBack() {
        let strings = ShellStrings(language: .en, table: ["menu.about": "About {app}", "empty": ""])
        #expect(strings.t("menu.about", ["app": "Vision Native"]) == "About Vision Native")
        #expect(strings.t("missing", fallback: "Fallback") == "Fallback")
        #expect(strings.t("missing") == "missing")
        #expect(strings.t("empty", fallback: "Used") == "Used")
    }
}
