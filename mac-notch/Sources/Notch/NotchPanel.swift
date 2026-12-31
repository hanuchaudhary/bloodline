import AppKit
import SwiftUI

/// A borderless overlay that sits above the menu bar and never takes focus.
final class NotchPanel: NSPanel {
    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .popUpMenu
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        animationBehavior = .none
        appearance = NSAppearance(named: .darkAqua)
        title = "Notch"
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    /// AppKit would push the panel below the menu bar.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

/// Takes the first click, since the panel never becomes key.
final class NotchHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// The window's content: holds the view at its fixed size, centred at the top, and reports the pointer.
final class Stage: NSView {
    static let size = NSSize(width: 456, height: 640)
    /// How far the window reaches above the screen. The screen's top row lies on a window's edge otherwise, which gets no events.
    static let overhang: CGFloat = 4

    var onPointer: (NSPoint?) -> Void = { _ in }
    var host: NSView? {
        didSet {
            oldValue?.removeFromSuperview()
            if let host { addSubview(host) }
        }
    }

    override func resizeSubviews(withOldSize oldSize: NSSize) { arrange() }

    override func layout() {
        super.layout()
        arrange()
    }

    private func arrange() {
        host?.frame = NSRect(x: (bounds.width - Self.size.width) / 2, y: bounds.height - Self.overhang - Self.size.height, width: Self.size.width, height: Self.size.height)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) { onPointer(event.locationInWindow) }
    override func mouseMoved(with event: NSEvent) { onPointer(event.locationInWindow) }
    override func mouseExited(with event: NSEvent) { onPointer(nil) }
}
