import AppKit

/// Menu-bar-only app (no Dock icon). The status item is a debug panel for the
/// skeleton: switch styles and force states without hovering.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let controller = IslandController()
    private lazy var registry = ModuleRegistry(controller: controller)
    private let demo = DemoModule()
    private let nowPlaying = NowPlayingModule()
    private let systemHUD = SystemHUDModule()
    private let battery = BatteryModule()
    private let calendar = CalendarModule()
    private let shelf = ShelfModule()
    private var statusItem: NSStatusItem?
    private var signalSources: [DispatchSourceSignal] = []
    private let settingsWindow = SettingsWindowController()

    func applicationDidFinishLaunching(_ notification: Notification) {
        SystemOSD.recoverFromPreviousRun()   // undo a pause left by a crash, before anything else
        installQuitSignals()
        controller.start()
        registry.register(demo)
        registry.register(nowPlaying)
        registry.register(calendar)
        registry.register(shelf)
        registry.register(battery)
        registry.register(systemHUD)
        nowPlaying.start()
        systemHUD.controller = controller
        systemHUD.start()
        battery.controller = controller
        battery.start()
        calendar.controller = controller
        calendar.start()
        shelf.start()
        controller.fileDropModuleID = shelf.id
        controller.onFileDragChange = { [weak self] on in self?.shelf.setDropMode(on) }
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
        center.addObserver(self, selector: #selector(debugVolumeHUD),
                           name: .init("dynamicisland.debug.volumehud"), object: nil,
                           suspensionBehavior: .deliverImmediately)
        center.addObserver(self, selector: #selector(debugBrightnessHUD),
                           name: .init("dynamicisland.debug.brightnesshud"), object: nil,
                           suspensionBehavior: .deliverImmediately)
        for e in ["plug", "hold", "unplug", "charged", "low", "lowpower"] {
            center.addObserver(self, selector: #selector(debugBattery(_:)),
                               name: .init("dynamicisland.debug.battery_\(e)"), object: nil,
                               suspensionBehavior: .deliverImmediately)
        }
        center.addObserver(self, selector: #selector(debugBatteryScenario(_:)),
                           name: .init("dynamicisland.debug.battery_scenario"), object: nil,
                           suspensionBehavior: .deliverImmediately)
        center.addObserver(self, selector: #selector(debugCalendar(_:)),
                           name: .init("dynamicisland.debug.calendar"), object: nil,
                           suspensionBehavior: .deliverImmediately)
        center.addObserver(self, selector: #selector(debugShelf(_:)),
                           name: .init("dynamicisland.debug.shelf"), object: nil,
                           suspensionBehavior: .deliverImmediately)
        center.addObserver(self, selector: #selector(debugCollapse),
                           name: .init("dynamicisland.debug.collapse"), object: nil,
                           suspensionBehavior: .deliverImmediately)
    }

    @objc private func debugExpand() { controller.setState(.expanded) }
    @objc private func debugPeek() { controller.peek() }
    @objc private func debugRoutePeek() { systemHUD.debugRoutePeek() }
    @objc private func debugBattery(_ note: Notification) {
        battery.debugPost(note.name.rawValue.replacingOccurrences(of: "dynamicisland.debug.battery_", with: ""))
    }
    @objc private func debugBatteryScenario(_ note: Notification) {
        if let name = note.object as? String { battery.debugScenario(name) }
    }
    @objc private func debugCalendar(_ note: Notification) {
        let arg = note.object as? String ?? "soon"
        if arg.hasPrefix("inject") {
            calendar.debugInject(startingIn: Double(arg.dropFirst(6)) ?? 70)
        } else {
            calendar.debugAnnounce(arg)
        }
    }
    @objc private func debugShelf(_ note: Notification) {
        switch note.object as? String {
        case "samples": shelf.debugAddSamples()
        case "clear": shelf.clear()
        case "dropmode": controller.selectModule(shelf.id); controller.setState(.expanded); shelf.setDropMode(true)
        case "dropoff": shelf.setDropMode(false)
        case "open": controller.setState(.expanded); controller.selectModule(shelf.id)
        default: break
        }
    }
    @objc private func debugVolumeHUD() { systemHUD.debugShow(.volume) }
    @objc private func debugBrightnessHUD() { systemHUD.debugShow(.brightness) }
    @objc private func debugCollapse() { controller.setState(.compact) }

    /// `kill` / Ctrl-C / logout → a normal quit, so cleanup always runs
    /// (stop the media adapter, give macOS its volume box back).
    private func installQuitSignals() {
        for sig in [SIGTERM, SIGINT, SIGHUP] {
            signal(sig, SIG_IGN)
            let src = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            src.setEventHandler { NSApp.terminate(nil) }
            src.resume()
            signalSources.append(src)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        nowPlaying.stop() // don't leave the Perl adapter running
        SystemOSD.restore() // give macOS its volume/brightness box back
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
