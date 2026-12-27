public import Foundation
public import VisionNativeCore

/// The generated client's export and bank-label reads.
extension APIClient {
    public func exportTransactions(_ format: ExportFormat, filters: ExportFilters) async throws -> Data {
        switch format {
        case .csv:
            return try await download(
                OpenAPIOperations.ExportTransactionsCsv(
                    startDate: filters.startDate?.calendarDay, endDate: filters.endDate?.calendarDay,
                    bankAccounts: filters.bankAccountsParameter, categoryIds: filters.categoryIdsParameter))
        case .json:
            return try await download(
                OpenAPIOperations.ExportTransactionsJson(
                    startDate: filters.startDate?.calendarDay, endDate: filters.endDate?.calendarDay,
                    bankAccounts: filters.bankAccountsParameter, categoryIds: filters.categoryIdsParameter))
        }
    }

    public func bankAccountLabels() async throws -> [String] {
        try await send(OpenAPIOperations.GetInfoBanks()).items
    }
}
