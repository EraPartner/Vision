import SwiftUI
import VisionNativeCore

struct AIChatConversationRail: View {
    let model: AIChatModel
    let shell: NativeShellModel
    var didSelect: (() -> Void)?
    @State private var renameTarget: AIChatConversation?
    @State private var deleteTarget: AIChatConversation?
    @Environment(\.visionTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reducedMotion
    private var strings: any Localizing { shell.strings }

    /// The row's actions, in its ••• menu and on a right click.
    @ViewBuilder
    private func rowActions(_ conversation: AIChatConversation) -> some View {
        Button(strings.t(.aiChatRename), systemImage: "pencil") {
            renameTarget = conversation
        }
        Divider()
        Button(strings.t(.aiChatDelete), systemImage: "trash", role: .destructive) {
            deleteTarget = conversation
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(strings.t(.aiChatConversations)).font(.headline).foregroundStyle(theme.secondaryLabel)
                Spacer()
                Button {
                    EventTask.start {
                        if await model.create() != nil { didSelect?() }
                    }
                } label: {
                    Image(systemName: "plus")
                }
                .buttonStyle(.vision(.ghost, size: .iconSm)).disabled(model.isCreating)
                .accessibilityLabel(strings.t(.aiChatNewConversation))
            }.padding(.horizontal, 16).padding(.vertical, 12)
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    if model.isLoadingConversations && model.conversations.isEmpty {
                        ForEach(0..<5, id: \.self) { _ in
                            RoundedRectangle(cornerRadius: DesignTokens.Radius.md).fill(theme.muted).frame(height: 38).accessibilityHidden(
                                true)
                        }
                    } else if model.conversations.isEmpty {
                        VStack(spacing: 10) {
                            Image(systemName: "bubble.left").font(.title2)
                            Text(strings.t(.aiChatNoConversations)).font(.visionCallout).multilineTextAlignment(.center)
                        }.foregroundStyle(theme.secondaryLabel).padding(.vertical, 30).frame(maxWidth: .infinity)
                    }
                    ForEach(model.conversations) { conversation in
                        HStack(spacing: 6) {
                            Button {
                                EventTask.start { await model.select(id: conversation.id) }
                                didSelect?()
                            } label: {
                                let active = model.selectedID == conversation.id
                                HStack(spacing: 8) {
                                    Image(systemName: "bubble.left").font(.visionCaption)
                                        .foregroundStyle(active ? theme.primary : theme.secondaryLabel)
                                    Text(conversation.title.isEmpty ? strings.t(.aiChatUntitled) : conversation.title)
                                        .font(.visionCallout).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                                        .foregroundStyle(active ? theme.foreground : theme.secondaryLabel)
                                    if model.streamingIDs.contains(conversation.id) {
                                        Circle().fill(theme.primary).frame(width: 6, height: 6)
                                            .phaseAnimator([false, true]) { view, phase in
                                                view.opacity(reducedMotion || phase ? 1 : 0.35)
                                            }
                                            .accessibilityLabel(strings.t(.aiChatStreamingIndicator))
                                    }
                                }.contentShape(Rectangle())
                            }.buttonStyle(.plain).accessibilityAddTraits(
                                model.selectedID == conversation.id ? [.isSelected] : [])
                            Menu {
                                rowActions(conversation)
                            } label: {
                                Image(systemName: "ellipsis").frame(width: 20, height: 24)
                            }
                            .menuIndicator(.hidden)
                            .menuStyle(.borderlessButton).fixedSize().accessibilityLabel(
                                strings.t(.aiChatConversationActions))
                        }.padding(.horizontal, 10).padding(.vertical, 9)
                            .background(
                                model.selectedID == conversation.id ? theme.primary.opacity(0.12) : .clear,
                                in: RoundedRectangle(cornerRadius: DesignTokens.Radius.md))
                            .contextMenu { rowActions(conversation) }
                    }
                    if model.hasMore {
                        Button(strings.t(model.isLoadingMore ? "aiChat.loading" : "aiChat.loadMore")) {
                            EventTask.start { await model.loadMore() }
                        }
                        .buttonStyle(.vision(.ghost, size: .sm)).disabled(model.isLoadingMore).frame(maxWidth: .infinity)
                        .padding(10)
                    }
                }.padding(.horizontal, 8).padding(.bottom, 12)
            }
        }.frame(maxHeight: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.card, style: .continuous))
            .visionCardBackground()
            .visionDialog(
                item: $renameTarget, metrics: VisionDialogMetrics(maxWidth: nil, padding: 0, spacing: 0)
            ) { target in
                AIChatRenameSheet(model: model, conversation: target, shell: shell)
            }
            .visionConfirmationDialog(
                title: strings.t(.aiChatDeleteTitle),
                message: strings.t(.aiChatDeleteConfirm),
                isPresented: Binding(get: { deleteTarget != nil }, set: { if !$0 { deleteTarget = nil } })
            ) {
                VisionDialogAction(strings.t(.commonCancel), role: .cancel) { deleteTarget = nil }
                VisionDialogAction(strings.t(.aiChatDelete), role: .destructive) {
                    guard let target = deleteTarget else { return }
                    deleteTarget = nil
                    EventTask.start { _ = await model.delete(id: target.id) }
                }
            }
    }
}

private struct AIChatRenameSheet: View {
    let model: AIChatModel
    let conversation: AIChatConversation
    let shell: NativeShellModel
    @State private var title: String
    @FocusState private var focused: Bool
    @Environment(\.visionDismissDialog) private var dismiss
    @Environment(\.visionTheme) private var theme
    init(model: AIChatModel, conversation: AIChatConversation, shell: NativeShellModel) {
        self.model = model
        self.conversation = conversation
        self.shell = shell
        _title = State(initialValue: conversation.title)
    }
    private var strings: any Localizing { shell.strings }
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            VisionDialogHeader(
                title: strings.t(.aiChatRenameTitle), closeLabel: strings.t(.commonClose), onClose: { dismiss() })
            VStack(alignment: .leading, spacing: 8) {
                Text(strings.t(.aiChatRenameLabel)).font(.visionBody.weight(.medium)).foregroundStyle(theme.foreground)
                TextField(
                    strings.t(.aiChatRenameLabel),
                    text: Binding(get: { title }, set: { title = AIChatTextLimit.prefix($0, utf16: 120) })
                )
                .textFieldStyle(.vision).focused($focused).onSubmit(save)
            }
            VisionDialogFooter {
                Button(strings.t(.commonCancel)) { dismiss() }.keyboardShortcut(.cancelAction)
                    .buttonStyle(.visionOutline)
                Button(strings.t(.commonSave), action: save).buttonStyle(.visionPrimary)
                    .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || model.isRenaming)
            }
        }.visionDialogPadding().frame(width: 448).onAppear { focused = true }
    }
    private func save() {
        let value = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, !model.isRenaming else { return }
        EventTask.start { if await model.rename(id: conversation.id, title: value) { dismiss() } }
    }
}
