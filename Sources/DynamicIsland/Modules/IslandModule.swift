import SwiftUI

/// A module = one category of content (media, battery, calendar…).
/// It knows WHAT to show; the engine decides HOW it moves.
@MainActor
protocol IslandModule: AnyObject {
    var id: String { get }
    /// Higher wins when several modules are active at once.
    var priority: Int { get }
    var isActive: Bool { get }
    /// Transient modules (volume, battery events) never own the island: they
    /// only announce, as a banner under the current activity.
    var isTransient: Bool { get }

    /// Set by the registry: call when `isActive` flips.
    var onActiveChange: (() -> Void)? { get set }
    /// Set by the registry: call to briefly expand the island (e.g. new track).
    var onPeek: (() -> Void)? { get set }

    func compactLeading() -> AnyView
    func compactTrailing() -> AnyView
    func expanded() -> AnyView
    /// Medium banner for system-initiated announcements. nil → no peek for this module.
    func peekView() -> AnyView?
    /// Height of the banner row: `.slim` (one line) or `.rich` (two lines + tile).
    var peekStyle: PeekStyle { get }
    /// How long its banner stays (nil = the user's peek duration).
    var peekDuration: TimeInterval? { get }
    /// Tiny view for the bubble beside the island when this is the SECOND
    /// activity (iOS "minimal"). nil = never shown as a bubble.
    func minimalView() -> AnyView?
    /// Name shown in the expanded card's header (nil = not a page you can
    /// switch to; transient modules are opened from their banner instead).
    var pageTitle: String? { get }
    /// Whether its card is one of the pages right now.
    var isAvailableAsPage: Bool { get }
    /// The card scrolls sideways itself (e.g. a long shelf), so two-finger
    /// swipes shouldn't change page.
    var consumesHorizontalScroll: Bool { get }
    /// Card width relative to the normal open island (Mirror can widen).
    var expandedWidthScale: CGFloat { get }
    /// Header name when its card is open (defaults to the page title).
    var cardTitle: String? { get }
    /// Width of EACH compact side slot (they stay symmetric around the notch).
    /// nil → the default derived from the notch height.
    var compactSideWidth: CGFloat? { get }

    /// Two-finger horizontal swipe on the island.
    func handleSwipe(_ direction: SwipeDirection)
    /// Two-finger vertical scroll on the island. `delta` > 0 = fingers moved up
    /// (already corrected for natural scrolling), in points.
    func handleVerticalScroll(_ delta: CGFloat)
}

extension IslandModule {
    func handleSwipe(_ direction: SwipeDirection) {}
    func handleVerticalScroll(_ delta: CGFloat) {}
    func peekView() -> AnyView? { nil }
    var isTransient: Bool { false }
    var peekStyle: PeekStyle { .rich }
    var peekDuration: TimeInterval? { nil }
    func minimalView() -> AnyView? { nil }
    var compactSideWidth: CGFloat? { nil }
    var pageTitle: String? { nil }
    var isAvailableAsPage: Bool { isActive }
    var consumesHorizontalScroll: Bool { false }
    var expandedWidthScale: CGFloat { 1 }
    var cardTitle: String? { pageTitle }
}

/// Banner heights shared by every module, so announcements look like one family.
enum PeekStyle { case slim, rich }

/// Holds all modules and tells the controller which one should be shown.
@MainActor
final class ModuleRegistry {
    private let controller: IslandController
    private(set) var modules: [any IslandModule] = []

    init(controller: IslandController) {
        self.controller = controller
    }

    /// The cards of the open island, in order:
    ///  • your order (Settings → Cards), hidden cards left out
    ///  • Smart order: what is live right now (playing, running, coming up,
    ///    holding files) moves to the front, like the iPhone's Smart Stack.
    var switcherModules: [any IslandModule] {
        let s = AppSettings.shared
        let pages = modules.filter { $0.pageTitle != nil && $0.isAvailableAsPage && !s.hiddenPages.contains($0.id) }
        func rank(_ m: any IslandModule) -> Int { s.pageOrder.firstIndex(of: m.id) ?? Int.max }
        let ordered = pages.sorted { rank($0) < rank($1) }
        guard s.smartPageOrder else { return ordered }
        return ordered.filter(\.isActive) + ordered.filter { !$0.isActive }
    }

    func register(_ module: any IslandModule) {
        if controller.switcherSource == nil {
            controller.switcherSource = { [weak self] in self?.switcherModules ?? [] }
        }
        module.onActiveChange = { [weak self] in self?.refresh() }
        module.onPeek = { [weak self, weak module] in
            guard let self, let module else { return }
            self.controller.peek(from: module, duration: module.peekDuration)
        }
        modules.append(module)
        refresh()
    }

    /// Primary = most important ongoing activity (owns the band beside the
    /// notch); secondary = the next one that can show a bubble.
    func refresh() {
        let ranked = modules
            .filter { $0.isActive && !$0.isTransient }
            .sorted { $0.priority > $1.priority }
        let primary = ranked.first
        let secondary = ranked.dropFirst().first { $0.minimalView() != nil }
        controller.setActiveModule(primary, secondary: secondary)
    }
}
