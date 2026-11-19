import AppKit

/// Hides macOS's own volume / brightness box by pausing (SIGSTOP) the process
/// that draws it, `OSDUIHelper`. The keys keep working — only the drawing is
/// paused — so no Accessibility permission is needed.
///
/// Safety:
///  • `restore()` (SIGCONT) runs on quit (including SIGTERM/SIGINT, which
///    AppDelegate turns into a normal quit) and when the setting is turned off.
///  • Every launch resumes it first, so a crash can never leave it paused
///    for longer than until the next launch.
///  • Manual escape hatch: `killall -CONT OSDUIHelper` in Terminal.
@MainActor
enum SystemOSD {
    nonisolated private static let bundleID = "com.apple.OSDUIHelper"
    private static var keepAlive: Timer?
    private static var launchObserver: NSObjectProtocol?
    private(set) static var isSuppressed = false

    static func suppress() {
        guard !isSuppressed else { return }
        isSuppressed = true
        // OSDUIHelper only launches on the first key press; start it now so we
        // can pause it before it ever draws.
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        p.arguments = ["kickstart", "gui/\(getuid())/\(bundleID)"]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try? p.run()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { MainActor.assumeIsolated { signalAll(SIGSTOP) } }

        // If it gets relaunched (crash, system update), pause the new instance too.
        launchObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main
        ) { note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            guard app?.bundleIdentifier == bundleID else { return }
            MainActor.assumeIsolated { signalAll(SIGSTOP) }
        }
        // Belt and braces: re-apply periodically (SIGSTOP is idempotent and free).
        keepAlive = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { _ in
            MainActor.assumeIsolated { if isSuppressed { signalAll(SIGSTOP) } }
        }
    }

    static func restore() {
        isSuppressed = false
        keepAlive?.invalidate()
        keepAlive = nil
        if let launchObserver { NSWorkspace.shared.notificationCenter.removeObserver(launchObserver) }
        launchObserver = nil
        signalAll(SIGCONT)
    }

    /// Call at launch before anything else: undo a pause left by a crash.
    static func recoverFromPreviousRun() {
        signalAll(SIGCONT)
    }

    private static func signalAll(_ sig: Int32) {
        for app in NSRunningApplication.runningApplications(withBundleIdentifier: bundleID) {
            kill(app.processIdentifier, sig)
        }
        // Fallback when it's not registered as an "application" instance.
        if NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
            p.arguments = [sig == SIGSTOP ? "-STOP" : "-CONT", "OSDUIHelper"]
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            try? p.run()
        }
    }
}
