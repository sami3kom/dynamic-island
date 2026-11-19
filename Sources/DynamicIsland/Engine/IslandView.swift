import SwiftUI

/// Shared namespace so modules can tag elements (e.g. the artwork) with
/// `.islandMatched("artwork")` and have them FLY between compact → peek →
/// expanded instead of fading in and out.
private struct IslandNamespaceKey: EnvironmentKey {
    static let defaultValue: Namespace.ID? = nil
}

extension EnvironmentValues {
    var islandNamespace: Namespace.ID? {
        get { self[IslandNamespaceKey.self] }
        set { self[IslandNamespaceKey.self] = newValue }
    }
}

private struct IslandMatched: ViewModifier {
    let id: String
    @Environment(\.islandNamespace) private var ns
    func body(content: Content) -> some View {
        if let ns {
            content.matchedGeometryEffect(id: id, in: ns)
        } else {
            content
        }
    }
}

extension View {
    /// Morph this element between island states (same id in each state's view).
    func islandMatched(_ id: String) -> some View { modifier(IslandMatched(id: id)) }
}

/// Root SwiftUI view. One black shape whose size/radius morph between states;
/// content is layered on top with its own (delayed) transitions.
struct IslandView: View {
    let controller: IslandController
    @Namespace private var ns

    var body: some View {
        let m = controller.metrics
        let state = controller.state
        let g = controller.geometry

        ZStack(alignment: .top) {
            content(metrics: m, state: state, geometry: g)
        }
        .environment(\.islandNamespace, ns)
        .frame(width: g.size.width, height: g.size.height, alignment: .top)
        .background {
            // Oversized so spring overshoot never shows a gap.
            Rectangle().fill(.black).padding(-40)
        }
        .clipShape(IslandShape(shoulderRadius: g.shoulder,
                               bottomRadius: g.radius,
                               attached: m.style == .notch))
        .shadow(color: .black.opacity(state >= .peek ? 0.4 : 0), radius: 14, y: 6)
        .contentShape(Rectangle())
        .onTapGesture { if state != .expanded { controller.setState(.expanded) } }
        .padding(.top, m.topInset)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    @ViewBuilder
    private func content(metrics m: IslandMetrics, state: IslandState, geometry g: IslandGeometry) -> some View {
        let module = controller.activeModule

        switch state {
        case .collapsed:
            EmptyView()

        case .compact:
            HStack(spacing: 0) {
                (module?.compactLeading() ?? AnyView(EmptyView()))
                    .frame(width: controller.compactSide, height: m.core.height)
                    .transition(.islandCompact(from: .trailing))
                Color.clear.frame(width: m.compactCenterGap)
                (module?.compactTrailing() ?? AnyView(EmptyView()))
                    .frame(width: controller.compactSide, height: m.core.height)
                    .transition(.islandCompact(from: .leading))
            }
            .padding(.horizontal, g.shoulder)
            .foregroundStyle(.white)

        case .peek:
            VStack(spacing: 0) {
                Color.clear.frame(height: m.style == .notch ? m.core.height : 6)
                (module?.peekView() ?? AnyView(EmptyView()))
                    .frame(height: m.peekContentHeight)
                    .padding(.horizontal, 10)
            }
            .padding(.horizontal, g.shoulder)
            .foregroundStyle(.white)
            .transition(.islandPeek)

        case .expanded:
            VStack(spacing: 0) {
                Color.clear.frame(height: m.expandedTopClearance)
                (module?.expanded() ?? AnyView(PlaceholderExpanded()))
                    .frame(width: m.expandedWidth - m.expandedPadding * 2)
                    .fixedSize(horizontal: false, vertical: true)
                    .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { h in
                        controller.updateExpandedContentHeight(h)
                    }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, g.shoulder + m.expandedPadding)
            .foregroundStyle(.white)
            .transition(.islandExpanded)
        }
    }
}

/// Shown when expanded with no active module.
private struct PlaceholderExpanded: View {
    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: "sparkles")
                .font(.system(size: 18, weight: .semibold))
            Text("Nothing running")
                .font(.system(size: 13, weight: .semibold))
            Text("Play something to see Now Playing")
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.55))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
    }
}
