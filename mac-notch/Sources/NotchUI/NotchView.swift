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
            Backdrop(model: model)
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

/// Black, or the dark Liquid Glass of Siri in macOS 27: black at the camera, clearing towards a bright lower edge.
private struct Backdrop: View {
    let model: NotchModel
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var opaque

    var body: some View {
        let glass = model.settings.look == .glass && !opaque
        let clear = glass && model.isExpanded
        let open = model.openOutline
        ZStack(alignment: .top) {
            if clear {
                // At its final size from the start: only the clipping outline moves, so the glass is cut once.
                Color.clear
                    .glassEffect(.regular, in: open)
                    .glassEffectTransition(.identity)
                    .transaction { $0.animation = nil }
            }
            Color.black.opacity(clear ? 0 : 1)
            if model.isExpanded {
                Shade(outline: open, band: model.band, edge: contrast == .increased ? 0.9 : clear ? 0.42 : 0.2)
                    .equatable()
                    .transaction { $0.animation = nil }
                    .transition(.opacity.animation(.easeOut(duration: 0.12)))
            }
        }
    }
}

private struct Shade: View, Equatable {
    let outline: NotchShape
    let band: CGFloat
    let edge: Double

    var body: some View {
        let height = outline.top + outline.height
        let band = min(0.5, band / max(outline.height, 1))
        ZStack(alignment: .top) {
            LinearGradient(
                stops: [
                    .init(color: .black, location: 0), .init(color: .black, location: band),
                    .init(color: .black.opacity(0.8), location: band + (1 - band) * 0.45),
                    .init(color: .black.opacity(0.44), location: 1),
                ], startPoint: .top, endPoint: .bottom)
            outline.stroke(LinearGradient(colors: [.clear, .white.opacity(edge)], startPoint: .center, endPoint: .bottom), lineWidth: 1.5)
        }
        .frame(height: height)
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
