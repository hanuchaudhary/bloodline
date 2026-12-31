import NotchCore
import struct NotchCore.Settings
import SwiftUI

/// The settings page of the open panel, laid out like iOS Settings: titled groups of rows.
struct SettingsPage: View {
    let model: NotchModel

    var body: some View {
        VStack(spacing: 0) {
            Text("Settings")
                .font(.system(size: 14, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
                .frame(maxWidth: .infinity)
                .overlay(alignment: .leading) {
                    IconButton(model: model, symbol: "chevron.left", label: "Back") { model.page = .agents }
                }
                .frame(height: Metrics.bar)
                .padding(.bottom, 6)

            HStack {
                Text("Look")
                Spacer()
                Picker("Look", selection: setting(\.look)) {
                    Text("Black").tag(Look.black)
                    Text("Glass").tag(Look.glass)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.large)
                .buttonBorderShape(.capsule)
                .fixedSize()
            }
            .padding(.horizontal, Metrics.inset)
            .frame(height: Metrics.setting)
            .modifier(SettingsGroup())

            Text("Show agents")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(SoftStyle(look: model.settings.look))
                .accessibilityAddTraits(.isHeader)
                .padding(.leading, Metrics.inset)
                .padding(.bottom, 5)
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: Metrics.caption, alignment: .bottom)

            VStack(spacing: 0) {
                ForEach(Provider.allCases, id: \.self, content: agentRow)
            }
            .modifier(SettingsGroup())
            .padding(.bottom, Metrics.groupGap)

            Button(role: .destructive, action: model.onQuit) {
                Text("Quit Notch")
                    .foregroundStyle(Color(red: 1, green: 0.41, blue: 0.38))
                    .padding(.horizontal, Metrics.inset)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .frame(height: Metrics.setting)
            }
            .buttonStyle(HoverStyle(model: model, id: "quit", radius: 16))
            .modifier(SettingsGroup())
        }
        .font(.system(size: 13))
        .foregroundStyle(.white)
    }

    private func agentRow(_ provider: Provider) -> some View {
        HStack(spacing: 10) {
            Logo(provider: provider)
                .frame(width: 16, height: 16)
                .frame(width: 24, height: 24)
                .background(.black, in: .rect(cornerRadius: 6.5, style: .continuous))
                .accessibilityHidden(true)
            Text(provider.name).accessibilityHidden(true)
            Spacer()
            Switch(label: provider.name, isOn: shows(provider))
        }
        .padding(.horizontal, Metrics.inset)
        .frame(height: Metrics.setting)
        .overlay(alignment: .top) {
            if provider != Provider.allCases.first {
                Rectangle().fill(.white.opacity(0.16)).frame(height: 0.5).padding(.leading, Metrics.inset + 34)
            }
        }
    }

    private func setting<Value>(_ path: WritableKeyPath<Settings, Value>) -> Binding<Value> {
        Binding { model.settings[keyPath: path] } set: { value in
            model.settings[keyPath: path] = value
            model.onSettingsChange(model.settings)
        }
    }

    private func shows(_ provider: Provider) -> Binding<Bool> {
        let hidden = setting(\.hidden)
        return Binding { !hidden.wrappedValue.contains(provider) } set: { shown in
            if shown { hidden.wrappedValue.remove(provider) } else { hidden.wrappedValue.insert(provider) }
        }
    }
}

struct Switch: View {
    let label: String
    @Binding var isOn: Bool

    var body: some View {
        Toggle(label, isOn: $isOn)
            .toggleStyle(.switch)
            .labelsHidden()
            .tint(.green)
            // AppKit greys switches in a window that is not key, which this one rarely is.
            .background {
                Capsule().fill(.green).padding(0.5).opacity(isOn ? 1 : 0)
                    .animation(.easeOut(duration: 0.2), value: isOn)
            }
    }
}

struct SettingsGroup: ViewModifier {
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        content
            .background(.white.opacity(0.12), in: shape)
            .overlay { if contrast == .increased { shape.strokeBorder(.white.opacity(0.5)) } }
            .clipShape(shape)
    }
}
