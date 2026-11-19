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
            island(metrics: m, state: state, geometry: g)
            if state == .compact, let second = controller.secondaryModule, let mini = second.minimalView() {
                SecondaryBubble(content: mini, size: m.bubbleSize, attached: m.style == .notch)
                    .id(second.id)
                    .offset(x: g.size.width / 2 + m.bubbleGap + m.bubbleSize.width / 2)
                    .transition(.asymmetric(
                        insertion: .scale(scale: 0.4, anchor: .leading).combined(with: .opacity)
                            .combined(with: .offset(x: -m.bubbleSize.width)),
                        removal: .scale(scale: 0.4, anchor: .leading).combined(with: .opacity)
                            .combined(with: .offset(x: -m.bubbleSize.width))))
                    .onTapGesture {
                        controller.selectModule(second.id)
                        controller.setState(.expanded)
                    }
            }
        }
        .padding(.top, m.topInset)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private func island(metrics m: IslandMetrics, state: IslandState, geometry g: IslandGeometry) -> some View {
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
    }

    @ViewBuilder
    private func content(metrics m: IslandMetrics, state: IslandState, geometry g: IslandGeometry) -> some View {
        let module = controller.activeModule

        switch state {
        case .collapsed:
            EmptyView()

        case .compact:
            band(module, metrics: m)
                .padding(.horizontal, g.shoulder)
                .foregroundStyle(.white)

        case .peek:
            let announcer = controller.announcer
            let style = announcer?.peekStyle ?? .rich
            // Someone else is announcing → the band keeps showing the current
            // activity (music art + equalizer stay put), the banner slides under it.
            let keepBand = m.style == .notch && module != nil && announcer?.id != module?.id
            VStack(spacing: 0) {
                ZStack {
                    Color.clear
                    if keepBand {
                        // Slots follow the wider shape, lined up with the banner's columns.
                        HStack(spacing: 0) {
                            (module?.compactLeading() ?? AnyView(EmptyView()))
                                .frame(width: controller.compactSide, height: m.core.height)
                            Spacer(minLength: m.compactCenterGap)
                            (module?.compactTrailing() ?? AnyView(EmptyView()))
                                .frame(width: controller.compactSide, height: m.core.height)
                        }
                        .padding(.horizontal, 5)
                        .transition(.opacity)
                    }
                }
                .frame(height: m.style == .notch ? m.core.height : 5)
                ZStack {
                    (announcer?.peekView() ?? AnyView(EmptyView()))
                        .id(announcer?.id ?? "none")
                        .transition(.opacity.combined(with: .scale(scale: 0.96)))
                }
                .frame(height: m.peekContentHeight(style))
                .padding(.horizontal, style == .rich ? 10 : 12)
                .animation(Motion.resize, value: announcer?.id)
            }
            .padding(.horizontal, g.shoulder)
            .foregroundStyle(.white)
            .transition(.islandPeek)

        case .expanded:
            let options = controller.switcherModules
            let current = controller.expandedModule
            let showSwitcher = options.count > 1
            VStack(spacing: 0) {
                // Notch style: the switcher lives in the band beside the camera.
                ZStack {
                    Color.clear
                    if showSwitcher, m.style == .notch {
                        ModuleSwitcher(modules: options, selectedID: current?.id, notchWidth: m.core.width) {
                            controller.selectModule($0)
                        }
                    }
                }
                .frame(height: m.expandedTopClearance)

                VStack(spacing: 10) {
                    if showSwitcher, m.style != .notch {
                        ModuleSwitcher(modules: options, selectedID: current?.id, notchWidth: 0) {
                            controller.selectModule($0)
                        }
                    }
                    (current?.expanded() ?? AnyView(PlaceholderExpanded()))
                        .id(current?.id ?? "none")
                        .transition(.asymmetric(
                            insertion: .opacity.combined(with: .scale(scale: 0.97, anchor: .top)).animation(Motion.contentIn),
                            removal: .opacity.animation(Motion.contentOut)))
                }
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

extension IslandView {
    /// The strip beside the camera: leading slot · notch gap · trailing slot.
    @ViewBuilder
    fileprivate func band(_ module: (any IslandModule)?, metrics m: IslandMetrics) -> some View {
        HStack(spacing: 0) {
            (module?.compactLeading() ?? AnyView(EmptyView()))
                .frame(width: controller.compactSide, height: m.core.height)
                .transition(.islandCompact(from: .trailing))
            Color.clear.frame(width: m.compactCenterGap)
            (module?.compactTrailing() ?? AnyView(EmptyView()))
                .frame(width: controller.compactSide, height: m.core.height)
                .transition(.islandCompact(from: .leading))
        }
        .frame(maxWidth: .infinity)
    }
}

/// Second activity: a small tab beside the island (iOS "minimal").
private struct SecondaryBubble: View {
    let content: AnyView
    let size: CGSize
    let attached: Bool

    var body: some View {
        content
            .frame(width: size.width, height: size.height)
            .foregroundStyle(.white)
            .background(.black)
            .clipShape(IslandShape(shoulderRadius: attached ? 4 : 0,
                                   bottomRadius: attached ? size.height * 0.42 : size.height / 2,
                                   attached: attached))
            .contentShape(Rectangle())
    }
}

/// Module icons beside the camera: first half on the left, rest on the right,
/// so the band stays balanced around the notch.
private struct ModuleSwitcher: View {
    let modules: [any IslandModule]
    let selectedID: String?
    let notchWidth: CGFloat
    let onSelect: (String) -> Void

    var body: some View {
        let split = (modules.count + 1) / 2
        HStack(spacing: 0) {
            HStack(spacing: 3) { ForEach(Array(modules.prefix(split)), id: \.id) { icon($0) } }
            Spacer(minLength: notchWidth + 8)
            HStack(spacing: 3) { ForEach(Array(modules.dropFirst(split)), id: \.id) { icon($0) } }
        }
        .frame(maxWidth: .infinity)
    }

    private func icon(_ m: any IslandModule) -> some View {
        let selected = m.id == selectedID
        return Button { onSelect(m.id) } label: {
            Image(systemName: m.switcherSymbol ?? "circle")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(.white.opacity(selected ? 1 : 0.45))
                .frame(width: 22, height: 20)
                .background(Capsule().fill(.white.opacity(selected ? 0.16 : 0)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .animation(.snappy(duration: 0.2), value: selected)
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
