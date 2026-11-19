import AppKit

/// Shuffle / repeat state for players that DON'T report it to macOS Now Playing
/// (Spotify, and Apple Music on some versions) — read & written through each
/// app's own AppleScript dictionary. macOS asks once for Automation permission.
enum RepeatState: Equatable {
    case off, all, one
}

struct PlaybackModes: Equatable {
    var shuffle: Bool
    var repeatState: RepeatState
    /// Spotify only knows on/off repeat; Music has off/all/one.
    var supportsRepeatOne: Bool
}

enum PlayerScripting {
    static let spotify = "com.spotify.client"
    static let music = "com.apple.Music"

    static func isScriptable(_ bundleID: String?) -> Bool {
        bundleID == spotify || bundleID == music
    }

    private static let queue = DispatchQueue(label: "dynamicisland.playerscripting")

    /// Reads the current modes. Never launches the player (checks it's running first).
    static func read(bundleID: String, completion: @escaping @MainActor (PlaybackModes?) -> Void) {
        guard isRunning(bundleID) else { deliver(nil, completion); return }
        let source: String
        switch bundleID {
        case spotify:
            source = #"tell application id "com.spotify.client" to return {shuffling, repeating}"#
        case music:
            source = #"tell application id "com.apple.Music" to return {shuffle enabled, (song repeat as string)}"#
        default:
            deliver(nil, completion); return
        }
        queue.async {
            var err: NSDictionary?
            guard let r = NSAppleScript(source: source)?.executeAndReturnError(&err), r.numberOfItems == 2,
                  let first = r.atIndex(1), let second = r.atIndex(2)
            else { deliver(nil, completion); return }

            let modes: PlaybackModes
            if bundleID == spotify {
                modes = PlaybackModes(shuffle: first.booleanValue,
                                      repeatState: second.booleanValue ? .all : .off,
                                      supportsRepeatOne: false)
            } else {
                let rep: RepeatState = switch second.stringValue?.lowercased() {
                case "one": .one
                case "all": .all
                default: .off
                }
                modes = PlaybackModes(shuffle: first.booleanValue, repeatState: rep, supportsRepeatOne: true)
            }
            deliver(modes, completion)
        }
    }

    static func setShuffle(_ on: Bool, bundleID: String) {
        switch bundleID {
        case spotify: run(#"tell application id "com.spotify.client" to set shuffling to \#(on)"#, bundleID)
        case music: run(#"tell application id "com.apple.Music" to set shuffle enabled to \#(on)"#, bundleID)
        default: break
        }
    }

    static func setRepeat(_ state: RepeatState, bundleID: String) {
        switch bundleID {
        case spotify:
            run(#"tell application id "com.spotify.client" to set repeating to \#(state != .off)"#, bundleID)
        case music:
            let v = switch state { case .off: "off"; case .all: "all"; case .one: "one" }
            run(#"tell application id "com.apple.Music" to set song repeat to \#(v)"#, bundleID)
        default: break
        }
    }

    // MARK: Favorite / love (Apple Music only — Spotify's scripting has no "save")

    static func supportsFavorite(_ bundleID: String?) -> Bool { bundleID == music }

    /// `favorited` on macOS 14+ Music; falls back to the older `loved`.
    static func readFavorite(bundleID: String, completion: @escaping @MainActor (Bool?) -> Void) {
        guard bundleID == music, isRunning(bundleID) else {
            DispatchQueue.main.async { MainActor.assumeIsolated { completion(nil) } }
            return
        }
        let source = """
        tell application id "com.apple.Music"
            try
                return favorited of current track
            on error
                return loved of current track
            end try
        end tell
        """
        queue.async {
            var err: NSDictionary?
            let r = NSAppleScript(source: source)?.executeAndReturnError(&err)
            let value: Bool? = (err == nil && r != nil) ? r!.booleanValue : nil
            DispatchQueue.main.async { MainActor.assumeIsolated { completion(value) } }
        }
    }

    static func setFavorite(_ on: Bool, bundleID: String) {
        guard bundleID == music else { return }
        run("""
        tell application id "com.apple.Music"
            try
                set favorited of current track to \(on)
            on error
                set loved of current track to \(on)
            end try
        end tell
        """, bundleID)
    }

    // MARK: Play / pause a specific player (not just the "now playing" one)

    static func play(bundleID: String) { run("tell application id \"\(bundleID)\" to play", bundleID) }
    static func pause(bundleID: String) { run("tell application id \"\(bundleID)\" to pause", bundleID) }

    // MARK: Helpers

    private static func run(_ source: String, _ bundleID: String) {
        guard isRunning(bundleID) else { return }
        queue.async {
            var err: NSDictionary?
            NSAppleScript(source: source)?.executeAndReturnError(&err)
        }
    }

    private static func isRunning(_ bundleID: String) -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
    }

    private static func deliver(_ m: PlaybackModes?, _ completion: @escaping @MainActor (PlaybackModes?) -> Void) {
        DispatchQueue.main.async { MainActor.assumeIsolated { completion(m) } }
    }
}
