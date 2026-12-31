import NotchCore
import SwiftUI

/// The earbuds' batteries and controls, in the groups of the settings page.
struct BudsPage: View {
    let model: NotchModel
    let buds: BudsState

    var body: some View {
        VStack(spacing: Metrics.budsGap) {
            header
            if !model.budsBatteries.isEmpty {
                HStack(spacing: 0) {
                    ForEach(model.budsBatteries, id: \.part) { BatteryCell(model: model, part: $0.part, battery: $0.battery) }
                }
                .frame(height: Metrics.battery)
                .modifier(SettingsGroup())
                .transition(.opacity)
            }
            ForEach(model.budsControls, id: \.first) { group in
                VStack(spacing: 0) {
                    ForEach(group, id: \.self) { control in
                        row(control)
                            .padding(.horizontal, control == .noise ? 6 : Metrics.inset)
                            .frame(height: Metrics.setting)
                            .overlay(alignment: .top) {
                                if control != group.first {
                                    Rectangle().fill(.white.opacity(0.16)).frame(height: 0.5).padding(.leading, Metrics.inset)
                                }
                            }
                            .transition(.opacity)
                    }
                }
                .modifier(SettingsGroup())
                .transition(.opacity)
            }
            if model.budsSayNothing {
                Text(model.budsAreSilent
                    ? "Controls unavailable. Close other apps that use these earbuds."
                    : "Reading battery and controls…")
                    .font(.system(size: 12))
                    .foregroundStyle(SoftStyle(look: model.settings.look))
                    .contentTransition(.opacity)
                    .frame(maxWidth: .infinity)
                    .frame(height: Metrics.battery)
                    .modifier(SettingsGroup())
                    .transition(.opacity)
            }
        }
        .font(.system(size: 13))
        .foregroundStyle(.white)
        .animation(Motion.reflow, value: buds)
        .animation(Motion.reflow, value: model.budsAreSilent)
    }

    private var header: some View {
        VStack(spacing: 1) {
            Text(buds.name).font(.system(size: 14, weight: .semibold)).accessibilityAddTraits(.isHeader)
            Text(buds.link.name)
                .font(.system(size: 11))
                .foregroundStyle(SoftStyle(look: model.settings.look))
                .contentTransition(.opacity)
        }
        .lineLimit(1)
        .padding(.horizontal, 100)
        .frame(maxWidth: .infinity)
        .overlay(alignment: .leading) {
            IconButton(model: model, symbol: "chevron.left", label: "Back") { model.page = .agents }
        }
        .overlay(alignment: .trailing) {
            switch buds.link {
            case .connected: CapsuleButton(model: model, label: "Disconnect") { model.onBudsCommand(.disconnect) }
            case .away, .failed: CapsuleButton(model: model, label: "Connect") { model.onBudsCommand(.connect) }
            case .connecting: EmptyView()
            }
        }
        .frame(height: Metrics.budsHeader)
    }

    @ViewBuilder private func row(_ control: BudsControl) -> some View {
        switch control {
        case .noise:
            Picker("Noise control", selection: noiseMode) {
                Text("Off").tag(BudsState.Noise.off)
                Text("Transparency").tag(BudsState.Noise.transparency)
                Text("Noise cancelling").tag(BudsState.Noise.high)
            }
            .modifier(Segments())
        case .strength:
            titled("Strength") {
                Picker("Strength", selection: binding(\.noise, .high, BudsCommand.noise)) {
                    Text("Low").tag(BudsState.Noise.low)
                    Text("Mid").tag(BudsState.Noise.mid)
                    Text("High").tag(BudsState.Noise.high)
                    Text("Adaptive").tag(BudsState.Noise.adaptive)
                }
                .modifier(Segments())
                .frame(width: 280)
            }
        case .preset:
            titled("Sound preset") {
                Menu {
                    Picker("Sound preset", selection: binding(\.preset, .custom, BudsCommand.preset)) {
                        ForEach(BudsState.Preset.allCases, id: \.self) { Text($0.name).tag($0) }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                } label: {
                    HStack(spacing: 5) {
                        Text(buds.preset?.name ?? "")
                        Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .semibold))
                    }
                    .foregroundStyle(SoftStyle(look: model.settings.look))
                    .contentShape(.rect)
                }
                .menuStyle(.button)
                .menuIndicator(.hidden)
                .buttonStyle(.plain)
                .fixedSize()
                .accessibilityLabel("Sound preset")
                .accessibilityValue(buds.preset?.name ?? "")
            }
        case .bass:
            let bass = binding(\.bass, .init(isOn: false, level: 1), BudsCommand.bass)
            titled("Ultra Bass") {
                if bass.wrappedValue.isOn {
                    HStack(spacing: 8) {
                        Slider(value: Binding { Double(bass.wrappedValue.level) } set: { bass.wrappedValue.level = Int($0.rounded()) }, in: 1...5) {
                            Text("Bass level")
                        }
                        .labelsHidden()
                        .controlSize(.small)
                        .tint(.white)
                        .frame(width: 130)
                        Text("\(bass.wrappedValue.level)")
                            .monospacedDigit()
                            .fixedSize()
                            .foregroundStyle(SoftStyle(look: model.settings.look))
                            .accessibilityHidden(true)
                    }
                    .padding(.trailing, 8)
                    .transition(.opacity)
                }
                Switch(label: "Ultra Bass", isOn: bass.isOn)
            }
        case .lowLag:
            titled("Low lag mode") { Switch(label: "Low lag mode", isOn: binding(\.lowLag, false, BudsCommand.lowLag)) }
        case .inEar:
            titled("In-ear detection") {
                Switch(label: "In-ear detection", isOn: binding(\.inEarDetection, false, BudsCommand.inEarDetection))
            }
        }
    }

    private func titled(_ title: String, @ViewBuilder control: () -> some View) -> some View {
        HStack(spacing: 0) {
            Text(title).fixedSize().accessibilityHidden(true)
            Spacer()
            control()
        }
    }

    /// Any strength counts as noise cancelling, and choosing that brings back the last strength.
    private var noiseMode: Binding<BudsState.Noise> {
        let noise = binding(\.noise, .off, BudsCommand.noise)
        return Binding { noise.wrappedValue.isCancelling ? .high : noise.wrappedValue } set: { mode in
            guard mode.isCancelling != noise.wrappedValue.isCancelling || !mode.isCancelling else { return }
            noise.wrappedValue = mode.isCancelling ? model.strength : mode
        }
    }

    /// Shows a choice at once and sends it. A control whose value is unknown is hidden, so its fallback is never seen.
    private func binding<Value: Equatable>(
        _ path: WritableKeyPath<BudsState, Value?>, _ fallback: Value, _ command: @escaping (Value) -> BudsCommand
    ) -> Binding<Value> {
        Binding { model.buds?[keyPath: path] ?? fallback } set: { value in
            guard let old = model.buds?[keyPath: path], old != value else { return }
            model.buds?[keyPath: path] = value
            model.onBudsCommand(command(value))
        }
    }
}

private struct Segments: ViewModifier {
    func body(content: Content) -> some View {
        content.pickerStyle(.segmented).labelsHidden().controlSize(.large).buttonBorderShape(.capsule)
    }
}

private struct BatteryCell: View {
    let model: NotchModel
    let part: BudsPart
    let battery: BudsState.Battery

    var body: some View {
        HStack(spacing: 9) {
            LevelRing(battery: battery, line: 3)
                .frame(width: 36, height: 36)
                .overlay { Image(systemName: part.symbol).font(.system(size: part == .box ? 12 : 15, weight: .medium)) }
            VStack(alignment: .leading, spacing: 1) {
                BatteryLevel(battery: battery).fontWeight(.semibold)
                Text(part.name).font(.system(size: 11)).foregroundStyle(SoftStyle(look: model.settings.look))
            }
            .fixedSize()
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
        .transition(.opacity)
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

enum BudsControl { case noise, strength, preset, bass, lowLag, inEar }

extension NotchModel {
    private var connectedBuds: BudsState? { buds?.link == .connected ? buds : nil }

    /// The batteries whose level is known.
    var budsBatteries: [(part: BudsPart, battery: BudsState.Battery)] {
        guard let buds = connectedBuds else { return [] }
        return [(BudsPart.left, buds.left), (.right, buds.right), (.box, buds.box)].compactMap { part, battery in
            battery.map { (part, $0) }
        }
    }

    /// The controls whose value is known, in their groups.
    var budsControls: [[BudsControl]] {
        guard let buds = connectedBuds else { return [] }
        let groups: [[(BudsControl, Bool)]] = [
            [(.noise, buds.noise != nil), (.strength, buds.noise?.isCancelling == true)],
            [(.preset, buds.preset != nil), (.bass, buds.bass != nil)],
            [(.lowLag, buds.lowLag != nil), (.inEar, buds.inEarDetection != nil)],
        ]
        return groups.map { $0.filter(\.1).map(\.0) }.filter { !$0.isEmpty }
    }

    /// Connected, with neither a battery nor a control to show.
    var budsSayNothing: Bool { connectedBuds != nil && budsBatteries.isEmpty && budsControls.isEmpty }

    var budsHeight: CGFloat {
        var groups = budsControls.map { CGFloat($0.count) * Metrics.setting }
        if !budsBatteries.isEmpty || budsSayNothing { groups.append(Metrics.battery) }
        return groups.reduce(Metrics.budsHeader) { $0 + Metrics.budsGap + $1 }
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
}
