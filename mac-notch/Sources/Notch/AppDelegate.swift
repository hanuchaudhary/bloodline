import AppKit
import NotchCore
import NotchUI
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let model = NotchModel()
    private let panel = NotchPanel()
    private let store = SettingsStore()
    private var scanning: Task<Void, Never>?
    private var hover: Task<Void, Never>?
    private var shrink: Task<Void, Never>?
    private var clock: Task<Void, Never>?
    private var pointerInside = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        model.settings = store.load()
        model.now = Self.now()
        model.onSettingsChange = { [store] in store.save($0) }
        model.onOpen = { [weak self] session in
            self?.model.isExpanded = false
            Jump.to(pid: session.pid)
        }
        model.onQuit = { NSApp.terminate(nil) }

        let host = NotchHostingView(rootView: NotchView(model: model))
        host.sizingOptions = []
        host.onPointer = { [weak self] in self?.pointer(at: $0) }
        panel.contentView = host
        readScreen()
        panel.orderFrontRegardless()

        NotificationCenter.default.addObserver(self, selector: #selector(readScreen),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
        followLayout()
        let scanner = Scanner(adapters: [ClaudeAdapter(), CodexAdapter(), OpenCodeAdapter(), CopilotAdapter(), GeminiAdapter()])
        scanning = Task { [weak self] in
            for await sessions in scanner.snapshots() {
                guard let self else { return }
                model.now = Self.now()
                model.sessions = sessions
            }
        }
    }

    private static func now() -> Int { Int(Date.now.timeIntervalSince1970 * 1000) }

    // MARK: Pointer

    private func pointer(at point: NSPoint?) {
        // The open window is larger than its shape, to leave room for the shadow.
        let inside = point.map { shapeRect.contains($0) } ?? false
        guard inside != pointerInside else { return }
        pointerInside = inside
        hover?.cancel()
        guard inside != model.isExpanded else { return }
        hover = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(inside ? 80 : 300))
            guard !Task.isCancelled, let self else { return }
            // The window grows first, so the opening shape is never clipped.
            if inside { place(model.expandedSize) }
            model.isExpanded = inside
        }
    }

    private var shapeRect: NSRect {
        let bounds = NSRect(origin: .zero, size: panel.frame.size)
        guard model.isExpanded else { return bounds }
        let room = NotchModel.shadowRoom
        return NSRect(x: room, y: room, width: bounds.width - 2 * room, height: bounds.height - room)
    }

    // MARK: Layout

    /// Runs `layout` now and after every change to what it reads.
    private func followLayout() {
        withObservationTracking {
            _ = model.now
            layout()
        } onChange: { [weak self] in
            Task { @MainActor in self?.followLayout() }
        }
    }

    /// Grows the window at once, and shrinks it when the closing animation is over.
    private func layout() {
        let want = model.isExpanded ? model.expandedSize : model.collapsedSize
        let have = panel.frame.size
        place(CGSize(width: max(want.width, have.width), height: max(want.height, have.height)))
        shrink?.cancel()
        if want.width < have.width || want.height < have.height {
            shrink = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(650))
                if !Task.isCancelled { self?.place(want) }
            }
        }
        // Open, times count seconds. Closed, wake only when something on screen changes.
        clock?.cancel()
        guard let wait = model.isExpanded ? 1000 : model.nextChange else { return }
        clock = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(wait), tolerance: .milliseconds(wait / 20))
            guard !Task.isCancelled, let self else { return }
            model.now = Self.now()
            // In case an exit event never came.
            if pointerInside, !panel.frame.contains(NSEvent.mouseLocation) { pointer(at: nil) }
        }
    }

    private func place(_ size: CGSize) {
        guard let frame = screen?.frame else { return }
        let rect = NSRect(x: (frame.midX - size.width / 2).rounded(), y: frame.maxY - size.height, width: size.width, height: size.height)
        if panel.frame != rect { panel.setFrame(rect, display: true) }
    }

    /// The built-in notched screen when there is one, else the one with the menu bar.
    private var screen: NSScreen? {
        NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.screens.first
    }

    @objc private func readScreen() {
        guard let screen else { return }
        model.hasNotch = screen.safeAreaInsets.top > 0
        if let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            model.notchSize = CGSize(width: screen.frame.width - left.width - right.width, height: screen.safeAreaInsets.top)
        }
        place(model.isExpanded ? model.expandedSize : model.collapsedSize)
    }
}
