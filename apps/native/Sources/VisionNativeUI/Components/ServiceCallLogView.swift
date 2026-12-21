import SwiftUI
import VisionNativeCore

/// The admin-mode service-call log (ADR-278): the floating "Calls" pill (⌘⇧A) and the log panel
/// above it. Copy is English: a developer tool, like the operation names it lists.
struct ServiceCallLogOverlay: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let model: ServiceCallLogModel
    @Environment(\.visionTheme) private var theme

    var body: some View {
        VStack(alignment: .trailing, spacing: 8) {
            if model.isOpen {
                ServiceCallLogPanel(model: model)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
            toggle
        }
        .padding(16)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: model.isOpen)
    }

    /// A pill: secondary text that turns foreground on hover, a `primary/50` border and primary
    /// text while open, and the Activity glyph pulsing in the warning colour with the in-flight
    /// count while calls run.
    private var toggle: some View {
        Button {
            model.toggle()
        } label: {
            ServiceCallLogToggleLabel(isOpen: model.isOpen, inFlight: model.inFlight.count)
        }
        .buttonStyle(.plain)
        .keyboardShortcut("a", modifiers: [.command, .shift])
        .help("Toggle service-call log (⌘⇧A)")
        .accessibilityLabel("Toggle service-call log (⌘⇧A)")
        .accessibilityAddTraits(model.isOpen ? .isSelected : [])
    }
}

private struct ServiceCallLogToggleLabel: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let isOpen: Bool
    let inFlight: Int
    @State private var hovering = false
    @Environment(\.visionTheme) private var theme

    var body: some View {
        let pending = inFlight > 0
        let text = isOpen ? theme.primary : hovering ? theme.foreground : theme.secondaryLabel
        HStack(spacing: 6) {
            Image(systemName: "waveform.path.ecg").font(.system(size: 11, weight: .medium))
                .symbolEffect(.pulse, isActive: pending)
                .foregroundStyle(pending ? theme.warning : text)
                .accessibilityHidden(true)
            Text(verbatim: "Calls")
            if pending {
                Text(String(inFlight)).monospacedDigit().foregroundStyle(theme.warning)
            }
        }
        .font(.system(size: 12, design: .monospaced))
        .foregroundStyle(text)
        .padding(.horizontal, 12)
        .frame(height: VisionControlMetrics.heightSm)
        .background(
            Capsule().fill(Color(token: theme.palette.background, opacity: hovering ? 1 : 0.8))
                .visionElevation(DesignTokens.Elevation.level2))
        .overlay(
            Capsule().strokeBorder(
                isOpen ? theme.primary.opacity(0.5) : Color(token: theme.palette.input, opacity: 0.7),
                lineWidth: VisionControlMetrics.borderWidth))
        .contentShape(Capsule())
        .onHover { hovering = $0 }
        .animation(reduceMotion ? nil : .easeOut(duration: DesignTokens.Duration.fast), value: hovering)
    }
}

private struct ServiceCallLogPanel: View {
    @Bindable var model: ServiceCallLogModel
    @Environment(\.visionTheme) private var theme

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle().fill(theme.border).frame(height: 1)
            tabs
            switch model.tab {
            case .calls: calls
            case .metrics: ServiceCallMetricsView(model: model)
            }
        }
        .frame(width: 520, height: 480)
        .background(shape.fill(Color(token: theme.palette.background)))
        .clipShape(shape)
        .overlay(shape.strokeBorder(theme.border, lineWidth: 1))
        .background(shape.fill(Color(token: theme.palette.background)).visionElevation(DesignTokens.Elevation.level4))
    }

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: CGFloat(DesignTokens.Radius.card), style: .continuous)
    }

    /// Each tab `h-7 px-3` footnote text with a 2 pt primary underline while active.
    private var tabs: some View {
        HStack(spacing: 0) {
            ForEach(ServiceCallLogModel.Tab.allCases, id: \.self) { tab in
                let active = model.tab == tab
                let title = tab.rawValue.prefix(1).uppercased() + tab.rawValue.dropFirst()
                Button {
                    model.tab = tab
                } label: {
                    Text(verbatim: title).font(.visionFootnote)
                        .foregroundStyle(active ? theme.foreground : theme.secondaryLabel)
                        .padding(.horizontal, 12).frame(height: 28)
                        .overlay(alignment: .bottom) {
                            Rectangle().fill(active ? theme.primary : .clear).frame(height: 2)
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(active ? .isSelected : [])
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8).frame(height: 32)
        .overlay(alignment: .bottom) { Rectangle().fill(theme.border).frame(height: 1) }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text(verbatim: "Service calls").font(.headline).foregroundStyle(theme.foreground)
            if !model.inFlight.isEmpty {
                VisionBadge(text: "\(model.inFlight.count) in-flight", tone: .warning, small: true, monospaced: true)
            } else if !model.log.isEmpty {
                Text(verbatim: "\(model.log.count) calls")
                    .font(.system(size: 11, design: .monospaced)).monospacedDigit()
                    .foregroundStyle(theme.secondaryLabel)
            }
            Spacer()
            HStack(spacing: 4) {
                Button { model.isOpen = false } label: { Image(systemName: "minus") }
                    .help("Minimise").accessibilityLabel("Minimise")
                Button { model.isOpen = false } label: { Image(systemName: "xmark") }
                    .help("Close").accessibilityLabel("Close")
            }
            .buttonStyle(.vision(.ghost, size: .iconXs))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private var calls: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                TextField("Filter by service or operation…", text: $model.filter)
                    .textFieldStyle(.vision)
                    .accessibilityLabel("Filter by service or operation")
                    .padding(.horizontal, 8)
                    .padding(.bottom, 6)
                let events = model.visibleEvents
                if events.isEmpty {
                    Text("No calls yet").foregroundStyle(theme.secondaryLabel)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List(events) { event in
                        ServiceCallRow(event: event, isSelected: model.selectedID == event.id)
                            .contentShape(Rectangle())
                            .onTapGesture { model.selectedID = event.id }
                            .listRowInsets(EdgeInsets(top: 0, leading: 8, bottom: 0, trailing: 8))
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                }
            }
            if let event = model.selectedEvent {
                Divider()
                ServiceCallDetail(event: event) { model.selectedID = nil }
                    .frame(width: 260)
            }
        }
    }
}

/// One call: its service, operation, and the in-flight ellipsis or outcome and duration.
private struct ServiceCallRow: View {
    let event: ServiceCallEvent
    let isSelected: Bool
    @Environment(\.visionTheme) private var theme

    var body: some View {
        HStack(spacing: 8) {
            Text(ServiceCallLogFormat.service(event)).font(.visionCaption.monospaced()).lineLimit(1)
                .frame(width: 110, alignment: .leading)
                .foregroundStyle(event.source == .service ? theme.info : theme.secondaryLabel)
            Text(event.operation).font(.visionCaption.monospaced()).lineLimit(1).truncationMode(.middle)
                .foregroundStyle(event.isFailure ? theme.loss : theme.foreground)
            Spacer(minLength: 4)
            if event.outcome == .inFlight {
                Text("…").foregroundStyle(theme.warning).symbolEffect(.pulse)
            } else {
                Text(ServiceCallLogFormat.outcome(event.outcome)).font(.visionCaption.monospaced())
                    .foregroundStyle(outcomeColor)
                if let duration = event.durationMs {
                    Text(ServiceCallLogFormat.duration(duration)).font(.visionCaption.monospacedDigit())
                        .foregroundStyle(duration >= ServiceCallLogModel.slowThresholdMs ? theme.warning : theme.secondaryLabel)
                }
            }
        }
        .frame(height: 30)
        .background(isSelected ? theme.primary.opacity(0.08) : Color.clear)
    }

    private var outcomeColor: Color {
        switch event.outcome {
        case .success: return theme.gain
        case .failure: return theme.loss
        case .inFlight, .cancelled: return theme.secondaryLabel
        }
    }
}

/// Label/value rows of one call.
private struct ServiceCallDetail: View {
    let event: ServiceCallEvent
    let close: () -> Void
    @Environment(\.visionTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Call detail").font(.subheadline.weight(.semibold))
                Spacer()
                Button(action: close) { Image(systemName: "xmark") }
                    .buttonStyle(.borderless).accessibilityLabel("Close call detail")
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    row("Source", event.source == .service ? "Service" : "Client operation")
                    row("Service", event.service)
                    row("Operation", event.operation)
                    row("Outcome", ServiceCallLogFormat.outcome(event.outcome))
                    row(
                        "Duration", event.durationMs.map { String(format: "%.1f ms", $0) } ?? "—",
                        color: (event.durationMs ?? 0) >= ServiceCallLogModel.slowThresholdMs ? theme.warning : .primary)
                    row("Started", event.startedAt.formatted(date: .omitted, time: .standard), color: theme.secondaryLabel)
                }
            }
        }
        .padding(10)
    }

    private func row(_ label: String, _ value: String, color: Color? = nil) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label).font(.caption2).foregroundStyle(theme.secondaryLabel)
            Text(value).font(.visionCaption.monospaced()).foregroundStyle(color ?? theme.foreground).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Totals, error rate, slow calls and the busiest operations with their p95.
private struct ServiceCallMetricsView: View {
    let model: ServiceCallLogModel
    @Environment(\.visionTheme) private var theme

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                    stat("Total calls", String(model.totalCalls), sub: nil, warn: false)
                    stat(
                        "Error rate", model.errorRate.formatted(.percent.precision(.fractionLength(1))),
                        sub: "\(model.errorCount) errors", warn: model.errorRate > 0.05)
                }
                section("Slow calls (>1 s) — \(model.slowCalls.count)") {
                    ForEach(model.slowCalls.prefix(10)) { event in
                        HStack {
                            Text(event.key).font(.visionCaption.monospaced()).lineLimit(1).truncationMode(.middle)
                            Spacer()
                            Text(String(format: "%.2fs", (event.durationMs ?? 0) / 1000)).font(.visionCaption.monospacedDigit())
                                .foregroundStyle(theme.warning)
                        }
                    }
                }
                section("Top operations by call count") {
                    ForEach(model.topOperations.prefix(10)) { stats in
                        HStack(spacing: 8) {
                            Text(stats.key).font(.visionCaption.monospaced()).lineLimit(1).truncationMode(.middle)
                            Spacer()
                            Text("\(stats.count)×").font(.visionCaption.monospacedDigit())
                            Text("p95:\(Int(stats.p95.rounded()))ms").font(.visionCaption.monospacedDigit())
                                .foregroundStyle(stats.p95 >= ServiceCallLogModel.slowThresholdMs ? theme.warning : theme.secondaryLabel)
                            if stats.errorCount > 0 {
                                Text("\(stats.errorCount)err").font(.visionCaption.monospacedDigit()).foregroundStyle(theme.loss)
                            }
                        }
                    }
                }
                Button("Reset all metrics", role: .destructive) { model.reset() }
                    .buttonStyle(.visionOutline)
            }
            .padding(12)
        }
    }

    private func stat(_ title: String, _ value: String, sub: String?, warn: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.visionCaption).foregroundStyle(theme.secondaryLabel)
            Text(value).font(.title3.monospacedDigit().weight(.semibold))
                .foregroundStyle(warn ? theme.warning : theme.foreground)
            if let sub { Text(sub).font(.caption2).foregroundStyle(theme.secondaryLabel) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .visionCardBackground()
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.subheadline.weight(.semibold))
            content()
        }
    }
}

enum ServiceCallLogFormat {
    /// `< 1000 → "Xms"`, otherwise `"X.XXs"`.
    static func duration(_ milliseconds: Double) -> String {
        milliseconds < 1000 ? "\(Int(milliseconds.rounded()))ms" : String(format: "%.2fs", milliseconds / 1000)
    }

    /// The service without its `Backend…Service` decoration: `BackendAccountsService` → `Accounts`.
    static func service(_ event: ServiceCallEvent) -> String {
        var name = Substring(event.service)
        if name.hasPrefix("Backend") { name = name.dropFirst("Backend".count) }
        if name.hasSuffix("Service") { name = name.dropLast("Service".count) }
        return name.isEmpty ? event.service : String(name)
    }

    static func outcome(_ outcome: ServiceCallEvent.Outcome) -> String {
        switch outcome {
        case .inFlight: return "running"
        case .success: return "ok"
        case .failure(let kind): return kind
        case .cancelled: return "cancelled"
        }
    }
}
