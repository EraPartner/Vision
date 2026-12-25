import AppKit
import SwiftUI
import UniformTypeIdentifiers
import VisionNativeCore

/// A planned payment as a calendar event: dragged onto Calendar, the Finder or a mail, or opened
/// from the payment's menu.
nonisolated struct PaymentCalendarDrag: Transferable, Sendable {
    let payment: PlannedPayment

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: UTType("com.apple.ical.ics") ?? .calendarEvent) { drag in
            SentTransferredFile(try drag.file())
        }
    }

    private func file() throws -> URL {
        guard let event = PaymentCalendarFile(payment, now: Date()) else { throw CocoaError(.fileNoSuchFile) }
        return try HandedOutFiles.write(Data(event.text.utf8), name: event.name)
    }

    /// Hands the event to the Mac's calendar app, which asks for the calendar to put it in.
    @MainActor func openInCalendar() -> Bool {
        guard let file = try? file() else { return false }
        return NSWorkspace.shared.open(file)
    }
}

extension View {
    /// Drags a payment as a calendar event. A paid one has none and stays put.
    @ViewBuilder func paymentCalendarDrag(_ payment: PlannedPayment) -> some View {
        if PaymentCalendarFile.isAvailable(payment) {
            draggable(PaymentCalendarDrag(payment: payment))
        } else {
            self
        }
    }
}
