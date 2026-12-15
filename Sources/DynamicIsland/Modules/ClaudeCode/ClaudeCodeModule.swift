import AppKit
import Observation
import SwiftUI

/// Claude Code chats as a Live Activity (merged from Claude Island, MIT, see THIRD_PARTY_NOTICES):
///  • a chat works      → the island wakes: Claude star in the band, time on the other side
///  • a chat needs you  → banner + sound, the star turns yellow
///  • a chat finishes   → short "finished" banner, then the island sleeps again
///  • card              → plan limits and every open chat; click one for its terminal
///  • a prompt waits    → the island opens on this card and stays open: Allow / Deny,
///                        or the question's choices (answered through the hook, ClaudeBridge)
@MainActor
@Observable
final class ClaudeCodeModule: IslandModule {
    let id = "claude"
    let priority = 48                     // below music (bubble then), above activities and timer

    private(set) var chats: [ClaudeChat] = []
    private(set) var limits: ClaudeLimits?
    /// Prompts waiting for an answer, oldest first.
    private(set) var requests: [ClaudeRequest] = []
    /// Answers picked so far for the current question prompt (question → labels).
    var draftAnswers: [String: Set<String>] = [:]
    var questionIndex = 0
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
    /// Set by the app: a prompt arrived (open the island here) or none is left.
    @ObservationIgnored var onRequestsChange: ((_ hasPending: Bool) -> Void)?
    @ObservationIgnored private let monitor = ClaudeCodeMonitor()
    @ObservationIgnored private var wasActive = false
    @ObservationIgnored private var started = false

    private var enabled: Bool { AppSettings.shared.showClaudeCode }

    /// Awake while any chat works or waits; asleep when they all sit idle.
    var isActive: Bool { enabled && (chats.contains { $0.status != .idle } || !requests.isEmpty) }
    var pageTitle: String? { "Claude Code" }
    /// The card exists while any chat is open, even idle (limits at a glance).
    var isAvailableAsPage: Bool { enabled && (!chats.isEmpty || !requests.isEmpty) }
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
        monitor.onUpdate = { [weak self] chats, limits, requests in self?.apply(chats, limits, requests) }
    }

    /// Follows the Settings switch.
    func syncEnabled() {
        if enabled && !started {
            started = true
            monitor.start()
        } else if !enabled && started {
            started = false
            monitor.stop()
            apply([], limits, [])
        }
        onActiveChange?()
    }

    private func apply(_ new: [ClaudeChat], _ newLimits: ClaudeLimits?, _ newRequests: [ClaudeRequest]) {
        let old = Dictionary(uniqueKeysWithValues: chats.map { ($0.id, $0) })
        let oldFirst = requests.first?.id
        let arrived = newRequests.contains { r in !requests.contains { $0.id == r.id } }
        withAnimation(.snappy) {
            chats = new
            limits = newLimits
            requests = newRequests
        }
        if requests.first?.id != oldFirst { draftAnswers = [:]; questionIndex = 0 }
        if enabled && arrived {
            // The island opens on the prompt itself, so no banner: just the sound.
            if AppSettings.shared.claudeSound { ClaudeSounds.play(.needs) }
            Haptics.tap()
        }
        if arrived || (oldFirst != nil && requests.isEmpty) { onRequestsChange?(!requests.isEmpty) }
        // Announce what changed on its own (a chat that just opened idle says nothing).
        // A chat whose prompt is already on the island needs no banner.
        if enabled, let event = Self.event(old: old, new: new),
           !(event.kind == .needsYou && !requests.isEmpty) {
            announce(event)
        }
        // Finish chime, even when the banner is off (Claude Island's "done" cue).
        if enabled, AppSettings.shared.claudeDoneSound,
           new.contains(where: { $0.status == .idle && old[$0.id]?.status == .busy }) {
            ClaudeSounds.play(.done)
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
            if AppSettings.shared.claudeSound { ClaudeSounds.play(.needs) }
            Haptics.tap()
        } else {
            Haptics.tick()
        }
        onPeek?()
    }

    func refresh() { monitor.refresh() }

    // MARK: Actions

    /// The chat a request comes from.
    func chat(for request: ClaudeRequest) -> ClaudeChat? { chats.first { $0.id == request.sessionID } }

    func allow(_ r: ClaudeRequest, always: Bool = false) { reply(r, r.allow(always: always)) }
    func deny(_ r: ClaudeRequest) { reply(r, r.deny()) }
    /// Steps aside: Claude Code asks in the terminal, which comes forward.
    func answerInTerminal(_ r: ClaudeRequest) {
        reply(r, ClaudeRequest.passthrough)
        if let c = chat(for: r) { TerminalFocuser.focus(pid: c.pid) }
    }

    /// Picks (or, for multi-select, toggles) a choice. A single-choice pick on
    /// the last question sends every answer at once.
    func choose(_ label: String, in r: ClaudeRequest) {
        guard r.questions.indices.contains(questionIndex) else { return }
        let q = r.questions[questionIndex]
        Haptics.tick()
        if q.multiSelect {
            var set = draftAnswers[q.text] ?? []
            if set.contains(label) { set.remove(label) } else { set.insert(label) }
            draftAnswers[q.text] = set
        } else {
            draftAnswers[q.text] = [label]
            nextQuestion(in: r)
        }
    }

    /// Multi-select "Next" / "Send", or after a single pick.
    func nextQuestion(in r: ClaudeRequest) {
        if questionIndex < r.questions.count - 1 {
            withAnimation(Motion.page) { questionIndex += 1 }
            return
        }
        var answers: [String: String] = [:]
        for q in r.questions {
            // Keep the options' order for multi-select answers.
            let picked = q.options.map(\.label).filter { draftAnswers[q.text]?.contains($0) == true }
            answers[q.text] = picked.joined(separator: ", ")
        }
        reply(r, r.answer(answers))
    }

    private func reply(_ r: ClaudeRequest, _ data: Data) {
        ClaudeRequests.send(data, to: r)
        Haptics.tick()
        withAnimation(.snappy) { requests.removeAll { $0.id == r.id } }
        draftAnswers = [:]
        questionIndex = 0
        if requests.isEmpty { onRequestsChange?(false) }
        onActiveChange?()
        monitor.refresh()
    }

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
