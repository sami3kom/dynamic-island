import AppKit

/// Hardware special keys: media (⏮ ⏯ ⏭), volume (🔇 🔉 🔊) and display
/// brightness (🔅 🔆). Delivered as "system defined" events (subtype 8 = aux
/// control buttons). Observe-only — the system still handles every key.
///
/// If macOS doesn't deliver these to us (varies by keyboard / permissions),
/// modules still work from the underlying state changes; key events only make
/// them more precise (e.g. pressing 🔊 at 100% still shows the HUD).
@MainActor
final class SystemKeyMonitor {
    static let shared = SystemKeyMonitor()

    enum Key: Equatable {
        case playPause, next, previous
        case volumeUp, volumeDown, mute
        case brightnessUp, brightnessDown
    }

    private var subscribers: [UUID: (Key) -> Void] = [:]
    private var monitor: Any?
    private(set) var lastKey: (key: Key, at: Date)?

    /// Returns a token; keep it to stay subscribed.
    @discardableResult
    func subscribe(_ handler: @escaping (Key) -> Void) -> UUID {
        let id = UUID()
        subscribers[id] = handler
        startIfNeeded()
        return id
    }

    /// Was `key` pressed within the last `seconds`?
    func pressed(_ keys: Set<KeyGroup>, within seconds: TimeInterval) -> Key? {
        guard let last = lastKey, Date().timeIntervalSince(last.at) < seconds,
              keys.contains(last.key.group) else { return nil }
        return last.key
    }

    enum KeyGroup { case media, volume, brightness }

    private func startIfNeeded() {
        guard monitor == nil else { return }
        monitor = NSEvent.addGlobalMonitorForEvents(matching: .systemDefined) { [weak self] e in
            guard e.subtype.rawValue == 8 else { return }
            let code = Int((e.data1 & 0xFFFF0000) >> 16)
            let isDown = ((e.data1 & 0xFF00) >> 8) == 0xA
            guard isDown else { return }
            let key: Key? = switch code {
            case 0: .volumeUp          // NX_KEYTYPE_SOUND_UP
            case 1: .volumeDown        // NX_KEYTYPE_SOUND_DOWN
            case 7: .mute              // NX_KEYTYPE_MUTE
            case 2: .brightnessUp      // NX_KEYTYPE_BRIGHTNESS_UP
            case 3: .brightnessDown    // NX_KEYTYPE_BRIGHTNESS_DOWN
            case 16: .playPause        // NX_KEYTYPE_PLAY
            case 17, 19: .next         // NX_KEYTYPE_NEXT / FAST
            case 18, 20: .previous     // NX_KEYTYPE_PREVIOUS / REWIND
            default: nil
            }
            guard let key else { return }
            MainActor.assumeIsolated {
                guard let self else { return }
                self.lastKey = (key, Date())
                self.subscribers.values.forEach { $0(key) }
            }
        }
    }
}

extension SystemKeyMonitor.Key {
    var group: SystemKeyMonitor.KeyGroup {
        switch self {
        case .playPause, .next, .previous: .media
        case .volumeUp, .volumeDown, .mute: .volume
        case .brightnessUp, .brightnessDown: .brightness
        }
    }
}
