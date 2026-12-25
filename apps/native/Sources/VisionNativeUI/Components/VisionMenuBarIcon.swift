public import AppKit
import SwiftUI

/// Vision's mark as a template image, so macOS draws it in the menu bar's own colour.
public enum VisionMenuBarIcon: Sendable {
    public static var image: NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { bounds in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.addPath(VisionBrandMark().path(in: bounds.insetBy(dx: 2, dy: 2)).cgPath)
            context.setFillColor(.black)
            context.fillPath()
            return true
        }
        image.isTemplate = true
        return image
    }
}
