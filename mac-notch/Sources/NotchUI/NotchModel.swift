import NotchCore
import struct NotchCore.Settings
import Observation
import SwiftUI

/// What the notch shows, and the window sizes it needs.
@MainActor @Observable public final class NotchModel {
    public var sessions: [Session] = [] {
        didSet {
            let before = Set(oldValue.filter { $0.status == .needsYou }.map(\.id))
            if visibleSessions.contains(where: { $0.status == .needsYou && !before.contains($0.id) }) { calls += 1 }
        }
    }
    public var settings = Settings()
    public var isExpanded = false {
        didSet {
            if !isExpanded { page = .agents }
        }
    }

    public enum Page { case agents, settings, buds }

    /// What the open panel shows. Closing it goes back to the agents.
    public var page = Page.agents {
        didSet { hovered = nil }
    }
    /// The paired earbuds, or `nil` when there are none.
    public var buds: BudsState? {
        didSet { budsChanged(from: oldValue) }
    }
    /// Unix milliseconds.
    public var now = 0
    public var notchSize = CGSize(width: 185, height: 32)
    public var hasNotch = true

    @ObservationIgnored public var onOpen: (Session) -> Void = { _ in }
    @ObservationIgnored public var onSettingsChange: (Settings) -> Void = { _ in }
    @ObservationIgnored public var onQuit: () -> Void = {}
    @ObservationIgnored public var onBudsCommand: (BudsCommand) -> Void = { _ in }

    /// The control under the pointer.
    var hovered: String?
    /// Goes up when another session starts to need the user.
    private(set) var calls = 0
    /// The earbuds are connected but told nothing in time.
    var budsAreSilent = false
    /// The strength that noise cancelling returns to.
    @ObservationIgnored var strength = BudsState.Noise.high
    @ObservationIgnored private var budsTimeout: Task<Void, Never>?

    public init() {}

    public var visibleSessions: [Session] { sessions.filter { !settings.hidden.contains($0.provider) } }

    private func budsChanged(from old: BudsState?) {
        if buds == nil, page == .buds { page = .agents }
        if let noise = buds?.noise, noise.isCancelling, noise != .adaptive { strength = noise }
        guard buds?.link != old?.link else { return }
        budsTimeout?.cancel()
        budsAreSilent = false
        guard buds?.link == .connected else { return }
        budsTimeout = Task { [weak self] in
            try? await Task.sleep(for: Self.budsPatience)
            if !Task.isCancelled { self?.budsAreSilent = true }
        }
    }

    /// A little longer than the app keeps trying to reach the earbuds' controls.
    private static let budsPatience = Duration.seconds(12)

    // MARK: Closed notch

    /// The earbuds take the left ear only when no agent needs it.
    var showsBudsEar: Bool { ears == nil && buds?.link == .connecting }

    /// The most urgent status, the first session's provider with it, how many share it, and since when.
    public struct Ears: Equatable, Sendable {
        public var provider: Provider
        public var status: Status
        public var count: Int
        public var since: Int
    }

    /// How long a finished session keeps the ears open.
    static let doneHold = 8_000

    /// `nil` when nothing is worth showing beside the notch.
    public var ears: Ears? {
        let live = visibleSessions.filter {
            $0.status != .idle && !($0.status == .done && now >= $0.since + Self.doneHold)
        }
        guard let top = live.min(by: { $0.status < $1.status }) else { return nil }
        let same = live.filter { $0.status == top.status }
        return Ears(provider: top.provider, status: top.status, count: same.count, since: same.map(\.since).min()!)
    }

    /// Milliseconds until the closed notch next looks different, or `nil` if only new sessions can change it.
    public var nextChange: Int? {
        guard let ears else { return nil }
        var waits: [Int] = []
        if ears.count == 1 {
            let age = max(0, now - ears.since)
            let unit = age < 60_000 ? 1_000 : age < 3_600_000 ? 60_000 : age < 86_400_000 ? 3_600_000 : 86_400_000
            waits.append(unit - age % unit)
        }
        if ears.status == .done {
            waits += visibleSessions.filter { $0.status == .done }.map { $0.since + Self.doneHold - now }.filter { $0 > 0 }
        }
        return waits.min()
    }

    // MARK: Text

    /// Such as `42s`, `4m` or `1h 12m`; `brief` drops the smaller unit.
    public nonisolated static func elapsed(since: Int, now: Int, brief: Bool = false) -> String {
        let seconds = max(0, now - since) / 1000
        let (minutes, hours) = (seconds / 60, seconds / 3600)
        if minutes < 1 { return "\(seconds)s" }
        if hours < 1 { return "\(minutes)m" }
        if hours >= 24 { return "\(hours / 24)d" }
        return brief || minutes % 60 == 0 ? "\(hours)h" : "\(hours)h \(minutes % 60)m"
    }

    /// Such as `1 needs you, 2 working`.
    public var summary: String {
        Dictionary(grouping: visibleSessions, by: \.status).sorted { $0.key < $1.key }.map { status, group in
            let n = group.count
            return status == .needsYou ? (n == 1 ? "1 needs you" : "\(n) need you") : "\(n) \(status.name.lowercased())"
        }.joined(separator: ", ")
    }

    // MARK: Sizes

    /// Space `expandedSize` adds at the left, right and bottom, for the spring's overshoot and the shadow.
    public static let shadowRoom: CGFloat = 28

    /// The window that holds the closed shape.
    public var collapsedSize: CGSize {
        let rest = outline(expanded: false)
        // Even, so that its middle falls on the screen's in every state.
        return CGSize(width: ((rest.width + 24) / 2).rounded(.up) * 2, height: rest.top + rest.height + 2)
    }

    /// The window that holds the open shape.
    public var expandedSize: CGSize {
        let open = outline(expanded: true)
        return CGSize(width: open.width + 2 * Self.shadowRoom, height: open.top + open.height + Self.shadowRoom)
    }

    /// Height kept clear at the top of the open panel.
    var band: CGFloat { hasNotch ? notchSize.height + 4 : Metrics.margin }

    var cameraGap: CGFloat { hasNotch ? notchSize.width : Metrics.pillGap }

    var restHeight: CGFloat { hasNotch ? notchSize.height : Metrics.pill.height }

    var listHeight: CGFloat {
        let count = visibleSessions.count
        guard count > 0 else { return Metrics.empty }
        let shown = CGFloat(min(count, Metrics.maxRows))
        let height = shown * Metrics.row + (shown - 1) * Metrics.rowGap
        // Half of the last row shows when more follow, so it is clear that the list scrolls.
        return count > Metrics.maxRows ? height - Metrics.row / 2 : height
    }

    private var panelHeight: CGFloat {
        let height = switch page {
        case .agents: listHeight + Metrics.bar
        case .settings: Metrics.bar + Metrics.orb + Metrics.tile + 2 * Metrics.gap
        case .buds: budsHeight
        }
        return band + height + (page == .agents ? 4 : Metrics.margin)
    }

    /// The closed or open shape itself, without the room around it, from the window's top edge.
    public var shapeSize: CGSize {
        let shape = outline
        return CGSize(width: shape.width, height: shape.top + shape.height)
    }

    var outline: NotchShape { outline(expanded: isExpanded) }

    var openOutline: NotchShape { outline(expanded: true) }

    private func outline(expanded: Bool) -> NotchShape {
        if expanded {
            return NotchShape(width: Metrics.panelWidth, height: panelHeight, radius: Metrics.radius, flare: hasNotch ? 12 : 0, isPill: !hasNotch)
        }
        let hasEars = ears != nil || showsBudsEar
        let bare = hasNotch ? notchSize.width : Metrics.pill.width
        return NotchShape(
            width: hasEars ? cameraGap + 2 * Metrics.ear : bare, height: restHeight,
            radius: hasNotch ? 10 : Metrics.pill.height / 2, flare: hasNotch && hasEars ? 6 : 0, isPill: !hasNotch)
    }
}
