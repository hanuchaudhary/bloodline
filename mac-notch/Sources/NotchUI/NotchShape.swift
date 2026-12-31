import SwiftUI

/// The notch's outline, centred at the top of its rectangle: a flat top that flares outward into the screen's edge,
/// and continuous bottom corners. Without a notch it is a rounded rectangle just below the edge.
struct NotchShape: Shape, Equatable {
    var width: CGFloat
    var height: CGFloat
    var radius: CGFloat
    var flare: CGFloat
    var isPill: Bool

    var top: CGFloat { isPill ? Metrics.pillTop : 0 }

    var animatableData: AnimatablePair<AnimatablePair<CGFloat, CGFloat>, AnimatablePair<CGFloat, CGFloat>> {
        get { .init(.init(width, height), .init(radius, flare)) }
        set {
            (width, height) = (newValue.first.first, newValue.first.second)
            (radius, flare) = (newValue.second.first, newValue.second.second)
        }
    }

    func path(in rect: CGRect) -> Path {
        let body = CGRect(x: rect.midX - width / 2, y: rect.minY + top, width: width, height: height)
        if isPill { return Path(roundedRect: body, cornerRadius: radius, style: .continuous) }

        // The same curve as `RoundedCornerStyle.continuous`, in units of the radius from the corner.
        func left(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: body.minX + x * radius, y: body.maxY - y * radius) }
        func right(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: body.maxX - x * radius, y: body.maxY - y * radius) }

        var path = Path()
        path.move(to: CGPoint(x: body.minX - flare, y: body.minY))
        path.addRelativeArc(
            center: CGPoint(x: body.minX - flare, y: body.minY + flare), radius: flare,
            startAngle: .degrees(-90), delta: .degrees(90))
        path.addLine(to: left(0, 1.5287))
        path.addCurve(to: left(0.0749, 0.6315), control1: left(0, 1.0885), control2: left(0, 0.8684))
        path.addCurve(to: left(0.6315, 0.0749), control1: left(0.1691, 0.3728), control2: left(0.3728, 0.1691))
        path.addCurve(to: left(1.5287, 0), control1: left(0.8684, 0), control2: left(1.0885, 0))
        path.addLine(to: right(1.5287, 0))
        path.addCurve(to: right(0.6315, 0.0749), control1: right(1.0885, 0), control2: right(0.8684, 0))
        path.addCurve(to: right(0.0749, 0.6315), control1: right(0.3728, 0.1691), control2: right(0.1691, 0.3728))
        path.addCurve(to: right(0, 1.5287), control1: right(0, 0.8684), control2: right(0, 1.0885))
        path.addRelativeArc(
            center: CGPoint(x: body.maxX + flare, y: body.minY + flare), radius: flare,
            startAngle: .degrees(180), delta: .degrees(90))
        path.closeSubpath()
        return path
    }
}
