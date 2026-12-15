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
            // Privacy dots ride just outside the island's right edge, centered on the band.

            if state == .compact, let second = controller.secondaryModule, let mini = second.minimalView() {
                // Left by default: the menu bar icons on the right stay uncovered.
                let left = AppSettings.shared.bubbleOnLeft
                let side: CGFloat = left ? -1 : 1
                let anchor: UnitPoint = left ? .trailing : .leading
                SecondaryBubble(content: mini, size: m.bubbleSize, attached: m.style == .notch)
                    .id(second.id)
                    .offset(x: side * (g.size.width / 2 + m.bubbleGap + m.bubbleSize.width / 2))
                    .transition(.asymmetric(
                        insertion: .scale(scale: 0.4, anchor: anchor).combined(with: .opacity)
                            .combined(with: .offset(x: -side * m.bubbleSize.width)),
                        removal: .scale(scale: 0.4, anchor: anchor).combined(with: .opacity)
                            .combined(with: .offset(x: -side * m.bubbleSize.width))))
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
                                .frame(width: controller.slotWidth, height: m.core.height)
                            Spacer(minLength: m.compactCenterGap)
                            (module?.compactTrailing() ?? AnyView(EmptyView()))
                                .frame(width: controller.slotWidth, height: m.core.height)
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
            let fwd = controller.pagesForward
            VStack(spacing: 0) {
                // Notch style: the header lives in the band beside the camera.
                ZStack {
                    Color.clear
                    if m.style == .notch {
                        PageHeader(title: current?.cardTitle, pages: options.map(\.id),
                                   selectedID: current?.id, notchWidth: m.core.width,
                                   onSettings: { controller.onOpenSettings?() }) {
                            controller.selectModule($0)
                        }
                    }
                }
                .frame(height: m.expandedTopClearance)

                VStack(spacing: 10) {
                    if m.style != .notch {
                        PageHeader(title: current?.cardTitle, pages: options.map(\.id),
                                   selectedID: current?.id, notchWidth: 0,
                                   onSettings: { controller.onOpenSettings?() }) {
                            controller.selectModule($0)
                        }
                    }
                    // Cards slide sideways, in the direction you paged.
                    (current?.expanded() ?? AnyView(PlaceholderExpanded()))
                        .id(current?.id ?? "none")
                        .transition(.asymmetric(
                            insertion: .offset(x: fwd ? 44 : -44).combined(with: .opacity).animation(Motion.page),
                            removal: .offset(x: fwd ? -44 : 44).combined(with: .opacity).animation(Motion.page)))
                }
                .frame(width: controller.expandedWidth - m.expandedPadding * 2)
                // Drag-to-page: the card rides the fingers and fades a little.
                .offset(x: controller.pageDrag)
                .opacity(1 - min(abs(controller.pageDrag) / m.expandedWidth, 0.6))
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
        let _ = controller.accessoryTick
        let column = controller.accessoryColumn
        let slot = module == nil ? max(0, controller.compactSide - column) : controller.slotWidth
        HStack(spacing: 0) {
            Color.clear.frame(width: column)
            (module?.compactLeading() ?? AnyView(EmptyView()))
                .frame(width: slot, height: m.core.height)
                .transition(.islandCompact(from: .trailing))
            Color.clear.frame(width: m.compactCenterGap)
            (module?.compactTrailing() ?? AnyView(EmptyView()))
                .frame(width: slot, height: m.core.height)
                .transition(.islandCompact(from: .leading))
            // Privacy dot lives inside the island's right end (like iOS).
            ZStack {
                if column > 0, let dots = controller.accessory?() { dots }
            }
            .frame(width: column, height: m.core.height, alignment: .leading)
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

/// Header of the open island, no icons: the card's name on one side of the
/// camera, page dots on the other. Click a dot, or swipe with two fingers.
private struct PageHeader: View {
    let title: String?
    let pages: [String]
    let selectedID: String?
    let notchWidth: CGFloat
    let onSettings: () -> Void
    let onSelect: (String) -> Void

    var body: some View {
        HStack(spacing: 0) {
            ZStack(alignment: .leading) {
                if let title {
                    Text(title)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(IslandType.primary)
                        .lineLimit(1)
                        .id(title)
                        .transition(.asymmetric(insertion: .offset(y: 6).combined(with: .opacity),
                                                removal: .offset(y: -6).combined(with: .opacity)))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .animation(Motion.page, value: title)

            Color.clear.frame(width: notchWidth + 12, height: 1)

            HStack(spacing: 0) {
                Spacer(minLength: 0)
                if pages.count > 1 {
                    PageDots(pages: pages, selectedID: selectedID, onSelect: onSelect)
                }
                SettingsGear(action: onSettings)
                    .padding(.leading, pages.count > 1 ? 6 : 0)
            }
            .frame(maxWidth: .infinity)
        }
        .padding(.horizontal, 2)
    }
}

/// Settings, tucked after the page dots: as faint as an unselected dot,
/// it brightens under the pointer.
private struct SettingsGear: View {
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Image(systemName: "gearshape.fill")
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(.white.opacity(hover ? 0.85 : 0.28))
            .padding(4)                    // bigger target, same look
            .contentShape(Rectangle())
            .onTapGesture(perform: action)
            .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hover = h } }
            .help("Settings")
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Settings")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { action() }
    }
}

/// iOS-style page indicator: the current page is a short bar, others dots.
private struct PageDots: View {
    let pages: [String]
    let selectedID: String?
    let onSelect: (String) -> Void
    @State private var hover = false

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(pages.enumerated()), id: \.element) { i, id in
                let on = id == selectedID
                Capsule()
                    .fill(.white.opacity(on ? 0.95 : (hover ? 0.45 : 0.28)))
                    .frame(width: on ? 14 : 5, height: 5)
                    .padding(.horizontal, 2.5)        // same look, bigger target
                    .padding(.vertical, 7)
                    .contentShape(Rectangle())
                    .onTapGesture { onSelect(id) }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Card \(i + 1) of \(pages.count)")
                    .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
                    .accessibilityAction { onSelect(id) }
            }
        }
        .animation(Motion.page, value: selectedID)
        .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hover = h } }
    }
}

/// Shown when expanded with no active module.
private struct PlaceholderExpanded: View {
    var body: some View {
        VStack(spacing: 3) {
            Text("Nothing running")
                .font(IslandType.title)
            Text("Music, timers and meetings appear here")
                .font(IslandType.footnote)
                .foregroundStyle(IslandType.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
    }
}
