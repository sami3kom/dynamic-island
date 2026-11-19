import AppKit

/// Menu-bar-only app (no Dock icon). The status item is a debug panel for the
/// skeleton: switch styles and force states without hovering.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let controller = IslandController()
    private lazy var registry = ModuleRegistry(controller: controller)
    private let demo = DemoModule()
    private let nowPlaying = NowPlayingModule()
    private var statusItem: NSStatusItem?
    private let settingsWindow = SettingsWindowController()

    func applicationDidFinishLaunching(_ notification: Notification) {
        controller.start()
        registry.register(demo)
        registry.register(nowPlaying)
        nowPlaying.start()
        buildStatusItem()
        installDebugHooks()
    }

    /// Dev hook: `swift scripts/island.swift expand|collapse` drives the island
    /// from the terminal (for screenshots / live testing without hovering).
    private func installDebugHooks() {
        let center = DistributedNotificationCenter.default()
        // Background (accessory) apps get distributed notifications suspended
        // unless we ask for immediate delivery.
        center.addObserver(self, selector: #selector(debugExpand),
                           name: .init("dynamicisland.debug.expand"), object: nil,
                           suspensionBehavior: .deliverImmediately)
        center.addObserver(self, selector: #selector(debugPeek),
                           name: .init("dynamicisland.debug.peek"), object: nil,
                           suspensionBehavior: .deliverImmediately)
        center.addObserver(self, selector: #selector(debugRoutePeek),
                           name: .init("dynamicisland.debug.routepeek"), object: nil,
                           suspensionBehavior: .deliverImmediately)
        center.addObserver(self, selector: #selector(debugCollapse),
                           name: .init("dynamicisland.debug.collapse"), object: nil,
                           suspensionBehavior: .deliverImmediately)
    }

    @objc private func debugExpand() { controller.setState(.expanded) }
    @objc private func debugPeek() { controller.peek() }
    @objc private func debugRoutePeek() { nowPlaying.debugRoutePeek() }
    @objc private func debugCollapse() { controller.setState(.compact) }

    func applicationWillTerminate(_ notification: Notification) {
        nowPlaying.stop() // don't leave the Perl adapter running
    }

    // MARK: Debug menu

    private func buildStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "capsule.fill", accessibilityDescription: "Dynamic Island")
        statusItem = item
        rebuildMenu()
    }

    private func rebuildMenu() {
        let menu = NSMenu()

        let styleHeader = NSMenuItem(title: "Style", action: nil, keyEquivalent: "")
        styleHeader.isEnabled = false
        menu.addItem(styleHeader)
        for pref in IslandStylePreference.allCases {
            let mi = NSMenuItem(title: pref.title, action: #selector(selectStyle(_:)), keyEquivalent: "")
            mi.target = self
            mi.representedObject = pref.rawValue
            mi.state = controller.stylePreference == pref ? .on : .off
            menu.addItem(mi)
        }

        menu.addItem(.separator())
        let demoItem = NSMenuItem(title: "Demo activity (compact state)", action: #selector(toggleDemo), keyEquivalent: "d")
        demoItem.target = self
        demoItem.state = demo.isActive ? .on : .off
        menu.addItem(demoItem)

        let expand = NSMenuItem(title: "Toggle expanded", action: #selector(toggleExpanded), keyEquivalent: "e")
        expand.target = self
        menu.addItem(expand)

        menu.addItem(.separator())
        let settingsItem = NSMenuItem(title: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)
        menu.addItem(NSMenuItem(title: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))

        menu.delegate = self   // refresh checkmarks (style may change in Settings)
        statusItem?.menu = menu
    }

    @objc private func openSettings() {
        settingsWindow.show(controller: controller)
    }

    @objc private func selectStyle(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let pref = IslandStylePreference(rawValue: raw) else { return }
        controller.stylePreference = pref
        rebuildMenu()
    }

    @objc private func toggleDemo() {
        demo.isActive.toggle()
        registry.refresh()
        rebuildMenu()
    }

    @objc private func toggleExpanded() {
        controller.toggleExpanded()
    }
}

extension AppDelegate: NSMenuDelegate {
    func menuNeedsUpdate(_ menu: NSMenu) {
        for item in menu.items {
            guard let raw = item.representedObject as? String,
                  let pref = IslandStylePreference(rawValue: raw) else { continue }
            item.state = controller.stylePreference == pref ? .on : .off
        }
    }
}
