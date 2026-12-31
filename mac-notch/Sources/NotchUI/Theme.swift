import NotchCore
import SwiftUI

/// Sizes in points.
enum Metrics {
    static let panelWidth: CGFloat = 400
    static let radius: CGFloat = 32
    /// Between the panel's edge and its content.
    static let margin: CGFloat = 12
    static let ear: CGFloat = 38
    static let glyph: CGFloat = 26
    static let row: CGFloat = 46
    static let rowGap: CGFloat = 2
    static let maxRows = 5
    static let empty: CGFloat = 56
    /// The line of round buttons at the bottom of the list, and at the top of other pages.
    static let bar: CGFloat = 44
    static let gap: CGFloat = 10
    /// A round button with its name.
    static let orb: CGFloat = 72
    static let tile: CGFloat = 52
    static let battery: CGFloat = 48
    static let strength: CGFloat = 32
    /// The capsule that stands in for a notch on other screens.
    static let pill = CGSize(width: 32, height: 24)
    static let pillGap: CGFloat = 6
    static let pillTop: CGFloat = 4
}

enum Motion {
    static let open = Animation.spring(duration: 0.42, bounce: 0.2)
    static let close = Animation.spring(duration: 0.34, bounce: 0)
    static let reflow = Animation.spring(duration: 0.32, bounce: 0)

    /// Arrives once the shape has mostly opened, and is gone before it closes.
    @MainActor static let content = AnyTransition.asymmetric(
        insertion: .opacity.animation(.easeOut(duration: 0.2).delay(0.14)),
        removal: .opacity.animation(.easeOut(duration: 0.1)))
}

extension Status {
    var name: String {
        switch self {
        case .needsYou: "Needs you"
        case .failed: "Failed"
        case .working: "Working"
        case .done: "Done"
        case .idle: "Idle"
        }
    }

    var badge: (symbol: String, color: Color)? {
        switch self {
        case .needsYou: ("exclamationmark.circle.fill", Color(red: 1, green: 0.62, blue: 0.04))
        case .failed: ("xmark.octagon.fill", Color(red: 1, green: 0.41, blue: 0.38))
        case .done: ("checkmark.circle.fill", Color(red: 0.19, green: 0.82, blue: 0.35))
        case .working, .idle: nil
        }
    }
}

/// Secondary text: brighter on glass, where the desktop can lighten the panel.
struct SoftStyle: ShapeStyle {
    var look: Look

    func resolve(in environment: EnvironmentValues) -> Color {
        let level = look == .glass ? 0.78 : 0.62
        return Color(white: environment.colorSchemeContrast == .increased ? 0.92 : level)
    }
}
