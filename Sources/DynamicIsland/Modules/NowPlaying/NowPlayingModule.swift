import AppKit
import CoreImage
import Observation
import SwiftUI

/// Module 1 — Now Playing (Spotify, Music, browsers, Podcasts… anything that
/// reports to macOS "Now Playing").
@MainActor
@Observable
final class NowPlayingModule: IslandModule {
    let id = "nowPlaying"
    let priority = 50

    /// Why the island is peeking — the peek banner shows a matching glyph.
    enum PeekReason: Equatable {
        case newTrack, paused, resumed, next, previous
        /// Headphones / speaker connected (not chosen in our own picker).
        case route(AudioOutputManager.Device)   // kept for the shared peek view; posted by System HUD
    }

    // MARK: Data (normalized "media" category)

    private(set) var title: String?
    private(set) var artist: String?
    private(set) var album: String?
    private(set) var isPlaying = false
    private(set) var artwork: NSImage?
    private(set) var accent: Color = .white
    private(set) var appIcon: NSImage?
    private(set) var appName: String?
    private(set) var bundleID: String?
    /// Shuffle / repeat — from Now Playing when the player reports it,
    /// otherwise from the player's AppleScript (Spotify, Music).
    private(set) var shuffleOn = false
    private(set) var repeatState: RepeatState = .off
    private(set) var supportsRepeatOne = true
    /// Raw Now Playing values (nil = player doesn't report them).
    private var mrShuffle: Int?   // observed: drives whether the buttons show
    private var mrRepeat: Int?
    /// Bumped on every track change (drives artwork/title transitions).
    private(set) var trackID = 0
    /// Clean, display-ready version of title/artist/album (see TrackFormatter).
    private(set) var track = FormattedTrack(title: "Not Playing", featuring: nil, artist: nil, album: nil, badges: [])

    private(set) var duration: TimeInterval = 0
    private var elapsedAtStamp: TimeInterval = 0
    private var stamp = Date()
    private var rate: Double = 0

    /// True once paused longer than the "hide when paused" setting.
    private var pausedTooLong = false

    var isActive: Bool { title != nil && !pausedTooLong }
    var pageTitle: String? { appName ?? "Now Playing" }
    var isAvailableAsPage: Bool { title != nil }

    /// Only show shuffle / repeat when the player can actually do them
    /// (reports them to macOS, or is scriptable like Spotify / Music).
    var supportsShuffle: Bool { mrShuffle != nil || PlayerScripting.isScriptable(bundleID) }
    var supportsRepeat: Bool { mrRepeat != nil || PlayerScripting.isScriptable(bundleID) }
    /// Live streams report no duration.
    var isLive: Bool { title != nil && duration <= 0 }

    /// ♥ state for players that support it (Apple Music). nil = unsupported.
    private(set) var isFavorite: Bool?
    var supportsFavorite: Bool { PlayerScripting.supportsFavorite(bundleID) && isFavorite != nil }

    private(set) var peekReason: PeekReason = .newTrack

    /// System audio output (device picker + volume).
    let output = AudioOutputManager.shared
    @ObservationIgnored private var favoriteLockUntil = Date.distantPast

    @ObservationIgnored var onActiveChange: (() -> Void)?
    @ObservationIgnored var onPeek: (() -> Void)?
    @ObservationIgnored private let bridge = MediaRemoteBridge()
    @ObservationIgnored private var pauseTask: Task<Void, Never>?
    @ObservationIgnored private var seekLockUntil = Date.distantPast
    /// Last time the user acted through the island (buttons, swipe, seek).
    @ObservationIgnored private var lastUserAction = Date.distantPast
    @ObservationIgnored private var modesLockUntil = Date.distantPast
    /// While set, stale `playing` values from the stream can't undo an optimistic toggle.
    @ObservationIgnored private var playLockUntil = Date.distantPast
    @ObservationIgnored private var verifyTask: Task<Void, Never>?
    @ObservationIgnored private var modesVerifyTask: Task<Void, Never>?
    @ObservationIgnored private var artworkClearTask: Task<Void, Never>?
    /// Cheap artwork identity (length + tail) instead of hashing ~100 KB of base64.
    @ObservationIgnored private var lastArtworkSignature: String?

    // MARK: Swapper (previous source)

    /// What was playing before the current source took over, kept so you can
    /// jump back with one click.
    struct RecentSource: Equatable {
        let bundleID: String
        let appName: String?
        let appIcon: NSImage?
        let title: String
        let artist: String?
        let artwork: NSImage?
        static func == (a: Self, b: Self) -> Bool { a.bundleID == b.bundleID && a.title == b.title }
    }
    private(set) var previousSource: RecentSource?

    /// Previous source, only while its app is still running.
    var swapCandidate: RecentSource? {
        guard let p = previousSource, p.bundleID != bundleID,
              !NSRunningApplication.runningApplications(withBundleIdentifier: p.bundleID).isEmpty else { return nil }
        return p
    }

    /// Pause what plays now and go back to the previous source. Spotify and
    /// Music resume by themselves; other apps (browsers) can't be told to play
    /// from outside, so their tab / window is brought forward instead.
    func swapToPrevious() {
        guard let prev = swapCandidate else { return }
        Haptics.tick()
        lastUserAction = Date()
        swapping = Date()
        if isPlaying {
            withAnimation(.snappy) { isPlaying = false }
            playLockUntil = Date().addingTimeInterval(0.9)
            bridge.send(.pause)
        }
        if PlayerScripting.isScriptable(prev.bundleID) {
            PlayerScripting.play(bundleID: prev.bundleID)
        } else {
            WindowFocuser.toggle(bundleID: prev.bundleID, title: prev.title, onlyShow: true)
        }
        verifySoon(after: 1.4)
    }
    @ObservationIgnored private var swapping = Date.distantPast

    /// Dev hook: pretend another running app was playing before (UI check only).
    func debugFakePrevious() {
        let candidates = ["net.imput.helium", "com.google.Chrome", "com.apple.Safari", "com.spotify.client", "com.apple.Music"]
        guard let b = candidates.first(where: { $0 != bundleID && !NSRunningApplication.runningApplications(withBundleIdentifier: $0).isEmpty }),
              let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: b) else { return }
        withAnimation(.snappy) {
            previousSource = RecentSource(bundleID: b, appName: FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: ""),
                                          appIcon: NSWorkspace.shared.icon(forFile: url.path), title: "MacBook Pro M6 Unboxing & Review",
                                          artist: "Brandon Butch", artwork: nil)
        }
    }

    /// Synced lyrics for the current track (shown in place of the album line).
    let lyrics = LyricsProvider()

    /// Every app currently outputting sound (not just the "now playing" one).
    let audio = AudioActivityMonitor()

    /// Apps making sound other than the one shown — macOS's Now Playing only
    /// tracks one app at a time (the last one that started playback).
    var otherSources: [AudioActivityMonitor.Source] {
        audio.sources.filter { $0.bundleID != bundleID && $0.bundleID != swapCandidate?.bundleID }
    }

    func start() {
        bridge.onUpdate = { [weak self] info in self?.apply(info) }
        bridge.start()
        audio.start()
        output.start()
        // Media keys: SystemKeyMonitor.shared (shared with the System HUD).
        SystemKeyMonitor.shared.subscribe { _ in }
    }

    func stop() {
        bridge.stop()
        audio.stop()
    }

    // MARK: Favorite (♥)

    func toggleFavorite() {
        guard let bid = bundleID, let current = isFavorite else { return }
        lastUserAction = Date()
        favoriteLockUntil = Date().addingTimeInterval(2.5)
        withAnimation(.snappy) { isFavorite = !current }
        PlayerScripting.setFavorite(!current, bundleID: bid)
    }

    func refreshFavorite() {
        guard let bid = bundleID, PlayerScripting.supportsFavorite(bid) else {
            if isFavorite != nil { isFavorite = nil }
            return
        }
        PlayerScripting.readFavorite(bundleID: bid) { [weak self] value in
            guard let self, bid == self.bundleID, Date() > self.favoriteLockUntil else { return }
            if value != self.isFavorite { self.isFavorite = value }
        }
    }

    /// Toggle the exact window/tab that is playing: bring to front, or minimize if already in front.
    func togglePlayingWindow() {
        guard let bid = bundleID else { return }
        WindowFocuser.toggle(bundleID: bid, title: title)  // raw title: browser tab titles contain it verbatim
    }

    // MARK: Controls

    func send(_ command: MediaRemoteBridge.Command) {
        lastUserAction = Date()
        if command == .togglePlayPause {
            withAnimation(.snappy) { isPlaying.toggle() }   // optimistic UI
            playLockUntil = Date().addingTimeInterval(0.9)
        }
        bridge.send(command)
        verifySoon()
    }

    /// Re-read the real player state shortly after a command, so the UI can
    /// never stay out of sync if the command was ignored.
    private func verifySoon(after delay: TimeInterval = 1.1) {
        verifyTask?.cancel()
        verifyTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            self?.bridge.fetchSnapshot()
        }
    }

    /// Same for shuffle/repeat: after the optimistic lock ends, read the truth.
    private func verifyModesSoon() {
        modesVerifyTask?.cancel()
        modesVerifyTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3.2))   // Spotify reports a change 1–2s late
            guard !Task.isCancelled, let self else { return }
            if self.mrShuffle != nil || self.mrRepeat != nil { self.bridge.fetchSnapshot() }
            self.refreshModes()
        }
    }

    func seek(to seconds: TimeInterval) {
        lastUserAction = Date()
        elapsedAtStamp = seconds
        stamp = Date()
        seekLockUntil = Date().addingTimeInterval(1.0) // ignore stale positions briefly
        bridge.seek(to: seconds)
    }

    func toggleShuffle() {
        lastUserAction = Date()
        modesLockUntil = Date().addingTimeInterval(3.0)
        let next = !shuffleOn
        withAnimation(.snappy) { shuffleOn = next }          // optimistic
        if mrShuffle != nil {
            bridge.setShuffle(next ? 3 : 1)
        } else if let bid = bundleID, PlayerScripting.isScriptable(bid) {
            PlayerScripting.setShuffle(next, bundleID: bid)
        } else {
            bridge.send(.toggleShuffle)
        }
        verifyModesSoon()
    }

    func cycleRepeat() {
        lastUserAction = Date()
        modesLockUntil = Date().addingTimeInterval(3.0)
        // off → all → one → off  (Spotify: off ↔ all)
        let next: RepeatState = switch repeatState {
        case .off: .all
        case .all: supportsRepeatOne ? .one : .off
        case .one: .off
        }
        withAnimation(.snappy) { repeatState = next }        // optimistic
        if mrRepeat != nil {
            bridge.setRepeat(next == .off ? 1 : next == .one ? 2 : 3)
        } else if let bid = bundleID, PlayerScripting.isScriptable(bid) {
            PlayerScripting.setRepeat(next, bundleID: bid)
        } else {
            bridge.send(.toggleRepeat)
        }
        verifyModesSoon()
    }

    /// Refresh shuffle/repeat from the player's script interface (if it has one).
    func refreshModes() {
        guard mrShuffle == nil || mrRepeat == nil,
              let bid = bundleID, PlayerScripting.isScriptable(bid) else { return }
        PlayerScripting.read(bundleID: bid) { [weak self] modes in
            guard let self, let modes, Date() > self.modesLockUntil, bid == self.bundleID else { return }
            if self.mrShuffle == nil, modes.shuffle != self.shuffleOn { self.shuffleOn = modes.shuffle }
            if self.mrRepeat == nil, modes.repeatState != self.repeatState { self.repeatState = modes.repeatState }
            self.supportsRepeatOne = modes.supportsRepeatOne
        }
    }

    /// Two-finger scroll on the island = volume (≈ 250pt of travel for 0 → 100%).
    func handleVerticalScroll(_ delta: CGFloat) {
        guard AppSettings.shared.showVolume, output.canSetVolume else { return }
        let base = output.isMuted ? 0 : output.volume
        output.setVolume(base + Float(delta) / 250)
    }

    func handleSwipe(_ direction: SwipeDirection) {
        send(direction == .left ? .next : .previous)
    }

    func elapsed(at date: Date) -> TimeInterval {
        let speed = rate > 0 ? rate : 1          // respects 0.5× / 1.5× playback
        let e = elapsedAtStamp + (isPlaying ? date.timeIntervalSince(stamp) * speed : 0)
        return min(max(e, 0), duration > 0 ? duration : e)
    }

    // MARK: Mapping adapter JSON → model

    private func apply(_ info: [String: Any]) {
        let wasActive = isActive
        let oldTitle = title
        // Snapshot of the current source, in case another app takes over now.
        let before: RecentSource? = bundleID.flatMap { b in
            title.map { RecentSource(bundleID: b, appName: appName, appIcon: appIcon, title: $0,
                                     artist: artist, artwork: artwork) }
        }
        let beforePlaying = isPlaying
        // Where the previous track was, to tell "ended on its own" from "skipped".
        let prevRemaining = duration > 0 ? duration - elapsed(at: Date()) : .infinity

        let newTitle = (info["title"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let newArtist = info["artist"] as? String
        if newTitle != title || newArtist != artist { trackID += 1 }
        title = newTitle
        artist = newArtist
        album = info["album"] as? String
        let formatted = TrackFormatter.format(title: title, artist: artist, album: album)
        if formatted != track { track = formatted }
        let reportedPlaying = info["playing"] as? Bool ?? false
        var externalPlayToggle = false
        if Date() > playLockUntil, reportedPlaying != isPlaying {
            // Same track, play state flipped, not by us → media key / headphones / Control Center.
            externalPlayToggle = oldTitle != nil && oldTitle == newTitle
            withAnimation(.snappy) { isPlaying = reportedPlaying }
        }
        rate = (info["playbackRate"] as? NSNumber)?.doubleValue ?? (isPlaying ? 1 : 0)
        let s = (info["shuffleMode"] as? NSNumber)?.intValue
        if s != mrShuffle { mrShuffle = s }
        let r = (info["repeatMode"] as? NSNumber)?.intValue
        if r != mrRepeat { mrRepeat = r }
        if Date() > modesLockUntil {
            if let s = mrShuffle { shuffleOn = s != 1 }
            if let r = mrRepeat { repeatState = r == 2 ? .one : r == 3 ? .all : .off }
        }
        duration = ((info["durationMicros"] as? NSNumber)?.doubleValue ?? 0) / 1_000_000

        if Date() > seekLockUntil {
            elapsedAtStamp = ((info["elapsedTimeMicros"] as? NSNumber)?.doubleValue ?? 0) / 1_000_000
            if let ts = (info["timestampEpochMicros"] as? NSNumber)?.doubleValue {
                stamp = Date(timeIntervalSince1970: ts / 1_000_000)
            } else {
                stamp = Date()
            }
        }

        let bid = (info["parentApplicationBundleIdentifier"] as? String) ?? (info["bundleIdentifier"] as? String)
        let oldBundleID = bundleID
        if bid != bundleID {
            bundleID = bid
            supportsRepeatOne = bid != PlayerScripting.spotify
            let url = bid.flatMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }
            appIcon = url.map { NSWorkspace.shared.icon(forFile: $0.path) }
            appName = url.map { FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: "") }
        }

        if let b64 = info["artworkData"] as? String {
            artworkClearTask?.cancel()
            let signature = "\(b64.utf8.count):\(b64.suffix(48))"
            if signature != lastArtworkSignature, let data = Data(base64Encoded: b64), let img = NSImage(data: data) {
                lastArtworkSignature = signature
                withAnimation(.easeInOut(duration: 0.35)) {
                    artwork = img
                    accent = Self.accentColor(of: img)
                }
            }
        } else if title == nil {
            clearArtwork()
        } else if artwork != nil, artworkClearTask == nil {
            // No artwork for this track (yet). It often arrives a moment later,
            // so wait briefly instead of flashing — but never keep the previous
            // track's cover for good.
            artworkClearTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(1.5))
                guard !Task.isCancelled, let self else { return }
                self.artworkClearTask = nil
                withAnimation(.easeInOut(duration: 0.3)) { self.clearArtwork() }
            }
        }

        updatePauseTimer()

        if wasActive != isActive { onActiveChange?() }

        // Only music apps: browser / video titles never leave the Mac.
        if AppSettings.shared.showLyrics, !isLive, PlayerScripting.isScriptable(bundleID) {
            lyrics.load(title: title, artist: artist, duration: duration)
        } else if lyrics.hasLyrics {
            lyrics.clear()
        }

        // Another app took over: remember the one it replaced (swapper), and
        // keep one source at a time if asked (only Spotify / Music can be paused
        // from outside).
        if let before, let bid, before.bundleID != bid {
            withAnimation(.snappy) { previousSource = before }
            if AppSettings.shared.onePlayerAtATime, reportedPlaying, beforePlaying,
               Date().timeIntervalSince(swapping) > 3,
               PlayerScripting.isScriptable(before.bundleID) {
                PlayerScripting.pause(bundleID: before.bundleID)
            }
        }

        let trackChanged = oldTitle != nil && title != nil && oldTitle != title
        let sourceChanged = oldBundleID != nil && bid != nil && oldBundleID != bid
        if trackChanged || sourceChanged || (oldBundleID == nil && bid != nil) {
            refreshModes()
            refreshFavorite()
        }

        let settings = AppSettings.shared
        let endedNaturally = trackChanged && prevRemaining < 4
        let recentKey = SystemKeyMonitor.shared.pressed([.media], within: 2.5)

        // 1. System changes: next track started on its own, another app took over.
        if (endedNaturally || sourceChanged), isActive, recentKey == nil, !userCausedRecentChange {
            if settings.peekOnTrackChange { peek(.newTrack) }
            return
        }

        // 2. External control: media keys, headphones, Control Center.
        //    (The island's own buttons set `lastUserAction`, so they never land here.)
        let actedInIsland = Date().timeIntervalSince(lastUserAction) < 3
        guard settings.peekOnMediaKey, isActive, !actedInIsland else { return }
        if let key = recentKey, externalPlayToggle || trackChanged {
            // Precise: we saw the key press (works even while the player is frontmost).
            switch key {
            case .next: peek(.next)
            case .previous: peek(.previous)
            default: peek(reportedPlaying ? .resumed : .paused)
            }
        } else if !userCausedRecentChange, externalPlayToggle {
            peek(reportedPlaying ? .resumed : .paused)
        } else if !userCausedRecentChange, trackChanged, !endedNaturally {
            peek(.next)
        }
    }

    private func peek(_ reason: PeekReason) {
        peekReason = reason
        onPeek?()
    }

    private func clearArtwork() {
        artworkClearTask?.cancel()
        artworkClearTask = nil
        artwork = nil
        lastArtworkSignature = nil
        accent = .white
    }

    /// The user just acted in the island, or is inside the player app itself.
    private var userCausedRecentChange: Bool {
        if Date().timeIntervalSince(lastUserAction) < 3 { return true }
        if let bid = bundleID, NSWorkspace.shared.frontmostApplication?.bundleIdentifier == bid { return true }
        return false
    }

    private func updatePauseTimer() {
        if isPlaying || title == nil {
            pauseTask?.cancel()
            pauseTask = nil
            if pausedTooLong {
                pausedTooLong = false
                onActiveChange?()
            }
        } else if pauseTask == nil, !pausedTooLong, AppSettings.shared.pauseHideDelay > 0 {
            pauseTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(AppSettings.shared.pauseHideDelay))
                guard !Task.isCancelled, let self else { return }
                self.pausedTooLong = true
                self.pauseTask = nil
                self.onActiveChange?()
            }
        }
    }

    /// Most *vibrant* dominant color of the artwork (not the muddy average):
    /// downsample to 16×16, bucket pixels by hue weighted by saturation ×
    /// brightness, take the heaviest bucket. Greyscale art → soft white.
    private static func accentColor(of image: NSImage) -> Color {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return .white }
        let n = 16
        var px = [UInt8](repeating: 0, count: n * n * 4)
        guard let ctx = CGContext(data: &px, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return .white }
        ctx.interpolationQuality = .medium
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: n, height: n))

        let bins = 18
        var weight = [Double](repeating: 0, count: bins)
        var sumH = [Double](repeating: 0, count: bins)   // circular mean via vectors
        var sumHy = [Double](repeating: 0, count: bins)
        var sumS = [Double](repeating: 0, count: bins)
        var sumB = [Double](repeating: 0, count: bins)

        for i in stride(from: 0, to: px.count, by: 4) {
            let c = NSColor(red: CGFloat(px[i]) / 255, green: CGFloat(px[i + 1]) / 255,
                            blue: CGFloat(px[i + 2]) / 255, alpha: 1)
            var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0
            c.getHue(&h, saturation: &s, brightness: &b, alpha: nil)
            guard s > 0.18, b > 0.22 else { continue }        // skip greys / near-black
            let w = Double(s * s * b)                          // favour saturated pixels
            let k = min(Int(h * CGFloat(bins)), bins - 1)
            weight[k] += w
            sumH[k] += w * cos(Double(h) * 2 * .pi)
            sumHy[k] += w * sin(Double(h) * 2 * .pi)
            sumS[k] += w * Double(s)
            sumB[k] += w * Double(b)
        }

        guard let best = weight.indices.max(by: { weight[$0] < weight[$1] }), weight[best] > 0.6 else {
            return Color(white: 0.92)
        }
        var hue = atan2(sumHy[best], sumH[best]) / (2 * .pi)
        if hue < 0 { hue += 1 }
        let sat = sumS[best] / weight[best]
        let bri = sumB[best] / weight[best]
        // Keep it vivid but readable on black.
        return Color(hue: hue, saturation: min(max(sat, 0.45), 0.85), brightness: max(bri, 0.85))
    }

    // MARK: Views

    func compactLeading() -> AnyView { AnyView(NowPlayingCompactLeading(model: self)) }
    func compactTrailing() -> AnyView { AnyView(NowPlayingCompactTrailing(model: self)) }
    func expanded() -> AnyView { AnyView(NowPlayingExpanded(model: self)) }
    func peekView() -> AnyView? { AnyView(NowPlayingPeek(model: self)) }
    func minimalView() -> AnyView? { AnyView(NowPlayingMinimal(model: self)) }
}
