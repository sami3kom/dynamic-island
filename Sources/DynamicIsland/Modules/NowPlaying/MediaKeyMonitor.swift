import AppKit

/// Hardware media keys (F7 ⏮ / F8 ⏯ / F9 ⏭). Delivered as "system defined"
/// events (subtype 8 = aux control buttons). If macOS doesn't deliver them to
/// us (it varies by keyboard / permissions), NowPlayingModule still detects
/// external control by watching state changes — this just makes it precise.
@MainActor
final class MediaKeyMonitor {
    enum Key { case playPause, next, previous }

    var onKey: ((Key) -> Void)?
    private var monitor: Any?

    func start() {
        guard monitor == nil else { return }
        monitor = NSEvent.addGlobalMonitorForEvents(matching: .systemDefined) { [weak self] e in
            guard e.subtype.rawValue == 8 else { return }
            let code = Int((e.data1 & 0xFFFF0000) >> 16)
            let isDown = ((e.data1 & 0xFF00) >> 8) == 0xA
            guard isDown else { return }
            let key: Key? = switch code {
            case 16: .playPause      // NX_KEYTYPE_PLAY
            case 17, 19: .next       // NX_KEYTYPE_NEXT / FAST
            case 18, 20: .previous   // NX_KEYTYPE_PREVIOUS / REWIND
            default: nil
            }
            guard let key else { return }
            MainActor.assumeIsolated { self?.onKey?(key) }
        }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}
