import NotchCore
import SwiftUI

/// The notch, centred at the top edge of its window: a black shape around the camera that opens into a list of agents.
public struct NotchView: View {
    let model: NotchModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(model: NotchModel) { self.model = model }

    public var body: some View {
        let outline = model.outline
        ZStack(alignment: .top) {
            Backdrop(model: model, outline: outline)
            if model.isExpanded {
                Panel(model: model).transition(Motion.content)
            } else if let ears = model.ears {
                EarsView(model: model, ears: ears).transition(Motion.content)
            } else if model.showsBudsEar {
                BudsEar(model: model).transition(Motion.content)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .clipShape(outline)
        .background { Shadow(model: model, outline: outline) }
        .contentShape(outline)
        .onTapGesture { model.isExpanded = true }
        .animation(reduceMotion ? nil : model.isExpanded ? Motion.open : Motion.close, value: model.isExpanded)
        .animation(reduceMotion ? nil : Motion.reflow, value: outline)
        .ignoresSafeArea()
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Agents")
    }
}

private struct Shadow: View {
    let model: NotchModel
    let outline: NotchShape

    var body: some View {
        if model.settings.look == .black {
            outline.fill(.black).shadow(color: .black.opacity(model.isExpanded ? 0.4 : 0), radius: 9, y: 6)
        }
    }
}

/// Black, or Liquid Glass below a band that stays black beside the camera.
private struct Backdrop: View {
    let model: NotchModel
    let outline: NotchShape
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let glass = model.settings.look == .glass
        let clear = glass && model.isExpanded
        ZStack(alignment: .top) {
            if glass {
                Color.clear.glassEffect(clear ? .regular : .identity, in: outline)
            }
            Color.black.opacity(clear ? 0.5 : 1)
            if glass && model.hasNotch {
                VStack(spacing: 0) {
                    Color.black.frame(height: model.notchSize.height)
                    LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 18)
                }
            }
            if contrast == .increased { outline.stroke(.white.opacity(0.6), lineWidth: 2) }
        }
    }
}

private struct EarsView: View {
    let model: NotchModel
    let ears: NotchModel.Ears

    var body: some View {
        HStack(spacing: model.cameraGap) {
            Glyph(provider: ears.provider, status: ears.status, calls: model.calls).frame(width: Metrics.ear)
            Text(ears.count > 1 ? "\(ears.count)" : NotchModel.elapsed(since: ears.since, now: model.now, brief: true))
                .font(.system(size: 12).monospacedDigit())
                .foregroundStyle(.white)
                .frame(width: Metrics.ear)
        }
        .frame(height: model.restHeight)
        .padding(.top, model.outline.top)
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(model.summary)
        .accessibilityAction { model.isExpanded = true }
    }
}

/// The earbuds in the left ear, while they connect.
private struct BudsEar: View {
    let model: NotchModel

    var body: some View {
        BudsGlyph(link: .connecting)
            .frame(width: Metrics.ear)
            .padding(.trailing, model.cameraGap + Metrics.ear)
            .frame(height: model.restHeight)
            .padding(.top, model.outline.top)
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel("Earbuds connecting")
            .accessibilityAction { model.isExpanded = true }
    }
}

private struct Panel: View {
    let model: NotchModel

    var body: some View {
        ZStack(alignment: .top) {
            switch model.page {
            case .agents: SessionList(model: model).transition(.opacity)
            case .settings: SettingsPage(model: model).transition(.opacity)
            case .buds: if let buds = model.buds { BudsPage(model: model, buds: buds).transition(.opacity) }
            }
        }
        .padding(.top, model.outline.top + model.band)
        .padding(.horizontal, Metrics.margin)
        .frame(width: Metrics.panelWidth)
        .fixedSize(horizontal: false, vertical: true)
    }
}
