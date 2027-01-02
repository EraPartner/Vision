import AppKit
import SwiftUI

/// An AppKit view that is as large as the room it is offered, such as the surface behind a card.
/// SwiftUI otherwise has Auto Layout measure it for each new size.
protocol VisionBackdropView: NSViewRepresentable {}

extension VisionBackdropView {
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSViewType, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions(by: .zero)
    }
}
