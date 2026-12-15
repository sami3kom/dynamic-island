import Foundation
import CoreGraphics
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
    /// A module was turned on / off or a card hidden: refresh right away.
    @ObservationIgnored static var onModulesChange: (() -> Void)?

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
        didSet { defaults.set(calendarEnabled, forKey: Keys.calendarEnabled); Self.onModulesChange?() }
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
        didSet { defaults.set(shelfEnabled, forKey: Keys.shelfEnabled); Self.onModulesChange?() }
    }

    // Look & gestures
    var islandSize: IslandSize {
        didSet { defaults.set(islandSize.rawValue, forKey: Keys.islandSize); Self.onDisplayChange?() }
    }
    /// Open when the pointer rests on the island (off = click to open).
    var openOnHover: Bool {
        didSet { defaults.set(openOnHover, forKey: Keys.openOnHover) }
    }
    var hoverSpeed: HoverSpeed {
        didSet { defaults.set(hoverSpeed.rawValue, forKey: Keys.hoverSpeed) }
    }
    /// Force click (press firmly) on the island = play / pause.
    var forceClickPlayPause: Bool {
        didSet { defaults.set(forceClickPlayPause, forKey: Keys.forceClickPlayPause) }
    }
    /// Two-finger swipe sideways on the closed island = next / previous track.
    var swipeSkipsTracks: Bool {
        didSet { defaults.set(swipeSkipsTracks, forKey: Keys.swipeSkipsTracks) }
    }

    // Cards (pages of the open island)
    static let defaultPageOrder = ["nowPlaying", "claude", "activities", "calendar", "timer", "shelf", "mirror", "battery"]
    /// Your order of the cards.
    var pageOrder: [String] {
        didSet { defaults.set(pageOrder, forKey: Keys.pageOrder) }
    }
    /// Cards you turned off.
    var hiddenPages: [String] {
        didSet { defaults.set(hiddenPages, forKey: Keys.hiddenPages); Self.onModulesChange?() }
    }
    /// Smart Stack: what's live right now comes first.
    var smartPageOrder: Bool {
        didSet { defaults.set(smartPageOrder, forKey: Keys.smartPageOrder) }
    }

    /// Close macOS's own notification banner when the island shows it.
    var hideSystemBanners: Bool {
        didSet { defaults.set(hideSystemBanners, forKey: Keys.hideSystemBanners) }
    }

    // Extras
    /// Trackpad ticks when cards land, sliders hit an end, timers finish.
    var haptics: Bool {
        didSet { defaults.set(haptics, forKey: Keys.haptics) }
    }
    /// Synced lyrics in the player (fetched from LRCLIB by title + artist).
    var showLyrics: Bool {
        didSet { defaults.set(showLyrics, forKey: Keys.showLyrics) }
    }
    /// Green / orange dots while the camera / microphone is in use.
    var showPrivacyDots: Bool {
        didSet { defaults.set(showPrivacyDots, forKey: Keys.showPrivacyDots); Self.onModulesChange?() }
    }
    /// Mirror macOS notification banners in the island (needs Accessibility).
    var showNotifications: Bool {
        didSet { defaults.set(showNotifications, forKey: Keys.showNotifications) }
    }
    /// Banner when a Focus turns on or off (needs Accessibility).
    var showFocus: Bool {
        didSet { defaults.set(showFocus, forKey: Keys.showFocus) }
    }
    /// Download progress from the Downloads folder.
    var showDownloads: Bool {
        didSet { defaults.set(showDownloads, forKey: Keys.showDownloads); Self.onModulesChange?() }
    }
    /// Claude Code card + live activity while a chat works.
    var showClaudeCode: Bool {
        didSet { defaults.set(showClaudeCode, forKey: Keys.showClaudeCode); Self.onModulesChange?() }
    }
    /// Status line + permission hook installed in Claude Code's settings
    /// (plan limits, answering prompts from the island).
    var claudeConnected: Bool {
        didSet { defaults.set(claudeConnected, forKey: Keys.claudeConnected) }
    }
    /// Banner (and sound) when a Claude chat waits for you.
    var claudeNeedsYouBanner: Bool {
        didSet { defaults.set(claudeNeedsYouBanner, forKey: Keys.claudeNeedsYouBanner) }
    }
    var claudeSound: Bool {
        didSet { defaults.set(claudeSound, forKey: Keys.claudeSound) }
    }
    /// Chime when a Claude chat finishes.
    var claudeDoneSound: Bool {
        didSet { defaults.set(claudeDoneSound, forKey: Keys.claudeDoneSound) }
    }
    /// The second activity's bubble sits left of the island (keeps the
    /// menu bar icons on the right uncovered) or right of it.
    var bubbleOnLeft: Bool {
        didSet { defaults.set(bubbleOnLeft, forKey: Keys.bubbleOnLeft); Self.onModulesChange?() }
    }
    /// Banner when a Claude chat finishes its work.
    var claudeDoneBanner: Bool {
        didSet { defaults.set(claudeDoneBanner, forKey: Keys.claudeDoneBanner) }
    }
    /// AirPods battery levels in the connect banner.
    var showAirPodsBattery: Bool {
        didSet { defaults.set(showAirPodsBattery, forKey: Keys.showAirPodsBattery) }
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
        static let islandSize = "islandSize"
        static let openOnHover = "openOnHover"
        static let hoverSpeed = "hoverSpeed"
        static let forceClickPlayPause = "forceClickPlayPause"
        static let swipeSkipsTracks = "swipeSkipsTracks"
        static let hideSystemBanners = "hideSystemBanners"
        static let pageOrder = "pageOrder"
        static let hiddenPages = "hiddenPages"
        static let smartPageOrder = "smartPageOrder"
        static let haptics = "haptics"
        static let showLyrics = "showLyrics"
        static let showPrivacyDots = "showPrivacyDots"
        static let showNotifications = "showNotifications"
        static let showFocus = "showFocus"
        static let showDownloads = "showDownloads"
        static let showClaudeCode = "showClaudeCode"
        static let claudeConnected = "claudeConnected"
        static let claudeNeedsYouBanner = "claudeNeedsYouBanner"
        static let claudeSound = "claudeSound"
        static let claudeDoneSound = "claudeDoneSound"
        static let bubbleOnLeft = "bubbleOnLeft"
        static let claudeDoneBanner = "claudeDoneBanner"
        static let showAirPodsBattery = "showAirPodsBattery"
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
            Keys.islandSize: IslandSize.standard.rawValue,
            Keys.openOnHover: true,
            Keys.hoverSpeed: HoverSpeed.normal.rawValue,
            Keys.forceClickPlayPause: true,
            Keys.swipeSkipsTracks: true,
            Keys.hideSystemBanners: true,
            Keys.pageOrder: AppSettings.defaultPageOrder,
            Keys.hiddenPages: [String](),
            Keys.smartPageOrder: true,
            Keys.haptics: true,
            Keys.showLyrics: true,
            Keys.showPrivacyDots: true,
            Keys.showNotifications: true,
            Keys.showFocus: true,
            Keys.showDownloads: true,
            Keys.showClaudeCode: true,
            Keys.claudeConnected: false,
            Keys.claudeNeedsYouBanner: true,
            Keys.claudeSound: true,
            Keys.claudeDoneSound: true,
            Keys.bubbleOnLeft: true,
            Keys.claudeDoneBanner: true,
            Keys.showAirPodsBattery: true,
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
        haptics = defaults.bool(forKey: Keys.haptics)
        showLyrics = defaults.bool(forKey: Keys.showLyrics)
        showPrivacyDots = defaults.bool(forKey: Keys.showPrivacyDots)
        showNotifications = defaults.bool(forKey: Keys.showNotifications)
        showFocus = defaults.bool(forKey: Keys.showFocus)
        showDownloads = defaults.bool(forKey: Keys.showDownloads)
        showClaudeCode = defaults.bool(forKey: Keys.showClaudeCode)
        claudeConnected = defaults.bool(forKey: Keys.claudeConnected)
        claudeNeedsYouBanner = defaults.bool(forKey: Keys.claudeNeedsYouBanner)
        claudeSound = defaults.bool(forKey: Keys.claudeSound)
        claudeDoneSound = defaults.bool(forKey: Keys.claudeDoneSound)
        bubbleOnLeft = defaults.bool(forKey: Keys.bubbleOnLeft)
        claudeDoneBanner = defaults.bool(forKey: Keys.claudeDoneBanner)
        showAirPodsBattery = defaults.bool(forKey: Keys.showAirPodsBattery)
        let saved = defaults.stringArray(forKey: Keys.pageOrder) ?? AppSettings.defaultPageOrder
        // Keep cards added in later versions, in their default spot.
        var seenIDs = Set<String>()
        pageOrder = (saved + AppSettings.defaultPageOrder).filter { seenIDs.insert($0).inserted }
        hiddenPages = defaults.stringArray(forKey: Keys.hiddenPages) ?? []
        smartPageOrder = defaults.bool(forKey: Keys.smartPageOrder)
        hideSystemBanners = defaults.bool(forKey: Keys.hideSystemBanners)
        islandSize = IslandSize(rawValue: defaults.string(forKey: Keys.islandSize) ?? "") ?? .standard
        openOnHover = defaults.bool(forKey: Keys.openOnHover)
        hoverSpeed = HoverSpeed(rawValue: defaults.string(forKey: Keys.hoverSpeed) ?? "") ?? .normal
        forceClickPlayPause = defaults.bool(forKey: Keys.forceClickPlayPause)
        swipeSkipsTracks = defaults.bool(forKey: Keys.swipeSkipsTracks)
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

enum IslandSize: String, CaseIterable {
    case compact, standard, large
    var title: String { switch self { case .compact: "Compact"; case .standard: "Standard"; case .large: "Large" } }
    /// Scales the open card and banners (the band always hugs the notch).
    var scale: CGFloat { switch self { case .compact: 0.9; case .standard: 1; case .large: 1.12 } }
}

enum HoverSpeed: String, CaseIterable {
    case fast, normal, relaxed
    var title: String { switch self { case .fast: "Instant"; case .normal: "Normal"; case .relaxed: "Relaxed" } }
    var delay: TimeInterval { switch self { case .fast: 0.04; case .normal: 0.12; case .relaxed: 0.35 } }
}
