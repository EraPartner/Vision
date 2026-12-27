import Foundation

/// The services of a frozen print shell: a print renders a
/// snapshot and never asks any of them, so every call fails as an absent backend does.
struct NativePrintInertServices: ImportService, ImportExportService, TransactionAttachmentsService, AdminService,
    DatabaseAdminService
{
    func supportedAdapters() async throws -> [ImportAdapter] { throw DomainError.notReady }
    func customParsers() async throws -> [OpenAPI.CustomParserConfig] { throw DomainError.notReady }
    func createCustomParser(name: String, config: CSVParserConfig) async throws -> OpenAPI.CustomParserConfig {
        throw DomainError.notReady
    }
    func updateCustomParser(id: CustomParserConfigID, name: String, config: CSVParserConfig) async throws
        -> OpenAPI.CustomParserConfig
    {
        throw DomainError.notReady
    }
    func deleteCustomParser(id: CustomParserConfigID) async throws { throw DomainError.notReady }
    func importStream(
        file: ImportFile, bankName: String, onProgress: @escaping @Sendable (ImportProgress) async -> Void
    ) async throws -> ImportOutcome {
        throw DomainError.notReady
    }
    func importCustom(file: ImportFile, bankName: String, config: CSVParserConfig) async throws -> ImportOutcome {
        throw DomainError.notReady
    }
    func importBatches(limit: Int, offset: Int) async throws -> ImportBatchPage { throw DomainError.notReady }
    func rollbackImportBatch(id: ImportBatchID) async throws -> Int { throw DomainError.notReady }

    func exportTransactions(_ format: ExportFormat, filters: ExportFilters) async throws -> Data {
        throw DomainError.notReady
    }
    func bankAccountLabels() async throws -> [String] { throw DomainError.notReady }
    func importRecipientsCSV(file: ImportFile, separator: String, encoding: String) async throws -> SimpleImportResult {
        throw DomainError.notReady
    }
    func importCategoriesCSV(file: ImportFile, separator: String, encoding: String) async throws -> SimpleImportResult {
        throw DomainError.notReady
    }

    func attachments(transactionId: TransactionID) async throws -> [OpenAPI.Attachment] {
        throw DomainError.notReady
    }
    func uploadAttachment(transactionId: TransactionID, file: AttachmentUpload) async throws -> OpenAPI.Attachment {
        throw DomainError.notReady
    }
    func downloadAttachment(id: AttachmentID) async throws -> Data { throw DomainError.notReady }
    func deleteAttachment(id: AttachmentID) async throws { throw DomainError.notReady }

    func databaseSummary() async throws -> AdminDatabaseSummary { throw DomainError.notReady }
    func providerHealth() async throws -> [OpenAPI.ProviderHealth] { throw DomainError.notReady }
    func probeProvider(_ provider: String) async throws -> OpenAPI.ProbeResult { throw DomainError.notReady }
    func operationMetrics() async throws -> [OperationMetric] { throw DomainError.notReady }

    func databaseStats() async throws -> OpenAPI.DbStats { throw DomainError.notReady }
    func vacuum(table: String?) async throws -> OpenAPI.DbVacuumResult { throw DomainError.notReady }
    func tableSchema(_ table: String) async throws -> OpenAPI.DbEditorTableSchema { throw DomainError.notReady }
    func tableRows(_ table: String, _ query: TableRowsQuery) async throws -> OpenAPI.DbEditorRows {
        throw DomainError.notReady
    }
    func mutateTable(_ table: String, changes: [TableChange], dryRun: Bool) async throws
        -> OpenAPI.DbEditorMutationResult
    {
        throw DomainError.notReady
    }
}

extension NativePrintInertServices: ExchangeRatesService {
    func exchangeRates() async throws -> OpenAPI.ExchangeRates { throw DomainError.notReady }
    func refreshExchangeRates() async throws -> OpenAPI.InfoMessage { throw DomainError.notReady }
}

extension NativePrintInertServices: PlannedPaymentsService {
    func associatedPayments(_ association: PlannedAssociation) async throws -> [OpenAPI.PlannedTransaction] {
        throw DomainError.notReady
    }
    func plannedCalculation(currency: CurrencyCode) async throws -> PlannedCalculation? { throw DomainError.notReady }
    func plannedPayments(includePaused: Bool) async throws -> [OpenAPI.PlannedTransaction] {
        throw DomainError.notReady
    }
    func plannedTotals(currency: CurrencyCode) async throws -> OpenAPI.PlannedTotals? { throw DomainError.notReady }
    func setPlannedPaymentActive(id: PlannedTransactionID, isActive: Bool) async throws -> OpenAPI.PlannedTransaction {
        throw DomainError.notReady
    }
    func deletePlannedPayment(id: PlannedTransactionID) async throws { throw DomainError.notReady }
    func transaction(id: TransactionID) async throws -> OpenAPI.Transaction? { throw DomainError.notReady }
    func transactions(ids: [TransactionID]) async -> [TransactionID: Result<OpenAPI.Transaction?, any Error>] { [:] }
}

extension NativePrintInertServices: PlannedEditingService {
    func createPlannedPayment(_ body: OpenAPI.PlannedTransactionCreate) async throws -> OpenAPI.PlannedTransaction {
        throw DomainError.notReady
    }
    func updatePlannedPayment(
        id: PlannedTransactionID, patch: PlannedPaymentPatch
    ) async throws -> OpenAPI.PlannedTransaction {
        throw DomainError.notReady
    }
    func trackPlannedPayment(_ body: PlannedTrackBody) async throws -> OpenAPI.PlannedTransaction {
        throw DomainError.notReady
    }
    func executePlannedPayment(
        id: PlannedTransactionID, transactionId: TransactionID, executionDate: String?
    ) async throws -> OpenAPI.PlannedTransaction {
        throw DomainError.notReady
    }
    func unlinkPlannedPayment(
        id: PlannedTransactionID, transactionId: TransactionID
    ) async throws -> OpenAPI.PlannedTransaction {
        throw DomainError.notReady
    }
    func matchSuggestions() async throws -> [PlannedMatchSuggestion] { throw DomainError.notReady }
    func recurringPatterns() async throws -> [PlannedRecurringPattern] { throw DomainError.notReady }
    func linkCandidates(_ query: PlannedLinkQuery) async throws -> [OpenAPI.Transaction] { throw DomainError.notReady }
    func setting(key: SettingKey) async throws -> OpenAPI.Setting { throw DomainError.notReady }
    func saveSetting(key: SettingKey, value: JSONValue, expected: JSONValue) async throws -> OpenAPI.Setting {
        throw DomainError.notReady
    }
}

extension NativePrintInertServices: TagsService {
    func tags() async throws -> [OpenAPI.Tag] { throw DomainError.notReady }
    func createTag(slug: String, color: String?) async throws { throw DomainError.notReady }
}

extension NativePrintInertServices: PickerDataService {
    func recipients(search: String?, limit: Int) async throws -> [OpenAPI.Recipient] { throw DomainError.notReady }
    func recipient(id: RecipientID) async throws -> OpenAPI.Recipient { throw DomainError.notReady }
    func accounts() async throws -> [OpenAPI.Account] { throw DomainError.notReady }
    func categories() async throws -> [OpenAPI.CategoryNode] { throw DomainError.notReady }
}

extension NativePrintInertServices: ImportReviewService {
    func importPreview(batchId: ImportBatchID) async throws -> ImportPreview { throw DomainError.notReady }
    func overrideImportRow(batchId: ImportBatchID, rowId: ImportStagingRowID, recipientId: RecipientID?) async throws {
        throw DomainError.notReady
    }
    func overrideImportRowCategory(
        batchId: ImportBatchID, rowId: ImportStagingRowID, categoryId: CategoryID?
    ) async throws {
        throw DomainError.notReady
    }
    func setRecipientDefaultCategory(recipientId: RecipientID, categoryId: CategoryID) async throws {
        throw DomainError.notReady
    }
    func commitImportBatch(batchId: ImportBatchID) async throws -> ImportCommitResult { throw DomainError.notReady }
    func discardImportBatch(batchId: ImportBatchID) async throws { throw DomainError.notReady }
    func allAccounts() async throws -> [OpenAPI.Account] { throw DomainError.notReady }
}

extension NativePrintInertServices: TransactionsService {
    func transactionPage(_ query: TransactionListQuery, offset: Int) async throws -> TransactionPage {
        throw DomainError.notReady
    }
    func uncategorisedCount(recipientId: RecipientID?) async throws -> Int { throw DomainError.notReady }
    func transactions(withIds ids: [TransactionID]) async throws -> [OpenAPI.Transaction] { throw DomainError.notReady }
    func updateTransaction(id: TransactionID, patch: TransactionPatch) async throws -> OpenAPI.Transaction {
        throw DomainError.notReady
    }
    func createTransaction(_ body: OpenAPI.TransactionCreate) async throws -> OpenAPI.Transaction {
        throw DomainError.notReady
    }
    func deleteTransaction(id: TransactionID) async throws -> TransactionRestore { throw DomainError.notReady }
    func categorizeUncategorised(
        recipientId: RecipientID, categoryId: CategoryID, expectedCount: Int
    ) async throws -> BulkUpdateResult {
        throw DomainError.notReady
    }
    func exportFilteredTransactions(_ format: ExportFormat, query: TransactionExportQuery) async throws -> Data {
        throw DomainError.notReady
    }
}

extension NativePrintInertServices: TransactionBulkService {
    func bulkUpdate(_ selector: BulkSelector, fields: BulkUpdateFields) async throws -> BulkUpdateResult {
        throw DomainError.notReady
    }
    func bulkDelete(_ selector: BulkSelector) async throws -> BulkDeleteResult { throw DomainError.notReady }
    func bulkExport(_ selector: BulkSelector, format: ExportFormat) async throws -> BulkExportFile {
        throw DomainError.notReady
    }
    func bulkTag(ids: [TransactionID], add: [String], remove: [String]) async throws -> OpenAPI.BulkTagResult {
        throw DomainError.notReady
    }
    func markTransfer(_ first: TransactionID, _ second: TransactionID) async throws { throw DomainError.notReady }
    func createRecipient(name: String) async throws -> CreatedRecipient { throw DomainError.notReady }
    func createTransfer(_ transfer: NewTransfer) async throws -> TransferLegs { throw DomainError.notReady }
}

extension NativePrintInertServices: SplitsService {
    func repayments(splitId: SplitID) async throws -> [OpenAPI.SplitPayment] { throw DomainError.notReady }
    func splits(transactionId: TransactionID) async throws -> [OpenAPI.Split] { throw DomainError.notReady }
    func createSplits(transactionId: TransactionID, shares: [SplitShare]) async throws { throw DomainError.notReady }
    func bulkSplit(
        transactionIds: [TransactionID], recipientId: RecipientID, mode: BulkSplitMode
    ) async throws -> OpenAPI.BulkSplitResult {
        throw DomainError.notReady
    }
    func owedSummary(currency: CurrencyCode) async throws -> OwedSummaryPage { throw DomainError.notReady }
    func owed(recipientId: RecipientID, currency: CurrencyCode) async throws -> OwedDetailPage {
        throw DomainError.notReady
    }
    func exportOwedCsv(recipientId: RecipientID) async throws -> Data { throw DomainError.notReady }
    func recordPayment(splitId: SplitID, amount: Decimal) async throws { throw DomainError.notReady }
    func settle(splitId: SplitID) async throws { throw DomainError.notReady }
    func settleAll(recipientId: RecipientID) async throws -> Int { throw DomainError.notReady }
    func deleteSplit(id: SplitID) async throws { throw DomainError.notReady }
    func recipientTransactions(groupId: RecipientGroupID, offset: Int, limit: Int) async throws -> TransactionPage {
        throw DomainError.notReady
    }
}

extension NativePrintInertServices: AccountsService {
    func accounts(active: String) async throws -> [OpenAPI.Account] { throw DomainError.notReady }
    func statementHistory(
        id: AccountID, currency: CurrencyCode
    ) async throws -> [OpenAPI.Account.StatementBalancesItem]? {
        throw DomainError.notReady
    }
    func openingAnchor(id: AccountID, currency: CurrencyCode) async throws -> OpenAPI.Account.StatementBalancesItem? {
        throw DomainError.notReady
    }
    func portfolioAccountRows(currency: CurrencyCode) async throws -> AccountPortfolioSummary {
        throw DomainError.notReady
    }
    func accountTotals(currency: CurrencyCode) async throws -> OpenAPI.AccountTotals { throw DomainError.notReady }
    func ledger(accountId: AccountID, offset: Int, limit: Int) async throws -> AccountLedgerPage {
        throw DomainError.notReady
    }
    func plannedRows(accountId: AccountID) async throws -> AccountPlannedPage { throw DomainError.notReady }
    func createAccount(_ body: OpenAPI.AccountCreate) async throws -> AccountID { throw DomainError.notReady }
    func updateAccount(id: AccountID, patch: AccountPatch) async throws { throw DomainError.notReady }
    func deleteAccount(id: AccountID) async throws { throw DomainError.notReady }
    func setOpeningBalance(
        id: AccountID, balance: Decimal, date: String, currency: CurrencyCode
    ) async throws -> String? {
        throw DomainError.notReady
    }
    func setStatementBalance(id: AccountID, currency: CurrencyCode, balance: Decimal, date: String) async throws {
        throw DomainError.notReady
    }
    func reconcile(
        id: AccountID, mode: ReconcileMode, currency: CurrencyCode, reading: StatementReading?
    ) async throws {
        throw DomainError.notReady
    }
    func mergePreview(sourceId: AccountID, targetId: AccountID) async throws -> AccountMergePreview {
        throw DomainError.notReady
    }
    func merge(targetId: AccountID, sourceIds: [AccountID]) async throws -> AccountMergeCounts {
        throw DomainError.notReady
    }
    func closeAccount(id: AccountID, balanceHandling: CloseBalanceHandling) async throws { throw DomainError.notReady }
    func lotPreview(accountId: AccountID) async throws -> AccountLotPreview { throw DomainError.notReady }
    func retagLots(_ request: LotRetagRequest) async throws -> LotRetagReceipt { throw DomainError.notReady }
}

extension NativePrintInertServices: CategoriesService {
    func categoryTree() async throws -> [OpenAPI.CategoryNode] { throw DomainError.notReady }
    func createCategoryNode(_ body: CategoryNodeBody) async throws { throw DomainError.notReady }
    func updateCategoryNode(id: CategoryID, body: CategoryNodeBody) async throws { throw DomainError.notReady }
    func setCategoryActive(id: CategoryID, isActive: Bool) async throws { throw DomainError.notReady }
    func deleteCategoryNode(id: CategoryID) async throws { throw DomainError.notReady }
    func mergeCategoryNode(sourceId: CategoryID, targetId: CategoryID) async throws { throw DomainError.notReady }
}

extension NativePrintInertServices: RecipientsService {
    func payeePage(_ query: PayeePageQuery, offset: Int, limit: Int) async throws -> PayeePage {
        throw DomainError.notReady
    }
    func createPayee(name: String, notes: String?) async throws -> Bool { throw DomainError.notReady }
    func updatePayee(id: RecipientID, patch: PayeePatch) async throws { throw DomainError.notReady }
    func deletePayee(id: RecipientID) async throws { throw DomainError.notReady }
    func mergePayees(primaryId: RecipientID, aliasIds: [RecipientID]) async throws -> PayeeMergeResult {
        throw DomainError.notReady
    }
    func unmergePayee(id: RecipientID) async throws { throw DomainError.notReady }
    func matchRules(recipientId: RecipientID) async throws -> [OpenAPI.RecipientPattern] { throw DomainError.notReady }
    func createMatchRule(recipientId: RecipientID, body: MatchRuleBody) async throws { throw DomainError.notReady }
    func updateMatchRule(recipientId: RecipientID, patternId: RecipientPatternID, patch: MatchRulePatch) async throws {
        throw DomainError.notReady
    }
    func deleteMatchRule(recipientId: RecipientID, patternId: RecipientPatternID) async throws {
        throw DomainError.notReady
    }
    func previewMatchRule(
        recipientId: RecipientID, pattern: String, kind: MatchRuleKind, caseSensitive: Bool
    ) async throws -> Int {
        throw DomainError.notReady
    }
}

extension NativePrintInertServices: SavedChartsService {
    func savedCharts() async throws -> [OpenAPI.SavedChart] { throw DomainError.notReady }
    func saveChart(id: SavedChartID?, draft: CustomChartDraft) async throws -> OpenAPI.SavedChart {
        throw DomainError.notReady
    }
    func deleteSavedChart(id: SavedChartID) async throws { throw DomainError.notReady }
    func customCategoryPivot(currency: CurrencyCode, draft: CustomChartDraft) async throws -> StatisticsCategoryPivot {
        throw DomainError.notReady
    }
    func customRecipientPivot(currency: CurrencyCode, draft: CustomChartDraft) async throws -> CustomRecipientPivot {
        throw DomainError.notReady
    }
    func customTagPivot(currency: CurrencyCode, draft: CustomChartDraft) async throws -> CustomTagPivot {
        throw DomainError.notReady
    }
    func customChartRecipients() async throws -> [OpenAPI.Recipient] { throw DomainError.notReady }
    func customChartTags() async throws -> [OpenAPI.Tag] { throw DomainError.notReady }
}

extension NativePrintInertServices: TaxComputationService {
    func computeTax(household: OpenAPI.BelgianTaxHouseholdInput) async throws -> OpenAPI.BelgianTaxComputation {
        throw DomainError.notReady
    }
    func taxOverview(year: Int?) async throws -> OpenAPI.BelgianTaxOverview { throw DomainError.notReady }
}

extension NativePrintInertServices: TaxSettingsService {
    func saveTaxSettings(_ patch: TaxSettingsPatch) async throws { throw DomainError.notReady }
}

extension NativePrintInertServices: HomeService {
    func homeMonthly(currency: CurrencyCode, exclusions: InsightExclusions) async throws -> InsightMonthlySummary {
        throw DomainError.notReady
    }
    func homePace(currency: CurrencyCode) async throws -> HomeSpendingPace { throw DomainError.notReady }
    func homeBalances(currency: CurrencyCode) async throws -> HomeBankBalances { throw DomainError.notReady }
    func homeNetWorth(currency: CurrencyCode) async throws -> HomeNetWorth { throw DomainError.notReady }
    func homeForecast(
        currency: CurrencyCode, exclusions: InsightExclusions, options: InsightForecastOptions
    ) async throws -> InsightForecast {
        throw DomainError.notReady
    }
    func homeForecastAccuracy() async throws -> InsightForecastAccuracy { throw DomainError.notReady }
    func homeTransactionCount() async throws -> Int { throw DomainError.notReady }
    func homeNeedsCategory() async throws -> Int { throw DomainError.notReady }
    func homeTransactions(offset: Int, limit: Int) async throws -> HomeTransactionPage { throw DomainError.notReady }
    func homeAccounts() async throws -> [OpenAPI.Account] { throw DomainError.notReady }
    func homePlanned(start: String, end: String, limit: Int) async throws -> [OpenAPI .PlannedTransaction] {
        throw DomainError.notReady
    }
    func homePlannedTotals(currency: CurrencyCode) async throws -> OpenAPI.PlannedTotals? { throw DomainError.notReady }
    func homeCalculation(currency: CurrencyCode) async throws -> PlannedCalculation? { throw DomainError.notReady }
    func homeAccountTotals(currency: CurrencyCode) async throws -> OpenAPI.AccountTotals? { throw DomainError.notReady }
    func homeMatchCount() async throws -> Int { throw DomainError.notReady }
    func homeMatches() async throws -> HomeMatches { throw DomainError.notReady }
    func homeExclusions(scope: String) async throws -> InsightExclusions { throw DomainError.notReady }
    func homeWidgetSetting() async throws -> OpenAPI.Setting { throw DomainError.notReady }
    func saveHomeWidgets(_ value: JSONValue, expected: JSONValue) async throws -> OpenAPI.Setting {
        throw DomainError.notReady
    }
}

extension NativePrintInertServices: StatisticsService {
    func statisticsMonthly(_ query: StatisticsQuery) async throws -> InsightMonthlySummary {
        throw DomainError.notReady
    }
    func statisticsCategories(_ query: StatisticsQuery) async throws -> StatisticsCategoryPivot {
        throw DomainError.notReady
    }
    func statisticsRecipients(_ query: StatisticsQuery) async throws -> StatisticsRecipientInsights {
        throw DomainError.notReady
    }
    func statisticsRecipientYears(_ query: StatisticsQuery) async throws -> StatisticsRecipientYears {
        throw DomainError.notReady
    }
    func statisticsFlow(
        currency: CurrencyCode, year: Int, exclusions: InsightExclusions
    ) async throws -> StatisticsFlow {
        throw DomainError.notReady
    }
}

extension NativePrintInertServices: StatisticsDigestService {
    func statisticsDigest() async throws -> StatisticsDigest { throw DomainError.notReady }
    func dismissStatisticsInsight(_ body: JSONValue) async throws { throw DomainError.notReady }
}
