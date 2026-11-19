import AppKit
import Observation
import SwiftUI

/// Module 2: System HUD.
///  • Volume / brightness changes → compact island with icon, % and level bar
///    (replaces macOS's box, which is paused via `SystemOSD`).
///  • Headphones / speakers connecting → "Connected" peek, even when nothing plays.
///  • Hover while it's showing → "Sound & Display" card with both sliders.
///
/// It is a *transient* module: highest priority, active only for a moment,
/// then the registry falls back to Now Playing (or the bare notch).
@MainActor
@Observable
final class SystemHUDModule: IslandModule {
    enum Kind: Equatable {
        case volume, brightness
        case route(AudioOutputManager.Device)
    }

    let id = "systemHUD"
    let priority = 100

    private(set) var kind: Kind = .volume
    private(set) var isActive = false
    /// The device being announced. Separate from `kind` so a volume or
    /// brightness change during the banner can't blank it out.
    private(set) var announcedDevice: AudioOutputManager.Device?

    let output = AudioOutputManager.shared
    let display = BrightnessMonitor.shared

    @ObservationIgnored var onActiveChange: (() -> Void)?
    @ObservationIgnored var onPeek: (() -> Void)?
    /// Used to stay up while the user is interacting with the expanded card,
    /// and to never interrupt another module's expanded card.
    @ObservationIgnored weak var controller: IslandController?
    @ObservationIgnored private var hideTask: Task<Void, Never>?

    /// How long the level HUD stays after the last change.
    static let visibleFor: TimeInterval = 1.6

    /// Wider slots than Now Playing: room for "icon 62" and a level bar.
    var compactSideWidth: CGFloat? {
        if case .route = kind { return nil }
        return 74
    }

    private var settings: AppSettings { AppSettings.shared }

    // MARK: Lifecycle

    func start() {
        output.start()
        display.start()

        output.onExternalVolumeChange = { [weak self] _, _ in self?.show(.volume) }

        display.onChange = { [weak self] _, delta in
            guard let self, !self.display.isLocalChange else { return }
            // Auto-brightness drifts in tiny steps — only react to the keys,
            // Control Center, or a clearly deliberate jump.
            let keyed = SystemKeyMonitor.shared.pressed([.brightness], within: 1.0) != nil
            if keyed || abs(delta) >= 0.04 { self.show(.brightness) }
        }

        output.onRouteChange = { [weak self] device, byUser in
            guard let self, !byUser, self.settings.peekOnRouteChange, device.kind.isAnnounceable else { return }
            self.announce(device)
        }

        // Key presses: also covers 🔊 at 100% / 🔅 at 0% where nothing changes.
        SystemKeyMonitor.shared.subscribe { [weak self] key in
            switch key.group {
            case .volume: self?.show(.volume)
            case .brightness: self?.show(.brightness)
            case .media: break
            }
        }

        interceptor.onAction = { [weak self] action in self?.perform(action) }
        output.onDeviceChange = { [weak self] in self?.syncInterceptorFlags() }
        AppSettings.onReplaceSystemHUDChange = { [weak self] on in self?.applyReplaceSetting(on) }
        applyReplaceSetting(settings.replaceSystemHUD)
    }

    // MARK: Replacing macOS's HUD

    @ObservationIgnored private let interceptor = SystemKeyInterceptor()
    @ObservationIgnored private var permissionPoll: Timer?
    /// True when macOS's own HUD is actually suppressed — only then do we show
    /// ours for level changes (otherwise you'd see two).
    private(set) var isReplacingSystemHUD = false
    private(set) var needsPermission = false

    /// What the tap thread may decide by itself (it can't touch main-thread state).
    private func syncInterceptorFlags() {
        interceptor.flags = .init(enabled: settings.replaceSystemHUD,
                                  volumeControllable: output.canSetVolume,
                                  brightnessAvailable: display.isAvailable)
    }

    private func applyReplaceSetting(_ on: Bool) {
        permissionPoll?.invalidate()
        permissionPoll = nil
        syncInterceptorFlags()
        guard on else {
            interceptor.stop()
            SystemOSD.restore()
            isReplacingSystemHUD = false
            needsPermission = false
            return
        }
        if interceptor.start() {
            // Keys never reach macOS → no HUD on any version (incl. macOS 26's Control Center bar).
            isReplacingSystemHUD = true
            needsPermission = false
        } else if ProcessInfo.processInfo.operatingSystemVersion.majorVersion < 26 {
            // No permission, older macOS: pausing OSDUIHelper is enough there.
            SystemOSD.suppress()
            isReplacingSystemHUD = true
        } else {
            // macOS 26 without Accessibility: can't suppress Control Center's bar.
            isReplacingSystemHUD = false
            needsPermission = true
            // Pick it up as soon as the user grants it.
            permissionPoll = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, SystemKeyInterceptor.hasPermission else { return }
                    self.applyReplaceSetting(AppSettings.shared.replaceSystemHUD)
                }
            }
        }
    }

    func requestPermission() { SystemKeyInterceptor.requestPermission() }

    /// Apply an intercepted key exactly like macOS would (1/16 steps, ⇧⌥ = 1/64).
    private func perform(_ action: SystemKeyInterceptor.Action) {
        func stepped(_ v: Float, _ dir: Float, fine: Bool) -> Float {
            let step: Float = fine ? 1 / 64 : 1 / 16
            let next = ((v / step).rounded() + dir) * step     // snap to the grid, like macOS
            return min(max(next, 0), 1)
        }
        switch action {
        case .volumeUp(let fine), .volumeDown(let fine):
            let dir: Float = { if case .volumeUp = action { return 1 } else { return -1 } }()
            if output.isMuted, dir > 0 { output.setMute(false) }
            output.setVolume(stepped(output.isMuted ? 0 : output.volume, dir, fine: fine))
            show(.volume, force: true)
        case .mute:
            output.toggleMute()
            show(.volume, force: true)
        case .brightnessUp(let fine), .brightnessDown(let fine):
            let dir: Float = { if case .brightnessUp = action { return 1 } else { return -1 } }()
            display.set(stepped(display.brightness, dir, fine: fine))
            show(.brightness, force: true)
        }
    }

    // MARK: Showing

    func show(_ newKind: Kind, force: Bool = false) {
        // Without replacing the system HUD, ours would just duplicate it.
        guard settings.replaceSystemHUD, isReplacingSystemHUD || force else { return }
        if newKind == .brightness, !display.isAvailable { return }
        // Never take over another module's open card (Now Playing shows volume in its ring).
        if let c = controller, c.state == .expanded, c.activeModule?.id != id { return }

        withAnimation(.snappy) { kind = newKind }
        activate()
        scheduleHide(after: Self.visibleFor)
    }

    private func announce(_ device: AudioOutputManager.Device) {
        announcedDevice = device
        kind = .route(device)
        activate()
        onPeek?()
        // End just before the peek does, so the island returns straight to
        // the previous module instead of flashing our compact view.
        scheduleHide(after: max(settings.peekDuration - 0.05, 1))
    }

    private func activate() {
        guard !isActive else { return }
        isActive = true
        onActiveChange?()
    }

    private func scheduleHide(after seconds: TimeInterval) {
        hideTask?.cancel()
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self else { return }
            // Pinned while the user is in our expanded card.
            if let c = self.controller, c.state == .expanded, c.activeModule?.id == self.id {
                self.scheduleHide(after: 0.8)
                return
            }
            self.isActive = false
            self.onActiveChange?()
        }
    }

    // MARK: Dev hooks

    func debugRoutePeek() {
        announce(AudioOutputManager.Device(id: 0, name: "AirPods Pro", kind: .airpodsPro))
    }

    func debugShow(_ k: Kind) {
        let was = settings.replaceSystemHUD
        guard was else { return }
        show(k, force: true)   // works without Accessibility, for testing
    }

    // MARK: Views

    func compactLeading() -> AnyView { AnyView(HUDCompactLeading(hud: self)) }
    func compactTrailing() -> AnyView { AnyView(HUDCompactTrailing(hud: self)) }
    func expanded() -> AnyView { AnyView(HUDExpanded(hud: self)) }
    func peekView() -> AnyView? {
        guard let d = announcedDevice else { return nil }
        return AnyView(RoutePeek(device: d, accent: .white))
    }
}
