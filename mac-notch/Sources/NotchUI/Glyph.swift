import AppKit
import NotchCore
import SwiftUI

/// The package's resources: inside the app when it is bundled, else where SwiftPM built them.
func resourceBundle() -> Bundle {
    Bundle.main.resourceURL.flatMap { Bundle(url: $0.appending(path: "Notch_NotchUI.bundle")) } ?? .module
}

@MainActor private let logos = Dictionary(uniqueKeysWithValues: Provider.allCases.compactMap { provider in
    resourceBundle().url(forResource: provider.rawValue, withExtension: "svg", subdirectory: "Logos")
        .flatMap(NSImage.init(contentsOf:)).map { (provider, $0) }
})

struct Logo: View {
    let provider: Provider

    var body: some View {
        if let image = logos[provider] { Image(nsImage: image).resizable().scaledToFit() }
    }
}

/// A provider's logo with its session's status: a turning ring, or a badge at the lower right.
struct Glyph: View {
    let provider: Provider
    let status: Status
    /// A new value makes the badge ask for attention.
    let calls: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let working = status == .working
        Logo(provider: provider)
            .frame(width: 20, height: 20)
            .scaleEffect(working ? 0.65 : 1)
            .opacity(status == .idle ? 0.55 : 1)
            .frame(width: Metrics.glyph, height: Metrics.glyph)
            .overlay {
                if working { Ring(turns: !reduceMotion).frame(width: 22, height: 22).transition(.opacity) }
            }
            .overlay(alignment: .bottomTrailing) {
                if let badge = status.badge {
                    Image(systemName: badge.symbol)
                        .font(.system(size: 9.5, weight: .semibold))
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.black, badge.color)
                        .symbolEffect(.bounce, options: .repeat(2), value: calls)
                        .frame(width: 11.5, height: 11.5)
                        .background(.black, in: .circle)
                        .transition(.opacity)
                }
            }
            .animation(Motion.reflow, value: status)
            .accessibilityHidden(true)
    }
}

/// Core Animation turns the ring in the window server, so the app does no work while it moves.
struct Ring: NSViewRepresentable {
    let turns: Bool

    func makeNSView(context: Context) -> RingView { RingView() }
    func updateNSView(_ view: RingView, context: Context) { view.turns = turns }
}

final class RingView: NSView {
    private let track = CAShapeLayer()
    private let arc = CAShapeLayer()

    var turns = true {
        didSet { if turns != oldValue { updateSpin() } }
    }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        for (ring, alpha) in [(track, 0.17), (arc, 0.95)] {
            ring.fillColor = nil
            ring.strokeColor = CGColor(gray: 1, alpha: alpha)
            ring.lineWidth = 1.75
            layer?.addSublayer(ring)
        }
        arc.lineCap = .round
        arc.strokeEnd = 0.27
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for ring in [track, arc] {
            ring.frame = bounds
            ring.path = CGPath(ellipseIn: bounds.insetBy(dx: 1, dy: 1), transform: nil)
        }
        CATransaction.commit()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        for ring in [track, arc] { ring.contentsScale = window?.backingScaleFactor ?? 2 }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateSpin()
    }

    /// Core Animation drops a layer's animations when it leaves the window.
    private func updateSpin() {
        arc.removeAnimation(forKey: "spin")
        guard turns, window != nil else { return }
        let spin = CABasicAnimation(keyPath: "transform.rotation.z")
        spin.byValue = -2 * Double.pi
        spin.duration = 1.4
        spin.repeatCount = .infinity
        arc.add(spin, forKey: "spin")
    }
}
