import NotchCore
import SwiftUI

/// A round button for an icon, as in Control Center: white while chosen.
struct Orb<Icon: View>: View {
    let model: NotchModel
    let name: String
    let isOn: Bool
    let action: () -> Void
    @ViewBuilder let icon: Icon

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                icon
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(isOn ? .black : .white)
                    .frame(width: 48, height: 48)
                    .background { Plate(isOn: isOn, isLit: model.hovered == name, shape: .circle) }
                Text(name)
                    .font(.system(size: 11))
                    .foregroundStyle(isOn ? AnyShapeStyle(.white) : AnyShapeStyle(SoftStyle(look: model.settings.look)))
                    .lineLimit(1)
                    .fixedSize()
            }
            .frame(maxWidth: .infinity)
            .frame(height: Metrics.orb)
            .contentShape(.rect)
        }
        .buttonStyle(PressStyle())
        .trackHover(model, name)
        .accessibilityLabel(name)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// A rounded tile with an icon, a title and its value.
struct Tile<Extra: View>: View {
    let model: NotchModel
    let symbol: String
    let title: String
    let value: String
    let isOn: Bool
    @ViewBuilder var extra: Extra

    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(isOn ? .black : .white)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 34, height: 34)
                .background(isOn ? AnyShapeStyle(.white) : AnyShapeStyle(.white.opacity(0.14)), in: .circle)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 12.5, weight: .medium)).foregroundStyle(.white)
                Text(value)
                    .font(.system(size: 11))
                    .foregroundStyle(SoftStyle(look: model.settings.look))
                    .contentTransition(.opacity)
            }
            .lineLimit(1)
            Spacer(minLength: 0)
            extra
        }
        .padding(.leading, 9)
        .padding(.trailing, 12)
        .frame(maxWidth: .infinity)
        .frame(height: Metrics.tile)
        .background { Plate(isOn: false, isLit: model.hovered == title, shape: .rect(cornerRadius: 20, style: .continuous)) }
        .contentShape(.rect(cornerRadius: 20, style: .continuous))
        .trackHover(model, title)
    }
}

/// A small round button in a bar.
struct IconButton: View {
    let model: NotchModel
    let symbol: String
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background { Plate(isOn: false, isLit: model.hovered == label, shape: .circle) }
                .contentShape(.circle)
        }
        .buttonStyle(PressStyle())
        .trackHover(model, label)
        .accessibilityLabel(label)
        .help(label)
    }
}

/// The surface of a control: a veil of white with a light upper edge, or solid white while on.
struct Plate<S: InsettableShape>: View {
    let isOn: Bool
    let isLit: Bool
    let shape: S
    @Environment(\.colorSchemeContrast) private var contrast

    init(isOn: Bool, isLit: Bool, shape: S) { (self.isOn, self.isLit, self.shape) = (isOn, isLit, shape) }

    var body: some View {
        shape
            .fill(.white.opacity(isOn ? 1 : isLit ? 0.15 : 0.1))
            .overlay {
                shape.strokeBorder(
                    LinearGradient(colors: [.white.opacity(contrast == .increased ? 0.7 : 0.2), .white.opacity(0.04)], startPoint: .top, endPoint: .bottom),
                    lineWidth: 0.75)
                    .opacity(isOn ? 0 : 1)
            }
            .animation(.easeOut(duration: isLit ? 0.16 : 0.32), value: isLit)
            .animation(Motion.reflow, value: isOn)
    }
}

/// Gives a little under the pointer, like the system's interactive glass.
struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .animation(.spring(duration: 0.25, bounce: 0.35), value: configuration.isPressed)
    }
}

/// A row whose highlight fades in under the pointer and out behind it.
struct HoverStyle: ButtonStyle {
    let model: NotchModel
    let id: String
    let radius: CGFloat

    func makeBody(configuration: Configuration) -> some View {
        let lit = model.hovered == id
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        configuration.label
            .frame(maxWidth: .infinity)
            .contentShape(shape)
            .background(shape.fill(.white.opacity(configuration.isPressed ? 0.14 : lit ? 0.08 : 0)))
            .animation(.easeOut(duration: lit ? 0.16 : 0.32), value: lit)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
            .trackHover(model, id)
    }
}

extension View {
    func trackHover(_ model: NotchModel, _ id: String) -> some View {
        onHover { inside in
            if inside { model.hovered = id } else if model.hovered == id { model.hovered = nil }
        }
    }
}

/// The top of a page: back, its title, and one action.
struct PageBar<Title: View>: View {
    let model: NotchModel
    let action: (symbol: String, label: String, run: () -> Void)?
    @ViewBuilder let title: Title

    var body: some View {
        title
            .frame(maxWidth: .infinity)
            .overlay(alignment: .leading) { IconButton(model: model, symbol: "chevron.left", label: "Back") { model.page = .agents } }
            .overlay(alignment: .trailing) {
                if let action { IconButton(model: model, symbol: action.symbol, label: action.label, action: action.run) }
            }
            .frame(height: Metrics.bar, alignment: .top)
    }
}
