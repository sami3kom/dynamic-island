import AppKit

// Run by Claude Code as its status line or permission hook: do that job and
// exit, before any app or lock setup.
if ClaudeCLI.runIfRequested() { exit(0) }

// One island at a time: a second copy (e.g. the .app while a dev build runs)
// just exits. The lock is released by the OS when the process ends.
let lockPath = NSTemporaryDirectory() + "local.dynamicisland.lock"
let lockFD = open(lockPath, O_CREAT | O_RDWR, 0o600)
if lockFD >= 0, flock(lockFD, LOCK_EX | LOCK_NB) != 0 {
    // Already running: ask that copy to open Settings, so the double-click does something.
    DistributedNotificationCenter.default().postNotificationName(
        .init("local.dynamicisland.openSettings"), object: nil, userInfo: nil, deliverImmediately: true)
    exit(0)
}

let app = NSApplication.shared
let delegate = MainActor.assumeIsolated { AppDelegate() }
app.delegate = delegate
app.setActivationPolicy(.accessory) // menu-bar app, no Dock icon
app.run()
