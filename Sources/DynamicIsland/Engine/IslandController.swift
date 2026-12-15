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
    /// Second ongoing activity, shown as a small bubble beside the island.
    private(set) var secondaryModule: (any IslandModule)?
    /// Module whose banner is showing under the band (peek state).
    private(set) var announcer: (any IslandModule)?
    /// Module picked in the expanded card's switcher (nil = the active one).
    private(set) var selectedModuleID: String?
    /// Provided by the registry: modules that can be switched to.
    @ObservationIgnored var switcherSource: (() -> [any IslandModule])?

    var switcherModules: [any IslandModule] { switcherSource?() ?? [] }

    /// What the expanded card shows: the picked module, else the active one,
    /// else the first switchable one (so hovering an idle notch is useful).
    var expandedModule: (any IslandModule)? {
        let options = switcherModules
        if let id = selectedModuleID,
           let m = options.first(where: { $0.id == id })
            ?? [activeModule, secondaryModule, pinnedModule].compactMap({ $0 }).first(where: { $0.id == id }) {
            return m
        }
        if let a = activeModule, a.pageTitle != nil { return a }
        return options.first ?? activeModule
    }

    /// Whether a banner shown right now would be seen (used to decide
    /// whether macOS's own notification banner may be hidden).
    var canShowBanner: Bool { state <= .peek && !isHovering && !isHiddenForFullScreen }

    /// Direction of the last page change (drives the slide).
    private(set) var pagesForward = true

    func selectModule(_ id: String) {
        guard id != expandedModule?.id else { return }
        // Not open yet (bubble click, file drag): just open on it.
        guard state == .expanded else { selectedModuleID = id; return }
        let pages = switcherModules.map(\.id)
        if let from = expandedModule.flatMap({ pages.firstIndex(of: $0.id) }), let to = pages.firstIndex(of: id) {
            pagesForward = to > from
        } else {
            pagesForward = true
        }
        // Let the outgoing card pick up the direction before it leaves.
        DispatchQueue.main.async { [weak self] in
            withAnimation(Motion.page) { self?.selectedModuleID = id }
        }
    }

    /// Next / previous card (two-finger swipe in the expanded island).
    func page(_ step: Int) {
        let pages = switcherModules
        guard pages.count > 1, let cur = expandedModule,
              let i = pages.firstIndex(where: { $0.id == cur.id }) else { return }
        let j = i + step
        guard pages.indices.contains(j) else { return }
        selectModule(pages[j].id)
    }

    /// A module opened from its banner that isn't in the switcher (volume).
    @ObservationIgnored private var pinnedModule: (any IslandModule)?

    /// Width of the open island for the card showing (Mirror can widen it).
    var expandedWidth: CGFloat { (metrics.expandedWidth * (expandedModule?.expandedWidthScale ?? 1)).rounded() }

    /// Two-finger click on the island: menu built by the app.
    @ObservationIgnored var contextMenu: (() -> NSMenu)?

    /// Natural height of the expanded module content (measured by the view).
    private(set) var expandedContentHeight: CGFloat = 96

    var geometry: IslandGeometry {
        metrics.geometry(for: state, expandedContentHeight: expandedContentHeight,
                         compactSide: compactSide, peekStyle: announcer?.peekStyle ?? .rich,
                         expandedWidth: expandedWidth)
    }

    /// Width of each content slot beside the notch (the module's own size).
    var slotWidth: CGFloat {
        activeModule.map { $0.compactSideWidth ?? metrics.compactSide } ?? 0
    }
    /// Room for the privacy dot inside the island's right end (mirrored on
    /// the left so the island stays centered on the camera).
    var accessoryColumn: CGFloat { hasAccessory ? 14 : 0 }
    /// Each compact side of the shape: slot + dot column.
    var compactSide: CGFloat {
        let side = slotWidth + accessoryColumn
        return side > 0 ? side : metrics.compactSide
    }
    var hasAccessory: Bool { accessoryActive?() ?? false }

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
    @ObservationIgnored private var lastMouse = NSPoint(x: -1, y: -1)
    @ObservationIgnored private var verticalAccumulator: CGFloat = 0
    @ObservationIgnored private var lastPressureStage = 0
    /// Force click on the island (set by the app: play / pause).
    @ObservationIgnored var onForceClick: (() -> Void)?
    /// The gear in the open island's header (set by the app: open Settings).
    @ObservationIgnored var onOpenSettings: (() -> Void)?

    // MARK: Full screen

    @ObservationIgnored private let fullScreen = FullScreenMonitor()
    /// Modules still allowed to appear while an app is in full screen
    /// (the volume / brightness HUD), decided by the app.
    @ObservationIgnored var showsInFullScreen: ((any IslandModule) -> Bool)?
    /// Small indicator inside the island's right end (privacy dots).
    @ObservationIgnored var accessory: (() -> AnyView?)?
    @ObservationIgnored var accessoryActive: (() -> Bool)?

    /// The accessory appeared / went away: re-rest at the right size.
    func accessoryChanged() {
        if state < .peek { setState(restingState) }
        withAnimation(Motion.resize) { accessoryTick += 1 }
        fitPanel()
    }
    /// Bumped to re-render when the accessory changes.
    private(set) var accessoryTick = 0
    /// The island is stepping aside for a full-screen app.
    private(set) var isHiddenForFullScreen = false

    init() {
        // No display yet (e.g. lid closed at login): use a stand-in; the real
        // one is picked up on the next screen change.
        let screen = NSScreen.islandScreen ?? NSScreen.screens.first ?? NSScreen()
        self.screen = screen
        self.metrics = IslandMetrics(screen: screen, preference: AppSettings.shared.style,
                                     sizeScale: AppSettings.shared.islandSize.scale)
    }

    // MARK: Lifecycle

    func start() {
        rebuild()
        installMonitors()
        fullScreen.onChange = { [weak self] _ in self?.applyVisibility() }
        fullScreen.screen = screen
        fullScreen.start()
        AppSettings.onDisplayChange = { [weak self] in
            self?.rebuild()
            self?.applyVisibility()
        }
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
        if fullScreen.screen?.displayID != screen.displayID { fullScreen.screen = screen }
        metrics = IslandMetrics(screen: screen, preference: stylePreference,
                                sizeScale: AppSettings.shared.islandSize.scale)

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

    /// Shows or hides the whole island for full-screen apps. While hidden,
    /// only modules allowed by `showsInFullScreen` (volume / brightness)
    /// fade in, and nothing reacts to the mouse.
    func applyVisibility() {
        guard let panel else { return }
        let suppressed = AppSettings.shared.hideInFullScreen && fullScreen.isFullScreen
        let exempt = announcer.map { showsInFullScreen?($0) ?? false } ?? false
        let hidden = suppressed && !exempt
        if hidden != isHiddenForFullScreen {
            isHiddenForFullScreen = hidden
            if hidden {
                hoverTask?.cancel()
                isHovering = false
                if state > restingState { setState(restingState) }
            }
        }
        let alpha: CGFloat = hidden ? 0 : 1
        if panel.alphaValue != alpha {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = hidden ? 0.18 : 0.12
                panel.animator().alphaValue = alpha
            }
        }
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
            let bubble = (metrics.bubbleSize.width + metrics.bubbleGap) * 2
            target = CGSize(width: g.size.width + bubble + 80, height: g.size.height + metrics.topInset + 24)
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
        activeModule == nil && !hasAccessory ? .collapsed : .compact
    }

    func setState(_ newState: IslandState, animation: Animation? = nil) {
        guard newState != state else { return }
        // A card that waits for an answer (a Claude prompt) keeps the island open.
        if state == .expanded, newState < .expanded, holdsOpen?() == true { return }
        // Opening while a banner shows → open the card of what is announced.
        if newState == .expanded, state == .peek, selectedModuleID == nil,
           let a = announcer, a.id != activeModule?.id {
            pinnedModule = a
            selectedModuleID = a.id
        }
        if newState >= .peek { fitPanel(for: newState) }   // make room first, then animate into it
        withAnimation(animation ?? (newState > state ? Motion.open : Motion.close)) {
            state = newState
        }
        if newState != .peek { peekTask?.cancel() }   // a click or scroll opened it: don't snap shut later
        if newState < .expanded { selectedModuleID = nil; pinnedModule = nil; pageDrag = 0; isPaging = false }   // next open starts on the active module
        if newState != .peek, announcer != nil {
            announcer = nil
            applyVisibility()
        }
        fitPanel()
        updateMouseInteraction()
    }

    /// Something needs an answer: open on this card and stay open while
    /// `holdsOpen` says so (hovering away, scrolling or clicking can't close it).
    @ObservationIgnored var holdsOpen: (() -> Bool)?

    func present(moduleID: String) {
        hoverTask?.cancel()
        peekTask?.cancel()
        if state == .expanded {
            selectModule(moduleID)
        } else {
            selectedModuleID = moduleID
            setState(.expanded)
        }
    }

    /// The answer was given: go back to rest unless the pointer is on the island.
    func releaseHold() {
        guard state == .expanded, !isHovering else { return }
        setState(restingState)
    }

    func toggleExpanded() {
        setState(state == .expanded ? restingState : .expanded)
    }

    func setActiveModule(_ module: (any IslandModule)?, secondary: (any IslandModule)? = nil) {
        if secondary?.id != secondaryModule?.id {
            withAnimation(Motion.open) { secondaryModule = secondary }
            updateMouseInteraction()
        }
        guard module?.id != activeModule?.id else { return }
        withAnimation(Motion.open) { activeModule = module }
        if state < .peek { setState(restingState) }
        fitPanel()   // compact width depends on the module
        applyVisibility()
    }

    /// Bubble beside the compact island, in screen coordinates (nil = none).
    private var bubbleScreenRect: CGRect? {
        guard let screen, secondaryModule != nil, state == .compact else { return nil }
        let island = metrics.screenRect(for: geometry, on: screen)
        let b = metrics.bubbleSize
        let x = AppSettings.shared.bubbleOnLeft ? island.minX - metrics.bubbleGap - b.width : island.maxX + metrics.bubbleGap
        return CGRect(x: x, y: screen.frame.maxY - metrics.topInset - b.height,
                      width: b.width, height: b.height)
    }

    func updateExpandedContentHeight(_ h: CGFloat) {
        let h = h.rounded()
        guard abs(h - expandedContentHeight) > 0.5 else { return }
        withAnimation(Motion.resize) { expandedContentHeight = h }
    }

    /// System-initiated announcement: a banner slides out under the band
    /// (the band keeps showing the current activity), then the island goes
    /// back to rest. A newer banner replaces the current one. Never
    /// interrupts the user (hovering / expanded).
    func peek(from module: (any IslandModule)? = nil, duration: TimeInterval? = nil) {
        let duration = duration ?? AppSettings.shared.peekDuration
        guard let module = module ?? activeModule, module.peekView() != nil,
              !isHovering, state <= .peek else { return }
        if module.id != announcer?.id {
            if state == .peek {
                withAnimation(Motion.resize) { announcer = module }
            } else {
                announcer = module
            }
            applyVisibility()
        }
        if state != .peek {
            fitPanel(for: .peek)
            setState(.peek)
        }
        peekTask?.cancel()
        peekTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(duration))
            guard !Task.isCancelled, let self, !self.isHovering else { return }
            self.setState(self.restingState)
        }
    }

    // MARK: File drags (Shelf)

    /// Module that receives file drags (the Shelf), set by the app.
    @ObservationIgnored var fileDropModuleID: String?
    /// Told when a file drag starts/stops being over the island.
    @ObservationIgnored var onFileDragChange: ((Bool) -> Void)?
    @ObservationIgnored private var dragChangeCount = 0
    @ObservationIgnored private var isFileDragActive = false
    @ObservationIgnored private var isFileDragOverIsland = false

    /// A drag only counts as a FILE drag if the drag pasteboard changed since
    /// the mouse went down (moving a window doesn't touch it) and holds files.
    private func handleDragEvent(_ e: NSEvent) {
        switch e.type {
        case .leftMouseDown:
            if isFileDragActive { endFileDrag() }        // a missed mouse-up can't leave it stuck
            dragChangeCount = NSPasteboard(name: .drag).changeCount
        case .leftMouseDragged:
            if !isFileDragActive {
                let pb = NSPasteboard(name: .drag)
                guard pb.changeCount != dragChangeCount, pb.types?.contains(.fileURL) == true else { return }
                isFileDragActive = true
            }
            guard let screen, let id = fileDropModuleID, !isHiddenForFullScreen else { return }
            // Generous zone around the notch so the island opens before you hit it.
            let zone = CGRect(x: screen.frame.midX - 260, y: screen.frame.maxY - 120, width: 520, height: 120)
            let over = zone.contains(NSEvent.mouseLocation) ||
                metrics.screenRect(for: geometry, on: screen).contains(NSEvent.mouseLocation)
            if over, !isFileDragOverIsland {
                isFileDragOverIsland = true
                panel?.ignoresMouseEvents = false
                hoverTask?.cancel()
                peekTask?.cancel()
                selectedModuleID = id
                setState(.expanded)
                onFileDragChange?(true)
            }
        case .leftMouseUp:
            endFileDrag()
        default:
            break
        }
    }

    private func endFileDrag() {
        guard isFileDragActive else { return }
        isFileDragActive = false
        let wasOver = isFileDragOverIsland
        isFileDragOverIsland = false
        onFileDragChange?(false)
        guard wasOver, let screen else { return }
        // Dropped or cancelled: close unless the pointer is resting on the island.
        let inside = metrics.screenRect(for: geometry, on: screen).insetBy(dx: -2, dy: -2).contains(NSEvent.mouseLocation)
        isHovering = inside
        if !inside {
            hoverTask?.cancel()
            hoverTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(0.8))
                guard !Task.isCancelled, let self, !self.isHovering else { return }
                self.setState(self.restingState)
            }
        }
        updateMouseInteraction()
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
        // File drags from other apps (Finder, browsers…).
        if let d = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp], handler: { [weak self] e in
            MainActor.assumeIsolated { self?.handleDragEvent(e) }
        }) {
            monitors.append(d)
        }
        // Scroll events only reach us while the cursor is over the island.
        // Force click (press firmly on a Force Touch trackpad) → play / pause.
        if let f = NSEvent.addLocalMonitorForEvents(matching: .pressure, handler: { [weak self] e in
            MainActor.assumeIsolated {
                guard let self, e.window === self.panel else { return }
                if e.stage == 2, self.lastPressureStage < 2, AppSettings.shared.forceClickPlayPause {
                    self.onForceClick?()
                    Haptics.tap()
                }
                self.lastPressureStage = e.stage
            }
            return e
        }) {
            monitors.append(f)
        }
        // Two-finger click (right click) on the island → our menu, nothing else.
        if let r = NSEvent.addLocalMonitorForEvents(matching: .rightMouseDown, handler: { [weak self] e in
            let handled = MainActor.assumeIsolated { () -> Bool in
                guard let self, e.window === self.panel, let menu = self.contextMenu?() else { return false }
                menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
                return true
            }
            return handled ? nil : e
        }) {
            monitors.append(r)
        }
        if let s = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel, handler: { [weak self] e in
            // Only the island's own window (never the Settings window).
            MainActor.assumeIsolated { if let self, e.window === self.panel { self.handleScroll(e) } }
            return e
        }) {
            monitors.append(s)
        }
    }

    /// Two-finger horizontal swipe on the island → module.handleSwipe.
    private func handleScroll(_ e: NSEvent) {
        // Open card + trackpad: the card follows your fingers sideways.
        if isPaging || (state == .expanded && e.hasPreciseScrollingDeltas && e.phase == .began
                        && abs(e.scrollingDeltaX) > abs(e.scrollingDeltaY)
                        && expandedModule?.consumesHorizontalScroll != true) {
            handlePageScroll(e)
            return
        }
        if state == .expanded, e.momentumPhase != [] { return }
        // Mouse wheel on the open island: like the trackpad swipe, it moves
        // between cards. Wheel down (or right) = next card, up (or left) = previous.
        if state == .expanded, !e.hasPreciseScrollingDeltas {
            handleWheelPaging(e)
            return
        }
        // Vertical: scrolling UP tucks the island away (fast). Down does nothing.
        // (Volume is on the keys and the sliders, never on scroll.)
        if abs(e.scrollingDeltaY) > abs(e.scrollingDeltaX) {
            var dy = e.scrollingDeltaY * (e.hasPreciseScrollingDeltas ? 1 : 8)   // wheels report lines
            if e.isDirectionInvertedFromDevice { dy = -dy }   // "fingers / wheel up" is positive
            if e.phase == .began || !e.hasPreciseScrollingDeltas { verticalAccumulator = 0 }
            guard dy > 0, state >= .peek else { return }
            verticalAccumulator += dy
            if verticalAccumulator > (e.hasPreciseScrollingDeltas ? 12 : 4) {
                verticalAccumulator = 0
                hoverTask?.cancel()
                setState(restingState, animation: Motion.quickClose)
                Haptics.tick()
            }
            return
        }
        if e.phase == .began { swipeAccumulator = 0 }
        swipeAccumulator += e.scrollingDeltaX
        guard abs(swipeAccumulator) > 60, Date().timeIntervalSince(lastSwipe) > 0.6 else { return }
        lastSwipe = Date()
        let dir: SwipeDirection = swipeAccumulator < 0 ? .left : .right
        swipeAccumulator = 0
        // Open card → swipe pages between cards; resting → the module's gesture.
        if state == .expanded {
            if expandedModule?.consumesHorizontalScroll != true { page(dir == .left ? 1 : -1) }
        } else if AppSettings.shared.swipeSkipsTracks {
            activeModule?.handleSwipe(dir)
        }
    }

    @ObservationIgnored private var lastWheelEvent = Date.distantPast
    @ObservationIgnored private var lastWheelPage = Date.distantPast

    /// One card per wheel notch, throttled so a free-spinning wheel can't race
    /// through every card. Scrolling up on the first card closes the island,
    /// but only as a fresh scroll (not the tail of a spin that just got there).
    private func handleWheelPaging(_ e: NSEvent) {
        let now = Date()
        let isFresh = now.timeIntervalSince(lastWheelEvent) > 0.35
        lastWheelEvent = now
        var dy = e.scrollingDeltaY
        if e.isDirectionInvertedFromDevice { dy = -dy }   // + = wheel physically up
        let vertical = abs(dy) >= abs(e.scrollingDeltaX)
        if !vertical && expandedModule?.consumesHorizontalScroll == true { return }   // shelf scrolls itself
        let delta = vertical ? dy : e.scrollingDeltaX     // + = up / left
        guard delta != 0 else { return }
        let step = delta > 0 ? -1 : 1
        guard now.timeIntervalSince(lastWheelPage) > 0.22 || isFresh else { return }

        let pages = switcherModules
        let index = expandedModule.flatMap { cur in pages.firstIndex { $0.id == cur.id } } ?? 0
        if step < 0, index == 0 {
            if vertical && isFresh {
                hoverTask?.cancel()
                setState(restingState, animation: Motion.quickClose)
                Haptics.tick()
            }
            return
        }
        guard pages.indices.contains(index + step) else { return }
        lastWheelPage = now
        page(step)                                   // sets direction + animates
        Haptics.tick()
    }

    // MARK: Interactive paging

    /// How far the open card is being dragged sideways (follows the fingers).
    private(set) var pageDrag: CGFloat = 0
    @ObservationIgnored private var isPaging = false
    @ObservationIgnored private var pageSamples: [(t: TimeInterval, dx: CGFloat)] = []

    private func handlePageScroll(_ e: NSEvent) {
        if e.momentumPhase != [] { return }              // we animate the landing ourselves
        let width = metrics.expandedWidth
        let pages = switcherModules
        let index = expandedModule.flatMap { cur in pages.firstIndex { $0.id == cur.id } } ?? 0
        // Content follows the fingers whatever the scroll direction setting.
        let dx = e.isDirectionInvertedFromDevice ? e.scrollingDeltaX : -e.scrollingDeltaX

        switch e.phase {
        case .began:
            isPaging = true
            pageSamples = []
            fallthrough
        case .changed:
            // Rubber band past the first / last card.
            let atEdge = (pageDrag + dx > 0 && index == 0) || (pageDrag + dx < 0 && index >= pages.count - 1)
            pageDrag += atEdge ? dx * 0.25 : dx
            pageDrag = max(-width, min(width, pageDrag))
            pageSamples.append((e.timestamp, dx))
            pageSamples.removeAll { e.timestamp - $0.t > 0.1 }
        case .ended, .cancelled:
            isPaging = false
            let span = max((pageSamples.last?.t ?? 0) - (pageSamples.first?.t ?? 0), 0.016)
            let velocity = pageSamples.reduce(0) { $0 + $1.dx } / span          // pt/s
            // iOS paging physics (WWDC18 "Designing Fluid Interfaces"): project
            // where the swing would coast to with UIScrollView's normal
            // deceleration (0.998 per ms), then land on the nearest card.
            let rate: CGFloat = 0.998
            let projection = (velocity / 1000) * rate / (1 - rate)
            let landing = pageDrag + projection                       // in points, + = towards previous
            let target = max(0, min(pages.count - 1, index + Int((-landing / width).rounded())))
            if target != index, pages.indices.contains(target) {
                pagesForward = target > index
                let id = pages[target].id
                // Faster swing → quicker landing, like the card keeps its momentum.
                let response = max(0.26, min(0.48, 0.48 - Double(abs(velocity)) / 9000))
                Haptics.tick()
                DispatchQueue.main.async { [weak self] in
                    withAnimation(.spring(response: response, dampingFraction: 0.86)) {
                        self?.selectedModuleID = id
                        self?.pageDrag = 0
                    }
                }
            } else {
                withAnimation(.spring(response: 0.34, dampingFraction: 0.8)) { pageDrag = 0 }
            }
        default:
            break
        }
    }

    private func updateMouseInteraction() {
        guard let screen, let panel else { return }
        // "Display with the pointer": follow the mouse while the island rests.
        if AppSettings.shared.display == .pointer, state < .peek, !isFileDragOverIsland,
           !NSMouseInRect(NSEvent.mouseLocation, screen.frame, false),
           let target = NSScreen.islandScreen, target.displayID != screen.displayID {
            rebuild()
            return
        }
        if isHiddenForFullScreen {
            panel.ignoresMouseEvents = true
            isHovering = false
            return
        }
        if isFileDragOverIsland { panel.ignoresMouseEvents = false; return }   // keep accepting the drop
        var hot = metrics.screenRect(for: geometry, on: screen)
        // Collapsed notch: also react on the menu-bar strip right beside it.
        if state == .collapsed { hot = hot.insetBy(dx: -8, dy: 0) }
        let mouse = NSEvent.mouseLocation
        let onBubble = bubbleScreenRect?.insetBy(dx: -2, dy: -2).contains(mouse) ?? false
        let inside = hot.insetBy(dx: -2, dy: -2).contains(mouse) || onBubble
        panel.ignoresMouseEvents = !inside

        // The island grew under a pointer that is just resting there (a
        // banner or bubble appeared): clickable, but don't open by itself.
        let moved = mouse != lastMouse
        lastMouse = mouse
        if inside, !isHovering, !moved { return }

        guard inside != isHovering else { return }
        isHovering = inside
        if inside { peekTask?.cancel() }
        // Open on what the pointer is over: the bubble's activity, or the
        // banner that is showing (e.g. volume → Sound & Display card).
        let target: (any IslandModule)? = onBubble ? secondaryModule : (state == .peek ? announcer : nil)
        hoverTask?.cancel()
        // Click-to-open mode: hovering never opens, leaving still closes.
        if inside, !AppSettings.shared.openOnHover { return }
        hoverTask = Task { [weak self] in
            let delay = inside ? AppSettings.shared.hoverSpeed.delay : Motion.hoverCloseDelay
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self else { return }
            if inside, let target, target.id != self.activeModule?.id {
                self.pinnedModule = target
                self.selectedModuleID = target.id
            }
            self.setState(inside ? .expanded : self.restingState)
        }
    }
}

enum SwipeDirection { case left, right }
