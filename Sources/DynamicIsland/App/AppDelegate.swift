import AppKit
import SwiftUI

/// Menu-bar-only app (no Dock icon). The status item holds Settings, Launch at
/// Login, About and Quit; developer tools appear in debug builds (or with
/// `defaults write local.dynamicisland debugHooks -bool YES`).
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
    private let timer = TimerModule()
    private let mirror = MirrorModule()
    private let privacy = PrivacyModule()
    private let notifications = NotificationsModule()
    private let focus = FocusModule()
    private let downloads = DownloadsModule()
    private let activities = LiveActivitiesModule()
    private let claude = ClaudeCodeModule()
    private var statusItem: NSStatusItem?
    private var signalSources: [DispatchSourceSignal] = []
    private let settingsWindow = SettingsWindowController()

    /// dynamicisland://… links (Live Activities from apps, scripts, Shortcuts).
    func applicationWillFinishLaunching(_ notification: Notification) {
        NSAppleEventManager.shared().setEventHandler(self, andSelector: #selector(handleURL(_:reply:)),
                                                     forEventClass: AEEventClass(kInternetEventClass),
                                                     andEventID: AEEventID(kAEGetURL))
    }

    @objc private func handleURL(_ event: NSAppleEventDescriptor, reply: NSAppleEventDescriptor) {
        guard let s = event.paramDescriptor(forKeyword: keyDirectObject)?.stringValue,
              let url = URL(string: s), url.scheme?.hasPrefix("dynamicisland") == true else { return }
        activities.handle(url: url)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        SystemOSD.recoverFromPreviousRun()   // undo a pause left by a crash, before anything else
        installQuitSignals()
        controller.start()
        #if DEBUG
        registry.register(demo)          // dev-only placeholder activity
        #endif
        registry.register(nowPlaying)
        registry.register(claude)
        claude.syncEnabled()
        // Claude prompts: open on the card and stay open until answered.
        controller.holdsOpen = { [weak self] in !(self?.claude.requests.isEmpty ?? true) }
        claude.onRequestsChange = { [weak self] pending in
            guard let self else { return }
            if pending { self.controller.present(moduleID: self.claude.id) } else { self.controller.releaseHold() }
        }
        ClaudeAppLink.started()
        registry.register(calendar)
        registry.register(activities)
        registry.register(timer)
        registry.register(shelf)
        registry.register(mirror)
        registry.register(battery)
        registry.register(downloads)
        registry.register(systemHUD)
        registry.register(privacy)
        registry.register(notifications)
        registry.register(focus)
        nowPlaying.start()
        systemHUD.controller = controller
        systemHUD.start()
        battery.controller = controller
        battery.start()
        calendar.controller = controller
        calendar.start()
        shelf.start()
        privacy.start()
        notifications.start()
        focus.start()
        downloads.start()
        controller.accessory = { [weak self] in
            guard let self, self.privacy.showsDots else { return nil }
            return AnyView(PrivacyDots(module: self.privacy))
        }
        controller.contextMenu = { [weak self] in self?.islandMenu() ?? NSMenu() }
        controller.onOpenSettings = { [weak self] in self?.openSettings() }
        controller.onForceClick = { [weak self] in
            guard let self, self.nowPlaying.title != nil else { return }
            self.nowPlaying.send(.togglePlayPause)
        }
        focus.onScreenRecording = { [weak self] on in self?.privacy.setScreenRecording(on) }
        // Experimental: iPhone Live Activities that macOS 26 shows in the menu bar.
        focus.onPhoneActivities = { [weak self] list in self?.activities.mirrorPhone(list) }
        controller.accessoryActive = { [weak self] in self?.privacy.showsDots ?? false }
        privacy.onDotsChange = { [weak self] in self?.controller.accessoryChanged() }
        controller.fileDropModuleID = shelf.id
        controller.onFileDragChange = { [weak self] on in self?.shelf.setDropMode(on) }
        // Full-screen apps: the island steps aside, except for volume /
        // brightness (we own those keys, so we must show them).
        controller.showsInFullScreen = { [weak self] m in
            m.id == self?.systemHUD.id && AppSettings.shared.hudInFullScreen
        }
        controller.applyVisibility()
        buildStatusItem()
        #if DEBUG
        installDebugHooks()              // test hooks never ship in release builds
        #endif
        // A second launch (double-click while running) opens Settings here.
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(openSettingsFromSecondLaunch),
                                                            name: .init("local.dynamicisland.openSettings"), object: nil,
                                                            suspensionBehavior: .deliverImmediately)
        // Settings that change which modules show apply immediately.
        AppSettings.onModulesChange = { [weak self] in
            self?.claude.syncEnabled()
            self?.registry.refresh()
            self?.controller.accessoryChanged()
        }
        notifications.canShow = { [weak self] in self?.controller.canShowBanner ?? false }
    }

    static var developerMode: Bool {
        #if DEBUG
        return true
        #else
        return false
        #endif
    }

    @objc private func openSettingsFromSecondLaunch() { openSettings() }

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
        center.addObserver(self, selector: #selector(debugTimer(_:)),
                           name: .init("dynamicisland.debug.timer"), object: nil,
                           suspensionBehavior: .deliverImmediately)
        center.addObserver(self, selector: #selector(debugDownloads(_:)),
                           name: .init("dynamicisland.debug.downloads"), object: nil,
                           suspensionBehavior: .deliverImmediately)
        center.addObserver(self, selector: #selector(debugHang(_:)),
                           name: .init("dynamicisland.debug.hang"), object: nil,
                           suspensionBehavior: .deliverImmediately)
        center.addObserver(self, selector: #selector(debugMenu),
                           name: .init("dynamicisland.debug.menu"), object: nil,
                           suspensionBehavior: .deliverImmediately)
        center.addObserver(self, selector: #selector(debugMirrorBig),
                           name: .init("dynamicisland.debug.mirrorbig"), object: nil,
                           suspensionBehavior: .deliverImmediately)
        center.addObserver(self, selector: #selector(debugActivity(_:)),
                           name: .init("dynamicisland.debug.activity"), object: nil,
                           suspensionBehavior: .deliverImmediately)
        center.addObserver(self, selector: #selector(debugSwap),
                           name: .init("dynamicisland.debug.swapdemo"), object: nil,
                           suspensionBehavior: .deliverImmediately)
        center.addObserver(self, selector: #selector(debugPage(_:)),
                           name: .init("dynamicisland.debug.page"), object: nil,
                           suspensionBehavior: .deliverImmediately)
        center.addObserver(self, selector: #selector(openSettings),
                           name: .init("dynamicisland.debug.settings"), object: nil,
                           suspensionBehavior: .deliverImmediately)
        center.addObserver(self, selector: #selector(debugClaudeSound(_:)),
                           name: .init("dynamicisland.debug.claude_sound"), object: nil,
                           suspensionBehavior: .deliverImmediately)
        center.addObserver(self, selector: #selector(debugClaudeAnswer(_:)),
                           name: .init("dynamicisland.debug.claude_answer"), object: nil,
                           suspensionBehavior: .deliverImmediately)
        center.addObserver(self, selector: #selector(debugLogin(_:)),
                           name: .init("dynamicisland.debug.login"), object: nil,
                           suspensionBehavior: .deliverImmediately)
        center.addObserver(self, selector: #selector(debugCollapse),
                           name: .init("dynamicisland.debug.collapse"), object: nil,
                           suspensionBehavior: .deliverImmediately)
    }

    @objc private func debugExpand() { controller.setState(.expanded) }
    @objc private func debugPeek() { controller.peek(from: nowPlaying) }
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
    @objc private func debugSwap() { nowPlaying.debugFakePrevious() }
    @objc private func debugActivity(_ note: Notification) {
        if let s = note.object as? String, let url = URL(string: s) { activities.handle(url: url) }
    }
    @objc private func debugMenu() {
        let menu = islandMenu()
        guard let screen = NSScreen.islandScreen ?? NSScreen.screens.first else { return }
        // A Timer in common modes fires even while the menu is tracking.
        let close = Timer(timeInterval: 2.5, repeats: false) { _ in menu.cancelTracking() }
        RunLoop.main.add(close, forMode: .common)
        menu.popUp(positioning: nil, at: NSPoint(x: screen.frame.midX - 60, y: screen.frame.maxY - 40), in: nil)
    }
    /// Simulates a frozen island (main thread blocked) to test the key safety net.
    @objc private func debugHang(_ note: Notification) {
        Thread.sleep(forTimeInterval: Double(note.object as? String ?? "3") ?? 3)
    }
    @objc private func debugMirrorBig() {
        withAnimation(Motion.resize) { mirror.isLarge.toggle() }
    }
    @objc private func debugTimer(_ note: Notification) {
        switch note.object as? String {
        case "stopwatch": timer.startStopwatch()
        case "cancel": timer.cancel()
        default: timer.startTimer(minutes: Int(note.object as? String ?? "1") ?? 1)
        }
    }
    @objc private func debugDownloads(_ note: Notification) {
        guard let path = note.object as? String else { return }
        downloads.folder = URL(fileURLWithPath: path)
        downloads.watch()
    }
    /// Plays a Claude cue: done | needs.
    @objc private func debugClaudeSound(_ note: Notification) {
        ClaudeSounds.play(note.object as? String == "needs" ? .needs : .done)
    }

    /// Presses a button on the waiting Claude prompt: allow | always | deny | terminal | next | <option label>.
    @objc private func debugClaudeAnswer(_ note: Notification) {
        guard let r = claude.requests.first, let what = note.object as? String else { return }
        switch what {
        case "allow": claude.allow(r)
        case "always": claude.allow(r, always: true)
        case "deny": claude.deny(r)
        case "terminal": claude.answerInTerminal(r)
        case "next": claude.nextQuestion(in: r)
        default: claude.choose(what, in: r)
        }
    }

    @objc private func debugPage(_ note: Notification) {
        switch note.object as? String {
        case "prev": controller.page(-1)
        case nil, "next": controller.page(1)
        case let id?: controller.selectModule(id)      // a card's id, e.g. "claude"
        }
    }
    @objc private func debugLogin(_ note: Notification) {
        switch note.object as? String {
        case "on": LaunchAtLogin.set(true)
        case "off": LaunchAtLogin.set(false)
        default: break
        }
        NSLog("[LaunchAtLogin] available=\(LaunchAtLogin.isAvailable) enabled=\(LaunchAtLogin.isEnabled)")
    }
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
        ClaudeAppLink.stopped() // waiting hooks step aside: the terminal asks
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

        let settingsItem = NSMenuItem(title: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)
        if LaunchAtLogin.isAvailable {
            let login = NSMenuItem(title: "Launch at Login", action: #selector(toggleLaunchAtLogin), keyEquivalent: "")
            login.target = self
            login.state = LaunchAtLogin.isEnabled ? .on : .off
            menu.addItem(login)
        }
        menu.addItem(.separator())
        if Self.developerMode {
            let dev = NSMenuItem(title: "Developer", action: nil, keyEquivalent: "")
            dev.submenu = developerMenu()
            menu.addItem(dev)
            menu.addItem(.separator())
        }
        let about = NSMenuItem(title: "About Dynamic Island", action: #selector(showAbout), keyEquivalent: "")
        about.target = self
        menu.addItem(about)
        menu.addItem(NSMenuItem(title: "Quit Dynamic Island", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))

        menu.delegate = self   // refresh checkmarks (style may change in Settings)
        statusItem?.menu = menu
    }

    private func developerMenu() -> NSMenu {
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
        let demoItem = NSMenuItem(title: "Demo Activity", action: #selector(toggleDemo), keyEquivalent: "d")
        demoItem.target = self
        demoItem.state = demo.isActive ? .on : .off
        menu.addItem(demoItem)

        let expand = NSMenuItem(title: "Toggle Expanded", action: #selector(toggleExpanded), keyEquivalent: "e")
        expand.target = self
        menu.addItem(expand)
        menu.delegate = self
        return menu
    }

    // MARK: Two-finger click menu (on the island itself)

    /// What's showing first (player, timer, shelf), then Settings and Quit.
    private func islandMenu() -> NSMenu {
        let menu = NSMenu()
        func add(_ title: String, _ key: String = "", _ action: @escaping () -> Void) {
            let item = ClosureMenuItem(title: title, keyEquivalent: key, action: action)
            menu.addItem(item)
        }
        if nowPlaying.title != nil {
            add(nowPlaying.isPlaying ? "Pause" : "Play") { [weak self] in self?.nowPlaying.send(.togglePlayPause) }
            add("Next Track") { [weak self] in self?.nowPlaying.send(.next) }
            add("Previous Track") { [weak self] in self?.nowPlaying.send(.previous) }
            add("Show \(nowPlaying.appName ?? "Player")") { [weak self] in self?.nowPlaying.togglePlayingWindow() }
            menu.addItem(.separator())
        }
        if timer.mode != .idle {
            add(timer.isRunning ? "Pause Timer" : "Resume Timer") { [weak self] in self?.timer.toggle() }
            add("Cancel Timer") { [weak self] in self?.timer.cancel() }
        } else {
            let sub = NSMenu()
            for m in TimerModule.presets {
                sub.addItem(ClosureMenuItem(title: "\(m) min", keyEquivalent: "") { [weak self] in self?.timer.startTimer(minutes: m) })
            }
            sub.addItem(ClosureMenuItem(title: "Stopwatch", keyEquivalent: "") { [weak self] in self?.timer.startStopwatch() })
            let t = NSMenuItem(title: "Start Timer", action: nil, keyEquivalent: "")
            t.submenu = sub
            menu.addItem(t)
        }
        if !shelf.items.isEmpty {
            add("Clear Shelf") { [weak self] in self?.shelf.clear() }
        }
        menu.addItem(.separator())
        add("Settings…", ",") { [weak self] in self?.openSettings() }
        add("Quit Dynamic Island", "q") { NSApp.terminate(nil) }
        return menu
    }

    @objc private func toggleLaunchAtLogin() {
        LaunchAtLogin.set(!LaunchAtLogin.isEnabled)
        rebuildMenu()
    }

    @objc private func showAbout() {
        NSApp.activate(ignoringOtherApps: true)
        let credits = NSAttributedString(
            string: "Now Playing uses mediaremote-adapter (BSD-3). Notch geometry adapted from DynamicNotchKit (MIT).",
            attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor])
        NSApp.orderFrontStandardAboutPanel(options: [.credits: credits])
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
            if item.action == #selector(AppDelegate.toggleLaunchAtLogin) {
                item.state = LaunchAtLogin.isEnabled ? .on : .off
            }
            guard let raw = item.representedObject as? String,
                  let pref = IslandStylePreference(rawValue: raw) else { continue }
            item.state = controller.stylePreference == pref ? .on : .off
        }
    }
}

/// Menu item that runs a closure (keeps the island menu readable).
final class ClosureMenuItem: NSMenuItem {
    private let handler: () -> Void
    init(title: String, keyEquivalent: String, action: @escaping () -> Void) {
        handler = action
        super.init(title: title, action: #selector(run), keyEquivalent: keyEquivalent)
        target = self
    }
    required init(coder: NSCoder) { fatalError() }
    @objc private func run() { handler() }
}
