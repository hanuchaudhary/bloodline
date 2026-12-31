import Testing
@testable import NotchCore

struct BudsCodecTests {
    @Test func requestBytes() {
        #expect(BudsFrame.crc(Array("123456789".utf8)) == 0x4B37)
        #expect(BudsFrame(command: 0xC006, operation: 1).encoded == [0x55, 0x60, 0x01, 0x06, 0xC0, 0, 0, 1, 0x91, 0x1F])
        #expect(BudsFrame(command: 0xF00F, operation: 1, payload: [1, 5, 0]).encoded
            == [0x55, 0x60, 0x01, 0x0F, 0xF0, 3, 0, 1, 1, 5, 0, 0xFB, 0x17])
    }

    @Test func splitAndJoinedFrames() {
        let frames = [BudsFrame(command: 0x4007, operation: 3, payload: [1, 2, 0x55]), BudsFrame(command: 0x4050, operation: 4, payload: [3])]
        let stream = [0x00, 0x12] + frames[0].encoded + [0x55] + frames[1].encoded
        for size in 1...stream.count {
            var decoder = BudsFrame.Decoder()
            var got: [BudsFrame] = []
            for start in stride(from: 0, to: stream.count, by: size) {
                got += decoder.append(Array(stream[start..<min(start + size, stream.count)]))
            }
            #expect(got == frames, "pieces of \(size)")
        }
    }

    @Test func badFramesAreSkipped() {
        let good = BudsFrame(command: 0x4050, operation: 1, payload: [3])
        var corrupt = good.encoded
        corrupt[8] = 4
        let tooLong: [UInt8] = [0x55, 0x60, 0x01, 0x07, 0x40, 0x01, 0x02, 1]
        var decoder = BudsFrame.Decoder()
        #expect(decoder.append(corrupt + tooLong + good.encoded) == [good])
    }

    @Test func framesWithoutCRCAndErrors() {
        var decoder = BudsFrame.Decoder()
        #expect(decoder.append([0x55, 0, 1, 0x50, 0x40, 1, 0, 9, 3]) == [BudsFrame(command: 0x4050, operation: 9, payload: [3])])
        #expect(decoder.append([0x55, 2, 1, 0x50, 0x40, 0, 0, 9]).first?.isError == true)
    }

    @Test func battery() {
        var state = BudsState(name: "Buds")
        state.apply(.battery, [3, 2, 0x64, 3, 0xD9, 4, 50])
        #expect(state.left == .init(level: 100))
        #expect(state.right == .init(level: 89, isCharging: true))
        #expect(state.box == .init(level: 50))
        // The right bud and the case are gone, the left level is impossible.
        state.apply(.battery, [1, 2, 101])
        #expect(state.left == nil && state.right == nil)
        #expect(state.box == .init(level: 50))
        let before = state
        state.apply(.battery, [2, 2, 80])
        state.apply(.battery, [])
        #expect(state == before)
    }

    @Test(arguments: [(1, .high), (2, .mid), (3, .low), (4, .adaptive), (5, .off), (7, .transparency)] as [(UInt8, BudsState.Noise)])
    func noise(code: UInt8, noise: BudsState.Noise) {
        var state = BudsState(name: "Buds")
        state.apply(.noise, [2, 3, 0, 1, code, 0])
        #expect(state.noise == noise)
        #expect(BudsWrite(.noise(noise))?.payload == [1, code, 0])
        state.apply(.noise, [1, 6, 0])
        #expect(state.noise == noise)
    }

    @Test func otherValues() {
        var state = BudsState(name: "Buds")
        state.apply(.preset, [4, 0])
        state.apply(.bass, [1, 6])
        state.apply(.lowLag, [2, 0])
        state.apply(.inEar, [1, 1, 1])
        #expect(state.preset == .vocals && state.bass == .init(isOn: true, level: 3))
        #expect(state.lowLag == false && state.inEarDetection == true)
        let before = state
        state.apply(.preset, [9])
        state.apply(.bass, [1])
        state.apply(.lowLag, [0])
        state.apply(.inEar, [1, 1])
        #expect(state == before)
    }

    @Test func writes() {
        #expect(BudsWrite(.connect) == nil && BudsWrite(.disconnect) == nil)
        func sent(_ command: BudsCommand) -> [Int] { BudsWrite(command).map { [Int($0.command)] + $0.payload.map(Int.init) } ?? [] }
        #expect(sent(.preset(.pop)) == [0xF01D, 3, 0])
        #expect(sent(.bass(.init(isOn: true, level: 5))) == [0xF051, 1, 10])
        #expect(sent(.bass(.init(isOn: false, level: 9))) == [0xF051, 0, 10])
        #expect(sent(.lowLag(true)) == [0xF040, 1, 0])
        #expect(sent(.lowLag(false)) == [0xF040, 2, 0])
        #expect(sent(.inEarDetection(false)) == [0xF004, 1, 1, 0])
    }
}

/// Answers of real CMF Buds 2 at rest.
@Test func readsRealAnswers() {
    var state = BudsState(name: "CMF Buds 2", link: .connected)
    state.apply(.battery, [3, 2, 0x64, 3, 0x64, 4, 5])
    state.apply(.noise, [1, 5, 0, 2, 1, 0])
    state.apply(.preset, [0])
    state.apply(.bass, [1, 0x0A])
    state.apply(.lowLag, [2])
    state.apply(.inEar, [1, 1, 0])
    #expect(state.left?.level == 100 && state.right?.level == 100 && state.box?.level == 5)
    #expect(state.noise == .off && state.preset == .dirac && state.bass == .init(isOn: true, level: 5))
    #expect(state.lowLag == false && state.inEarDetection == false)
}
