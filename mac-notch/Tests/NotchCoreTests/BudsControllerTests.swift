import Testing
@testable import NotchCore

/// Earbuds whose events the test sends, and a clock that the test moves.
@MainActor private final class Rig: BudsDevice {
    var onEvent: (BudsEvent) -> Void = { _ in }
    var commands: [UInt16] = []
    var opens = 0, connects = 0, disconnects = 0
    var states: [BudsState?] = []
    var news = 0

    private var now = Duration.zero
    private var timers: [(due: Duration, action: @MainActor () -> Void)] = []
    private(set) var controller: BudsController!

    init(_ first: BudsEvent) {
        controller = BudsController(device: self) { [unowned self] in timers.append((now + $0, $1)) }
        controller.onChange = { [unowned self] in states.append($0) }
        controller.onConnect = { [unowned self] in news += 1 }
        controller.start()
        onEvent(first)
    }

    var state: BudsState? { states.last ?? nil }

    func start() {}
    func connect() { connects += 1 }
    func disconnect() { disconnects += 1 }
    func openChannel() { opens += 1 }
    func closeChannel() {}
    func write(_ bytes: [UInt8]) { commands.append(UInt16(bytes[3]) | UInt16(bytes[4]) << 8) }

    func pass(_ time: Duration) {
        let end = now + time
        while let next = timers.indices.filter({ timers[$0].due <= end }).min(by: { timers[$0].due < timers[$1].due }) {
            let timer = timers.remove(at: next)
            now = timer.due
            timer.action()
        }
        now = end
    }

    func answer(_ command: UInt16, _ payload: [UInt8], isError: Bool = false) {
        var bytes = BudsFrame(command: command, operation: 1, payload: payload).encoded.dropLast(2)
        bytes[1] = isError ? 1 : 0
        onEvent(.received(Array(bytes)))
    }

    /// Connected, with every query answered.
    static func ready() -> Rig {
        let rig = Rig(.found(name: "CMF Buds 2", isConnected: true))
        rig.onEvent(.channelOpened)
        rig.answer(0x4006, [])
        rig.answer(0x4007, [2, 2, 80, 3, 70])
        rig.answer(0x401E, [1, 5, 0])
        rig.answer(0x4050, [3])
        rig.answer(0x404E, [0, 4])
        rig.answer(0x4041, [2])
        rig.answer(0x400E, [1, 1, 1])
        rig.commands = []
        return rig
    }
}

@MainActor struct BudsControllerTests {
    @Test func nothingPaired() {
        let rig = Rig(.missing)
        #expect(rig.states == [nil])
        rig.controller.send(.connect)
        #expect(rig.connects == 0)
    }

    @Test func onlyNewConnectionsAreNews() {
        let old = Rig(.found(name: "Buds", isConnected: true))
        // The system also reports connections that existed before.
        old.onEvent(.connected(name: "Buds"))
        #expect(old.news == 0 && old.state?.link == .connected && old.opens == 1)
        old.onEvent(.disconnected)
        #expect(old.state == BudsState(name: "Buds"))
        old.onEvent(.connected(name: "Buds"))
        old.onEvent(.connected(name: "Buds"))
        #expect(old.news == 1)
    }

    @Test func queriesAfterDeviceInfoAndNeverWrites() {
        let rig = Rig(.found(name: "Buds", isConnected: true))
        rig.onEvent(.channelOpened)
        #expect(rig.commands == [0xC006])
        rig.answer(0x4006, [])
        rig.pass(.seconds(1))
        #expect(rig.commands == [0xC006] + BudsQuery.allCases.map(\.rawValue))
        rig.pass(.seconds(30))
        // Two resends each, then silence.
        #expect(rig.commands.count == 1 + 3 * BudsQuery.allCases.count)
        #expect(rig.commands.allSatisfy { $0 >> 12 == 0xC })
        #expect(rig.state == BudsState(name: "Buds", link: .connected))
    }

    @Test func queriesWithoutDeviceInfoAnswer() {
        let rig = Rig(.found(name: "Buds", isConnected: true))
        rig.onEvent(.channelOpened)
        rig.pass(.seconds(1))
        #expect(rig.commands.count == 7)
    }

    @Test func answersAndEvents() {
        let rig = Rig.ready()
        #expect(rig.state?.left?.level == 80 && rig.state?.noise == .off && rig.state?.preset == .pop)
        #expect(rig.state?.bass == .init(isOn: false, level: 2) && rig.state?.lowLag == false && rig.state?.inEarDetection == true)
        rig.answer(0xE001, [1, 2, 60])
        rig.answer(0xE003, [1, 7, 0])
        #expect(rig.state?.left?.level == 60 && rig.state?.right == nil && rig.state?.noise == .transparency)
        rig.pass(.seconds(100))
        #expect(rig.commands.isEmpty)
    }

    @Test func changeShowsAtOnceThenReadsBack() {
        let rig = Rig.ready()
        rig.controller.send(.noise(.high))
        #expect(rig.state?.noise == .high && rig.commands == [0xF00F])
        // Late news of the old value does not flicker.
        rig.answer(0xE003, [1, 5, 0])
        #expect(rig.state?.noise == .high)
        rig.pass(.milliseconds(300))
        #expect(rig.commands == [0xF00F, 0xC01E])
        rig.answer(0x401E, [1, 4, 0])
        #expect(rig.state?.noise == .adaptive)
    }

    @Test func quickChangesKeepTheLast() {
        let rig = Rig.ready()
        rig.controller.send(.noise(.high))
        rig.pass(.milliseconds(300))
        rig.controller.send(.noise(.low))
        rig.answer(0x401E, [1, 1, 0])
        #expect(rig.state?.noise == .low)
        rig.pass(.milliseconds(300))
        rig.answer(0x401E, [1, 3, 0])
        #expect(rig.state?.noise == .low)
        rig.pass(.seconds(10))
        #expect(rig.commands == [0xF00F, 0xC01E, 0xF00F, 0xC01E])
    }

    @Test func unconfirmedChangeIsTakenBack() {
        let rig = Rig.ready()
        rig.controller.send(.lowLag(true))
        rig.pass(.seconds(7))
        #expect(rig.state?.lowLag == false)
        #expect(rig.commands == [0xF040, 0xC041, 0xC041, 0xC041])
        rig.controller.send(.preset(.rock))
        rig.pass(.milliseconds(300))
        rig.answer(0x4050, [], isError: true)
        #expect(rig.state?.preset == .pop)
    }

    @Test func channelRetriesThenGivesUp() {
        let rig = Rig(.found(name: "Buds", isConnected: true))
        for _ in 0..<10 {
            rig.onEvent(.channelClosed)
            rig.pass(.seconds(4))
        }
        #expect(rig.opens == 5)
        rig.onEvent(.disconnected)
        rig.onEvent(.connected(name: "Buds"))
        #expect(rig.opens == 6)
    }

    @Test func silentChannelIsRetried() {
        let rig = Rig(.found(name: "Buds", isConnected: true))
        rig.pass(.seconds(60))
        #expect(rig.opens == 5)
    }

    @Test func lostChannelClearsValues() {
        let rig = Rig.ready()
        rig.onEvent(.channelClosed)
        #expect(rig.state == BudsState(name: "CMF Buds 2", link: .connected))
        rig.controller.send(.noise(.high))
        #expect(rig.commands.isEmpty)
        rig.pass(.seconds(1))
        #expect(rig.opens == 2)
    }

    @Test func disconnectClearsValues() {
        let rig = Rig.ready()
        rig.controller.send(.disconnect)
        #expect(rig.disconnects == 1)
        rig.onEvent(.disconnected)
        #expect(rig.state == BudsState(name: "CMF Buds 2"))
        rig.pass(.seconds(60))
        #expect(rig.opens == 1 && rig.commands.isEmpty)
    }

    @Test func connectFailsAndRecovers() {
        let rig = Rig(.found(name: "Buds", isConnected: false))
        rig.controller.send(.connect)
        rig.controller.send(.connect)
        #expect(rig.connects == 1 && rig.state?.link == .connecting)
        rig.onEvent(.connectFailed)
        #expect(rig.state?.link == .failed)
        rig.controller.send(.connect)
        rig.pass(.seconds(20))
        #expect(rig.connects == 2 && rig.state?.link == .failed)
        rig.onEvent(.connected(name: "Buds"))
        #expect(rig.news == 1 && rig.state?.link == .connected)
    }
}
