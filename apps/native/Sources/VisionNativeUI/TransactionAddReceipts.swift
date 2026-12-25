import QuickLook
import SwiftUI
import VisionNativeCore

/// The receipts of the transaction being added: the button that takes one, then each file with
/// what it filled in. Quick Look shows the file, to check the amount against it.
struct TransactionAddReceipts: View {
    let model: TransactionsModel
    let form: AddTransactionModel
    let strings: any Localizing
    let isDropTarget: Bool
    @State private var isPickerPresented = false
    @State private var preview: URL?
    @Environment(\.visionTheme) private var theme
    @Environment(\.locale) private var locale

    var body: some View {
        VStack(spacing: 6) {
            if form.files.isEmpty {
                addButton
            } else {
                files
            }
            if form.filesRefused {
                Text(strings.t(.addTxnReceiptRefused))
                    .font(.visionFootnote)
                    .foregroundStyle(theme.destructive)
            }
        }
        .frame(maxWidth: .infinity)
        .overlay {
            if isDropTarget {
                RoundedRectangle(cornerRadius: DesignTokens.Radius.control)
                    .stroke(theme.primary, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                    .padding(-6)
                    .allowsHitTesting(false)
            }
        }
        .fileImporter(
            isPresented: $isPickerPresented, allowedContentTypes: AttachmentIntake.acceptedTypes,
            allowsMultipleSelection: true
        ) { result in
            guard case .success(let urls) = result else { return }
            // lint:allow fire-and-forget-task ends with the reading; the form keeps the files
            Task {
                let files = await AttachmentIntake.readAll(urls)
                await model.addReceipts(files)
                if files.count < urls.count { form.refuseFiles() }
            }
        }
        .quickLookPreview($preview)
        .onChange(of: preview) { shown, next in
            // The copy was only for Quick Look.
            if next == nil, let shown { try? FileManager.default.removeItem(at: shown.deletingLastPathComponent()) }
        }
    }

    private var addButton: some View {
        Button {
            isPickerPresented = true
        } label: {
            Label(strings.t(.addTxnReceiptAdd), systemImage: "doc.viewfinder")
        }
        .buttonStyle(.vision(.ghost, size: .sm))
        .help(strings.t(.addTxnReceiptHint))
        .accessibilityHint(strings.t(.addTxnReceiptHint))
    }

    private var files: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(form.files) { file in
                HStack(spacing: 8) {
                    Button {
                        preview = AttachmentIntake.temporaryCopy(file.upload)
                    } label: {
                        Label(
                            file.upload.name,
                            systemImage: file.upload.contentType.hasPrefix("image/") ? "photo" : "doc.richtext")
                        .lineLimit(1)
                        .truncationMode(.middle)
                    }
                    .buttonStyle(.plain)
                    .help(strings.t(.contextMenuQuickLook))
                    Spacer(minLength: 8)
                    Button {
                        form.removeFile(file.id)
                    } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(theme.secondaryLabel)
                    }
                    .buttonStyle(.plain)
                    .help(strings.t(.addTxnReceiptRemove, ["name": file.upload.name]))
                    .accessibilityLabel(strings.t(.addTxnReceiptRemove, ["name": file.upload.name]))
                }
            }
            status
                .font(.visionFootnote)
                .foregroundStyle(theme.secondaryLabel)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.updatesFrequently)
        }
        .font(.visionCallout)
        .frame(maxWidth: .infinity, alignment: .leading)
        .visionInsetPanel(padding: 12)
    }

    @ViewBuilder private var status: some View {
        if form.filesBeingRead > 0 {
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text(strings.t(.addTxnReceiptReading))
            }
        } else if let currency = form.receiptCurrencyMismatch {
            Text(strings.t(.addTxnReceiptCurrency, ["currency": currency.rawValue]))
        } else if let receipt = form.receipt {
            if receipt.filled.isEmpty {
                Text(strings.t(.addTxnReceiptNothing))
            } else {
                let names = receipt.filled.compactMap { $0.receiptKey.map { strings.t($0) } }
                Text(strings.t(.addTxnReceiptFilled, ["fields": names.formatted(.list(type: .and).locale(locale))]))
            }
        }
    }
}
