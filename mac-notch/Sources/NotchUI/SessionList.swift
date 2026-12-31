import NotchCore
import SwiftUI

/// The open panel's list of agents.
struct SessionList: View {
    let model: NotchModel

    var body: some View {
        VStack(spacing: 0) {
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
                if let buds = model.buds {
                    BudsChip(model: model, buds: buds)
                } else {
                    Text(model.summary).font(.system(size: 11)).foregroundStyle(SoftStyle(look: model.settings.look)).padding(.leading, 10)
                }
                Spacer()
                IconButton(model: model, symbol: "gearshape.fill", label: "Settings") { model.page = .settings }
            }
            .padding(.horizontal, 4)
            .frame(height: Metrics.bar)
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
                    Text(session.title).font(.system(size: 13.5, weight: .medium)).foregroundStyle(.white)
                    Text(detail)
                        .font(.system(size: 12))
                        .foregroundStyle(session.status == .needsYou ? AnyShapeStyle(.white) : AnyShapeStyle(soft))
                        .contentTransition(.opacity)
                        .animation(.easeOut(duration: 0.2), value: detail)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Elapsed(model: model, since: session.since)
                    .font(.system(size: 12))
                    .foregroundStyle(soft)
                    .fixedSize()
            }
            .lineLimit(1)
            .padding(.horizontal, 10)
            .frame(height: Metrics.row)
        }
        .buttonStyle(HoverStyle(model: model, id: session.id, radius: 18))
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
