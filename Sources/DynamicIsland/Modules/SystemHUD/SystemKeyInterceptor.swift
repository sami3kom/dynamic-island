import AppKit
import ApplicationServices

/// Takes over the volume / brightness keys while the island runs, so macOS
/// never draws its own HUD (on macOS 26 that's Control Center's bar, which
/// can't be paused like the old OSDUIHelper).
///
/// How: a session event tap sees the "system defined" key events BEFORE the
/// system does. We apply the change ourselves and drop the event.
///
/// Runs on its OWN thread: the decision (pass or swallow) is a few integer
/// checks, so system key events are never delayed by the UI thread being
/// busy drawing animations. The actual work is handed to the main thread.
///
/// Backup by design: the tap lives inside this process. Quit or crash →
/// the tap is gone → keys go straight to macOS → its own HUD is back.
/// Needs Accessibility permission; without it nothing is intercepted.
final class SystemKeyInterceptor: @unchecked Sendable {
    enum Action: Sendable {
        case volumeUp(fine: Bool), volumeDown(fine: Bool), mute
        case brightnessUp(fine: Bool), brightnessDown(fine: Bool)
        case keyboardUp, keyboardDown
    }

    /// What the tap thread may decide on its own (set from the main thread).
    struct Flags: Sendable {
        var enabled = false
        var volumeControllable = true     // false on e.g. HDMI → let macOS handle it
        var brightnessAvailable = true
        var keyboardAvailable = false
    }

    /// Called on the MAIN thread for every swallowed key-down.
    var onAction: (@MainActor @Sendable (Action) -> Void)?

    private let lock = NSLock()
    private var _flags = Flags()
    var flags: Flags {
        get { lock.withLock { _flags } }
        set { lock.withLock { _flags = newValue } }
    }

    // Tap-thread state
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var runLoop: CFRunLoop?
    private var thread: Thread?
    private var swallowed = Set<Int>()
    /// Last time the main thread proved it is alive (set from main).
    private var _heartbeat = Date()
    var heartbeat: Date {
        get { lock.withLock { _heartbeat } }
        set { lock.withLock { _heartbeat = newValue } }
    }

    var isRunning: Bool { lock.withLock { tap != nil } }

    static var hasPermission: Bool { AXIsProcessTrusted() }

    /// Shows the system prompt and opens the Accessibility pane.
    @MainActor
    static func requestPermission() {
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    @discardableResult
    func start() -> Bool {
        if isRunning { return true }
        let mask = CGEventMask(1 << 14)   // NX_SYSDEFINED (media / volume / brightness keys)
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        guard let t = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: { _, type, event, refcon in
                guard let refcon else { return Unmanaged.passUnretained(event) }
                let me = Unmanaged<SystemKeyInterceptor>.fromOpaque(refcon).takeUnretainedValue()
                return me.handle(type: type, event: event)
            },
            userInfo: refcon
        ) else { return false }

        let src = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, t, 0)
        lock.withLock {
            tap = t
            source = src
        }
        let ready = DispatchSemaphore(value: 0)
        let th = Thread { [weak self] in
            guard let self else { ready.signal(); return }
            let rl = CFRunLoopGetCurrent()
            self.lock.withLock { self.runLoop = rl }
            CFRunLoopAddSource(rl, src, .commonModes)
            CGEvent.tapEnable(tap: t, enable: true)
            ready.signal()
            CFRunLoopRun()   // until stop()
        }
        th.name = "dynamicisland.keytap"
        th.qualityOfService = .userInteractive
        thread = th
        th.start()
        ready.wait()
        return true
    }

    func stop() {
        let (t, rl, src) = lock.withLock { (tap, runLoop, source) }
        if let t { CGEvent.tapEnable(tap: t, enable: false) }
        if let rl, let src { CFRunLoopRemoveSource(rl, src, .commonModes) }
        if let rl { CFRunLoopStop(rl) }
        if let t { CFMachPortInvalidate(t) }
        lock.withLock {
            tap = nil
            source = nil
            runLoop = nil
        }
        thread = nil
    }

    // MARK: Tap thread

    private func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        let pass = Unmanaged.passUnretained(event)

        // macOS disables taps it considers slow; turn it straight back on.
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let t = lock.withLock({ tap }) { CGEvent.tapEnable(tap: t, enable: true) }
            return pass
        }
        guard type.rawValue == 14, let ns = NSEvent(cgEvent: event), ns.subtype.rawValue == 8 else { return pass }

        let code = Int((ns.data1 & 0xFFFF0000) >> 16)
        let isDown = ((ns.data1 & 0xFF00) >> 8) == 0xA

        // Key-up of something we swallowed → swallow it too.
        if !isDown { return swallowed.remove(code) != nil ? nil : pass }

        let f = flags
        guard f.enabled else { return pass }
        // Island not responding? Let macOS handle the key (its own HUD shows),
        // so volume / brightness never go dead.
        guard Date().timeIntervalSince(heartbeat) < 1.5 else { return pass }
        let fine = ns.modifierFlags.contains(.shift) && ns.modifierFlags.contains(.option)
        let action: Action
        switch code {
        case 0 where f.volumeControllable: action = .volumeUp(fine: fine)
        case 1 where f.volumeControllable: action = .volumeDown(fine: fine)
        case 7 where f.volumeControllable: action = .mute
        case 2 where f.brightnessAvailable: action = .brightnessUp(fine: fine)
        case 3 where f.brightnessAvailable: action = .brightnessDown(fine: fine)
        case 21 where f.keyboardAvailable: action = .keyboardUp        // NX_KEYTYPE_ILLUMINATION_UP
        case 22 where f.keyboardAvailable: action = .keyboardDown      // NX_KEYTYPE_ILLUMINATION_DOWN
        default: return pass       // media keys etc. → untouched
        }
        swallowed.insert(code)
        let cb = onAction
        DispatchQueue.main.async { MainActor.assumeIsolated { cb?(action) } }
        return nil
    }
}
