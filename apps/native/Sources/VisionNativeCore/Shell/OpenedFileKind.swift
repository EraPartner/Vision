import Foundation

/// What Vision does with a file from Finder, the Dock, File › Open… or a drop on the window.
public enum OpenedFileKind: Equatable, Sendable {
    /// A CSV: the import page, filled in and not started.
    case bankExport
    /// An Excel workbook: the portfolio import's statements.
    case statement
    /// A Vision backup: Settings › Backup with the file chosen. Restoring still asks.
    case backup
    /// A picture or a PDF: a new transaction with it, its amount, date and payee filled in.
    case receipt

    private static let receiptExtensions = [
        "pdf", "png", "jpg", "jpeg", "heic", "heif", "tif", "tiff", "webp", "gif",
    ]

    public init?(path: String) {
        let name = path.lowercased()
        if name.hasSuffix(".csv") {
            self = .bankExport
        } else if name.hasSuffix(".xlsx") || name.hasSuffix(".xls") {
            self = .statement
        } else if RestorePathAllowList.hasAllowedExtension(path) {
            self = .backup
        } else if Self.receiptExtensions.contains((name as NSString).pathExtension) {
            self = .receipt
        } else {
            return nil
        }
    }

    /// The last path extensions File › Open… offers.
    public static let fileExtensions =
        ["csv", "xlsx", "xls"] + RestorePathAllowList.allowedExtensions.filter { !$0.contains(".") }
        + receiptExtensions
}
