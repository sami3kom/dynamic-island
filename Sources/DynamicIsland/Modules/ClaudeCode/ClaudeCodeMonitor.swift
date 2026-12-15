import Darwin
import Foundation

/// One running Claude Code chat, as the island shows it.
struct ClaudeChat: Identifiable, Equatable, Sendable {
    enum Status: Int, Sendable { case waiting = 0, busy = 1, idle = 2 }

    let id: String              // session id
    let pid: pid_t
    let cwd: String
    let status: Status
    /// When the chat entered its current status.
    let since: Date
    let title: String
    /// Current tool ("Bash", "Thinking", "Writing"...), nil before the first reply.
    let tool: String?
    /// What the tool is about: a file name, a command, a query.
    let detail: String
    /// "permission prompt", "input needed"... while waiting.
    let waitingFor: String?
    let contextTokens: Int?
    let contextSize: Int

    var contextFraction: Double? {
        guard let t = contextTokens, contextSize > 0 else { return nil }
        return min(1, Double(t) / Double(contextSize))
    }

    var project: String { (cwd as NSString).lastPathComponent }

    /// What it is doing, in plain words.
    var activity: String {
        switch status {
        case .waiting: return waitingFor.map { "Needs you: \($0)" } ?? "Needs you"
        case .idle: return "Finished"
        case .busy:
            let t = (tool ?? "").lowercased()
            switch t {
            case "": return "Working"
            case "thinking": return "Thinking"
            case "writing": return "Writing a reply"
            case "bash", "powershell": return "Running commands"
            case "read", "grep", "glob", "ls": return "Reading files"
            case "edit", "write", "multiedit", "notebookedit": return "Editing files"
            case "websearch", "webfetch": return "Searching the web"
            case "agent", "task": return "Running agents"
            default: return t.hasPrefix("todo") ? "Planning" : "Using tools"
            }
        }
    }
}

/// Plan limits (5-hour session, week), from the status line files.
struct ClaudeLimits: Equatable, Sendable {
    var session: Double?
    var sessionResets: Date?
    var week: Double?
    var weekResets: Date?
}

/// Reads Claude Code's own local files, never writing to them:
///   ~/.claude/sessions/<pid>.json         each running Claude: busy / idle / waiting
///   ~/.claude/projects/*/<session>.jsonl  transcript: title, current tool, context tokens
///   ~/.claude/island/<session>.json       status line JSON (plan limits, context size), saved by
///                                         our own status line command (ClaudeBridge)
///   ~/.claude/island/requests/            prompts waiting for an answer (ClaudeBridge hook)
/// Polls on its own queue: fast while a chat works, slow when nothing does.
final class ClaudeCodeMonitor: @unchecked Sendable {
    /// Delivered on main.
    var onUpdate: (@MainActor ([ClaudeChat], ClaudeLimits?, [ClaudeRequest]) -> Void)?

    private let home = ClaudePaths.home
    private var sessionsDir: URL { home.appendingPathComponent("sessions") }
    private var projectsDir: URL { home.appendingPathComponent("projects") }
    private var statusDir: URL { home.appendingPathComponent("island") }

    private let queue = DispatchQueue(label: "dynamicisland.claude", qos: .utility)
    private var timer: DispatchSourceTimer?
    private var interval: TimeInterval = 0
    // Queue-confined caches.
    private var transcripts: [String: TranscriptTail] = [:]
    private var transcriptMisses: [String: Date] = [:]
    private var limitsKey: [String] = []
    private var limits: ClaudeLimits?
    private var lastChats: [ClaudeChat] = []
    private var lastRequests: [ClaudeRequest] = []
    private var requestObserver: NSObjectProtocol?

    func start() {
        queue.async { [self] in
            guard timer == nil else { return }
            schedule(every: 1)
            tick()
            // A hook announces a new prompt: show it at once, not at the next poll.
            if requestObserver == nil {
                requestObserver = DistributedNotificationCenter.default().addObserver(
                    forName: ClaudePaths.requestNote, object: nil, queue: nil) { [weak self] _ in self?.refresh() }
            }
        }
    }

    func stop() {
        queue.async { [self] in
            timer?.cancel()
            timer = nil
            interval = 0
        }
    }

    /// Re-read right away (e.g. after waking).
    func refresh() { queue.async { [self] in tick() } }

    private func schedule(every seconds: TimeInterval) {
        guard seconds != interval else { return }
        interval = seconds
        timer?.cancel()
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + seconds, repeating: seconds, leeway: .milliseconds(Int(seconds * 250)))
        t.setEventHandler { [weak self] in self?.tick() }
        t.resume()
        timer = t
    }

    private func tick() {
        let chats = readChats()
        let lim = readLimits()
        let requests = ClaudeRequests.read()
        // Fast while something works or waits, slower when chats sit idle, slow when none run.
        let busy = chats.contains { $0.status != .idle } || !requests.isEmpty
        schedule(every: busy ? 1 : (chats.isEmpty ? 4 : 2.5))
        guard chats != lastChats || lim != limits || requests.map(\.id) != lastRequests.map(\.id) else { return }
        lastChats = chats
        limits = lim
        lastRequests = requests
        let callback = onUpdate
        DispatchQueue.main.async { MainActor.assumeIsolated { callback?(chats, lim, requests) } }
    }

    // MARK: Sessions

    private func readChats() -> [ClaudeChat] {
        let files = (try? FileManager.default.contentsOfDirectory(at: sessionsDir, includingPropertiesForKeys: nil)) ?? []
        var chats: [ClaudeChat] = []
        for f in files where f.pathExtension == "json" {
            guard let info = Self.readJSON(f),
                  let pid = (info["pid"] as? NSNumber)?.int32Value,
                  let sid = info["sessionId"] as? String,
                  Self.isClaude(pid) else { continue }
            chats.append(chat(sid: sid, pid: pid, info: info))
        }
        let live = Set(chats.map(\.id))
        transcripts = transcripts.filter { live.contains($0.key) }
        transcriptMisses = transcriptMisses.filter { live.contains($0.key) }
        // Waiting first, then working, then idle; newest first within each.
        return chats.sorted { a, b in
            a.status != b.status ? a.status.rawValue < b.status.rawValue : a.since > b.since
        }
    }

    private func chat(sid: String, pid: pid_t, info: [String: Any]) -> ClaudeChat {
        let tail = transcript(for: sid)
        tail?.update()
        let line = Self.readJSON(statusDir.appendingPathComponent("\(sid).json")) ?? [:]
        let window = line["context_window"] as? [String: Any] ?? [:]

        var tokens = tail?.contextTokens
        if tokens == nil, let usage = window["current_usage"] as? [String: Any] {
            tokens = TranscriptTail.tokenKeys.reduce(0) { $0 + ((usage[$1] as? NSNumber)?.intValue ?? 0) }
        }
        var size = (window["context_window_size"] as? NSNumber)?.intValue ?? 0
        if size == 0 {   // no status line yet: guess from the model and usage
            let big = (tail?.model?.contains("[1m]") ?? false) || (tokens ?? 0) > 200_000
            size = big ? 1_000_000 : 200_000
        }

        let raw = (info["status"] as? String ?? "idle").lowercased()
        let status: ClaudeChat.Status = switch raw {
        case "waiting": .waiting
        case "idle": .idle
        default: .busy          // unknown states count as working, never as "needs you"
        }
        let ms = (info["statusUpdatedAt"] as? NSNumber) ?? (info["updatedAt"] as? NSNumber) ?? (info["startedAt"] as? NSNumber)
        let since = ms.map { Date(timeIntervalSince1970: $0.doubleValue / 1000) } ?? Date()
        let cwd = info["cwd"] as? String ?? ""
        let folder = (cwd as NSString).lastPathComponent
        let title = tail?.title
            ?? tail?.prompt.map { String($0.prefix(60)) }
            ?? (folder.isEmpty ? nil : folder)
            ?? (info["name"] as? String)
            ?? String(sid.prefix(8))

        return ClaudeChat(id: sid, pid: pid, cwd: cwd, status: status, since: since, title: title,
                          tool: tail?.tool, detail: tail?.detail ?? "",
                          waitingFor: status == .waiting ? info["waitingFor"] as? String : nil,
                          contextTokens: tokens, contextSize: size)
    }

    private func transcript(for sid: String) -> TranscriptTail? {
        if let t = transcripts[sid] { return t }
        // Globbing every project folder is slow: retry a missing one every 5 s at most.
        if let miss = transcriptMisses[sid], Date().timeIntervalSince(miss) < 5 { return nil }
        let projects = (try? FileManager.default.contentsOfDirectory(at: projectsDir, includingPropertiesForKeys: nil)) ?? []
        for p in projects {
            let candidate = p.appendingPathComponent("\(sid).jsonl")
            if FileManager.default.fileExists(atPath: candidate.path) {
                let t = TranscriptTail(url: candidate)
                transcripts[sid] = t
                transcriptMisses[sid] = nil
                return t
            }
        }
        transcriptMisses[sid] = Date()
        return nil
    }

    // MARK: Plan limits

    /// From the chat that got a reply most recently (its transcript changed last),
    /// per limit. Re-read only when the files change.
    private func readLimits() -> ClaudeLimits? {
        let files = ((try? FileManager.default.contentsOfDirectory(
            at: statusDir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [])
            .filter { $0.pathExtension == "json" }
        let key = files.map { "\($0.lastPathComponent):\(Self.mtime($0))" }.sorted()
        guard key != limitsKey else { return limits }
        limitsKey = key
        var readings: [(Date, [String: Any])] = []
        for f in files {
            guard let data = Self.readJSON(f), let rl = data["rate_limits"] as? [String: Any] else { continue }
            let replyTime = (data["transcript_path"] as? String).map { Self.mtime(URL(fileURLWithPath: $0)) }
            readings.append((replyTime ?? Self.mtime(f), rl))
        }
        readings.sort { $0.0 > $1.0 }
        var out = ClaudeLimits()
        func pick(_ name: String) -> (Double, Date?)? {
            for (_, rl) in readings {
                if let r = rl[name] as? [String: Any], let used = (r["used_percentage"] as? NSNumber)?.doubleValue {
                    let resets = (r["resets_at"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) }
                    return (used, resets)
                }
            }
            return nil
        }
        if let s = pick("five_hour") { out.session = s.0; out.sessionResets = s.1 }
        if let w = pick("seven_day") { out.week = w.0; out.weekResets = w.1 }
        return out.session == nil && out.week == nil ? nil : out
    }

    // MARK: Helpers

    static func readJSON(_ url: URL) -> [String: Any]? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    static func mtime(_ url: URL) -> Date {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
    }

    /// The pid is alive AND is still a Claude process (session files of a crashed
    /// chat stay behind, and pids get reused).
    static func isClaude(_ pid: pid_t) -> Bool {
        guard pid > 0, kill(pid, 0) == 0 || errno == EPERM else { return false }
        // The native binary is named after its version (…/claude/versions/2.1.339),
        // so look at the whole path; older installs run under node.
        var path = [CChar](repeating: 0, count: 4096)
        guard proc_pidpath(pid, &path, UInt32(path.count)) > 0 else { return false }
        let s = String(cString: path).lowercased()
        return s.contains("claude") || (s as NSString).lastPathComponent == "node"
    }
}

/// Follows one .jsonl transcript, reading only what was appended since last time.
final class TranscriptTail {
    static let tokenKeys = ["input_tokens", "cache_read_input_tokens", "cache_creation_input_tokens"]
    private static let firstReadMax: UInt64 = 2 * 1024 * 1024   // the title is re-written often: the tail is enough

    let url: URL
    private var offset: UInt64 = 0
    private var partial = Data()
    private(set) var title: String?
    private(set) var prompt: String?
    private(set) var contextTokens: Int?
    private(set) var model: String?
    private(set) var tool: String?
    private(set) var detail = ""

    init(url: URL) { self.url = url }

    func update() {
        guard let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.uint64Value
        else { return }
        if size < offset { offset = 0; partial = Data() }       // rewritten: start over
        guard size > offset, let h = try? FileHandle(forReadingFrom: url) else { return }
        defer { try? h.close() }
        let first = offset == 0
        let start = first && size > Self.firstReadMax ? size - Self.firstReadMax : offset
        guard (try? h.seek(toOffset: start)) != nil,
              let data = try? h.read(upToCount: Int(size - start)) else { return }
        offset = start + UInt64(data.count)
        var lines = (partial + data).split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: false)
        partial = lines.popLast().map { Data($0) } ?? Data()    // unfinished last line, completed next time
        if first && start > 0 && !lines.isEmpty { lines.removeFirst() }   // began mid-line
        for line in lines where !line.isEmpty {
            if let obj = (try? JSONSerialization.jsonObject(with: Data(line))) as? [String: Any] { read(obj) }
        }
    }

    private func read(_ e: [String: Any]) {
        let kind = e["type"] as? String
        if kind == "ai-title" || kind == "custom-title" {
            title = (e["aiTitle"] as? String) ?? (e["customTitle"] as? String) ?? title
            return
        }
        if (e["isSidechain"] as? Bool) == true || (e["isMeta"] as? Bool) == true { return }
        let msg = e["message"] as? [String: Any] ?? [:]
        if kind == "user" { user(msg["content"]) }
        else if kind == "assistant" { assistant(msg) }
    }

    private func user(_ content: Any?) {
        var text = ""
        if let blocks = content as? [[String: Any]] {
            if blocks.contains(where: { $0["type"] as? String == "tool_result" }) { return }
            text = blocks.filter { $0["type"] as? String == "text" }.compactMap { $0["text"] as? String }.joined(separator: " ")
        } else if let s = content as? String {
            text = s
        }
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.hasPrefix("<"), !text.hasPrefix("[Request interrupted") else { return }
        prompt = String(text.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(200))
        tool = "Thinking"
        detail = ""
    }

    private func assistant(_ msg: [String: Any]) {
        if let usage = msg["usage"] as? [String: Any] {
            contextTokens = Self.tokenKeys.reduce(0) { $0 + ((usage[$1] as? NSNumber)?.intValue ?? 0) }
        }
        if let m = msg["model"] as? String, !m.hasPrefix("<") { model = m }
        for b in msg["content"] as? [[String: Any]] ?? [] {
            switch b["type"] as? String {
            case "tool_use":
                tool = Self.shortTool(b["name"] as? String ?? "tool")
                detail = Self.toolDetail(b["input"] as? [String: Any])
            case "thinking":
                tool = "Thinking"; detail = ""
            case "text":
                if let t = b["text"] as? String, !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    tool = "Writing"; detail = ""
                }
            default: break
            }
        }
    }

    /// "mcp__claude_ai_Gmail__send_message" → "Gmail·send_message".
    static func shortTool(_ name: String) -> String {
        guard name.hasPrefix("mcp__") else { return name }
        let bits = name.components(separatedBy: "__")
        guard bits.count >= 3 else { return name }
        let server = bits[1].replacingOccurrences(of: "claude-in-", with: "").replacingOccurrences(of: "claude_ai_", with: "")
        return "\(server)·\(bits.last!)"
    }

    /// The argument that says what a tool call is about.
    static func toolDetail(_ args: [String: Any]?) -> String {
        guard let args else { return "" }
        for key in ["description", "file_path", "pattern", "query", "url", "skill", "prompt", "command", "path"] {
            guard var text = (args[key] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty
            else { continue }
            if key == "file_path" || key == "path" {
                let base = (text as NSString).lastPathComponent
                if !base.isEmpty { text = base }
            }
            return String((text.split(separator: "\n").first.map(String.init) ?? text).prefix(120))
        }
        return ""
    }
}
