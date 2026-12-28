import SwiftUI
import VisionNativeCore

/// Asks once what happens to automatic backups without a passphrase (ADR-306).
struct BackupQuestionView: View {
    @Bindable var model: BackupQuestionModel
    let strings: any Localizing
    @FocusState private var focused: Bool
    @Environment(\.visionTheme) private var theme

    init(model: BackupQuestionModel, strings: any Localizing) {
        self.model = model
        self.strings = strings
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "lock").font(.system(size: 15, weight: .semibold)).accessibilityHidden(true)
                    Text(strings.t(.backupQuestionTitle)).font(.visionCardTitle)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .foregroundStyle(theme.foreground)
                .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
                Text(strings.t(.backupQuestionDescription, ["folder": model.folderName])).font(.visionBody)
                    .foregroundStyle(theme.secondaryLabel).fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 8) {
                ForEach(BackupQuestionModel.Choice.allCases, id: \.self) { choice in
                    row(choice)
                    if choice == .passphrase, model.choice == .passphrase { passphraseField }
                }
            }
            .disabled(model.isSaving)
            if let failure = model.failure {
                Text([strings.t(failure.key), failure.detail.map { strings.authored($0) }].compactMap(\.self).joined(separator: ": "))
                    .font(.visionFootnote).foregroundStyle(theme.destructive)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(
                strings.t(model.question?.isWaiting == true ? .backupQuestionWaiting : .backupQuestionRunning) + " "
                    + strings.t(.backupQuestionSettingsHint)
            )
            .font(.visionFootnote).foregroundStyle(theme.secondaryLabel).fixedSize(horizontal: false, vertical: true)
            VisionDialogFooter {
                Button(strings.t(.backupQuestionLater)) { model.postpone() }
                    .buttonStyle(.visionOutline).keyboardShortcut(.cancelAction).disabled(model.isSaving)
                Button {
                    EventTask.start { await model.confirm() }
                } label: {
                    HStack(spacing: 6) {
                        if model.isSaving { ProgressView().controlSize(.small) }
                        Text(strings.t(.backupQuestionConfirm))
                    }
                }
                .buttonStyle(.visionPrimary).keyboardShortcut(.defaultAction).disabled(!model.canConfirm)
            }
        }
        .visionDialogPadding().frame(width: 512, alignment: .leading)
        .onAppear { focused = true }
    }

    private func row(_ choice: BackupQuestionModel.Choice) -> some View {
        let isSelected = model.choice == choice
        return Button {
            model.choice = choice
            focused = choice == .passphrase
        } label: {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: isSelected ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(isSelected ? theme.primary : theme.secondaryLabel).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(strings.t(.backupQuestionChoiceLabel, of: choice.rawValue))
                        .font(.visionCallout.weight(.medium)).foregroundStyle(theme.foreground)
                    Text(strings.t(.backupQuestionChoiceHint, of: choice.rawValue)).font(.visionFootnote)
                        .foregroundStyle(theme.secondaryLabel).fixedSize(horizontal: false, vertical: true)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.padding(12).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(theme.muted.opacity(0.4), in: RoundedRectangle(cornerRadius: DesignTokens.Radius.md))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var passphraseField: some View {
        HStack(spacing: 6) {
            Group {
                if model.showsPassphrase {
                    TextField("", text: $model.passphrase)
                } else {
                    SecureField("", text: $model.passphrase)
                }
            }
            .textFieldStyle(.vision).focused($focused).visionFieldFocused(focused)
            .accessibilityLabel(strings.t(.settingsRestorePassphraseLabel))
            Button {
                model.showsPassphrase.toggle()
                focused = true
            } label: {
                Image(systemName: model.showsPassphrase ? "eye.slash" : "eye")
                    .foregroundStyle(theme.secondaryLabel).frame(width: 28, height: 28).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(
                strings.t(
                    model.showsPassphrase
                        ? "settings.restore.hidePassphrase" : "settings.restore.showPassphrase"))
        }
        .padding(.horizontal, 12)
    }
}
