import AppIntents
import Foundation
import UniformTypeIdentifiers
import VisionNativeCore
import VisionNativeUI

/// Vision in Shortcuts, Spotlight and Siri (ADR-294). Opening something goes through the same
/// links and menu actions as the app itself. A balance is only answered while Vision is unlocked
/// and shows its amounts.
///
/// The Dutch texts are in nl.lproj: Localizable.strings and AppShortcuts.strings.
enum VisionPage: String, AppEnum {
    case home, transactions, plannedPayments, accounts, categories, payees, statistics, tax
    case portfolio, netWorth, assistant, importExport

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Page"
    static let caseDisplayRepresentations: [VisionPage: DisplayRepresentation] = [
        .home: "Home", .transactions: "Transactions", .plannedPayments: "Planned Payments", .accounts: "Accounts",
        .categories: "Categories", .payees: "Payees", .statistics: "Insights", .tax: "Taxes",
        .portfolio: "Portfolio", .netWorth: "Net Worth", .assistant: "AI Chat",
        .importExport: "Import & Export",
    ]

    var destination: Destination {
        switch self {
        case .home: .home(.init())
        case .transactions: .transactions(.init())
        case .plannedPayments: .plannedPayments(showAll: false)
        case .accounts: .accounts
        case .categories: .categories(.init())
        case .payees: .recipients(.init())
        case .statistics: DestinationURL.decode("/statistics")?.destination ?? .home(.init())
        case .tax: .tax(year: nil)
        case .portfolio: DestinationURL.decode("/portfolio")?.destination ?? .home(.init())
        case .netWorth: DestinationURL.decode("/portfolio/net-worth")?.destination ?? .home(.init())
        case .assistant: .aiChat(conversation: nil, mode: .chat)
        case .importExport: .importExport
        }
    }
}

struct OpenPageIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Page"
    static let description = IntentDescription("Opens a page of Vision.")
    static let supportedModes: IntentModes = .foreground

    @Parameter(title: "Page") var page: VisionPage

    static var parameterSummary: some ParameterSummary { Summary("Open \(\.$page)") }

    @MainActor func perform() async throws -> some IntentResult {
        VisionNativeMain.delegate.shell.openLink(DestinationURL.encode(.init(page.destination)))
        return .result()
    }
}

struct NewTransactionIntent: AppIntent {
    static let title: LocalizedStringResource = "New Transaction"
    static let description = IntentDescription("Opens the form to add a transaction.")
    static let supportedModes: IntentModes = .foreground

    @MainActor func perform() async throws -> some IntentResult {
        let shell = VisionNativeMain.delegate.shell
        shell.showWindow()
        // Waits for the unlock when Vision is locked.
        _ = shell.shellModel.newTransaction()
        return .result()
    }
}

/// A receipt from the share menu, Finder's Quick Actions or a shortcut: the form opens with what
/// it says filled in, and nothing is added before Add is pressed.
// lint:allow dead-declaration the system finds it through App Intents
struct NewTransactionFromReceiptIntent: AppIntent {
    static let title: LocalizedStringResource = "New Transaction from Receipt"
    static let description = IntentDescription(
        "Opens the form to add a transaction with the amount, date and payee of a receipt filled in.")
    static let supportedModes: IntentModes = .foreground

    @Parameter(title: "Receipt", supportedContentTypes: [.image, .pdf]) var receipt: IntentFile

    static var parameterSummary: some ParameterSummary { Summary("New transaction from \(\.$receipt)") }

    @MainActor func perform() async throws -> some IntentResult {
        let type = receipt.type ?? UTType(filenameExtension: (receipt.filename as NSString).pathExtension) ?? .data
        guard let file = AttachmentIntake.upload(receipt.data, name: receipt.filename, type: type) else {
            throw VisionIntentError.notAReceipt
        }
        let shell = VisionNativeMain.delegate.shell
        shell.showWindow()
        shell.shellModel.newTransaction(from: [file])
        return .result()
    }
}

// lint:allow dead-declaration the system finds it through App Intents
struct SearchTransactionsIntent: AppIntent {
    static let title: LocalizedStringResource = "Search Transactions"
    static let description = IntentDescription("Shows the transactions that match a text.")
    static let supportedModes: IntentModes = .foreground

    @Parameter(title: "Text") var text: String

    static var parameterSummary: some ParameterSummary { Summary("Search transactions for \(\.$text)") }

    @MainActor func perform() async throws -> some IntentResult {
        VisionNativeMain.delegate.shell.searchTransactions(text)
        return .result()
    }
}

/// The search the system itself offers for an app: Siri's "Search Vision for…" and Spotlight.
// lint:allow dead-declaration the system finds it through App Intents
struct SearchInVisionIntent: ShowInAppSearchResultsIntent {
    static let title: LocalizedStringResource = "Search in Vision"
    // lint:allow dead-declaration the system finds it through App Intents
    static let searchScopes: [StringSearchScope] = [.general]

    @Parameter(title: "Text") var criteria: StringSearchCriteria

    @MainActor func perform() async throws -> some IntentResult {
        VisionNativeMain.delegate.shell.searchTransactions(criteria.term)
        return .result()
    }
}

struct BackUpIntent: AppIntent {
    static let title: LocalizedStringResource = "Back Up Vision"
    static let description = IntentDescription("Saves a backup in the folder chosen in Settings.")

    @MainActor func perform() async throws -> some IntentResult {
        let shell = VisionNativeMain.delegate.shell
        try await shell.waitUntilReady()
        await shell.shellModel.backUpNow()
        return .result()
    }
}

// lint:allow dead-declaration the system finds it through App Intents
struct SetBalancesHiddenIntent: AppIntent {
    static let title: LocalizedStringResource = "Hide or Show Balances"
    static let description = IntentDescription("Draws every amount in Vision as dots, or shows them again.")

    @Parameter(title: "Hidden", default: true) var isHidden: Bool

    static var parameterSummary: some ParameterSummary { Summary("Set hidden balances to \(\.$isHidden)") }

    @MainActor func perform() async throws -> some IntentResult {
        let shell = VisionNativeMain.delegate.shell
        try await shell.waitUntilReady()
        // Showing them is for whoever can unlock the window.
        guard isHidden || !AppLock.shared.isLocked else { throw VisionIntentError.locked }
        shell.shellModel.setBalancesHidden(isHidden)
        return .result()
    }
}

/// System Settings › Focus › Focus Filters: hides the balances while a Focus is on, for a
/// presentation or a shared screen. macOS runs it with the parameter's default when the Focus ends.
struct HideBalancesFocusFilter: SetFocusFilterIntent {
    static let title: LocalizedStringResource = "Hide Balances"
    static let description = IntentDescription(
        "Draws every amount in Vision as dots while this Focus is on.")

    @Parameter(title: "Hide balances", default: false) var hidesBalances: Bool

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "Hide balances", subtitle: hidesBalances ? "On" : "Off")
    }

    // lint:allow dead-declaration the system finds it through App Intents
    static func suggestedFocusFilters(for context: FocusFilterSuggestionContext) async -> [HideBalancesFocusFilter] {
        let filter = HideBalancesFocusFilter()
        filter.hidesBalances = true
        return [filter]
    }

    @MainActor func perform() async throws -> some IntentResult {
        VisionNativeMain.delegate.shell.focusDidChange(hidesBalances: hidesBalances)
        return .result()
    }
}

struct VisionAccount: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Account"
    static let defaultQuery = VisionAccountQuery()

    let id: Int
    let name: String

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}

struct VisionAccountQuery: EntityQuery {
    func entities(for identifiers: [Int]) async throws -> [VisionAccount] {
        try await suggestedEntities().filter { identifiers.contains($0.id) }
    }

    @MainActor func suggestedEntities() async throws -> [VisionAccount] {
        try await VisionNativeMain.delegate.shell.accountsForIntents().map {
            VisionAccount(id: $0.id.rawValue, name: $0.displayName ?? $0.name)
        }
    }
}

struct VisionPayee: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Payee"
    static let defaultQuery = VisionPayeeQuery()

    let id: Int
    let name: String

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}

struct VisionPayeeQuery: EntityStringQuery {
    @MainActor func entities(for identifiers: [Int]) async throws -> [VisionPayee] {
        try await VisionNativeMain.delegate.shell.payeesForIntents(identifiers.map { RecipientID($0) })
            .map { VisionPayee(id: $0.id.rawValue, name: $0.name) }
    }

    @MainActor func entities(matching string: String) async throws -> [VisionPayee] {
        try await VisionNativeMain.delegate.shell.payeesForIntents(matching: string)
            .map { VisionPayee(id: $0.id.rawValue, name: $0.name) }
    }

    func suggestedEntities() async throws -> [VisionPayee] {
        try await entities(matching: "")
    }
}

enum VisionTransactionKind: String, AppEnum {
    case expense, income

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Type"
    static let caseDisplayRepresentations: [VisionTransactionKind: DisplayRepresentation] = [
        .expense: "Expense", .income: "Income",
    ]
}

/// Adds a transaction from Spotlight, Siri or a shortcut without opening the window. It asks
/// before it writes, unless a shortcut turns that off, and Edit › Undo takes it back.
struct AddTransactionIntent: AppIntent {
    static let title: LocalizedStringResource = "Add Transaction"
    static let description = IntentDescription(
        "Adds an expense or an income without opening Vision. It gets the usual category of the payee.")

    @Parameter(title: "Type", default: .expense) var kind: VisionTransactionKind
    @Parameter(title: "Amount") var amount: IntentCurrencyAmount
    @Parameter(title: "Payee") var payee: VisionPayee
    @Parameter(title: "Account") var account: VisionAccount
    @Parameter(title: "Date", description: "Today when empty.", kind: .date) var date: Date?
    @Parameter(title: "Note") var note: String?
    @Parameter(title: "Ask Before Adding", default: true) var asksFirst: Bool

    static var parameterSummary: some ParameterSummary {
        Summary("Add \(\.$kind) of \(\.$amount) for \(\.$payee) in \(\.$account)") {
            \.$date
            \.$note
            \.$asksFirst
        }
    }

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        let shell = VisionNativeMain.delegate.shell
        guard let payee = try await shell.payeesForIntents([RecipientID(payee.id)]).first else {
            throw VisionIntentError.noPayee
        }
        let model = shell.shellModel
        guard let currency = CurrencyCode(rawValue: amount.currencyCode.uppercased()),
            let day = CalendarDay(date ?? Date(), in: .current),
            let transaction = ShortcutTransaction(
                kind: kind == .income ? .income : .expense, amount: amount.amount, currency: currency,
                account: AccountID(account.id), payee: payee, day: day, note: note)
        else { throw VisionIntentError.noAmount }
        if asksFirst {
            let question = ShortcutAnswers.confirmation(
                transaction, accountName: account.name, strings: model.strings, settings: model.settings)
            try await requestConfirmation(actionName: .add, dialog: "\(question)")
        }
        if try await !model.transactions.add(transaction, allowsDuplicate: false) {
            try await requestConfirmation(actionName: .add, dialog: "\(model.strings.t(.addTxnDuplicatePrompt))")
            _ = try await model.transactions.add(transaction, allowsDuplicate: true)
        }
        let answer = ShortcutAnswers.added(transaction, strings: model.strings, settings: model.settings)
        return .result(dialog: "\(answer)")
    }
}

struct UpcomingPaymentsIntent: AppIntent {
    static let title: LocalizedStringResource = "Get Upcoming Payments"
    static let description = IntentDescription("Lists the planned payments of the coming week.")

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<[String]> & ProvidesDialog {
        let shell = VisionNativeMain.delegate.shell
        try await shell.waitUntilUnlocked()
        guard await shell.refreshUpcomingPayments(), let payments = shell.shellModel.shellNotifications?.upcoming.upcoming
        else { throw VisionIntentError.notReady }
        let strings = shell.shellModel.strings
        let lines = ShortcutAnswers.upcomingLines(
            payments, strings: strings, settings: shell.shellModel.settings, now: Date(), calendar: PlannedDates.local)
        return .result(value: lines, dialog: "\(ShortcutAnswers.upcoming(lines, strings: strings))")
    }
}

struct SpendingIntent: AppIntent {
    static let title: LocalizedStringResource = "Get Spending This Month"
    static let description = IntentDescription("Gives what you spent this month, as Home shows it.")

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<IntentCurrencyAmount> & ProvidesDialog {
        let shell = VisionNativeMain.delegate.shell
        try await shell.waitUntilUnlocked()
        let settings = shell.shellModel.settings
        guard !settings.hideBalances else { throw VisionIntentError.balancesHidden }
        let currency = settings.defaultCurrency
        let pace = try await ShellController.homeService().homePace(currency: currency)
        let answer = ShortcutAnswers.spending(
            pace, currency: currency, strings: shell.shellModel.strings, settings: settings)
        return .result(
            value: IntentCurrencyAmount(
                amount: pace.current_month.total_spending, currencyCode: currency.rawValue),
            dialog: "\(answer)")
    }
}

struct AccountBalanceIntent: AppIntent {
    static let title: LocalizedStringResource = "Get Account Balance"
    static let description = IntentDescription("Gives the balance of an account.")

    @Parameter(title: "Account") var account: VisionAccount

    static var parameterSummary: some ParameterSummary { Summary("Get the balance of \(\.$account)") }

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<IntentCurrencyAmount> & ProvidesDialog {
        let shell = VisionNativeMain.delegate.shell
        let accounts = try await shell.accountsForIntents()
        guard !shell.shellModel.settings.hideBalances else { throw VisionIntentError.balancesHidden }
        guard let match = accounts.first(where: { $0.id.rawValue == account.id }), let balance = match.computedBalance
        else { throw VisionIntentError.noBalance }
        let settings = shell.shellModel.settings
        let text = VisionFormat.currency(
            balance, code: match.currency, locale: settings.numberFormat.locale,
            fractionDigits: settings.showDecimalPlaces)
        return .result(
            value: IntentCurrencyAmount(amount: balance, currencyCode: match.currency.rawValue),
            dialog: "\(account.name): \(text)")
    }
}

enum VisionIntentError: Error, CustomLocalizedStringResourceConvertible {
    case notReady, locked, balancesHidden, noBalance, noPayee, noAmount, notAReceipt

    // lint:allow dead-declaration the system finds it through App Intents
    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .notReady: "Vision is not ready. Open it and try again."
        case .locked: "Vision is locked. Unlock it and try again."
        case .balancesHidden: "Balances are hidden in Vision."
        case .noBalance: "This account has no balance."
        case .noPayee: "This payee no longer exists."
        case .noAmount: "Give an amount other than zero."
        case .notAReceipt: "This file is not a picture or a PDF."
        }
    }
}

// lint:allow dead-declaration the system finds it through App Intents
struct VisionShortcuts: AppShortcutsProvider {
    // lint:allow dead-declaration the system finds it through App Intents
    static let shortcutTileColor: ShortcutTileColor = .teal

    // lint:allow dead-declaration the system finds it through App Intents
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: NewTransactionIntent(),
            phrases: ["Add a transaction in \(.applicationName)", "New transaction in \(.applicationName)"],
            shortTitle: "New Transaction", systemImageName: "plus")
        AppShortcut(
            intent: AddTransactionIntent(),
            phrases: ["Record an expense in \(.applicationName)", "Record a transaction in \(.applicationName)"],
            shortTitle: "Add Transaction", systemImageName: "plus.circle")
        AppShortcut(
            intent: SpendingIntent(),
            phrases: [
                "How much did I spend this month in \(.applicationName)", "Get my spending in \(.applicationName)",
            ],
            shortTitle: "Spending This Month", systemImageName: "chart.line.uptrend.xyaxis")
        AppShortcut(
            intent: UpcomingPaymentsIntent(),
            phrases: ["What is due in \(.applicationName)", "Get my upcoming payments in \(.applicationName)"],
            shortTitle: "Upcoming Payments", systemImageName: "calendar")
        AppShortcut(
            intent: OpenPageIntent(),
            phrases: ["Open \(\.$page) in \(.applicationName)", "Show \(\.$page) in \(.applicationName)"],
            shortTitle: "Open Page", systemImageName: "macwindow")
        AppShortcut(
            intent: AccountBalanceIntent(),
            phrases: [
                "Get my balance in \(.applicationName)",
                "What is the balance of \(\.$account) in \(.applicationName)",
            ],
            shortTitle: "Get Account Balance", systemImageName: "banknote")
        AppShortcut(
            intent: BackUpIntent(), phrases: ["Back up \(.applicationName)"], shortTitle: "Back Up Vision",
            systemImageName: "externaldrive.badge.timemachine")
    }
}
