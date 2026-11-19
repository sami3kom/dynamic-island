import AppKit

/// Tells whether the frontmost app is in full screen on a given display
/// (a video, a game, a full-screen space), so the island can step aside.
///
/// How (window bounds and owners need no Screen Recording permission):
///  • Displays without a notch: a normal-level window of the frontmost app
///    covers the ENTIRE display, menu bar area included.
///  • Notched displays: the full-screen window stops below the camera band
///    (same bounds as a maximized window), but macOS gives the app a strip
///    above the normal level that covers the whole menu bar band. A
///    maximized window never has that strip.
@MainActor
final class FullScreenMonitor {
    var onChange: ((Bool) -> Void)?
    /// The display the island lives on (set by the controller).
    var screen: NSScreen? { didSet { check() } }

    private(set) var isFullScreen = false
    private var observers: [NSObjectProtocol] = []
    private var timer: Timer?
    private var recheck: Task<Void, Never>?

    func start() {
        let ws = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.activeSpaceDidChangeNotification,
                     NSWorkspace.didActivateApplicationNotification,
                     NSWorkspace.didDeactivateApplicationNotification] {
            observers.append(ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.checkSoon() }
            })
        }
        // In-app full screen (e.g. a video player) without a space change.
        timer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.check() }
        }
        check()
    }

    func stop() {
        observers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
        observers.removeAll()
        timer?.invalidate()
        timer = nil
    }

    /// Now, and again once the space-switch animation has settled.
    private func checkSoon() {
        check()
        recheck?.cancel()
        recheck = Task { [weak self] in
            try? await Task.sleep(for: .seconds(0.8))
            guard !Task.isCancelled else { return }
            self?.check()
        }
    }

    func check() {
        let now = Self.detect(on: screen)
        guard now != isFullScreen else { return }
        isFullScreen = now
        onChange?(now)
    }

    /// Exposed for the debug hook.
    static func detect(on screen: NSScreen?) -> Bool {
        guard let screen,
              let front = NSWorkspace.shared.frontmostApplication,
              front.processIdentifier != ProcessInfo.processInfo.processIdentifier,
              front.bundleIdentifier != "com.apple.finder",
              let primary = NSScreen.screens.first,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                    kCGNullWindowID) as? [[String: Any]]
        else { return false }

        // NSScreen frames are bottom-left based; window bounds are top-left based.
        let f = screen.frame
        let target = CGRect(x: f.minX, y: primary.frame.maxY - f.maxY, width: f.width, height: f.height)

        func near(_ a: CGFloat, _ b: CGFloat) -> Bool { abs(a - b) < 1 }
        var coversScreen = false, coversBand = false, fillsBelowBand = false
        for w in list {
            guard (w[kCGWindowOwnerPID as String] as? pid_t) == front.processIdentifier,
                  let layer = w[kCGWindowLayer as String] as? Int,
                  let dict = w[kCGWindowBounds as String] as? NSDictionary,
                  let b = CGRect(dictionaryRepresentation: dict),
                  near(b.minX, target.minX), near(b.width, target.width)
            else { continue }
            if layer == 0, near(b.minY, target.minY), near(b.height, target.height) { coversScreen = true }
            if layer > 0, layer < 1000, near(b.minY, target.minY), b.height < 60 { coversBand = true }
            if layer == 0, near(b.maxY, target.maxY), b.minY - target.minY < 60 { fillsBelowBand = true }
        }
        return coversScreen || (coversBand && fillsBelowBand)
    }
}
