import SwiftUI

/// A module = one category of content (media, battery, calendar…).
/// It knows WHAT to show; the engine decides HOW it moves.
@MainActor
protocol IslandModule: AnyObject {
    var id: String { get }
    /// Higher wins when several modules are active at once.
    var priority: Int { get }
    var isActive: Bool { get }

    /// Set by the registry: call when `isActive` flips.
    var onActiveChange: (() -> Void)? { get set }
    /// Set by the registry: call to briefly expand the island (e.g. new track).
    var onPeek: (() -> Void)? { get set }

    func compactLeading() -> AnyView
    func compactTrailing() -> AnyView
    func expanded() -> AnyView
    /// Medium banner for system-initiated announcements. nil → no peek for this module.
    func peekView() -> AnyView?
    /// Icon in the expanded card's module switcher (nil = not switchable).
    var switcherSymbol: String? { get }
    /// Whether its card can be opened from the switcher right now.
    var isAvailableInSwitcher: Bool { get }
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
    var compactSideWidth: CGFloat? { nil }
    var switcherSymbol: String? { nil }
    var isAvailableInSwitcher: Bool { isActive }
}

/// Holds all modules and tells the controller which one should be shown.
@MainActor
final class ModuleRegistry {
    private let controller: IslandController
    private(set) var modules: [any IslandModule] = []

    init(controller: IslandController) {
        self.controller = controller
    }

    /// Modules offered in the expanded card's switcher, in registration order.
    var switcherModules: [any IslandModule] {
        modules.filter { $0.switcherSymbol != nil && $0.isAvailableInSwitcher }
    }

    func register(_ module: any IslandModule) {
        if controller.switcherSource == nil {
            controller.switcherSource = { [weak self] in self?.switcherModules ?? [] }
        }
        module.onActiveChange = { [weak self] in self?.refresh() }
        module.onPeek = { [weak self, weak module] in
            guard let self, let module, self.controller.activeModule?.id == module.id else { return }
            self.controller.peek()
        }
        modules.append(module)
        refresh()
    }

    func refresh() {
        let winner = modules
            .filter(\.isActive)
            .max(by: { $0.priority < $1.priority })
        controller.setActiveModule(winner)
    }
}
