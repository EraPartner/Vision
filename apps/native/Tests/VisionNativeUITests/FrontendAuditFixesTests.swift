import AppKit
import SwiftUI
import Testing
import VisionNativeCore

@testable import VisionNativeUI

/// Boundary checks for the 2026-12-12 Swift frontend audit fixes (findings are numbered as in
/// the audit).
@MainActor struct FrontendAuditFixesTests {
    private let english = CatalogStrings(language: .en)
    private let dutch = CatalogStrings(language: .nl)

    private struct IdleReportService: NativeReportService {
        func generate(_ request: NativeReportRequest) async throws -> NativeReportFile {
            NativeReportFile(filename: "report.pdf", pdf: Data())
        }
    }

    /// 10: in a 600-point window the report dialog gives up its preferred 660 points, so its
    /// footer (Download) stays inside the panel instead of being clipped.
    @Test func reportDialogFitsAShortWindow() {
        let model = NativeReportModel(
            service: IdleReportService(),
            callbacks: NativeReportCallbacks(
                preferences: { NativeReportPreferences() }, theme: { .object([:]) }, save: { _, _ in true },
                close: {}, notice: { _ in }))
        let available = CGSize(width: 1000, height: 600)
        let metrics = NativeShellOverlayHost.metrics(for: .report)
        let host = NSHostingView(
            rootView: VisionGlassDialog(metrics: metrics, available: available) {
                NativeReportSheet(model: model, strings: english)
            })
        host.frame = NSRect(origin: .zero, size: available)
        host.layoutSubtreeIfNeeded()
        let allowance = available.height * CGFloat(DesignTokens.Overlay.dialogMaxHeightFraction)
        #expect(host.fittingSize.height <= allowance + 1)
    }

    /// 12: two account pickers on one form say which field they are.
    @Test func pickersSpeakTheirFieldName() {
        #expect(PickerButton<EmptyView>.spokenName(field: "From account", label: "Joint", placeholder: "Pick") == "From account")
        #expect(PickerButton<EmptyView>.spokenName(field: nil, label: "Joint", placeholder: "Pick") == "Joint")
        #expect(PickerButton<EmptyView>.spokenName(field: nil, label: nil, placeholder: "Pick") == "Pick")
    }

    /// 15: a dropped typed date is spoken with the field's value.
    @Test func dateFieldSpeaksADroppedDraft() {
        #expect(VisionDateField.spokenValue(day: "01/02/2026", placeholder: "Pick a date", rejection: nil) == "01/02/2026")
        #expect(
            VisionDateField.spokenValue(day: nil, placeholder: "Pick a date", rejection: "Enter a valid date.")
                == "Pick a date. Enter a valid date.")
    }

    /// 17: Return confirms a plain action but never a destructive one by default.
    @Test func returnNeverConfirmsADestructiveActionByDefault() {
        #expect(VisionDialogAction.shortcut(role: .destructive, isDefault: nil) == nil)
        #expect(VisionDialogAction.shortcut(role: .destructive, isDefault: true) == .defaultAction)
        #expect(VisionDialogAction.shortcut(role: nil, isDefault: nil) == .defaultAction)
        #expect(VisionDialogAction.shortcut(role: nil, isDefault: false) == nil)
        #expect(VisionDialogAction.shortcut(role: .cancel, isDefault: nil) == .cancelAction)
    }

    /// 18: a keyboard-focused filter button is visible.
    @Test func focusedFilterButtonsShow() {
        #expect(LocalDataTableMetrics.showsFilterButton(hasFilter: false, hovered: false, open: false, focused: true))
        #expect(!LocalDataTableMetrics.showsFilterButton(hasFilter: false, hovered: false, open: false, focused: false))
    }

    /// 28: sort and checkbox states are spoken in the app language.
    @Test func tableStatesAreLocalized() {
        #expect(TableAccessibility.sortValue(ascending: nil, strings: english).isEmpty)
        #expect(TableAccessibility.sortValue(ascending: true, strings: english) == "Sorted ascending")
        #expect(TableAccessibility.sortValue(ascending: false, strings: dutch) == "Aflopend gesorteerd")
        #expect(TableAccessibility.checkValue(checked: true, strings: english) == "Checked")
        #expect(TableAccessibility.checkValue(checked: false, mixed: true, strings: dutch) == "Gedeeltelijk aangevinkt")
        #expect(TableAccessibility.checkValue(checked: false, strings: english) == "Not checked")
    }

    // 1, 2: losses take the loss colour; zero is neutral.
    @Test func moneyToneFollowsTheSign() {
        #expect(MoneyTone(Decimal(-1)) == .loss)
        #expect(MoneyTone(Decimal(0)) == .neutral)
        #expect(MoneyTone(Decimal(string: "0.01")!) == .gain)
    }

    // 4: series past the six palette colours are dashed, so the first and seventh differ.
    @Test func repeatedAnalysisColoursAreDashed() {
        #expect(!AnalysisSeriesStyle.isDashed(0))
        #expect(AnalysisSeriesStyle.isDashed(AnalysisSeriesStyle.paletteSize))
        #expect(AnalysisSeriesStyle.dash(0).isEmpty)
    }

    // 6: the pivot column grows to the widest amount at its smallest scale.
    @Test func pivotColumnFitsTheWidestAmount() {
        let floor = StatisticsPivotMetrics.columnFloor(amounts: ["-1.234.567,12 €"])
        #expect(floor > StatisticsPivotMetrics.minimumColumn)
        #expect(StatisticsPivotMetrics.columnFloor(amounts: ["1 €"]) == StatisticsPivotMetrics.minimumColumn)
    }

    // 16: ordinary time entry is accepted and normalised.
    @Test func appearanceTimeAcceptsOrdinaryEntry() {
        #expect(NativeSettingsAppearanceTimeField.normalized("7:30") == "07:30")
        #expect(NativeSettingsAppearanceTimeField.normalized("07:30") == "07:30")
        #expect(NativeSettingsAppearanceTimeField.normalized("7.30") == "07:30")
        #expect(NativeSettingsAppearanceTimeField.normalized("") == nil)
        #expect(NativeSettingsAppearanceTimeField.normalized("25:00") == nil)
        #expect(NativeSettingsAppearanceTimeField.normalized("7:5") == nil)
    }

    // 37: the gutter grows past its minimum for long tick labels.
    @Test func chartBuilderGutterFitsLongTicks() {
        #expect(ResearchChartBuilderGutter.width(["1,234,567,890"]) > ResearchChartBuilderGutter.minimum)
        #expect(ResearchChartBuilderGutter.width(["1"]) == ResearchChartBuilderGutter.minimum)
    }

    // 38: labels are thinned by width, and cut labels end in an ellipsis.
    @Test func analysisLabelsAreWidthAware() {
        #expect(AnalysisAxisLabels.stride(count: 4, width: 600) == 1)
        #expect(AnalysisAxisLabels.stride(count: 40, width: 360) > 1)
        let office = AnalysisAxisLabels.fit("Operating expense – office", width: 60)
        #expect(office.hasSuffix("…"))
        #expect(AnalysisAxisLabels.fit("Operating expense – office", width: 400) == "Operating expense – office")
    }

    // 42: a role carries its tracking and reaches its line height.
    @Test func textRolesApplyTrackingAndLineHeight() {
        let body = DesignTokens.Typography.body
        #expect(VisionTextRoleMetrics.tracking(body) == CGFloat(body.tracking * body.size))
        let total = VisionTextRoleMetrics.naturalLineHeight(body) + VisionTextRoleMetrics.lineSpacing(body)
        #expect(total >= CGFloat(body.lineHeight) - 0.001)
    }

    // 44: chat replies use relaxed leading and a narrower measure than the transcript.
    @Test func chatRepliesUseAProseMeasure() {
        #expect(AIChatProse.measure < 768)
        #expect(AIChatProse.lineHeight == CGFloat(DesignTokens.Typography.body.size) * 1.625)
        #expect(AIChatProse.lineSpacing > VisionTextRoleMetrics.lineSpacing(DesignTokens.Typography.body))
    }

    // 9: the sidebar zooms as far as its column keeps 200 logical points; dialogs widen.
    @Test func viewZoomReachesTheShellChrome() {
        #expect(SidebarZoom.factor(zoom: 1, columnWidth: 248) == 1)
        #expect(SidebarZoom.factor(zoom: 1.2, columnWidth: 248) == 1.2)
        #expect(SidebarZoom.factor(zoom: 3, columnWidth: 248) == CGFloat(248) / 200)
        #expect(SidebarZoom.factor(zoom: 3, columnWidth: 150) == 1)
        #expect(SidebarZoom.factor(zoom: 0.8, columnWidth: 248) == 0.8)
        let base = NativeShellOverlayHost.metrics(for: .palette)
        let zoomed = NativeShellOverlayHost.metrics(for: .palette, zoom: 2)
        #expect(zoomed.maxWidth == base.maxWidth.map { $0 * 2 })
    }

    // 9: zoomed content reports its scaled size, so a dialog grows instead of being cropped.
    @Test func zoomedContentReportsItsScaledSize() {
        let host = NSHostingView(rootView: Color.clear.frame(width: 100, height: 40).shellZoom(2))
        #expect(host.fittingSize == CGSize(width: 200, height: 80))
    }
}
