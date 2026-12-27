public import SwiftUI
public import VisionNativeCore

public struct AnalysisMonitorsView: View, Sendable {
    let model: AnalysisMonitorsModel
    let shell: NativeShellModel
    @Environment(\.visionTheme) private var theme
    @Environment(\.scenePhase) private var scenePhase
    public init(model: AnalysisMonitorsModel, shell: NativeShellModel) {
        self.model = model
        self.shell = shell
    }
    private var strings: any Localizing { shell.strings }
    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: VisionPageLayout.spacing) {
                VisionPageHeader(
                    title: strings.t(.monitorsTitle), subtitle: strings.t(.monitorsIntro), symbol: "bell.badge"
                ) {}
                if let error = model.actionError { Text(error).foregroundStyle(theme.destructive) }
                if let validation = model.validation {
                    Text(validationMessage(validation)).foregroundStyle(theme.destructive)
                }
                if let notice = model.notice {
                    Text(noticeMessage(notice)).foregroundStyle(theme.primary).accessibilityAddTraits(
                        .updatesFrequently)
                }
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 24) {
                        left.frame(width: 350)
                        right.frame(minWidth: 460, maxWidth: .infinity)
                    }
                    VStack(alignment: .leading, spacing: 24) {
                        left
                        right
                    }
                }
            }.padding(VisionPageLayout.padding).frame(maxWidth: .infinity, alignment: .leading)
        }
        .onChange(of: shell.settings.numberFormat, initial: true) { _, format in
            model.configure(numberFormat: format)
        }
        .task { await model.load() }
        // The poll idles while the app is inactive or hidden, or the user is away (ADR-256 F5),
        // like the other screens' refetches.
        .task(id: scenePhase == .active && !UserPresence.shared.isAway) {
            guard scenePhase == .active, !UserPresence.shared.isAway else { return }
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(60)) } catch { break }
                await model.poll()
            }
        }
        // The buttons decide: the confirm Task reads `deletingRule` after the dialog has dismissed, so
        // the binding only reads and Cancel (also Escape) clears it.
        .visionConfirmationDialog(
            title: strings.t(.monitorsDeleteTitle), message: strings.t(.monitorsDeleteConfirm),
            isPresented: Binding(get: { model.deletingRule != nil }, set: { _ in })
        ) {
            VisionDialogAction(strings.t(.commonCancel), role: .cancel) { model.deletingRule = nil }
            VisionDialogAction(strings.t(.commonDelete), role: .destructive) {
                EventTask.start { await model.deleteConfirmed() }
            }
        }
    }
    private var left: some View {
        VStack(alignment: .leading, spacing: 24) {
            AnalysisMonitorsCreationView(model: model, shell: shell)
            AnalysisMonitorsRulesView(model: model, strings: strings)
        }
    }
    private var right: some View {
        VStack(alignment: .leading, spacing: 24) {
            AnalysisMonitorsDetailsView(model: model, strings: strings)
            AnalysisMonitorsHistoryView(model: model, strings: strings)
            AnalysisMonitorsNotificationsView(model: model, strings: strings)
        }
    }
    private func validationMessage(_ input: AnalysisMonitorInput) -> String {
        switch input {
        case .title: return strings.t(.monitorsTitleRequired)
        case .target: return strings.t(.monitorsDossierRequired)
        case .field, .threshold: return strings.t(.monitorsThresholdRequired)
        case .interval: return strings.t(.monitorsInterval) + " (15–10080)"
        case .cooldown: return strings.t(.monitorsCooldown) + " (0–10080)"
        }
    }
    private func noticeMessage(_ notice: ScreenNotice) -> String {
        if let status = notice.variables["statusKey"] { return strings.t(notice.key, ["status": strings.t(status)]) }
        return strings.t(notice.key, notice.variables)
    }
}

struct AnalysisMonitorsRetry: View {
    let message: String
    let loading: Bool
    let strings: any Localizing
    let retry: () async -> Void
    @Environment(\.visionTheme) private var theme
    var body: some View {
        HStack(alignment: .top) {
            Text(message).font(.visionCallout).foregroundStyle(theme.destructive)
            Spacer(minLength: 8)
            Button(strings.t(.commonRetry)) { EventTask.start { await retry() } }.disabled(loading)
        }
    }
}

struct AnalysisMonitorsPager: View {
    let offset: Int
    let total: Int
    let pageSize: Int
    var showRange = true
    let strings: any Localizing
    let change: (Int) async -> Void
    var body: some View {
        HStack(spacing: 8) {
            Button(strings.t(.monitorsPrevious)) { EventTask.start { await change(max(0, offset - pageSize)) } }.disabled(
                offset == 0)
            if showRange {
                Text(
                    strings.t(
                        "monitors.pageRange",
                        [
                            "first": String(offset + 1), "last": String(min(offset + pageSize, total)),
                            "total": String(total),
                        ])
                )
                .font(.visionCaption).monospacedDigit()
            }
            Button(strings.t(.monitorsNext)) { EventTask.start { await change(offset + pageSize) } }.disabled(
                offset + pageSize >= total)
        }.buttonStyle(.visionOutline).controlSize(.small)
    }
}
