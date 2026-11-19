import Observation
import SwiftUI

/// Module 3: Battery. Transient like the System HUD — appears only when
/// something happens, then hands the island back.
///   • charger in / out, charged, Low Power Mode → compact (iPhone style)
///   • low battery (20 / 10 / 5 %) → peek banner (more urgent)
///   • hover while showing → Battery card with details
@MainActor
@Observable
final class BatteryModule: IslandModule {
    enum Event: Equatable {
        case charging          // plugged in and charging
        case onHold            // plugged in, Optimized Charging holding
        case unplugged
        case charged
        case lowPower(Bool)
        case low(Int)          // threshold crossed
    }

    let id = "battery"
    let priority = 90          // below the System HUD (a key press wins)

    let monitor = BatteryMonitor()
    private(set) var event: Event = .charging
    private(set) var isActive = false

    @ObservationIgnored var onActiveChange: (() -> Void)?
    @ObservationIgnored var onPeek: (() -> Void)?
    @ObservationIgnored weak var controller: IslandController?
    @ObservationIgnored private var hideTask: Task<Void, Never>?
    @ObservationIgnored private var plugTask: Task<Void, Never>?
    /// Tests only: what the "settled" read after plugging in returns.
    @ObservationIgnored private var settledOverride: BatteryMonitor.State?

    static let thresholds = [20, 10, 5]
    static let compactDuration: TimeInterval = 2.6

    var compactSideWidth: CGFloat? { 80 }
    var switcherSymbol: String? { "battery.75percent" }
    var isAvailableInSwitcher: Bool { monitor.state.hasBattery }
    private var settings: AppSettings { AppSettings.shared }

    func start() {
        monitor.onChange = { [weak self] old, new in self?.handle(old: old, new: new) }
        monitor.start()
    }

    // MARK: Events

    private func handle(old: BatteryMonitor.State, new: BatteryMonitor.State) {
        guard new.hasBattery else { return }

        // Charger in: macOS reports "not charging" for a moment while it
        // negotiates with the adapter, so read the settled state after 1 s.
        if !old.isPluggedIn, new.isPluggedIn {
            guard settings.batteryShowPower else { return }
            plugTask?.cancel()
            plugTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled, let self else { return }
                let s = self.settledOverride ?? self.monitor.state
                guard s.isPluggedIn else { return }
                self.post(s.isCharging ? .charging : (s.isCharged || s.percent >= 100) ? .charged : .onHold)
            }
            return
        }
        if old.isPluggedIn, !new.isPluggedIn {
            plugTask?.cancel()
            if settings.batteryShowPower { post(.unplugged) }
            return
        }
        // Just finished charging: 100 %, or macOS marks it charged at a
        // charge limit / Optimized Charging hold (e.g. 80 %).
        let justCharged = (new.percent >= 100 && old.percent < 100) || (new.isCharged && !old.isCharged)
        if new.isPluggedIn, justCharged, settings.batteryShowCharged {
            post(.charged)
            return
        }
        // Low battery: crossed a threshold while on battery
        if !new.isPluggedIn, settings.batteryLowAlerts,
           let t = Self.thresholds.first(where: { old.percent > $0 && new.percent <= $0 }) {
            post(.low(t))
            return
        }
        if old.isLowPowerMode != new.isLowPowerMode, settings.batteryShowPower {
            post(.lowPower(new.isLowPowerMode))
        }
    }

    private func post(_ e: Event) {
        withAnimation(.snappy) { event = e }
        if !isActive {
            isActive = true
            onActiveChange?()
        }
        if case .low = e {
            onPeek?()                                   // urgent → banner under the notch
            scheduleHide(after: max(settings.peekDuration + 1.5, 4) - 0.05)
        } else {
            scheduleHide(after: Self.compactDuration)
        }
    }

    private func scheduleHide(after seconds: TimeInterval) {
        hideTask?.cancel()
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self else { return }
            if let c = self.controller, c.state == .expanded, c.activeModule?.id == self.id {
                self.scheduleHide(after: 0.8)          // pinned while the card is open
                return
            }
            self.isActive = false
            self.onActiveChange?()
        }
    }

    // MARK: Dev hooks (simulate events with the real battery numbers)

    func debugPost(_ name: String) {
        switch name {
        case "plug": post(monitor.state.isOnHold ? .onHold : .charging)
        case "hold": post(.onHold)
        case "unplug": post(.unplugged)
        case "charged": post(.charged)
        case "low": post(.low(10))
        case "lowpower": post(.lowPower(true))
        default: break
        }
    }

    /// Runs a fake old → new transition through the REAL event logic.
    func debugScenario(_ name: String) {
        typealias S = BatteryMonitor.State
        func st(_ p: Int, plugged: Bool, charging: Bool = false, charged: Bool = false, lpm: Bool = false) -> S {
            S(hasBattery: true, percent: p, isPluggedIn: plugged, isCharging: charging, isCharged: charged,
              minutesToFull: charging ? 90 : nil, minutesToEmpty: plugged ? nil : p * 4,
              adapterWatts: plugged ? 35 : nil, isLowPowerMode: lpm)
        }
        settledOverride = nil
        switch name {
        case "unplug":          handle(old: st(38, plugged: true, charging: true), new: st(38, plugged: false))
        case "plug_charging":   settledOverride = st(38, plugged: true, charging: true)
                                handle(old: st(38, plugged: false), new: st(38, plugged: true, charging: true))
        case "plug_negotiating":settledOverride = st(38, plugged: true, charging: true)
                                handle(old: st(38, plugged: false), new: st(38, plugged: true))   // not charging yet
        case "plug_full":       settledOverride = st(100, plugged: true, charged: true)
                                handle(old: st(100, plugged: false), new: st(100, plugged: true, charged: true))
        case "plug_hold":       settledOverride = st(80, plugged: true)
                                handle(old: st(80, plugged: false), new: st(80, plugged: true))
        case "charged_limit":   handle(old: st(79, plugged: true, charging: true), new: st(80, plugged: true, charged: true))
        case "charged_100":     handle(old: st(99, plugged: true, charging: true), new: st(100, plugged: true, charging: true))
        case "low20":           handle(old: st(21, plugged: false), new: st(20, plugged: false))
        case "low10":           handle(old: st(11, plugged: false), new: st(10, plugged: false))
        case "low5":            handle(old: st(6, plugged: false), new: st(5, plugged: false))
        case "none_plugged20":  handle(old: st(21, plugged: true, charging: true), new: st(20, plugged: true, charging: true))
        case "none_19":         handle(old: st(20, plugged: false), new: st(19, plugged: false))
        case "lowpower_on":     handle(old: st(50, plugged: false), new: st(50, plugged: false, lpm: true))
        case "none_disabled":   let was = settings.batteryShowPower
                                settings.batteryShowPower = false
                                handle(old: st(38, plugged: true, charging: true), new: st(38, plugged: false))
                                settings.batteryShowPower = was
        default: break
        }
    }

    // MARK: Views

    func compactLeading() -> AnyView { AnyView(BatteryCompactLeading(module: self)) }
    func compactTrailing() -> AnyView { AnyView(BatteryCompactTrailing(module: self)) }
    func expanded() -> AnyView { AnyView(BatteryExpanded(module: self)) }
    func peekView() -> AnyView? {
        guard case .low = event else { return nil }
        return AnyView(BatteryLowPeek(module: self))
    }
}
