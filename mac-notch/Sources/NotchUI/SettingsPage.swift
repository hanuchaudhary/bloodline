import NotchCore
import struct NotchCore.Settings
import SwiftUI

/// Which agents show, and the panel's look.
struct SettingsPage: View {
    let model: NotchModel

    var body: some View {
        VStack(spacing: 0) {
            PageBar(model: model, action: ("power", "Quit Notch", model.onQuit)) {
                Text("Settings").font(.system(size: 14, weight: .medium)).frame(height: 30).accessibilityAddTraits(.isHeader)
            }
            HStack(spacing: 0) {
                ForEach(Provider.allCases, id: \.self) { provider in
                    let shown = !model.settings.hidden.contains(provider)
                    Button { change { if shown { $0.hidden.insert(provider) } else { $0.hidden.remove(provider) } } } label: {
                        VStack(spacing: 6) {
                            Logo(provider: provider)
                                .frame(width: 23, height: 23)
                                .saturation(shown ? 1 : 0)
                                .opacity(shown ? 1 : 0.35)
                                .frame(width: 48, height: 48)
                                .background { Plate(isOn: false, isLit: model.hovered == provider.name || shown, shape: .circle).opacity(shown ? 1 : 0.5) }
                                .overlay(alignment: .bottomTrailing) {
                                    Image(systemName: shown ? "checkmark.circle.fill" : "circle.dashed")
                                        .font(.system(size: 13, weight: .semibold))
                                        .symbolRenderingMode(.palette)
                                        .foregroundStyle(shown ? .black : .white.opacity(0.5), .white)
                                        .contentTransition(.symbolEffect(.replace))
                                }
                            Text(provider.name)
                                .font(.system(size: 11))
                                .foregroundStyle(shown ? AnyShapeStyle(.white) : AnyShapeStyle(SoftStyle(look: model.settings.look)))
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: Metrics.orb)
                        .contentShape(.rect)
                    }
                    .buttonStyle(PressStyle())
                    .trackHover(model, provider.name)
                    .accessibilityLabel("Show \(provider.name)")
                    .accessibilityAddTraits(shown ? .isSelected : [])
                }
            }
            .animation(Motion.reflow, value: model.settings)
            .padding(.bottom, Metrics.gap)
            HStack(spacing: Metrics.gap) {
                look(.black, "Black", "circle.fill", "Solid")
                look(.glass, "Glass", "circle.bottomhalf.filled", "Clears below")
            }
        }
        .foregroundStyle(.white)
    }

    private func look(_ look: Look, _ name: String, _ symbol: String, _ detail: String) -> some View {
        let isOn = model.settings.look == look
        return Button { change { $0.look = look } } label: {
            Tile(model: model, symbol: symbol, title: name, value: detail, isOn: isOn) {
                Image(systemName: "checkmark").font(.system(size: 12, weight: .semibold)).opacity(isOn ? 1 : 0)
            }
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel("\(name) look")
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func change(_ edit: (inout Settings) -> Void) {
        edit(&model.settings)
        model.onSettingsChange(model.settings)
    }
}
