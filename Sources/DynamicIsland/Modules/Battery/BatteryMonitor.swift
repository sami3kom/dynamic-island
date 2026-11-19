import Foundation
import IOKit
import IOKit.ps
import Observation

/// Battery state from IOKit. Event-driven: IOPowerSources notifies on every
/// change (plug, unplug, each %), Low Power Mode via ProcessInfo. No polling.
@MainActor
@Observable
final class BatteryMonitor {
    struct State: Equatable {
        var hasBattery = false
        var percent = 0
        var isPluggedIn = false
        var isCharging = false
        /// macOS reports "charged" (100%, or held at the optimized limit).
        var isCharged = false
        /// Minutes; nil while macOS is still calculating.
        var minutesToFull: Int?
        var minutesToEmpty: Int?
        var adapterWatts: Int?
        var isLowPowerMode = false
        /// Plugged in, not full, not charging → Optimized Charging is holding it.
        var isOnHold: Bool { isPluggedIn && !isCharging && !isCharged && percent < 100 }
    }

    struct Health: Equatable {
        var maximumCapacity: Int?      // % of design capacity
        var cycleCount: Int?
        var temperatureC: Double?
    }

    private(set) var state = State()
    private(set) var health = Health()

    /// Called with (old, new) on every change.
    @ObservationIgnored var onChange: ((State, State) -> Void)?
    @ObservationIgnored private var started = false
    @ObservationIgnored private var source: CFRunLoopSource?

    func start() {
        guard !started else { return }
        started = true
        state = Self.read()
        health = Self.readHealth()

        let ctx = Unmanaged.passUnretained(self).toOpaque()
        if let src = IOPSNotificationCreateRunLoopSource({ ctx in
            guard let ctx else { return }
            let me = Unmanaged<BatteryMonitor>.fromOpaque(ctx).takeUnretainedValue()
            DispatchQueue.main.async { MainActor.assumeIsolated { me.refresh() } }
        }, ctx)?.takeRetainedValue() {
            source = src
            CFRunLoopAddSource(CFRunLoopGetMain(), src, .defaultMode)
        }

        NotificationCenter.default.addObserver(
            forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    func refresh() {
        let new = Self.read()
        guard new != state else { return }
        let old = state
        state = new
        // Health barely changes; re-read when the power source flips.
        if old.isPluggedIn != new.isPluggedIn { health = Self.readHealth() }
        onChange?(old, new)
    }

    // MARK: Reading

    private static func read() -> State {
        var s = State()
        s.isLowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef]
        else { return s }

        for ps in list {
            guard let d = IOPSGetPowerSourceDescription(info, ps)?.takeUnretainedValue() as? [String: Any],
                  d[kIOPSTypeKey] as? String == kIOPSInternalBatteryType
            else { continue }
            s.hasBattery = true
            let cur = d[kIOPSCurrentCapacityKey] as? Int ?? 0
            let max = d[kIOPSMaxCapacityKey] as? Int ?? 100
            s.percent = max > 0 ? Int((Double(cur) / Double(max) * 100).rounded()) : cur
            s.isPluggedIn = d[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue
            s.isCharging = d[kIOPSIsChargingKey] as? Bool ?? false
            s.isCharged = d[kIOPSIsChargedKey] as? Bool ?? (s.isPluggedIn && s.percent >= 100)
            if let m = d[kIOPSTimeToFullChargeKey] as? Int, m > 0 { s.minutesToFull = m }
            if let m = d[kIOPSTimeToEmptyKey] as? Int, m > 0 { s.minutesToEmpty = m }
            break
        }
        if s.isPluggedIn,
           let a = IOPSCopyExternalPowerAdapterDetails()?.takeRetainedValue() as? [String: Any],
           let w = a[kIOPSPowerAdapterWattsKey] as? Int {
            s.adapterWatts = w
        }
        return s
    }

    private static func readHealth() -> Health {
        var h = Health()
        let svc = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard svc != 0 else { return h }
        defer { IOObjectRelease(svc) }
        var props: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(svc, &props, kCFAllocatorDefault, 0) == KERN_SUCCESS,
              let p = props?.takeRetainedValue() as? [String: Any] else { return h }
        h.cycleCount = p["CycleCount"] as? Int
        let full = (p["NominalChargeCapacity"] as? Int) ?? (p["AppleRawMaxCapacity"] as? Int)
        if let full, let design = p["DesignCapacity"] as? Int, design > 0 {
            h.maximumCapacity = min(100, Int((Double(full) / Double(design) * 100).rounded()))
        }
        if let t = p["Temperature"] as? Int { h.temperatureC = Double(t) / 100 }
        return h
    }
}
