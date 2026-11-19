import AppKit
import ApplicationServices

/// Takes over the volume / brightness keys while the island runs, so macOS
/// never draws its own HUD (on macOS 26 that's Control Center's bar, which
/// can't be paused like the old OSDUIHelper).
///
/// How: a session event tap sees the "system defined" key events BEFORE the
/// system does. We apply the change ourselves and drop the event.
///
/// Backup by design: the tap lives inside this process. Quit or crash →
/// the tap is gone → keys go straight to macOS → its own HUD is back.
///
/// Needs Accessibility permission (one-time prompt). Without it, nothing is
/// intercepted and macOS keeps handling the keys.
@MainActor
final class SystemKeyInterceptor {
    enum Action {
        case volumeUp(fine: Bool), volumeDown(fine: Bool), mute
        case brightnessUp(fine: Bool), brightnessDown(fine: Bool)
    }

    /// Return true when the action was handled (event gets swallowed).
    /// Return false to let macOS handle it (e.g. HDMI output without volume).
    var handler: ((Action) -> Bool)?
    /// Checked per event; false → everything passes through (setting off).
    var isEnabled: () -> Bool = { true }

    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    /// Key codes whose key-down we swallowed (their key-up must be swallowed too).
    private var swallowed = Set<Int>()

    var isRunning: Bool { tap != nil }

    static var hasPermission: Bool { AXIsProcessTrusted() }

    /// Shows the system prompt and opens the Accessibility pane.
    static func requestPermission() {
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    @discardableResult
    func start() -> Bool {
        guard tap == nil else { return true }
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
                return MainActor.assumeIsolated { me.handle(type: type, event: event) }
            },
            userInfo: refcon
        ) else { return false }

        tap = t
        source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, t, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: t, enable: true)
        return true
    }

    func stop() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        tap = nil
        source = nil
        swallowed.removeAll()
    }

    private func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        let pass = Unmanaged.passUnretained(event)

        // macOS disables slow taps; turn it straight back on.
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return pass
        }
        guard type.rawValue == 14, let ns = NSEvent(cgEvent: event), ns.subtype.rawValue == 8 else { return pass }

        let code = Int((ns.data1 & 0xFFFF0000) >> 16)
        let isDown = ((ns.data1 & 0xFF00) >> 8) == 0xA

        // Key-up of something we swallowed → swallow it too.
        if !isDown {
            return swallowed.remove(code) != nil ? nil : pass
        }

        guard isEnabled() else { return pass }
        // ⇧⌥ + key = fine steps, exactly like macOS.
        let fine = ns.modifierFlags.contains(.shift) && ns.modifierFlags.contains(.option)
        let action: Action? = switch code {
        case 0: .volumeUp(fine: fine)
        case 1: .volumeDown(fine: fine)
        case 7: .mute
        case 2: .brightnessUp(fine: fine)
        case 3: .brightnessDown(fine: fine)
        default: nil       // media keys etc. → untouched
        }
        guard let action, handler?(action) == true else { return pass }
        swallowed.insert(code)
        return nil
    }
}
