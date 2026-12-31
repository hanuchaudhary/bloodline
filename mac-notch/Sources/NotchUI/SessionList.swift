import NotchCore
import SwiftUI

/// The open panel's list of agents.
struct SessionList: View {
    let model: NotchModel

    var body: some View {
        VStack(spacing: 0) {
            if let buds = model.buds {
                BudsRow(model: model, buds: buds)
                Rectangle().fill(.white.opacity(0.16)).frame(height: 0.5).padding(.horizontal, 10)
                    .frame(height: Metrics.divider)
            }
            let sessions = model.visibleSessions
            if sessions.isEmpty {
                Text("No agents running")
                    .font(.system(size: 13))
                    .foregroundStyle(SoftStyle(look: model.settings.look))
                    .frame(maxWidth: .infinity)
                    .frame(height: Metrics.empty)
            } else {
                ScrollView {
                    VStack(spacing: Metrics.rowGap) {
                        ForEach(sessions) { SessionRow(model: model, session: $0) }
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(height: model.listHeight)
            }
            HStack {
                Text(model.summary)
                    .font(.system(size: 11))
                    .foregroundStyle(SoftStyle(look: model.settings.look))
                Spacer()
                IconButton(model: model, symbol: "gearshape", label: "Settings") { model.page = .settings }
            }
            .padding(.leading, 10)
            .padding(.trailing, 4)
            .frame(height: Metrics.bar + 4, alignment: .bottom)
        }
    }
}

private struct SessionRow: View {
    let model: NotchModel
    let session: Session

    var body: some View {
        let soft = SoftStyle(look: model.settings.look)
        let detail = session.activity.isEmpty ? session.status.name : session.activity
        Button { model.onOpen(session) } label: {
            HStack(spacing: 10) {
                Glyph(provider: session.provider, status: session.status, calls: model.calls)
                VStack(alignment: .leading, spacing: 2) {
                    Text(session.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                    Text(detail)
                        .font(.system(size: 11))
                        .foregroundStyle(session.status == .needsYou ? AnyShapeStyle(.white) : AnyShapeStyle(soft))
                        .contentTransition(.opacity)
                        .animation(.easeOut(duration: 0.2), value: detail)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .trailing, spacing: 2) {
                    Elapsed(model: model, since: session.since)
                    Text(session.provider.name)
                }
                .font(.system(size: 11))
                .foregroundStyle(soft)
                .fixedSize()
            }
            .lineLimit(1)
            .padding(.horizontal, 10)
            .frame(height: Metrics.row)
        }
        .buttonStyle(HoverStyle(model: model, id: session.id, radius: 12))
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel("\(session.title), \(session.status.name)")
        .accessibilityValue([session.activity, session.provider.name].filter { !$0.isEmpty }.joined(separator: ", "))
        .accessibilityHint("Opens its terminal")
        .accessibilityAction { model.onOpen(session) }
    }
}

/// On its own, so that a new `now` redraws only the times.
private struct Elapsed: View {
    let model: NotchModel
    let since: Int

    var body: some View { Text(NotchModel.elapsed(since: since, now: model.now)).monospacedDigit() }
}

struct IconButton: View {
    let model: NotchModel
    let symbol: String
    let label: String
    let action: () -> Void

    var body: some View {
        Button(label, systemImage: symbol, action: action)
            .labelStyle(.iconOnly)
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(SoftStyle(look: model.settings.look))
            .frame(width: 32, height: 28)
            .buttonStyle(HoverStyle(model: model, id: symbol, radius: 14))
    }
}

/// A faint highlight that fades in under the pointer and out behind it.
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
            .background(shape.fill(.white.opacity(configuration.isPressed ? 0.15 : lit ? 0.085 : 0)))
            .animation(.easeOut(duration: lit ? 0.16 : 0.32), value: lit)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
            .onHover { inside in
                if inside { model.hovered = id } else if model.hovered == id { model.hovered = nil }
            }
    }
}
