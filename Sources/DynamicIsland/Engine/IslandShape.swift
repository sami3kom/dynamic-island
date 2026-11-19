import SwiftUI

/// One shape for both styles so SwiftUI can morph it smoothly.
///
/// - Notch style (`attached = true`): flat top glued to the screen edge, concave
///   "shoulders" at the top corners, rounded bottom corners.
///   Path adapted from DynamicNotchKit's NotchShape (MIT, © 2025 Kai Azim).
/// - Island style (`attached = false`): continuous rounded rectangle; becomes a
///   capsule when `bottomRadius == height / 2` (iPhone Dynamic Island).
struct IslandShape: Shape {
    var shoulderRadius: CGFloat
    var bottomRadius: CGFloat
    var attached: Bool

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { .init(shoulderRadius, bottomRadius) }
        set {
            shoulderRadius = newValue.first
            bottomRadius = newValue.second
        }
    }

    func path(in rect: CGRect) -> Path {
        guard attached else {
            let r = min(bottomRadius, rect.height / 2, rect.width / 2)
            return RoundedRectangle(cornerRadius: r, style: .continuous).path(in: rect)
        }

        let s = shoulderRadius
        let b = min(bottomRadius, rect.height - s, (rect.width - 2 * s) / 2)
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        // left shoulder (concave, flows into the bezel)
        p.addQuadCurve(to: CGPoint(x: rect.minX + s, y: rect.minY + s),
                       control: CGPoint(x: rect.minX + s, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.minX + s, y: rect.maxY - b))
        // bottom-left corner
        p.addQuadCurve(to: CGPoint(x: rect.minX + s + b, y: rect.maxY),
                       control: CGPoint(x: rect.minX + s, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.maxX - s - b, y: rect.maxY))
        // bottom-right corner
        p.addQuadCurve(to: CGPoint(x: rect.maxX - s, y: rect.maxY - b),
                       control: CGPoint(x: rect.maxX - s, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.maxX - s, y: rect.minY + s))
        // right shoulder
        p.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY),
                       control: CGPoint(x: rect.maxX - s, y: rect.minY))
        p.closeSubpath()
        return p
    }
}
