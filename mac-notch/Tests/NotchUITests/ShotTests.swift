import AppKit
import NotchCore
import SwiftUI
import Testing
@testable import NotchUI

/// Review images: `NOTCH_SHOTS=<folder> swift test --filter shots`. The windows sit outside every screen.
@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["NOTCH_SHOTS"] != nil))
func shots() throws {
    let folder = URL(filePath: ProcessInfo.processInfo.environment["NOTCH_SHOTS"]!)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    NSApplication.shared.setActivationPolicy(.prohibited)

    let now = 1_000_000_000
    func session(_ p: Provider, _ s: Status, _ title: String, _ activity: String, _ age: Int, id: String = "a") -> Session {
        Session(provider: p, sessionID: id, title: title, cwd: "/w", status: s, activity: activity, since: now - age * 1000)
    }
    let four = [
        session(.codex, .needsYou, "Fix login redirect", "Approve: npm install", 38),
        session(.opencode, .failed, "Migrate database schema", "Rate limit reached", 4320),
        session(.claude, .working, "Add dark mode to settings", "Running tests", 250),
        session(.gemini, .done, "Write release notes", "", 725),
    ]
    func shoot(_ name: String, _ sessions: [Session], open: Bool = true, set: (NotchModel) -> Void = { _ in }) throws {
        let model = NotchModel()
        model.now = now
        model.sessions = sessions
        model.isExpanded = open
        set(model)
        let size = open ? model.expandedSize : CGSize(width: 360, height: 64)
        let view = ZStack(alignment: .top) {
            LinearGradient(colors: [Color(white: 0.46), Color(white: 0.56)], startPoint: .top, endPoint: .bottom)
            NotchView(model: model)
            if model.hasNotch {
                UnevenRoundedRectangle(bottomLeadingRadius: 9, bottomTrailingRadius: 9, style: .continuous)
                    .fill(Color(white: 0.11)).frame(width: 185, height: 32)
            }
        }
        let host = NSHostingView(rootView: view)
        let window = NSWindow(contentRect: CGRect(origin: CGPoint(x: -20_000, y: -20_000), size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderFrontRegardless()
        RunLoop.main.run(until: .now + 1)
        try #require(capture(window)).write(to: folder.appending(path: "\(name).png"))
        window.close()
    }

    try shoot("expanded_black", four)
    try shoot("expanded_glass", four) { $0.settings.look = .glass }
    try shoot("hover", four) { $0.hovered = $0.sessions[1].id }
    try shoot("settings", four) { $0.showsSettings = true; $0.settings.hidden = [.gemini] }
    try shoot("settings_glass", four) { $0.showsSettings = true; $0.settings.look = .glass; $0.settings.hidden = [.gemini] }
    try shoot("empty", [])
    try shoot("many", (0..<8).map { session(.claude, .working, "A rather long session title that has to be cut short \($0)", "Reading", 70, id: "\($0)") })
    try shoot("collapsed_working", [four[2]], open: false)
    try shoot("collapsed_needs_you", four, open: false)
    try shoot("collapsed_none", [], open: false)
    try shoot("pill", [four[2]], open: false) { $0.hasNotch = false }
}

/// The window as the window server draws it, so with its glass, controls and layers.
@MainActor private func capture(_ window: NSWindow) -> Data? {
    typealias Create = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
    guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") else { return nil }
    let options = CGWindowListOption.optionIncludingWindow.rawValue
    let image = unsafeBitCast(symbol, to: Create.self)(.null, options, UInt32(window.windowNumber), CGWindowImageOption.boundsIgnoreFraming.rawValue)
    return image.flatMap { NSBitmapImageRep(cgImage: $0.takeRetainedValue()).representation(using: .png, properties: [:]) }
}
