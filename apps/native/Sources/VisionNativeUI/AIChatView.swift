public import SwiftUI
public import VisionNativeCore

public struct AIChatView: View, Sendable {
    let model: AIChatModel
    let investigation: AIInvestigationModel
    let shell: NativeShellModel
    @State private var conversationsOpen = false
    /// The breakpoint the page width reaches.
    @State private var width: CGFloat = 0
    @Environment(\.visionTheme) private var theme

    public init(model: AIChatModel, investigation: AIInvestigationModel, shell: NativeShellModel) {
        self.model = model
        self.investigation = investigation
        self.shell = shell
    }
    private var strings: any Localizing { shell.strings }
    private var isChat: Bool { model.mode == .chat }
    private var statusLoading: Bool { model.isLoadingStatus && model.status == nil }
    private var currentStatus: AIChatOllamaStatus? { model.errors["status"] == nil ? model.status : nil }
    private var emptyDisconnectedChat: Bool {
        isChat && !statusLoading && model.composerDisabled && model.selectedID == nil
            && model.messages.isEmpty && model.streamSnapshot.status == .idle
            && model.streamSnapshot.assistantDraft.isEmpty && model.streamSnapshot.toolMessages.isEmpty
    }
    private var conversationTitle: String {
        guard let conversation = model.detail?.conversation, !conversation.title.isEmpty else {
            return strings.t(.aiChatModeChat)
        }
        return conversation.shownTitle(strings)
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            VisionPageHeader(
                title: strings.t(.aiChatTitle),
                subtitle: strings.t(isChat ? "aiChat.mode.chatHint" : "aiChat.mode.investigationHint"),
                symbol: VisionPageSymbol.of("/ai-chat", fallback: "sparkles")
            ) {
                // The web header's trailing Chat / Investigation toggle; the label stays for VoiceOver.
                VisionSegmentedControl(
                    selection: Binding(get: { model.mode }, set: { value in model.setMode(value) }),
                    options: [
                        VisionSegmentOption(value: AIChatMode.chat, title: strings.t(.aiChatModeChat),
                            systemImage: "bubble.left.and.bubble.right"),
                        VisionSegmentOption(value: AIChatMode.investigation, title: strings.t(.aiChatModeInvestigation),
                            systemImage: "doc.text.magnifyingglass"),
                    ]
                )
                .visionAccessibilityLabel(strings.t(.aiChatModeLabel))
            }
            HStack(alignment: .top, spacing: isChat && width >= 768 ? 16 : 0) {
                // Only the active tab is mounted: a hidden Investigation (or Chat) view must not
                // stay in the accessibility tree.
                if isChat && width >= 768 {
                    AIChatConversationRail(model: model, shell: shell)
                        .frame(width: min(272, max(212, width * 0.24)))
                }
                ZStack {
                    if isChat {
                        chatRegion
                    } else {
                        ScrollView {
                            AIInvestigationView(
                                model: investigation, shell: shell, status: currentStatus, checking: statusLoading)
                        }
                    }
                }.frame(maxWidth: .infinity, maxHeight: emptyDisconnectedChat ? 340 : .infinity, alignment: .top)
                    .clipShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.card, style: .continuous))
                    .visionCardBackground()
            }.frame(maxHeight: .infinity)
        }.padding(VisionPageLayout.padding).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .onGeometryChange(for: CGFloat.self) {
                VisionBreakpoint.reached($0.size.width, VisionBreakpoint.md)
            } action: {
                width = $0
            }
            // `SheetContent side="left" className="w-72 p-0"` with an sr-only header; Escape and the scrim close it (the web X would sit over the new-chat button).
            .visionSideSheet(
                isPresented: $conversationsOpen, metrics: .sideSheet(maxWidth: 288, edge: .leading),
                accessibilityTitle: strings.t(.aiChatConversations)
            ) {
                AIChatConversationRail(model: model, shell: shell, didSelect: { conversationsOpen = false })
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .overlay(alignment: .bottom) {
                NoticeBanner(notice: model.notice, strings: strings, clear: model.clearNotice)
            }
    }

    private var chatRegion: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                if width < 768 {
                    Button {
                        conversationsOpen = true
                    } label: {
                        Image(systemName: "sidebar.left")
                    }
                    .buttonStyle(.vision(.ghost, size: .icon)).accessibilityLabel(strings.t(.aiChatConversations))
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(conversationTitle)
                        .font(.researchCardTitle).lineLimit(1).accessibilityAddTraits(.isHeader)
                    if statusLoading || currentStatus?.ok == true {
                        OllamaStatusLine(status: currentStatus, checking: statusLoading, strings: strings)
                    }
                }
                Spacer(minLength: 0)
            }.padding(.horizontal, 20).padding(.vertical, 12)
            Divider().opacity(0.5)
            if emptyDisconnectedChat {
                ScrollView {
                    AIChatStatusBanner(model: model, shell: shell).padding(20)
                }
            } else {
                if !statusLoading && currentStatus?.ok != true {
                    AIChatStatusBanner(model: model, shell: shell).padding(.horizontal, 20).padding(.vertical, 12)
                }
                AIChatTranscript(model: model, shell: shell, isVisible: isChat)
            }
            if !model.composerDisabled || model.streamSnapshot.isStreaming {
                AIChatComposer(model: model, shell: shell)
            }
        }
    }
}

struct AIChatStatusBanner: View {
    let model: AIChatModel
    let shell: NativeShellModel
    @Environment(\.visionTheme) private var theme
    private var strings: any Localizing { shell.strings }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            let status = model.errors["status"] == nil ? model.status : nil
            OllamaStatusLine(status: status, checking: model.isLoadingStatus, strings: strings)
            let showSetup = status?.enabled != false
                && status.flatMap({ OllamaStatusLine.endpoint($0) }) != .settingsAiChatOtherHost
            if showSetup {
                Text(strings.t(.aiChatBannerHint)).font(.visionCallout).foregroundStyle(theme.secondaryLabel)
            }
            OllamaConnectionDetails(status: status, strings: strings)
            FlowLayout(spacing: 10) {
                Button(strings.t(.aiChatBannerRetry), systemImage: "arrow.clockwise") {
                    EventTask.start { await model.retryStatus() }
                }
                .buttonStyle(.visionOutline)
                .disabled(model.isLoadingStatus)
                if showSetup {
                    Link(destination: URL.literal("https://ollama.com/download")) {
                        Label(strings.t(.aiChatBannerSetup), systemImage: "arrow.up.right.square")
                    }
                }
            }.font(.visionCallout)
        }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .background(theme.muted, in: RoundedRectangle(cornerRadius: DesignTokens.Radius.control))
    }
}

struct OllamaStatusLine: View {
    let status: AIChatOllamaStatus?
    let checking: Bool
    let strings: any Localizing
    var showsTitle = true
    @Environment(\.visionTheme) private var theme

    static func endpoint(_ status: AIChatOllamaStatus) -> NativeTextKey? {
        guard let host = URLComponents(string: status.baseUrl)?.host, !host.isEmpty else { return nil }
        return ["localhost", "127.0.0.1", "::1", "[::1]"].contains(host.lowercased())
            ? .settingsAiChatLoopback : .settingsAiChatOtherHost
    }

    var body: some View {
        HStack(spacing: 6) {
            if checking {
                ProgressView().controlSize(.mini).accessibilityHidden(true)
                Text(strings.t(.settingsAiChatStatusChecking))
            } else if status?.enabled == false {
                Label(strings.t(.settingsAiChatServiceDisabled), systemImage: "minus.circle")
            } else {
                let ready = status?.ok == true
                let state = strings.t(ready ? .settingsAiChatStatusReady : .settingsAiChatStatusUnreachable)
                let scope = status.flatMap { Self.endpoint($0) }.map { strings.t($0) }
                Label([showsTitle ? strings.t(.settingsAiChatStatus) : nil, state, scope].compactMap { $0 }.joined(separator: " · "),
                    systemImage: ready ? "checkmark.circle" : "exclamationmark.circle")
            }
        }
        .font(.visionFootnote.weight(.medium)).foregroundStyle(theme.secondaryLabel)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }
}

/// Keep provider text, endpoint names, credentials and paths out of selectable diagnostics.
struct OllamaConnectionDetails: View {
    let status: AIChatOllamaStatus?
    let strings: any Localizing
    @Environment(\.visionTheme) private var theme

    var body: some View {
        DisclosureGroup(strings.t(.aiChatBannerConnectionDetails)) {
            OllamaDiagnosticSummary(status: status, strings: strings)
        }
    }
}

struct OllamaDiagnosticSummary: View {
    let status: AIChatOllamaStatus?
    let strings: any Localizing
    @Environment(\.visionTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if let status {
                Text(strings.t(status.enabled ? .settingsAiChatServiceEnabled : .settingsAiChatServiceDisabled))
                if let endpoint = OllamaStatusLine.endpoint(status) {
                    Text(strings.t(endpoint))
                }
            } else {
                Text(strings.t(.settingsAiChatStatusUnreachable))
            }
        }.font(.visionCallout).foregroundStyle(theme.secondaryLabel)
            .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 5)
    }
}
