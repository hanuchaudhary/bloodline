import NotchCore
import SwiftUI

/// The earbuds' batteries and controls, as in Control Center.
struct BudsPage: View {
    let model: NotchModel
    let buds: BudsState

    var body: some View {
        let controls = model.budsControls
        VStack(spacing: 0) {
            PageBar(model: model, action: linkAction) {
                Text(buds.name).font(.system(size: 14, weight: .medium)).lineLimit(1).frame(height: 30).accessibilityAddTraits(.isHeader)
            }
            if buds.link != .connected || model.budsSayNothing {
                Text(message)
                    .font(.system(size: 12))
                    .foregroundStyle(SoftStyle(look: model.settings.look))
                    .multilineTextAlignment(.center)
                    .contentTransition(.opacity)
                    .frame(maxWidth: .infinity)
                    .frame(height: Metrics.battery)
            } else if !model.budsBatteries.isEmpty {
                HStack(spacing: 0) {
                    ForEach(model.budsBatteries, id: \.part) { BatteryCell(part: $0.part, battery: $0.battery) }
                }
                .frame(height: Metrics.battery)
                .transition(.opacity)
            }
            if controls.contains(.noise) {
                HStack(spacing: 0) {
                    noise("Off", "person.fill", isOn: buds.noise == .off) { .off }
                    noise("Transparency", "person.and.background.dotted", isOn: buds.noise == .transparency) { .transparency }
                    noise("Adaptive", "sparkles", isOn: buds.noise == .adaptive) { .adaptive }
                    noise("Noise cancelling", "person.and.background.striped.horizontal", isOn: model.cancelsAtAStrength) { model.strength }
                }
                .padding(.top, Metrics.gap)
                .transition(.opacity)
            }
            if controls.contains(.strength) {
                StrengthBar(model: model, strength: buds.noise ?? .high) { choose(\.noise, $0, BudsCommand.noise) }
                    .padding(.top, Metrics.gap)
                    .transition(.opacity)
            }
            let tiles = controls.filter(\.isTile)
            if !tiles.isEmpty {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Metrics.gap), count: tiles.count > 1 ? 2 : 1), spacing: Metrics.gap) {
                    ForEach(tiles, id: \.self) { tile($0) }
                }
                .padding(.top, Metrics.gap)
                .transition(.opacity)
            }
        }
        .foregroundStyle(.white)
        .animation(Motion.reflow, value: buds)
        .animation(Motion.reflow, value: model.budsAreSilent)
    }

    private var message: String {
        if buds.link != .connected { return buds.link.name }
        return model.budsAreSilent ? "Controls unavailable.\nClose other apps that use these earbuds." : "Reading battery and controls…"
    }

    private var linkAction: (symbol: String, label: String, run: () -> Void)? {
        switch buds.link {
        case .connected: ("power", "Disconnect", { model.onBudsCommand(.disconnect) })
        case .away, .failed: ("arrow.clockwise", "Connect", { model.onBudsCommand(.connect) })
        case .connecting: nil
        }
    }

    private func noise(_ name: String, _ symbol: String, isOn: Bool, _ mode: @escaping () -> BudsState.Noise) -> some View {
        Orb(model: model, name: name, isOn: isOn) { if !isOn { choose(\.noise, mode(), BudsCommand.noise) } } icon: { Image(systemName: symbol) }
    }

    @ViewBuilder private func tile(_ control: BudsControl) -> some View {
        switch control {
        case .preset:
            Menu {
                Picker("Sound", selection: Binding { buds.preset ?? .custom } set: { choose(\.preset, $0, BudsCommand.preset) }) {
                    ForEach(BudsState.Preset.allCases, id: \.self) { Label($0.name, systemImage: $0.symbol).tag($0) }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } label: {
                Tile(model: model, symbol: buds.preset?.symbol ?? "music.note", title: "Sound", value: buds.preset?.name ?? "", isOn: false) {
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 10, weight: .semibold)).foregroundStyle(SoftStyle(look: model.settings.look))
                }
            }
            .menuStyle(.button)
            .menuIndicator(.hidden)
            .buttonStyle(PressStyle())
        case .bass:
            let bass = buds.bass ?? .init(isOn: false, level: 1)
            Button { choose(\.bass, .init(isOn: !bass.isOn, level: bass.level), BudsCommand.bass) } label: {
                Tile(model: model, symbol: "speaker.wave.3.fill", title: "Bass", value: bass.isOn ? "Level \(bass.level)" : "Off", isOn: bass.isOn) {
                    LevelBars(level: bass.isOn ? bass.level : 0) { choose(\.bass, .init(isOn: true, level: $0), BudsCommand.bass) }
                }
            }
            .buttonStyle(PressStyle())
        case .lowLag:
            toggle("Low lag", "gamecontroller.fill", buds.lowLag == true) { choose(\.lowLag, $0, BudsCommand.lowLag) }
        case .inEar:
            toggle("In-ear", "ear.fill", buds.inEarDetection == true) { choose(\.inEarDetection, $0, BudsCommand.inEarDetection) }
        case .noise, .strength:
            EmptyView()
        }
    }

    private func toggle(_ title: String, _ symbol: String, _ isOn: Bool, _ set: @escaping (Bool) -> Void) -> some View {
        Button { set(!isOn) } label: {
            Tile(model: model, symbol: symbol, title: title, value: isOn ? "On" : "Off", isOn: isOn) {}
        }
        .buttonStyle(PressStyle())
        .accessibilityAddTraits(.isToggle)
    }

    /// Shows a choice at once and sends it.
    private func choose<Value: Equatable>(_ path: WritableKeyPath<BudsState, Value?>, _ value: Value, _ command: (Value) -> BudsCommand) {
        guard let old = model.buds?[keyPath: path], old != value else { return }
        model.buds?[keyPath: path] = value
        model.onBudsCommand(command(value))
    }
}

/// Low, mid and high, as one capsule with a sliding thumb.
private struct StrengthBar: View {
    let model: NotchModel
    let strength: BudsState.Noise
    let choose: (BudsState.Noise) -> Void
    private let steps: [(BudsState.Noise, String, String)] = [
        (.low, "Low", "dial.low.fill"), (.mid, "Mid", "dial.medium.fill"), (.high, "High", "dial.high.fill"),
    ]

    var body: some View {
        let index = steps.firstIndex { $0.0 == strength } ?? 2
        HStack(spacing: 0) {
            ForEach(steps, id: \.1) { step in
                Button { choose(step.0) } label: {
                    Label(step.1, systemImage: step.2)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(step.0 == strength ? AnyShapeStyle(.white) : AnyShapeStyle(SoftStyle(look: model.settings.look)))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(step.0 == strength ? .isSelected : [])
            }
        }
        .background {
            GeometryReader { space in
                Capsule().fill(.white.opacity(0.22)).padding(2.5)
                    .frame(width: space.size.width / 3)
                    .offset(x: space.size.width / 3 * CGFloat(index))
            }
        }
        .frame(height: Metrics.strength)
        .background { Plate(isOn: false, isLit: false, shape: .capsule) }
        .animation(Motion.reflow, value: strength)
    }
}

/// Five bars to click.
private struct LevelBars: View {
    let level: Int
    let choose: (Int) -> Void

    var body: some View {
        HStack(alignment: .bottom, spacing: 0) {
            ForEach(1...5, id: \.self) { step in
                Capsule()
                    .fill(.white.opacity(step <= level ? 1 : 0.25))
                    .frame(width: 4, height: 6 + CGFloat(step) * 3)
                    .frame(width: 9, height: 30, alignment: .center)
                    .contentShape(.rect)
                    .onTapGesture { choose(step) }
            }
        }
        .animation(Motion.reflow, value: level)
        .accessibilityElement()
        .accessibilityLabel("Bass level")
        .accessibilityValue("\(level)")
        .accessibilityAdjustableAction { choose(min(5, max(1, level + ($0 == .increment ? 1 : -1)))) }
    }
}

private struct BatteryCell: View {
    let part: BudsPart
    let battery: BudsState.Battery

    var body: some View {
        HStack(spacing: 9) {
            LevelRing(battery: battery, line: 3)
                .frame(width: 38, height: 38)
                .overlay { Image(systemName: part.symbol).font(.system(size: part == .box ? 13 : 16, weight: .medium)) }
            BatteryLevel(battery: battery).font(.system(size: 14, weight: .medium)).fixedSize()
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(part.name)
        .accessibilityValue("\(battery.level)%\(battery.isCharging ? ", charging" : "")")
    }
}

enum BudsPart {
    case left, right, box

    var name: String {
        switch self {
        case .left: "Left"
        case .right: "Right"
        case .box: "Case"
        }
    }

    var symbol: String {
        switch self {
        case .left: "earbud.left"
        case .right: "earbud.right"
        case .box: "earbuds.case"
        }
    }
}

enum BudsControl {
    case noise, strength, preset, bass, lowLag, inEar

    var isTile: Bool { self != .noise && self != .strength }
}

extension NotchModel {
    private var connectedBuds: BudsState? { buds?.link == .connected ? buds : nil }

    /// The batteries whose level is known.
    var budsBatteries: [(part: BudsPart, battery: BudsState.Battery)] {
        guard let buds = connectedBuds else { return [] }
        return [(BudsPart.left, buds.left), (.right, buds.right), (.box, buds.box)].compactMap { part, battery in
            battery.map { (part, $0) }
        }
    }

    /// Adaptive is a choice of its own, so only fixed strengths count.
    var cancelsAtAStrength: Bool { buds?.noise?.isCancelling == true && buds?.noise != .adaptive }

    /// The controls whose value is known.
    var budsControls: [BudsControl] {
        guard let buds = connectedBuds else { return [] }
        let all: [(BudsControl, Bool)] = [
            (.noise, buds.noise != nil), (.strength, cancelsAtAStrength), (.preset, buds.preset != nil),
            (.bass, buds.bass != nil), (.lowLag, buds.lowLag != nil), (.inEar, buds.inEarDetection != nil),
        ]
        return all.filter(\.1).map(\.0)
    }

    /// Connected, with neither a battery nor a control to show.
    var budsSayNothing: Bool { connectedBuds != nil && budsBatteries.isEmpty && budsControls.isEmpty }

    var budsHeight: CGFloat {
        let controls = budsControls
        var height = Metrics.bar
        if buds?.link != .connected || budsSayNothing || !budsBatteries.isEmpty { height += Metrics.battery }
        if controls.contains(.noise) { height += Metrics.gap + Metrics.orb }
        if controls.contains(.strength) { height += Metrics.gap + Metrics.strength }
        let rows = (controls.count(where: \.isTile) + 1) / 2
        return height + CGFloat(rows) * (Metrics.gap + Metrics.tile)
    }
}

extension BudsState.Preset {
    var name: String {
        switch self {
        case .dirac: "Dirac Opteo"
        case .rock: "Rock"
        case .electronic: "Electronic"
        case .pop: "Pop"
        case .vocals: "Vocals"
        case .classical: "Classical"
        case .custom: "Custom"
        }
    }

    var symbol: String {
        switch self {
        case .dirac: "wand.and.sparkles"
        case .rock: "guitars.fill"
        case .electronic: "waveform"
        case .pop: "music.note"
        case .vocals: "music.microphone"
        case .classical: "pianokeys"
        case .custom: "slider.horizontal.3"
        }
    }
}
