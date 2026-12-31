import CoreGraphics
import NotchCore
import SwiftUI
import Testing
@testable import NotchUI

private let now = 1_000_000_000

private func session(_ provider: Provider, _ status: Status, age: Int, id: String = "a", title: String = "Task", activity: String = "") -> Session {
    Session(provider: provider, sessionID: id, title: title, cwd: "/w", status: status, activity: activity, since: now - age)
}

@MainActor private func model(_ sessions: Session...) -> NotchModel {
    let model = NotchModel()
    model.now = now
    model.sessions = sessions
    return model
}

@Test func elapsedText() {
    let cases = [(-5_000, "0s"), (42_900, "42s"), (240_000, "4m"), (3_600_000, "1h"), (4_320_000, "1h 12m"), (90_000_000, "1d")]
    for (age, text) in cases { #expect(NotchModel.elapsed(since: now - age, now: now) == text) }
    #expect(NotchModel.elapsed(since: now - 4_320_000, now: now, brief: true) == "1h")
}

@MainActor @Test func earsShowTheMostUrgentStatus() {
    let m = model(session(.gemini, .working, age: 9_000), session(.codex, .needsYou, age: 2_000), session(.claude, .needsYou, age: 5_000))
    #expect(m.ears == .init(provider: .codex, status: .needsYou, count: 2, since: now - 5_000))
    m.settings.hidden = [.codex, .claude]
    #expect(m.ears == .init(provider: .gemini, status: .working, count: 1, since: now - 9_000))
    #expect(m.visibleSessions.count == 1)
}

@MainActor @Test func earsDropDoneAndIgnoreIdle() {
    #expect(model(session(.claude, .idle, age: 0)).ears == nil)
    #expect(model(session(.claude, .done, age: 7_999)).ears?.status == .done)
    #expect(model(session(.claude, .done, age: 8_000)).ears == nil)
}

@MainActor @Test func nextChange() {
    #expect(model().nextChange == nil)
    #expect(model(session(.claude, .idle, age: 500)).nextChange == nil)
    #expect(model(session(.claude, .working, age: 1_300)).nextChange == 700)
    #expect(model(session(.claude, .working, age: 90_000)).nextChange == 30_000)
    #expect(model(session(.claude, .done, age: 7_900)).nextChange == 100)
    // Two sessions show a count, which the clock does not change.
    #expect(model(session(.claude, .working, age: 0), session(.codex, .working, age: 0)).nextChange == nil)
    #expect(model(session(.claude, .done, age: 1_000), session(.codex, .done, age: 3_000)).nextChange == 5_000)
}

@MainActor @Test func summaryCountsInOrderOfUrgency() {
    let m = model(session(.gemini, .done, age: 0), session(.claude, .needsYou, age: 0), session(.codex, .needsYou, age: 0))
    #expect(m.summary == "2 need you, 1 done")
}

@MainActor @Test func windowSizes() {
    let m = model()
    #expect(m.collapsedSize == CGSize(width: 210, height: 34))
    #expect(m.expandedSize == CGSize(width: 456, height: 168))
    m.sessions = (0..<4).map { session(.claude, .working, age: 0, id: "\($0)") }
    #expect(m.collapsedSize.width == 286)
    #expect(m.expandedSize.height == 302)
    m.sessions += (4..<9).map { session(.claude, .working, age: 0, id: "\($0)") }
    #expect(m.listHeight == 215)
    m.hasNotch = false
    #expect(m.collapsedSize == CGSize(width: 82 + 24, height: 30))
}

/// The pointer opens the notch only on the shape itself, however large the window is.
@MainActor @Test func shapeSizeIsTheShapeAlone() {
    let m = model()
    #expect(m.shapeSize == CGSize(width: 185, height: 32))
    m.sessions = [session(.claude, .working, age: 0)]
    #expect(m.shapeSize == CGSize(width: 261, height: 32))
    m.isExpanded = true
    #expect(m.shapeSize.width == 400 && m.shapeSize.height == m.expandedSize.height - NotchModel.shadowRoom)
}

@MainActor @Test func onlyNewCallsForTheUserCount() {
    let m = model(session(.claude, .needsYou, age: 0))
    #expect(m.calls == 1)
    m.sessions = m.sessions
    #expect(m.calls == 1)
    m.sessions.append(session(.codex, .needsYou, age: 0))
    #expect(m.calls == 2)
}

@Test func outlineStaysInsideItsWidthAndFlares() {
    let shape = NotchShape(width: 400, height: 200, radius: 24, flare: 12, isPill: false)
    let path = shape.path(in: CGRect(x: 0, y: 0, width: 500, height: 300))
    #expect(path.boundingRect.integral == CGRect(x: 38, y: 0, width: 424, height: 200))
    #expect(path.contains(CGPoint(x: 49, y: 1)) && path.contains(CGPoint(x: 451, y: 1)))
    #expect(!path.contains(CGPoint(x: 41, y: 10)) && !path.contains(CGPoint(x: 51, y: 199)))
}

@Test func everyProviderHasALogo() {
    for provider in Provider.allCases {
        #expect(resourceBundle().url(forResource: provider.rawValue, withExtension: "svg", subdirectory: "Logos") != nil)
    }
}
