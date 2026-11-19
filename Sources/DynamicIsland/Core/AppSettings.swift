import Foundation
import Observation

/// User preferences, persisted in UserDefaults (domain: local.dynamicisland).
@MainActor
@Observable
final class AppSettings {
    static let shared = AppSettings()
    /// Set by the System HUD module (it owns the key interceptor).
    @ObservationIgnored static var onReplaceSystemHUDChange: ((Bool) -> Void)?

    @ObservationIgnored private let defaults = UserDefaults.standard

    // Appearance
    var style: IslandStylePreference {
        didSet { defaults.set(style.rawValue, forKey: Keys.style) }
    }

    /// Which display shows the island.
    var display: IslandDisplayChoice {
        didSet { defaults.set(display.rawValue, forKey: Keys.display); Self.onDisplayChange?() }
    }
    /// Step aside while an app is in full screen.
    var hideInFullScreen: Bool {
        didSet { defaults.set(hideInFullScreen, forKey: Keys.hideInFullScreen); Self.onDisplayChange?() }
    }
    /// ...but still show volume / brightness (their keys are ours).
    var hudInFullScreen: Bool {
        didSet { defaults.set(hudInFullScreen, forKey: Keys.hudInFullScreen) }
    }
    @ObservationIgnored static var onDisplayChange: (() -> Void)?

    // Peek
    /// Peek when the next track starts on its own / another app takes over.
    var peekOnTrackChange: Bool {
        didSet { defaults.set(peekOnTrackChange, forKey: Keys.peekOnTrackChange) }
    }
    /// Peek when playback is controlled from outside the island
    /// (keyboard media keys, headphones, Control Center).
    var peekOnMediaKey: Bool {
        didSet { defaults.set(peekOnMediaKey, forKey: Keys.peekOnMediaKey) }
    }
    /// Seconds the peek stays up.
    var peekDuration: Double {
        didSet { defaults.set(peekDuration, forKey: Keys.peekDuration) }
    }

    // Now Playing
    /// Seconds paused before the island hides (0 = never).
    var pauseHideDelay: Double {
        didSet { defaults.set(pauseHideDelay, forKey: Keys.pauseHideDelay) }
    }
    var showVolume: Bool {
        didSet { defaults.set(showVolume, forKey: Keys.showVolume) }
    }
    var showAlsoPlaying: Bool {
        didSet { defaults.set(showAlsoPlaying, forKey: Keys.showAlsoPlaying) }
    }
    /// Starting a new source pauses Spotify / Music if they were playing.
    var onePlayerAtATime: Bool {
        didSet { defaults.set(onePlayerAtATime, forKey: Keys.onePlayerAtATime) }
    }
    /// Show BlackHole, Teams Audio, Background Music… in the output picker.
    var showVirtualDevices: Bool {
        didSet { defaults.set(showVirtualDevices, forKey: Keys.showVirtualDevices) }
    }
    /// Show volume / brightness in the island and hide macOS's own box.
    var replaceSystemHUD: Bool {
        didSet {
            defaults.set(replaceSystemHUD, forKey: Keys.replaceSystemHUD)
            Self.onReplaceSystemHUDChange?(replaceSystemHUD)
        }
    }
    // Calendar
    var calendarEnabled: Bool {
        didSet { defaults.set(calendarEnabled, forKey: Keys.calendarEnabled) }
    }
    /// Minutes before a meeting when the countdown + first peek appear.
    var calendarLeadMinutes: Int {
        didSet { defaults.set(calendarLeadMinutes, forKey: Keys.calendarLeadMinutes) }
    }
    var calendarPeekAtStart: Bool {
        didSet { defaults.set(calendarPeekAtStart, forKey: Keys.calendarPeekAtStart) }
    }

    // Shelf
    var shelfEnabled: Bool {
        didSet { defaults.set(shelfEnabled, forKey: Keys.shelfEnabled) }
    }

    // Battery
    /// Charger connected / disconnected, Low Power Mode changes.
    var batteryShowPower: Bool {
        didSet { defaults.set(batteryShowPower, forKey: Keys.batteryShowPower) }
    }
    var batteryShowCharged: Bool {
        didSet { defaults.set(batteryShowCharged, forKey: Keys.batteryShowCharged) }
    }
    /// Banner at 20 %, 10 % and 5 % while on battery.
    var batteryLowAlerts: Bool {
        didSet { defaults.set(batteryLowAlerts, forKey: Keys.batteryLowAlerts) }
    }

    /// Peek when headphones / speakers connect (AirPods, Bluetooth, AirPlay).
    var peekOnRouteChange: Bool {
        didSet { defaults.set(peekOnRouteChange, forKey: Keys.peekOnRouteChange) }
    }

    private enum Keys {
        static let style = "style"
        static let display = "display"
        static let hideInFullScreen = "hideInFullScreen"
        static let hudInFullScreen = "hudInFullScreen"
        static let peekOnTrackChange = "peekOnTrackChange"
        static let peekOnMediaKey = "peekOnMediaKey"
        static let peekDuration = "peekDuration"
        static let pauseHideDelay = "pauseHideDelay"
        static let showVolume = "showVolume"
        static let showAlsoPlaying = "showAlsoPlaying"
        static let onePlayerAtATime = "onePlayerAtATime"
        static let showVirtualDevices = "showVirtualDevices"
        static let peekOnRouteChange = "peekOnRouteChange"
        static let replaceSystemHUD = "replaceSystemHUD"
        static let batteryShowPower = "batteryShowPower"
        static let shelfEnabled = "shelfEnabled"
        static let calendarEnabled = "calendarEnabled"
        static let calendarLeadMinutes = "calendarLeadMinutes"
        static let calendarPeekAtStart = "calendarPeekAtStart"
        static let batteryShowCharged = "batteryShowCharged"
        static let batteryLowAlerts = "batteryLowAlerts"
    }

    private init() {
        defaults.register(defaults: [
            Keys.style: IslandStylePreference.auto.rawValue,
            Keys.display: IslandDisplayChoice.notch.rawValue,
            Keys.hideInFullScreen: true,
            Keys.hudInFullScreen: true,
            Keys.peekOnTrackChange: true,
            Keys.peekOnMediaKey: true,
            Keys.peekDuration: 3.2,
            Keys.pauseHideDelay: 20.0,
            Keys.showVolume: true,
            Keys.showAlsoPlaying: true,
            Keys.onePlayerAtATime: true,
            Keys.showVirtualDevices: false,
            Keys.peekOnRouteChange: true,
            Keys.replaceSystemHUD: true,
            Keys.batteryShowPower: true,
            Keys.shelfEnabled: true,
            Keys.calendarEnabled: true,
            Keys.calendarLeadMinutes: 10,
            Keys.calendarPeekAtStart: true,
            Keys.batteryShowCharged: true,
            Keys.batteryLowAlerts: true,
        ])
        style = IslandStylePreference(rawValue: defaults.string(forKey: Keys.style) ?? "") ?? .auto
        display = IslandDisplayChoice(rawValue: defaults.string(forKey: Keys.display) ?? "") ?? .notch
        hideInFullScreen = defaults.bool(forKey: Keys.hideInFullScreen)
        hudInFullScreen = defaults.bool(forKey: Keys.hudInFullScreen)
        peekOnTrackChange = defaults.bool(forKey: Keys.peekOnTrackChange)
        peekOnMediaKey = defaults.bool(forKey: Keys.peekOnMediaKey)
        peekDuration = defaults.double(forKey: Keys.peekDuration)
        pauseHideDelay = defaults.double(forKey: Keys.pauseHideDelay)
        showVolume = defaults.bool(forKey: Keys.showVolume)
        showAlsoPlaying = defaults.bool(forKey: Keys.showAlsoPlaying)
        onePlayerAtATime = defaults.bool(forKey: Keys.onePlayerAtATime)
        showVirtualDevices = defaults.bool(forKey: Keys.showVirtualDevices)
        peekOnRouteChange = defaults.bool(forKey: Keys.peekOnRouteChange)
        replaceSystemHUD = defaults.bool(forKey: Keys.replaceSystemHUD)
        batteryShowPower = defaults.bool(forKey: Keys.batteryShowPower)
        shelfEnabled = defaults.bool(forKey: Keys.shelfEnabled)
        calendarEnabled = defaults.bool(forKey: Keys.calendarEnabled)
        calendarLeadMinutes = defaults.integer(forKey: Keys.calendarLeadMinutes)
        calendarPeekAtStart = defaults.bool(forKey: Keys.calendarPeekAtStart)
        batteryShowCharged = defaults.bool(forKey: Keys.batteryShowCharged)
        batteryLowAlerts = defaults.bool(forKey: Keys.batteryLowAlerts)
    }
}
