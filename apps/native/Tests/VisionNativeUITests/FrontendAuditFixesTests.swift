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
}
