import SwiftUI
import VisionNativeCore

struct AnalysisMonitorsRulesView: View {
    let model: AnalysisMonitorsModel
    let strings: any Localizing
    @State private var replacement: PendingReplacement?
    @Environment(\.visionTheme) private var theme
    /// The row's actions, in its ••• menu and on a right click.
    @ViewBuilder
    private func rowActions(_ rule: AnalysisMonitorRule) -> some View {
        Button(strings.t(.monitorsCheckNow), systemImage: "checklist") {
            EventTask.start { await model.check(rule) }
        }.disabled(model.isBusy)
        Button(
            strings.t(rule.enabled ? "monitors.disable" : "monitors.enable"),
            systemImage: rule.enabled ? "pause" : "play"
        ) { EventTask.start { await model.toggle(rule) } }
        Divider()
        Button(strings.t(.monitorsDelete), role: .destructive) {
            model.deletingRule = rule
        }
    }

    var body: some View {
        if model.rulesLoading || model.rulesError != nil || model.rules?.items.isEmpty == false || model.rulesOffset > 0
        {
            AdminCard(padding: 24) {
                VStack(alignment: .leading, spacing: 12) {
                    Text(strings.t(.monitorsRules)).font(Font.visionTitle3).accessibilityAddTraits(.isHeader)
                    if model.rulesLoading && model.rules == nil { ProgressView(strings.t(.commonLoading)) }
                    if model.rulesError != nil {
                        AnalysisMonitorsRetry(
                            message: strings.t(.monitorsLoadFailed), loading: model.rulesLoading, strings: strings
                        ) { await model.loadRules() }
                    }
                    if let page = model.rules {
                        if page.items.isEmpty && model.rulesError == nil {
                            Text(strings.t(.monitorsEmpty)).foregroundStyle(theme.secondaryLabel)
                        }
                        ForEach(page.items) { rule in
                            HStack(alignment: .top, spacing: 8) {
                                Button {
                                    replaceEdit(unless: rule.id == model.selectedId) { await model.select(rule.id) }
                                } label: {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(rule.title).font(.headline).multilineTextAlignment(.leading)
                                        Text(
                                            rule.targetLabel + " · "
                                                + strings.t(.monitorsStatus, of: rule.lastStatus ?? "never") + " · "
                                                + strings.t(rule.enabled ? "monitors.enabled" : "monitors.disabled")
                                        )
                                        .font(.visionCaption).foregroundStyle(theme.secondaryLabel).multilineTextAlignment(.leading)
                                    }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                                }.buttonStyle(.plain).foregroundStyle(
                                    rule.id == model.selectedId ? theme.primary : theme.foreground)
                                Menu {
                                    rowActions(rule)
                                } label: {
                                    Image(systemName: "ellipsis")
                                }
                                .menuIndicator(.hidden)
                                .menuStyle(.borderlessButton).frame(width: 24).disabled(model.isBusy)
                                .accessibilityLabel(strings.t(.monitorsRowMenu, ["name": rule.title]))
                            }.padding(.vertical, 8)
                                .contentShape(Rectangle())
                                .contextMenu { rowActions(rule).disabled(model.isBusy) }
                            Divider()
                        }
                        if model.rulesError == nil && (page.total > 200 || model.rulesOffset > 0) {
                            AnalysisMonitorsPager(
                                offset: model.rulesOffset, total: page.total, pageSize: 200, strings: strings,
                                change: { offset in replaceEdit { await model.changeRulesPage(offset) } })
                        }
                    }
                }
            }
            .discardChangesAlert($replacement, strings: strings)
        }
    }
    /// Another rule or page replaces the edit on the right; unsaved changes are asked about first.
    private func replaceEdit(unless same: Bool = false, _ proceed: @escaping @MainActor () async -> Void) {
        guard model.hasUnsavedEdit, !same else {
            Task { await proceed() }  // lint:allow fire-and-forget-task the model shows the read's progress and its error
            return
        }
        replacement = PendingReplacement {
            Task { await proceed() }  // lint:allow fire-and-forget-task the model shows the read's progress and its error
        }
    }
}
struct AnalysisMonitorsHistoryView: View {
    let model: AnalysisMonitorsModel
    let strings: any Localizing
    @Environment(\.visionTheme) private var theme
    var body: some View {
        if model.selectedId != nil {
            AdminCard(padding: 24) {
                VStack(alignment: .leading, spacing: 12) {
                    Text(strings.t(.monitorsObservations)).font(Font.visionTitle3).accessibilityAddTraits(.isHeader)
                    if model.observationsLoading && model.observations == nil {
                        ProgressView(strings.t(.commonLoading))
                    }
                    if model.observationsError != nil {
                        AnalysisMonitorsRetry(
                            message: strings.t(.monitorsObservationsFailed), loading: model.observationsLoading,
                            strings: strings
                        ) { await model.loadObservations() }
                    }
                    if let page = model.observations {
                        if page.items.isEmpty && model.observationsError == nil {
                            Text(strings.t(.monitorsNoObservations)).foregroundStyle(theme.secondaryLabel)
                        }
                        ForEach(page.items) { item in
                            AnalysisMonitorsObservationView(item: item, strings: strings)
                            Divider()
                        }
                        if model.observationsError == nil && (page.total > 200 || model.observationOffset > 0) {
                            AnalysisMonitorsPager(
                                offset: model.observationOffset, total: page.total, pageSize: 200, showRange: false,
                                strings: strings, change: model.changeObservationPage)
                        }
                    }
                }
            }
        }
    }
}
struct AnalysisMonitorsNotificationsView: View {
    let model: AnalysisMonitorsModel
    let strings: any Localizing
    @Environment(\.visionTheme) private var theme
    var body: some View {
        if model.notificationsLoading || model.notificationsError != nil || model.notifications?.items.isEmpty == false
            || model.notificationOffset > 0
        {
            AdminCard(padding: 24) {
                VStack(alignment: .leading, spacing: 12) {
                    Text(strings.t(.monitorsInbox)).font(Font.visionTitle3).accessibilityAddTraits(.isHeader)
                    if model.notificationsLoading && model.notifications == nil {
                        ProgressView(strings.t(.commonLoading))
                    }
                    if model.notificationsError != nil {
                        AnalysisMonitorsRetry(
                            message: strings.t(.monitorsInboxFailed), loading: model.notificationsLoading,
                            strings: strings
                        ) { await model.loadNotifications() }
                    }
                    if let page = model.notifications {
                        if page.items.isEmpty && model.notificationsError == nil {
                            Text(strings.t(.monitorsNoNotifications)).foregroundStyle(theme.secondaryLabel)
                        }
                        ForEach(page.items) { item in
                            notification(item)
                            Divider()
                        }
                        if model.notificationsError == nil && (page.total > 200 || model.notificationOffset > 0) {
                            AnalysisMonitorsPager(
                                offset: model.notificationOffset, total: page.total, pageSize: 200, showRange: false,
                                strings: strings, change: model.changeNotificationPage)
                        }
                    }
                }
            }
        }
    }
    private func notification(_ item: AnalysisMonitorNotification) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top) {
                if item.readAt == nil {
                    Circle().fill(theme.primary).frame(width: 6, height: 6).padding(.top, 6).accessibilityLabel(
                        strings.t(.monitorsUnread))
                }
                Text(item.title).fontWeight(item.readAt == nil ? .semibold : .regular)
                Spacer(minLength: 8)
                Text(AnalysisMonitorPresentation.dateTime(item.createdAt)).font(.visionCaption).foregroundStyle(theme.secondaryLabel)
                    .monospacedDigit()
            }
            let reason = AnalysisMonitorPresentation.reason(item.reasonCode, fallback: item.reason, strings: strings)
            Text(reason.isEmpty ? strings.t(.monitorsNotificationReasonUnknown) : reason).font(.visionCallout)
            if item.previousValue != nil || item.currentValue != nil {
                Text(
                    strings.t(
                        .monitorsValueChange, [
                            "previous": AnalysisMonitorPresentation.value(item.previousValue),
                            "current": AnalysisMonitorPresentation.value(item.currentValue),
                        ])
                )
                .font(.visionCaption).foregroundStyle(theme.secondaryLabel).monospacedDigit().textSelection(.enabled)
            }
            if item.readAt == nil {
                Button(strings.t(.monitorsMarkRead)) { EventTask.start { await model.markRead(item) } }.buttonStyle(.visionOutline)
                    .controlSize(.small).disabled(model.isBusy)
            }
        }.padding(.vertical, 8).frame(maxWidth: .infinity, alignment: .leading)
    }
}
