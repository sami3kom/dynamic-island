import AppKit
import Observation
import SwiftUI

/// The "mini SpringBoard": owns the panel, the state machine, hover tracking,
/// click-through, peeks and swipe gestures. Modules talk to it only through
/// `ModuleRegistry`.
@MainActor
@Observable
final class IslandController {
    // MARK: Public state (read by IslandView)

    private(set) var state: IslandState = .collapsed
    private(set) var metrics: IslandMetrics
    private(set) var activeModule: (any IslandModule)?
    /// Natural height of the expanded module content (measured by the view).
    private(set) var expandedContentHeight: CGFloat = 96

    var geometry: IslandGeometry {
        metrics.geometry(for: state, expandedContentHeight: expandedContentHeight,
                         compactSide: compactSide)
    }

    /// Compact slot width for the active module (symmetric around the notch).
    var compactSide: CGFloat { activeModule?.compactSideWidth ?? metrics.compactSide }

    var stylePreference: IslandStylePreference = AppSettings.shared.style {
        didSet { AppSettings.shared.style = stylePreference; rebuild() }
    }

    // MARK: Private

    @ObservationIgnored private var panel: IslandPanel?
    @ObservationIgnored private var screen: NSScreen?
    @ObservationIgnored private var monitors: [Any] = []
    @ObservationIgnored private var screenObserver: NSObjectProtocol?
    @ObservationIgnored private var hoverTask: Task<Void, Never>?
    @ObservationIgnored private var peekTask: Task<Void, Never>?
    @ObservationIgnored private var isHovering = false
    @ObservationIgnored private var swipeAccumulator: CGFloat = 0
    @ObservationIgnored private var lastSwipe = Date.distantPast

    init() {
        let screen = NSScreen.islandScreen ?? NSScreen.screens[0]
        self.screen = screen
        self.metrics = IslandMetrics(screen: screen, preference: AppSettings.shared.style)
    }

    // MARK: Lifecycle

    func start() {
        rebuild()
        installMonitors()
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.rebuild() }
        }
    }

    private func rebuild() {
        guard let screen = NSScreen.islandScreen else { return }
        self.screen = screen
        metrics = IslandMetrics(screen: screen, preference: stylePreference)

        let size = metrics.panelSize
        let frame = NSRect(x: screen.frame.midX - size.width / 2,
                           y: screen.frame.maxY - size.height,
                           width: size.width, height: size.height)

        if panel == nil {
            let panel = IslandPanel(contentRect: frame)
            let host = IslandHostingView(rootView: IslandView(controller: self))
            host.autoresizingMask = [.width, .height]
            panel.contentView = host
            self.panel = panel
        }
        panel?.setFrame(frame, display: true)
        panel?.contentView?.frame = NSRect(origin: .zero, size: size)
        panel?.orderFrontRegardless()
        fitPanel(immediately: true)
        updateMouseInteraction()
    }

    // MARK: Panel footprint

    @ObservationIgnored private var shrinkTask: Task<Void, Never>?

    /// Keep the (invisible) window only as big as the island needs, so it never
    /// overlaps other floating windows. Grows BEFORE an opening animation;
    /// shrinks only AFTER a closing animation has finished.
    private func fitPanel(for upcoming: IslandState? = nil, immediately: Bool = false) {
        guard let screen, let panel else { return }
        let state = upcoming ?? self.state
        let target: CGSize
        if state >= .peek {
            target = metrics.panelSize
        } else {
            let g = metrics.geometry(for: .compact, expandedContentHeight: 0, compactSide: compactSide)
            target = CGSize(width: g.size.width + 80, height: g.size.height + metrics.topInset + 24)
        }
        let apply = { [weak self] in
            guard let self, let panel = self.panel, let screen = self.screen else { return }
            let frame = NSRect(x: screen.frame.midX - target.width / 2, y: screen.frame.maxY - target.height,
                               width: target.width, height: target.height)
            if panel.frame != frame { panel.setFrame(frame, display: false) }
        }
        shrinkTask?.cancel()
        let growing = target.width >= panel.frame.width && target.height >= panel.frame.height
        if immediately || growing || state >= .peek {
            apply()
        } else {
            shrinkTask = Task { @MainActor in
                try? await Task.sleep(for: .seconds(0.7))
                guard !Task.isCancelled else { return }
                apply()
            }
        }
        _ = screen
    }

    // MARK: State machine

    private var restingState: IslandState {
        activeModule == nil ? .collapsed : .compact
    }

    func setState(_ newState: IslandState) {
        guard newState != state else { return }
        if newState >= .peek { fitPanel(for: newState) }   // make room first, then animate into it
        withAnimation(newState > state ? Motion.open : Motion.close) {
            state = newState
        }
        fitPanel()
        updateMouseInteraction()
    }

    func toggleExpanded() {
        setState(state == .expanded ? restingState : .expanded)
    }

    func setActiveModule(_ module: (any IslandModule)?) {
        guard module?.id != activeModule?.id else { return }
        withAnimation(Motion.open) { activeModule = module }
        if state != .expanded { setState(restingState) }
        fitPanel()   // compact width depends on the module
    }

    func updateExpandedContentHeight(_ h: CGFloat) {
        let h = h.rounded()
        guard abs(h - expandedContentHeight) > 0.5 else { return }
        withAnimation(Motion.resize) { expandedContentHeight = h }
    }

    /// System-initiated announcement: show the medium "peek" banner, then
    /// return to rest. Never interrupts the user (hovering / expanded).
    func peek(duration: TimeInterval? = nil) {
        let duration = duration ?? AppSettings.shared.peekDuration
        guard !isHovering, state < .peek, activeModule?.peekView() != nil else { return }
        setState(.peek)
        peekTask?.cancel()
        peekTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(duration))
            guard !Task.isCancelled, let self, !self.isHovering else { return }
            self.setState(self.restingState)
        }
    }

    // MARK: Hover, click-through, swipe

    private func installMonitors() {
        let move: (NSEvent) -> Void = { [weak self] _ in
            MainActor.assumeIsolated { self?.updateMouseInteraction() }
        }
        if let g = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged], handler: move) {
            monitors.append(g)
        }
        if let l = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged], handler: { e in
            move(e); return e
        }) {
            monitors.append(l)
        }
        // Scroll events only reach us while the cursor is over the island.
        if let s = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel, handler: { [weak self] e in
            MainActor.assumeIsolated { self?.handleScroll(e) }
            return e
        }) {
            monitors.append(s)
        }
    }

    /// Two-finger horizontal swipe on the island → module.handleSwipe.
    private func handleScroll(_ e: NSEvent) {
        // Vertical → continuous control (volume). Mouse wheels report lines, not points.
        if abs(e.scrollingDeltaY) > abs(e.scrollingDeltaX) {
            var dy = e.scrollingDeltaY * (e.hasPreciseScrollingDeltas ? 1 : 8)
            if e.isDirectionInvertedFromDevice { dy = -dy }   // natural scrolling → "fingers up" is positive
            activeModule?.handleVerticalScroll(dy)
            return
        }
        if e.phase == .began { swipeAccumulator = 0 }
        swipeAccumulator += e.scrollingDeltaX
        guard abs(swipeAccumulator) > 60, Date().timeIntervalSince(lastSwipe) > 0.6 else { return }
        lastSwipe = Date()
        let dir: SwipeDirection = swipeAccumulator < 0 ? .left : .right
        swipeAccumulator = 0
        activeModule?.handleSwipe(dir)
    }

    private func updateMouseInteraction() {
        guard let screen, let panel else { return }
        var hot = metrics.screenRect(for: geometry, on: screen)
        // Collapsed notch: also react on the menu-bar strip right beside it.
        if state == .collapsed { hot = hot.insetBy(dx: -8, dy: 0) }
        let inside = hot.insetBy(dx: -2, dy: -2).contains(NSEvent.mouseLocation)
        panel.ignoresMouseEvents = !inside

        guard inside != isHovering else { return }
        isHovering = inside
        if inside { peekTask?.cancel() }
        hoverTask?.cancel()
        hoverTask = Task { [weak self] in
            let delay = inside ? Motion.hoverOpenDelay : Motion.hoverCloseDelay
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self else { return }
            self.setState(inside ? .expanded : self.restingState)
        }
    }
}

enum SwipeDirection { case left, right }
