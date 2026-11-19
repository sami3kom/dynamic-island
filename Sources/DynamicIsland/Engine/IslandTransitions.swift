import SwiftUI

/// Content transitions in the iPhone style: blur + scale from the top + fade.
/// (Same idea DynamicNotchKit uses; written from scratch here.)
private struct BlurScale: ViewModifier {
    let blur: CGFloat
    let scaleX: CGFloat
    let scaleY: CGFloat
    let anchor: UnitPoint

    func body(content: Content) -> some View {
        content
            .blur(radius: blur)
            .scaleEffect(x: scaleX, y: scaleY, anchor: anchor)
    }
}

extension AnyTransition {
    /// Expanded content: grows down from the top of the island.
    static var islandExpanded: AnyTransition {
        .asymmetric(
            insertion: .modifier(
                active: BlurScale(blur: 10, scaleX: 0.9, scaleY: 0.6, anchor: .top),
                identity: BlurScale(blur: 0, scaleX: 1, scaleY: 1, anchor: .top)
            )
            .combined(with: .opacity)
            .animation(Motion.contentIn),
            removal: .opacity.animation(Motion.contentOut)
        )
    }

    /// Peek banner: drops in from the notch with a slight blur, leaves quickly.
    static var islandPeek: AnyTransition {
        .asymmetric(
            insertion: .modifier(
                active: BlurScale(blur: 8, scaleX: 0.92, scaleY: 0.7, anchor: .top),
                identity: BlurScale(blur: 0, scaleX: 1, scaleY: 1, anchor: .top)
            )
            .combined(with: .opacity)
            .animation(Motion.contentIn),
            removal: .modifier(
                active: BlurScale(blur: 6, scaleX: 1, scaleY: 0.85, anchor: .top),
                identity: BlurScale(blur: 0, scaleX: 1, scaleY: 1, anchor: .top)
            )
            .combined(with: .opacity)
            .animation(Motion.contentOut)
        )
    }

    /// Compact side content: slides out from behind the notch.
    static func islandCompact(from anchor: UnitPoint) -> AnyTransition {
        .asymmetric(
            insertion: .modifier(
                active: BlurScale(blur: 8, scaleX: 0.2, scaleY: 1, anchor: anchor),
                identity: BlurScale(blur: 0, scaleX: 1, scaleY: 1, anchor: anchor)
            )
            .combined(with: .opacity)
            .animation(Motion.contentIn),
            removal: .opacity.animation(Motion.contentOut)
        )
    }
}
