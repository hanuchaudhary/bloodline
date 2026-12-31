/// What the notch knows about a pair of Nothing or CMF earbuds.
public struct BudsState: Equatable, Sendable {
    public enum Link: Equatable, Sendable {
        /// Paired with this Mac, not connected.
        case away
        case connecting
        /// Connected for audio. Controls are `nil` until the earbuds answer, and stay so if another app holds the control channel.
        case connected
        /// The last attempt from the notch failed.
        case failed
    }

    public struct Battery: Equatable, Sendable {
        /// 0 to 100.
        public var level: Int
        public var isCharging: Bool
        public init(level: Int, isCharging: Bool = false) { (self.level, self.isCharging) = (level, isCharging) }
    }

    public enum Noise: Equatable, Hashable, Sendable {
        case off, transparency, low, mid, high, adaptive
        public var isCancelling: Bool { self != .off && self != .transparency }
    }

    public enum Preset: UInt8, CaseIterable, Sendable {
        case dirac = 0, rock, electronic, pop, vocals, classical, custom
    }

    public struct Bass: Equatable, Sendable {
        public var isOn: Bool
        /// 1 to 5.
        public var level: Int
        public init(isOn: Bool, level: Int) { (self.isOn, self.level) = (isOn, level) }
    }

    public var name: String
    public var link: Link
    public var left: Battery?
    public var right: Battery?
    /// The case reports only while its lid is open or a bud is inside.
    public var box: Battery?
    public var noise: Noise?
    public var preset: Preset?
    public var bass: Bass?
    public var lowLag: Bool?
    public var inEarDetection: Bool?

    public init(name: String, link: Link = .away) { (self.name, self.link) = (name, link) }
}

/// What the user can ask of the earbuds.
public enum BudsCommand: Equatable, Sendable {
    case connect, disconnect
    case noise(BudsState.Noise)
    case preset(BudsState.Preset)
    case bass(BudsState.Bass)
    case lowLag(Bool)
    case inEarDetection(Bool)
}
