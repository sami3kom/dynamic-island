import AppKit
import Observation
import SwiftUI

/// Claude Code chats as a Live Activity (merged from Claude Island, MIT, see THIRD_PARTY_NOTICES):
///  • a chat works      → the island wakes: Claude star in the band, time on the other side
///  • a chat needs you  → banner + sound, the star turns yellow
///  • a chat finishes   → short "finished" banner, then the island sleeps again
///  • card              → plan limits and every open chat; click one for its terminal
@MainActor
@Observable
final class ClaudeCodeModule: IslandModule {
    let id = "claude"
    let priority = 48                     // below music (bubble then), above activities and timer

    private(set) var chats: [ClaudeChat] = []
    private(set) var limits: ClaudeLimits?
    /// What the current banner says.
    private(set) var announcement: Announcement?

    struct Announcement: Equatable {
        enum Kind { case needsYou, finished }
        let kind: Kind
        let title: String
        let detail: String
    }

    @ObservationIgnored var onActiveChange: (() -> Void)?
    @ObservationIgnored var onPeek: (() -> Void)?
    @ObservationIgnored private let monitor = ClaudeCodeMonitor()
    @ObservationIgnored private var wasActive = false
    @ObservationIgnored private var started = false

    private var enabled: Bool { AppSettings.shared.showClaudeCode }

    /// Awake while any chat works or waits; asleep when they all sit idle.
    var isActive: Bool { enabled && chats.contains { $0.status != .idle } }
    var pageTitle: String? { "Claude Code" }
    /// The card exists while any chat is open, even idle (limits at a glance).
    var isAvailableAsPage: Bool { enabled && !chats.isEmpty }
    /// The header beside the camera is narrow: keep it short.
    var cardTitle: String? {
        let n = chats.count
        return n > 1 ? "Claude · \(n)" : "Claude"
    }
    var compactSideWidth: CGFloat? { 66 }
    var peekDuration: TimeInterval? { announcement?.kind == .needsYou ? 6 : 4 }

    var waiting: ClaudeChat? { chats.first { $0.status == .waiting } }
    var working: [ClaudeChat] { chats.filter { $0.status == .busy } }
    /// The chat that speaks for all of them in the band.
    var lead: ClaudeChat? { waiting ?? working.first }

    init() {
        monitor.onUpdate = { [weak self] chats, limits in self?.apply(chats, limits) }
    }

    /// Follows the Settings switch.
    func syncEnabled() {
        if enabled && !started {
            started = true
            monitor.start()
        } else if !enabled && started {
            started = false
            monitor.stop()
            apply([], limits)
        }
        onActiveChange?()
    }

    private func apply(_ new: [ClaudeChat], _ newLimits: ClaudeLimits?) {
        let old = Dictionary(uniqueKeysWithValues: chats.map { ($0.id, $0) })
        withAnimation(.snappy) {
            chats = new
            limits = newLimits
        }
        // Announce what changed on its own (a chat that just opened idle says nothing).
        if enabled, let event = Self.event(old: old, new: new) {
            announce(event)
        }
        if isActive != wasActive {
            wasActive = isActive
            onActiveChange?()
        }
    }

    private static func event(old: [String: ClaudeChat], new: [ClaudeChat]) -> Announcement? {
        let s = AppSettings.shared
        // Needs you beats finished.
        if s.claudeNeedsYouBanner,
           let c = new.first(where: { $0.status == .waiting && old[$0.id].map { $0.status != .waiting } ?? true }) {
            return Announcement(kind: .needsYou, title: c.title, detail: c.waitingFor.map { $0.prefix(1).uppercased() + $0.dropFirst() } ?? "Needs you")
        }
        if s.claudeDoneBanner,
           let c = new.first(where: { $0.status == .idle && old[$0.id]?.status == .busy }) {
            return Announcement(kind: .finished, title: c.title, detail: "Finished")
        }
        return nil
    }

    private func announce(_ a: Announcement) {
        announcement = a
        if a.kind == .needsYou {
            if AppSettings.shared.claudeSound { NSSound(named: "Funk")?.play() }
            Haptics.tap()
        } else {
            Haptics.tick()
        }
        onPeek?()
    }

    func refresh() { monitor.refresh() }

    // MARK: Actions

    /// Brings the terminal that runs this chat to the front.
    func open(_ chat: ClaudeChat) {
        Haptics.tick()
        TerminalFocuser.focus(pid: chat.pid)
    }

    // MARK: Views

    func compactLeading() -> AnyView { AnyView(ClaudeCompactLeading(module: self)) }
    func compactTrailing() -> AnyView { AnyView(ClaudeCompactTrailing(module: self)) }
    func expanded() -> AnyView { AnyView(ClaudeExpanded(module: self)) }
    func peekView() -> AnyView? { announcement.map { AnyView(ClaudePeek(announcement: $0)) } }
    func minimalView() -> AnyView? { AnyView(ClaudeMinimal(module: self)) }
}

/// Finds the app that owns a process (Terminal, iTerm, Ghostty, VS Code...) by
/// walking up its parents, and brings it forward.
enum TerminalFocuser {
    private static let queue = DispatchQueue(label: "dynamicisland.terminal")

    static func focus(pid: pid_t) {
        queue.async {
            var current = pid
            var bundleID: String?
            for _ in 0..<12 {
                if let app = NSRunningApplication(processIdentifier: current),
                   app.activationPolicy == .regular, let id = app.bundleIdentifier {
                    bundleID = id
                    break
                }
                guard let parent = parentPID(of: current), parent > 1 else { break }
                current = parent
            }
            guard let bundleID else { return }
            // A background app's own activate() request is ignored on macOS 14+;
            // asking the app through Apple Events always works.
            var error: NSDictionary?
            NSAppleScript(source: "tell application id \"\(bundleID)\" to activate")?.executeAndReturnError(&error)
            if error != nil {
                DispatchQueue.main.async {
                    NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first?.activate()
                }
            }
        }
    }

    private static func parentPID(of pid: pid_t) -> pid_t? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { return nil }
        return info.kp_eproc.e_ppid
    }
}
