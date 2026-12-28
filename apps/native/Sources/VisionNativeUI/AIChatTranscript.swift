import SwiftUI
import VisionNativeCore

struct AIChatTranscript: View {
    let model: AIChatModel
    let shell: NativeShellModel
    let isVisible: Bool
    @State private var pinned = true
    @State private var history = AIChatHistorySplit()
    @Environment(\.visionTheme) private var theme
    private var strings: any Localizing { shell.strings }
    private var snapshot: AIChatStreamSnapshot { model.streamSnapshot }
    private var thinking: Bool {
        snapshot.isStreaming && snapshot.assistantDraft.isEmpty && snapshot.toolMessages.isEmpty
    }
    private var terminal: Bool { [.stopped, .interrupted, .timedOut].contains(snapshot.status) }
    private var signature: String {
        [
            model.selectedID?.rawValue ?? "", String(model.messages.count), model.messages.last?.id.rawValue ?? "",
            String(snapshot.assistantDraft.utf8.count),
            String(snapshot.toolMessages.reduce(0) { $0 + ($1.content?.utf8.count ?? 0) }), snapshot.status.rawValue,
        ].joined(separator: "|")
    }
    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if model.messages.isEmpty && snapshot.assistantDraft.isEmpty && !thinking && !terminal
                        && !model.composerDisabled
                    {
                        VisionEmptyState(
                            symbol: "bubble.left.and.bubble.right", title: strings.t(.aiChatEmptyTitle),
                            description: strings.t(.aiChatEmptyState), compact: true
                        ) {
                            Button {
                                EventTask.start { await model.digest(prompt: strings.t(.aiChatInsightsDigestPrompt)) }
                            } label: {
                                Label {
                                    Text(strings.t(.aiChatInsightsDigestButton))
                                } icon: {
                                    Image(systemName: "sparkles").foregroundStyle(theme.primary)
                                }
                            }.buttonStyle(.visionOutline).controlSize(.small).disabled(model.composerDisabled)
                        }.frame(maxWidth: 560).frame(maxWidth: .infinity)
                    }
                    AIChatHistory(model: model, shell: shell, split: history)
                    if !snapshot.assistantDraft.isEmpty {
                        AIChatTextBubble(
                            role: .assistant, content: snapshot.assistantDraft, streaming: snapshot.isStreaming,
                            shell: shell)
                    }
                    if terminal {
                        HStack(spacing: 14) {
                            Text(
                                strings.t(
                                    snapshot.status == .stopped
                                        ? "aiChat.streamStopped"
                                        : snapshot.status == .timedOut
                                            ? "aiChat.streamTimedOut" : "aiChat.streamInterrupted")
                            )
                            .font(.visionFootnote).foregroundStyle(theme.secondaryLabel)
                            Spacer()
                            if snapshot.lastRequest != nil && !model.composerDisabled {
                                Button(strings.t(.commonRetry)) { EventTask.start { await model.retryLastTurn() } }.buttonStyle(.visionOutline)
                            }
                        }.padding(.horizontal, 12).padding(.vertical, 8)
                            .background(theme.muted, in: RoundedRectangle(cornerRadius: DesignTokens.Radius.control))
                            .padding(.leading, 48)
                    }
                    if thinking {
                        HStack(spacing: 12) {
                            AIChatAvatar(role: .assistant)
                            HStack(spacing: 8) {
                                ProgressView().controlSize(.small)
                                Text(strings.t(.aiChatThinking)).foregroundStyle(theme.secondaryLabel)
                            }.padding(.horizontal, 16).padding(.vertical, 10)
                                .background(theme.card, in: RoundedRectangle(cornerRadius: DesignTokens.Radius.card))
                                .overlay(
                                    RoundedRectangle(cornerRadius: DesignTokens.Radius.card).stroke(
                                        theme.border.opacity(0.6)))
                        }.accessibilityElement(children: .combine)
                    }
                    Color.clear.frame(height: 1).id("chat-bottom").accessibilityHidden(true)
                }.padding(.horizontal, 16).padding(.vertical, 24).frame(maxWidth: 768).frame(maxWidth: .infinity)
            }.onScrollGeometryChange(for: ChatScrollPosition.self) { geometry in
                ChatScrollPosition(
                    top: geometry.contentOffset.y, distance: geometry.contentSize.height - geometry.visibleRect.maxY)
            } action: { old, new in
                guard isVisible else { return }
                if new.distance <= 8 { pinned = true } else if new.top < old.top { pinned = false }
            }
            .onChange(of: signature) { _, _ in follow(proxy) }
            .onChange(of: model.messages.last?.id) { _, _ in
                guard isVisible, let message = model.messages.last, message.role == .assistant,
                    let content = message.content, !content.isEmpty
                else { return }
                AccessibilityNotification.Announcement(content).post()
            }
            .onChange(of: snapshot.status) { _, status in
                guard isVisible else { return }
                let key: String? =
                    status == .stopped
                    ? "aiChat.streamStopped"
                    : status == .timedOut
                        ? "aiChat.streamTimedOut" : status == .interrupted ? "aiChat.streamInterrupted" : nil
                if let key { AccessibilityNotification.Announcement(strings.t(key)).post() }
            }
            .onChange(of: thinking) { _, value in
                if value && isVisible { AccessibilityNotification.Announcement(strings.t(.aiChatThinking)).post() }
            }
            .onChange(of: model.selectedID) { _, _ in
                pinned = true
                follow(proxy)
            }
            .onChange(of: snapshot.userMessage?.id) { _, id in
                if id != nil {
                    pinned = true
                    follow(proxy)
                }
            }
            .onChange(of: isVisible) { _, visible in if visible { follow(proxy) } }
            .onAppear { follow(proxy) }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityLabel(strings.t(.aiChatModeChat))
    }
    private func follow(_ proxy: ScrollViewProxy) {
        guard isVisible && pinned else { return }
        EventTask.start {
            await Task.yield()
            guard isVisible && pinned else { return }
            proxy.scrollTo("chat-bottom", anchor: .bottom)
            // The older messages' height is an estimate until they are laid out; a correction can
            // move the end, so a long chat goes there once more.
            guard history.isLazy else { return }
            try? await Task.sleep(for: .milliseconds(50))
            guard isVisible && pinned else { return }
            proxy.scrollTo("chat-bottom", anchor: .bottom)
        }
    }
}

private struct ChatScrollPosition: Equatable {
    let top: CGFloat
    let distance: CGFloat
}

private struct AIChatHistory: View {
    let model: AIChatModel
    let shell: NativeShellModel
    let split: AIChatHistorySplit
    var body: some View {
        let messages = model.messages
        let older = split.olderCount(messages)
        if older > 0 {
            LazyVStack(alignment: .leading, spacing: 20) {
                ForEach(messages.prefix(older)) { message in
                    AIChatBubble(message: message, shell: shell)
                }
            }
        }
        ForEach(messages.dropFirst(older)) { message in
            AIChatBubble(message: message, shell: shell)
        }
    }
}

/// The transcript's `AIChatHistoryWindow`. A class, so reading it while drawing updates no state.
private final class AIChatHistorySplit {
    private var window = AIChatHistoryWindow()
    private(set) var isLazy = false

    func olderCount(_ messages: [AIChatMessage]) -> Int {
        let older = window.olderCount(first: messages.first?.id, count: messages.count)
        isLazy = older > 0
        return older
    }
}

struct AIChatBubble: View {
    let message: AIChatMessage
    let shell: NativeShellModel
    @Environment(\.visionTheme) private var theme
    var body: some View {
        if message.role == .tool {
            HStack(alignment: .top, spacing: 12) {
                AIChatAvatar(role: .tool)
                VStack(alignment: .leading, spacing: 10) {
                    Label(message.toolName ?? shell.strings.t(.aiChatToolResult), systemImage: "wrench")
                        .font(.visionFootnote.weight(.medium)).foregroundStyle(theme.secondaryLabel)
                    if let result = message.toolResult {
                        AIChatToolResultCard(result: result, presentation: message.toolPresentation, shell: shell)
                    } else {
                        Text(shell.strings.t(.aiChatNoDataReturned)).font(.visionFootnote).foregroundStyle(
                            theme.secondaryLabel)
                    }
                }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
                    .background(theme.card, in: RoundedRectangle(cornerRadius: DesignTokens.Radius.card))
                    .overlay(RoundedRectangle(cornerRadius: DesignTokens.Radius.card).stroke(theme.border.opacity(0.6)))
            }
        } else {
            AIChatTextBubble(
                role: message.role, content: message.shownContent(shell.strings), streaming: false, shell: shell)
        }
    }
}

struct AIChatTextBubble: View {
    let role: OpenAPI.AiMessage.Role
    let content: String
    let streaming: Bool
    let shell: NativeShellModel
    @Environment(\.visionTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reducedMotion
    private var user: Bool { role == .user }
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            if user { Spacer(minLength: 30) } else { AIChatAvatar(role: role) }
            HStack(alignment: .bottom, spacing: 3) {
                Text(verbatim: content)
                    .font(VisionFonts.font(DesignTokens.Typography.body, relativeTo: .body))
                    .tracking(VisionTextRoleMetrics.tracking(DesignTokens.Typography.body))
                    .lineSpacing(AIChatProse.lineSpacing)
                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: AIChatProse.measure, alignment: .leading)
                if streaming {
                    Rectangle().fill(theme.primary).frame(width: 2, height: 13)
                        .phaseAnimator([false, true]) { view, phase in view.opacity(reducedMotion || phase ? 1 : 0.25) }
                        .accessibilityHidden(true)
                }
            }.padding(.horizontal, 16).padding(.vertical, 10)
                .foregroundStyle(user ? theme.primaryForeground : theme.foreground)
                .background {
                    let bubble = RoundedRectangle(cornerRadius: DesignTokens.Radius.card)
                    // The shadow is the opaque bubble's alone, not an effect over the text of every answer.
                    if user {
                        bubble.fill(theme.primary).shadow(color: .black.opacity(0.08), radius: 2, y: 1)
                    } else {
                        bubble.fill(theme.card)
                    }
                }
                .overlay {
                    if !user {
                        RoundedRectangle(cornerRadius: DesignTokens.Radius.card).stroke(theme.border.opacity(0.6))
                    }
                }
            if user { AIChatAvatar(role: role) } else { Spacer(minLength: 30) }
        }
    }
}

/// The reading style of chat bubbles: the web's `type-body leading-relaxed` (line height 1.625 ×
/// the 14 pt size) and a text measure of about 75 characters, so long replies do not run the
/// transcript's full 768 pt width.
enum AIChatProse {
    static let measure: CGFloat = 560
    static var lineHeight: CGFloat { CGFloat(DesignTokens.Typography.body.size) * 1.625 }
    static var lineSpacing: CGFloat {
        max(0, lineHeight - VisionTextRoleMetrics.naturalLineHeight(DesignTokens.Typography.body))
    }
}

struct AIChatAvatar: View {
    let role: OpenAPI.AiMessage.Role
    @Environment(\.visionTheme) private var theme
    var body: some View {
        Image(systemName: role == .user ? "person" : role == .tool ? "wrench" : "sparkles")
            .font(.visionCallout).foregroundStyle(role == .tool ? theme.secondaryLabel : theme.primary)
            .frame(width: 32, height: 32)
            .background(
                role == .user
                    ? theme.primary.opacity(0.15)
                    : role == .tool ? theme.foreground.opacity(0.06) : theme.primary.opacity(0.12),
                in: Circle()
            )
            .overlay(Circle().stroke(role == .user ? theme.primary.opacity(0.3) : theme.border.opacity(0.5)))
            .accessibilityHidden(true)
    }
}
