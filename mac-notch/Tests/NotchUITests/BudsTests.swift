import CoreGraphics
import NotchCore
import Testing
@testable import NotchUI

private func connected(_ set: (inout BudsState) -> Void = { _ in }) -> BudsState {
    var buds = BudsState(name: "Buds", link: .connected)
    set(&buds)
    return buds
}

@MainActor private func model(_ buds: BudsState?, page: NotchModel.Page = .buds) -> NotchModel {
    let model = NotchModel()
    model.buds = buds
    model.page = page
    model.isExpanded = true
    return model
}

@MainActor @Test func onlyKnownControlsShow() {
    #expect(model(connected()).budsControls.isEmpty)
    #expect(model(connected { $0.noise = .off }).budsControls == [.noise])
    #expect(model(connected { $0.noise = .adaptive; $0.lowLag = false }).budsControls == [.noise, .lowLag])
    #expect(model(connected { $0.noise = .low }).budsControls == [.noise, .strength])
    #expect(model(connected { $0.preset = .pop; $0.bass = .init(isOn: false, level: 2); $0.inEarDetection = true }).budsControls
        == [.preset, .bass, .inEar])
    #expect(model(connected { $0.right = .init(level: 50) }).budsBatteries.map(\.part) == [.right])
}

@MainActor @Test func oldValuesHideWhenAway() {
    var buds = connected { $0.noise = .high; $0.left = .init(level: 50) }
    buds.link = .away
    let m = model(buds)
    #expect(m.budsControls.isEmpty && m.budsBatteries.isEmpty && !m.budsSayNothing)
}

@MainActor @Test func silenceIsOnlyWhenNothingIsKnown() {
    #expect(model(connected()).budsSayNothing)
    #expect(!model(connected { $0.left = .init(level: 50) }).budsSayNothing)
    #expect(!model(connected { $0.lowLag = true }).budsSayNothing)
    let m = model(connected())
    m.budsAreSilent = true
    m.buds?.link = .connecting
    #expect(!m.budsAreSilent)
}

@MainActor @Test func pagesHaveTheirOwnSizes() {
    let m = model(nil, page: .agents)
    let bare = m.expandedSize.height
    m.buds = BudsState(name: "Buds")
    #expect(m.expandedSize.height == bare)

    let frame = m.band + Metrics.margin + NotchModel.shadowRoom + Metrics.bar + Metrics.battery
    m.page = .buds
    #expect(m.expandedSize.height == frame)
    m.buds = connected { $0.left = .init(level: 50); $0.noise = .off }
    #expect(m.expandedSize.height == frame + 82)
    m.buds?.noise = .mid
    #expect(m.expandedSize.height == frame + 82 + 42)
    m.buds?.lowLag = false
    #expect(m.expandedSize.height == frame + 82 + 42 + 62)
    m.buds?.inEarDetection = false
    #expect(m.expandedSize.height == frame + 82 + 42 + 62)
}

@MainActor @Test func pageResets() {
    let m = model(connected())
    m.isExpanded = false
    #expect(m.page == .agents)
    m.page = .buds
    m.isExpanded = true
    #expect(m.page == .buds)
    m.buds = nil
    #expect(m.page == .agents)
}

@MainActor @Test func cancellingRemembersItsStrength() {
    let m = model(connected { $0.noise = .low })
    m.buds?.noise = .adaptive
    m.buds?.noise = .off
    #expect(m.strength == .low)
}

@MainActor @Test func connectingBudsTakeAnEmptyEar() {
    let m = NotchModel()
    let bare = m.collapsedSize.width
    m.buds = BudsState(name: "Buds")
    #expect(m.collapsedSize.width == bare)
    m.buds?.link = .connecting
    #expect(m.showsBudsEar && m.collapsedSize.width == bare + 76)
    m.sessions = [Session(provider: .claude, sessionID: "a", title: "Task", cwd: "/w", status: .working, activity: "", since: 0)]
    #expect(!m.showsBudsEar)
}

@Test func lowestIgnoresTheCase() {
    #expect(connected { $0.left = .init(level: 40); $0.right = .init(level: 20); $0.box = .init(level: 5) }.lowest?.level == 20)
    #expect(connected { $0.box = .init(level: 5) }.lowest == nil)
    #expect(BudsState.Battery(level: 20).isLow && !BudsState.Battery(level: 21).isLow)
}
