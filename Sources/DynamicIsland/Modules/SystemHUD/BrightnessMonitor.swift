import AppKit
import CoreGraphics
import Observation

/// Built-in display brightness through the private DisplayServices framework
/// (loaded dynamically; if Apple removes it, the brightness HUD just stays off).
/// Change notifications come from DisplayServices itself — no polling.
@MainActor
@Observable
final class BrightnessMonitor {
    static let shared = BrightnessMonitor()

    private(set) var brightness: Float = 0     // 0…1
    private(set) var isAvailable = false

    /// Called on every change; `delta` = new − old.
    @ObservationIgnored var onChange: ((Float, _ delta: Float) -> Void)?

    private typealias GetFn = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias SetFn = @convention(c) (CGDirectDisplayID, Float) -> Int32
    private typealias RegisterFn = @convention(c) (CGDirectDisplayID, UnsafeMutableRawPointer?, CFNotificationCallback) -> Int32

    @ObservationIgnored private var getFn: GetFn?
    @ObservationIgnored private var setFn: SetFn?
    @ObservationIgnored private var started = false
    @ObservationIgnored private var localSetUntil = Date.distantPast

    private var display: CGDirectDisplayID {
        // Prefer the built-in panel (the one with brightness control).
        var ids = [CGDirectDisplayID](repeating: 0, count: 8)
        var count: UInt32 = 0
        CGGetOnlineDisplayList(8, &ids, &count)
        return ids.prefix(Int(count)).first { CGDisplayIsBuiltin($0) != 0 } ?? CGMainDisplayID()
    }

    func start() {
        guard !started else { return }
        started = true
        guard let h = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_NOW),
              let g = dlsym(h, "DisplayServicesGetBrightness"),
              let s = dlsym(h, "DisplayServicesSetBrightness")
        else { return }
        getFn = unsafeBitCast(g, to: GetFn.self)
        setFn = unsafeBitCast(s, to: SetFn.self)
        isAvailable = read() != nil
        brightness = read() ?? 0

        if let r = dlsym(h, "DisplayServicesRegisterForBrightnessChangeNotifications") {
            let register = unsafeBitCast(r, to: RegisterFn.self)
            let observer = Unmanaged.passUnretained(self).toOpaque()
            _ = register(display, observer) { _, observer, _, _, _ in
                guard let observer else { return }
                let monitor = Unmanaged<BrightnessMonitor>.fromOpaque(observer).takeUnretainedValue()
                DispatchQueue.main.async { MainActor.assumeIsolated { monitor.refresh() } }
            }
        }
    }

    func set(_ value: Float) {
        let v = min(max(value, 0), 1)
        localSetUntil = Date().addingTimeInterval(0.4)
        brightness = v
        _ = setFn?(display, v)
    }

    /// True while the change came from our own slider (don't pop the HUD for it).
    var isLocalChange: Bool { Date() < localSetUntil }

    private func refresh() {
        guard let v = read(), abs(v - brightness) > 0.001 else { return }
        let delta = v - brightness
        brightness = v
        onChange?(v, delta)
    }

    private func read() -> Float? {
        guard let getFn else { return nil }
        var v: Float = 0
        return getFn(display, &v) == 0 ? v : nil
    }
}
