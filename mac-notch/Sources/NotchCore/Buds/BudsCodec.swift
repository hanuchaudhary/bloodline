/// The values the earbuds can be asked for. The raw value is the request's command.
enum BudsQuery: UInt16, CaseIterable, Sendable {
    case battery = 0xC007, noise = 0xC01E, preset = 0xC050, bass = 0xC04E, lowLag = 0xC041, inEar = 0xC00E

    /// Asked first: the earbuds identify themselves before answering anything else.
    static let deviceInfo: UInt16 = 0xC006
    static let deviceInfoAnswer: UInt16 = 0x4006

    var answer: UInt16 { rawValue & 0x0FFF | 0x4000 }

    /// Sent by the earbuds unasked.
    var event: UInt16? {
        switch self {
        case .battery: 0xE001
        case .noise: 0xE003
        default: nil
        }
    }

    func copy(from source: BudsState, to state: inout BudsState) {
        switch self {
        case .battery: (state.left, state.right, state.box) = (source.left, source.right, source.box)
        case .noise: state.noise = source.noise
        case .preset: state.preset = source.preset
        case .bass: state.bass = source.bass
        case .lowLag: state.lowLag = source.lowLag
        case .inEar: state.inEarDetection = source.inEarDetection
        }
    }
}

extension BudsState.Noise {
    static let codes: [UInt8: Self] = [1: .high, 2: .mid, 3: .low, 4: .adaptive, 5: .off, 7: .transparency]

    var code: UInt8 {
        switch self {
        case .high: 1
        case .mid: 2
        case .low: 3
        case .adaptive: 4
        case .off: 5
        case .transparency: 7
        }
    }
}

/// A change to one value: what to send, and what to read afterwards.
struct BudsWrite: Equatable, Sendable {
    var command: UInt16
    var payload: [UInt8]
    var query: BudsQuery

    /// `nil` for commands that concern the connection.
    init?(_ command: BudsCommand) {
        switch command {
        case .connect, .disconnect: return nil
        case .noise(let noise): (self.command, payload, query) = (0xF00F, [1, noise.code, 0], .noise)
        case .preset(let preset): (self.command, payload, query) = (0xF01D, [preset.rawValue, 0], .preset)
        case .bass(let bass):
            (self.command, payload, query) = (0xF051, [bass.isOn ? 1 : 0, UInt8(min(max(bass.level, 1), 5) * 2)], .bass)
        case .lowLag(let isOn): (self.command, payload, query) = (0xF040, [isOn ? 1 : 2, 0], .lowLag)
        case .inEarDetection(let isOn): (self.command, payload, query) = (0xF004, [1, 1, isOn ? 1 : 0], .inEar)
        }
    }
}

extension BudsState {
    /// Applies the payload of an answer or event. An unreadable one changes nothing.
    mutating func apply(_ query: BudsQuery, _ payload: [UInt8]) {
        switch query {
        case .battery:
            guard let count = payload.first.map(Int.init), payload.count >= 1 + count * 2 else { return }
            (left, right) = (nil, nil)
            for index in 0..<count {
                let value = payload[2 + index * 2]
                let battery = Battery(level: Int(value & 0x7F), isCharging: value & 0x80 != 0)
                guard battery.level <= 100 else { continue }
                switch payload[1 + index * 2] {
                case 2: left = battery
                case 3: right = battery
                case 4: box = battery
                default: break
                }
            }
        case .noise:
            for index in stride(from: 0, to: payload.count - 1, by: 3) where payload[index] == 1 {
                if let mode = Noise.codes[payload[index + 1]] { noise = mode }
            }
        case .preset:
            if let value = payload.first.flatMap(Preset.init) { preset = value }
        case .bass:
            guard payload.count >= 2, payload[0] <= 1 else { return }
            bass = Bass(isOn: payload[0] == 1, level: min(max(Int(payload[1]) / 2, 1), 5))
        case .lowLag:
            if let value = payload.first, value == 1 || value == 2 { lowLag = value == 1 }
        case .inEar:
            if payload.count >= 3 { inEarDetection = payload[2] == 1 }
        }
    }

    /// Shows a requested change before the earbuds confirm it.
    mutating func apply(_ command: BudsCommand) {
        switch command {
        case .connect, .disconnect: break
        case .noise(let value): noise = value
        case .preset(let value): preset = value
        case .bass(let value): bass = value
        case .lowLag(let value): lowLag = value
        case .inEarDetection(let value): inEarDetection = value
        }
    }
}
