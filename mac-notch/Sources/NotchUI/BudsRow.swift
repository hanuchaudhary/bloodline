import NotchCore
import SwiftUI

/// The earbuds in the list's bottom bar. It opens their page, or connects them.
struct BudsChip: View {
    let model: NotchModel
    let buds: BudsState

    var body: some View {
        let connected = buds.link == .connected
        Button { if connected { model.page = .buds } else { model.onBudsCommand(.connect) } } label: {
            HStack(spacing: 6) {
                BudsGlyph(link: buds.link).frame(width: 22, height: 22)
                if let battery = buds.lowest, connected {
                    BatteryLevel(battery: battery).transition(.opacity)
                } else {
                    Text(label).contentTransition(.opacity)
                }
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(.white)
            .padding(.leading, 7)
            .padding(.trailing, 12)
            .frame(height: 30)
            .background { Plate(isOn: false, isLit: model.hovered == "buds", shape: .capsule) }
            .contentShape(.capsule)
        }
        .buttonStyle(PressStyle())
        .disabled(buds.link == .connecting)
        .trackHover(model, "buds")
        .animation(Motion.reflow, value: buds)
        .fixedSize()
        .accessibilityLabel("\(buds.name), \(buds.link.name)")
        .accessibilityValue(buds.lowest.map { "Battery \($0.level)%" } ?? "")
        .accessibilityHint(connected ? "Opens its controls" : "Connects")
    }

    private var label: String {
        switch buds.link {
        case .away: "Connect"
        case .connecting: "Connecting…"
        case .connected: "Connected"
        case .failed: "Try again"
        }
    }
}

/// The earbuds' symbol, inside a turning ring while they connect.
struct BudsGlyph: View {
    let link: BudsState.Link
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let connecting = link == .connecting
        Image(systemName: "earbuds")
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(.white)
            .scaleEffect(connecting ? 0.7 : 1)
            .opacity(connecting || link == .connected ? 1 : 0.7)
            .frame(width: Metrics.glyph, height: Metrics.glyph)
            .overlay {
                if connecting { Ring(turns: !reduceMotion).frame(width: 22, height: 22).transition(.opacity) }
            }
            .animation(Motion.reflow, value: link)
            .accessibilityHidden(true)
    }
}

/// How full a battery is, as a ring: red when low.
struct LevelRing: View {
    let battery: BudsState.Battery
    let line: CGFloat

    var body: some View {
        ZStack {
            Circle().stroke(.white.opacity(0.18), lineWidth: line)
            Circle()
                .trim(from: 0, to: CGFloat(battery.level) / 100)
                .stroke(battery.isLow ? Color.low : .white.opacity(0.9), style: StrokeStyle(lineWidth: line, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .padding(line / 2)
        .animation(Motion.reflow, value: battery)
        .accessibilityHidden(true)
    }
}

/// A battery's number, with a bolt while it charges.
struct BatteryLevel: View {
    let battery: BudsState.Battery

    var body: some View {
        HStack(spacing: 3) {
            Text("\(battery.level)%").monospacedDigit().contentTransition(.opacity)
            if battery.isCharging {
                Image(systemName: "bolt.fill").imageScale(.small).accessibilityLabel("Charging")
            }
        }
        .foregroundStyle(battery.isLow ? AnyShapeStyle(Color.low) : AnyShapeStyle(.foreground))
    }
}

extension Color {
    static let low = Color(red: 1, green: 0.41, blue: 0.38)
}

extension BudsState.Battery {
    var isLow: Bool { level <= 20 }
}

extension BudsState {
    /// The emptier of the two earbuds, without the case.
    var lowest: Battery? { [left, right].compactMap(\.self).min { $0.level < $1.level } }
}

extension BudsState.Link {
    var name: String {
        switch self {
        case .away: "Not connected"
        case .connecting: "Connecting…"
        case .connected: "Connected"
        case .failed: "Could not connect"
        }
    }
}
