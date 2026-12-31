import NotchCore
import SwiftUI

/// The earbuds, above the agents. It opens their page when they are connected.
struct BudsRow: View {
    let model: NotchModel
    let buds: BudsState

    var body: some View {
        if buds.link == .connected {
            Button { model.page = .buds } label: { row }
                .buttonStyle(HoverStyle(model: model, id: "buds", radius: 12))
                .accessibilityElement(children: .ignore)
                .accessibilityAddTraits(.isButton)
                .accessibilityLabel("\(buds.name), \(buds.link.name)")
                .accessibilityValue(buds.lowest.map { "Battery \($0.level)%" } ?? "")
                .accessibilityHint("Opens its controls")
                .accessibilityAction { model.page = .buds }
        } else {
            row
        }
    }

    private var row: some View {
        HStack(spacing: 10) {
            BudsGlyph(link: buds.link)
            VStack(alignment: .leading, spacing: 2) {
                Text(buds.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                Text(buds.link.name)
                    .font(.system(size: 11))
                    .contentTransition(.opacity)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            switch buds.link {
            case .connected:
                HStack(spacing: 6) {
                    if let battery = buds.lowest {
                        BatteryLevel(battery: battery).font(.system(size: 11)).transition(.opacity)
                        LevelRing(battery: battery, line: 2).frame(width: 14, height: 14).transition(.opacity)
                    }
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold))
                }
                .fixedSize()
            case .away, .failed:
                CapsuleButton(model: model, label: "Connect") { model.onBudsCommand(.connect) }.transition(.opacity)
            case .connecting:
                EmptyView()
            }
        }
        .foregroundStyle(SoftStyle(look: model.settings.look))
        .lineLimit(1)
        .padding(.horizontal, 10)
        .frame(height: Metrics.row)
        .animation(Motion.reflow, value: buds)
    }
}

/// The earbuds' symbol, inside a turning ring while they connect.
struct BudsGlyph: View {
    let link: BudsState.Link
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let connecting = link == .connecting
        Image(systemName: "earbuds")
            .font(.system(size: 16, weight: .medium))
            .foregroundStyle(.white)
            .scaleEffect(connecting ? 0.62 : 1)
            .opacity(connecting || link == .connected ? 1 : 0.55)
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

struct CapsuleButton: View {
    let model: NotchModel
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .frame(height: 26)
        }
        .buttonStyle(HoverStyle(model: model, id: label, radius: 13))
        .background(.white.opacity(0.12), in: .capsule)
        .fixedSize()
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
