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
            MeshGradient(width: 2, height: 2, points: [[0, 0], [1, 0], [0, 1], [1, 1]],
                         colors: [Color(red: 0.62, green: 0.45, blue: 0.3), Color(red: 0.3, green: 0.3, blue: 0.5), Color(red: 0.9, green: 0.8, blue: 0.68), Color(red: 0.5, green: 0.62, blue: 0.75)])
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

    try shoot("expanded_black", four) { $0.settings.look = .black }
    try shoot("expanded_glass", four) { $0.settings.look = .glass }
    try shoot("hover", four) { $0.hovered = $0.sessions[1].id }
    try shoot("settings", four) { $0.page = .settings; $0.settings.hidden = [.gemini] }
    try shoot("settings_glass", four) { $0.page = .settings; $0.settings.look = .glass; $0.settings.hidden = [.gemini] }
    try shoot("empty", [])
    try shoot("many", (0..<8).map { session(.claude, .working, "A rather long session title that has to be cut short \($0)", "Reading", 70, id: "\($0)") })
    try shoot("collapsed_working", [four[2]], open: false)
    try shoot("collapsed_needs_you", four, open: false)
    try shoot("collapsed_none", [], open: false)

    func buds(_ link: BudsState.Link = .connected, _ set: (inout BudsState) -> Void = { _ in }) -> BudsState {
        var buds = BudsState(name: "CMF Buds 2", link: link)
        if link == .connected {
            (buds.left, buds.right, buds.box) = (.init(level: 82), .init(level: 76), .init(level: 64))
            (buds.noise, buds.preset, buds.bass) = (.transparency, .pop, .init(isOn: false, level: 3))
            (buds.lowLag, buds.inEarDetection) = (false, true)
        }
        set(&buds)
        return buds
    }
    let two = Array(four[2...])
    try shoot("buds_row_away", two) { $0.buds = buds(.away) }
    try shoot("buds_row_connecting", two) { $0.buds = buds(.connecting) }
    try shoot("buds_row_failed", two) { $0.buds = buds(.failed) }
    try shoot("buds_row_connected", two) { $0.buds = buds() }
    try shoot("buds_row_glass", two) { $0.buds = buds(); $0.settings.look = .glass; $0.hovered = "buds" }
    try shoot("buds_page", []) { $0.buds = buds(); $0.page = .buds; $0.settings.look = .black }
    try shoot("buds_page_glass", []) { $0.buds = buds(); $0.page = .buds; $0.settings.look = .glass }
    try shoot("buds_cancelling", []) {
        $0.buds = buds { $0.noise = .adaptive; $0.bass = .init(isOn: true, level: 4) }
        $0.page = .buds
    }
    try shoot("buds_cancelling_glass", []) {
        $0.buds = buds { $0.noise = .mid; $0.bass = .init(isOn: true, level: 2) }
        $0.page = .buds
        $0.settings.look = .glass
    }
    try shoot("buds_waiting", []) { $0.buds = BudsState(name: "CMF Buds 2", link: .connected); $0.page = .buds }
    try shoot("buds_unavailable", []) {
        $0.buds = BudsState(name: "CMF Buds 2", link: .connected)
        $0.page = .buds
        $0.budsAreSilent = true
    }
    try shoot("buds_low_charging", []) {
        $0.buds = buds { $0.left = .init(level: 12); $0.right = .init(level: 18, isCharging: true); $0.box = .init(level: 100, isCharging: true) }
        $0.page = .buds
    }
    try shoot("buds_page_away", []) { $0.buds = buds(.away); $0.page = .buds }
    try shoot("collapsed_buds", [], open: false) { $0.buds = buds(.connecting) }
    try shoot("collapsed_buds_pill", [], open: false) { $0.buds = buds(.connecting); $0.hasNotch = false }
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
