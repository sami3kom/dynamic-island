import Darwin
import Foundation

/// Everything that connects the island to Claude Code, with no outside script:
/// the app's own binary is the status line command and the permission hook.
///
///   DynamicIsland --claude-statusline [--then-b64 <your own status line>]
///       Claude Code pipes its status JSON in; we save it (plan limits, context
///       size) to ~/.claude/island/<session>.json, then run your own status line
///       with the same input so you still see it.
///   DynamicIsland --claude-hook permission
///       PermissionRequest hook: hands the request (Allow / Deny, or a question's
///       choices) to the island and waits for your answer. If the island is not
///       running, or you pick "Terminal", it steps aside and Claude Code asks in
///       the terminal as usual.
///   DynamicIsland --claude-connect | --claude-disconnect
///       Same as the switch in Settings.
enum ClaudePaths {
    static let home: URL = {
        if let dir = ProcessInfo.processInfo.environment["CLAUDE_CONFIG_DIR"], !dir.isEmpty {
            return URL(fileURLWithPath: (dir as NSString).expandingTildeInPath)
        }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude")
    }()
    static var settings: URL { home.appendingPathComponent("settings.json") }
    static var island: URL { home.appendingPathComponent("island") }
    static var requests: URL { island.appendingPathComponent("requests") }
    /// The running app writes its pid here, so a hook knows someone will answer.
    static var appPID: URL { island.appendingPathComponent("app.pid") }

    static let requestNote = Notification.Name("local.dynamicisland.claude.request")
}

// MARK: - Command line side (runs inside Claude Code, never starts the app)

enum ClaudeCLI {
    /// Handles `--claude-…` arguments. Returns false when it isn't one.
    static func runIfRequested() -> Bool {
        let args = CommandLine.arguments
        if args.contains("--claude-statusline") { statusLine(args); return true }
        if args.contains("--claude-hook") { permissionHook(); return true }
        if args.contains("--claude-connect") || args.contains("--claude-disconnect") {
            let on = args.contains("--claude-connect")
            if let error = on ? ClaudeSetup.connect() : ClaudeSetup.disconnect() {
                FileHandle.standardError.write(Data((error + "\n").utf8))
                exit(1)
            }
            UserDefaults.standard.set(on, forKey: "claudeConnected")   // the Settings switch follows
            print(on ? "Connected to Claude Code. New chats pick it up." : "Disconnected from Claude Code.")
            return true
        }
        return false
    }

    private static func readStdin() -> Data { FileHandle.standardInput.readDataToEndOfFile() }

    private static func statusLine(_ args: [String]) {
        let input = readStdin()
        let json = (try? JSONSerialization.jsonObject(with: input)) as? [String: Any] ?? [:]
        if let sid = json["session_id"] as? String, !sid.isEmpty, !sid.contains("/") {
            try? FileManager.default.createDirectory(at: ClaudePaths.island, withIntermediateDirectories: true)
            try? input.write(to: ClaudePaths.island.appendingPathComponent("\(sid).json"), options: .atomic)
        }
        // Your own status line keeps running, with the same input.
        if let i = args.firstIndex(of: "--then-b64"), i + 1 < args.count,
           let data = Data(base64Encoded: args[i + 1]), let command = String(data: data, encoding: .utf8) {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/bin/sh")
            p.arguments = ["-c", command]
            let pipe = Pipe()
            p.standardInput = pipe
            p.standardOutput = FileHandle.standardOutput
            p.standardError = FileHandle.standardError
            if (try? p.run()) != nil {
                pipe.fileHandleForWriting.write(input)
                try? pipe.fileHandleForWriting.close()
                p.waitUntilExit()
                return
            }
        }
        // No status line of your own: a short default.
        let model = (json["model"] as? [String: Any])?["display_name"] as? String ?? "Claude"
        let ctx = ((json["context_window"] as? [String: Any])?["used_percentage"] as? NSNumber)?.intValue
        print(ctx.map { "\(model) · \($0)% context" } ?? model)
    }

    private static func permissionHook() {
        let input = readStdin()
        guard var request = (try? JSONSerialization.jsonObject(with: input)) as? [String: Any],
              islandIsRunning() else { return }        // nothing printed: the terminal asks as usual
        let id = UUID().uuidString
        request["island_request_id"] = id
        request["island_hook_pid"] = Int(getpid())
        request["island_created"] = Date().timeIntervalSince1970
        let fm = FileManager.default
        try? fm.createDirectory(at: ClaudePaths.requests, withIntermediateDirectories: true)
        let file = ClaudePaths.requests.appendingPathComponent("\(id).json")
        let answer = ClaudePaths.requests.appendingPathComponent("\(id).answer")
        guard let data = try? JSONSerialization.data(withJSONObject: request),
              (try? data.write(to: file, options: .atomic)) != nil else { return }
        DistributedNotificationCenter.default().postNotificationName(
            ClaudePaths.requestNote, object: id, userInfo: nil, deliverImmediately: true)

        // Wait for the island's answer. Give up (and let the terminal ask) if
        // Claude Code goes away, the island quits, or after 9.5 minutes.
        let parent = getppid()
        let deadline = Date().addingTimeInterval(570)
        var reply: Data?
        while Date() < deadline {
            if let d = try? Data(contentsOf: answer) { reply = d; break }
            if getppid() != parent || !islandIsRunning() { break }
            usleep(150_000)
        }
        try? fm.removeItem(at: file)
        try? fm.removeItem(at: answer)
        if let reply, !reply.isEmpty, reply != Data("{}".utf8) {
            FileHandle.standardOutput.write(reply)
        }
    }

    /// The island app is up (its pid file names a live Dynamic Island process).
    static func islandIsRunning() -> Bool {
        guard let text = try? String(contentsOf: ClaudePaths.appPID, encoding: .utf8),
              let pid = pid_t(text.trimmingCharacters(in: .whitespacesAndNewlines)), pid > 0,
              kill(pid, 0) == 0 else { return false }
        var path = [CChar](repeating: 0, count: 4096)
        guard proc_pidpath(pid, &path, UInt32(path.count)) > 0 else { return false }
        return String(cString: path).contains("DynamicIsland")
    }
}

// MARK: - Requests (app side)

/// A prompt waiting in a Claude Code chat: a tool to allow, or questions to answer.
struct ClaudeRequest: Identifiable, Equatable, @unchecked Sendable {
    struct Question: Equatable {
        struct Option: Equatable { let label: String; let detail: String }
        let text: String
        let header: String
        let options: [Option]
        let multiSelect: Bool
    }

    let id: String
    let hookPID: pid_t
    let sessionID: String
    let toolName: String
    /// What it wants to do, in plain words ("Run a command", "Edit a file").
    let action: String
    /// The command, file or URL.
    let detail: String
    let questions: [Question]
    let canAlwaysAllow: Bool
    let created: Date
    /// Raw JSON pieces, echoed back in the answer.
    let toolInput: [String: Any]
    let suggestions: [Any]?

    var isQuestion: Bool { !questions.isEmpty }

    static func == (a: ClaudeRequest, b: ClaudeRequest) -> Bool { a.id == b.id }

    init?(json: [String: Any]) {
        guard let id = json["island_request_id"] as? String,
              let pid = (json["island_hook_pid"] as? NSNumber)?.int32Value else { return nil }
        self.id = id
        hookPID = pid
        sessionID = json["session_id"] as? String ?? ""
        toolName = json["tool_name"] as? String ?? "Tool"
        toolInput = json["tool_input"] as? [String: Any] ?? [:]
        suggestions = (json["permission_suggestions"] as? [Any]).flatMap { $0.isEmpty ? nil : $0 }
        canAlwaysAllow = suggestions != nil
        created = Date(timeIntervalSince1970: (json["island_created"] as? NSNumber)?.doubleValue ?? Date().timeIntervalSince1970)

        var qs: [Question] = []
        if toolName == "AskUserQuestion", let list = toolInput["questions"] as? [[String: Any]] {
            for q in list {
                let options = (q["options"] as? [[String: Any]] ?? []).map {
                    Question.Option(label: $0["label"] as? String ?? "", detail: $0["description"] as? String ?? "")
                }
                qs.append(Question(text: q["question"] as? String ?? "", header: q["header"] as? String ?? "",
                                   options: options, multiSelect: q["multiSelect"] as? Bool ?? false))
            }
        }
        questions = qs

        let input = toolInput
        func str(_ k: String) -> String? { (input[k] as? String).flatMap { $0.isEmpty ? nil : $0 } }
        switch toolName {
        case "Bash", "PowerShell":
            action = "Run a command"; detail = str("command") ?? ""
        case "Edit", "MultiEdit":
            action = "Edit a file"; detail = str("file_path").map { ($0 as NSString).lastPathComponent } ?? ""
        case "Write":
            action = "Write a file"; detail = str("file_path").map { ($0 as NSString).lastPathComponent } ?? ""
        case "NotebookEdit":
            action = "Edit a notebook"; detail = str("notebook_path").map { ($0 as NSString).lastPathComponent } ?? ""
        case "Read":
            action = "Read a file"; detail = str("file_path") ?? ""
        case "WebFetch":
            action = "Open a web page"; detail = str("url") ?? ""
        case "WebSearch":
            action = "Search the web"; detail = str("query") ?? ""
        case "ExitPlanMode":
            action = "Start on its plan"; detail = String((str("plan") ?? "").prefix(300))
        case "AskUserQuestion":
            action = "Has a question"; detail = ""
        default:
            action = "Use \(TranscriptTail.shortTool(toolName))"
            detail = TranscriptTail.toolDetail(input)
        }
    }

    // Answers, as the hook prints them for Claude Code.

    func allow(always: Bool = false) -> Data {
        var decision: [String: Any] = ["behavior": "allow"]
        if always, let suggestions { decision["updatedPermissions"] = suggestions }
        return Self.output(decision)
    }

    func deny() -> Data {
        Self.output(["behavior": "deny", "message": "Denied from the Dynamic Island."])
    }

    /// `answers`: question text → chosen label(s), joined with ", " for multi-select.
    func answer(_ answers: [String: String]) -> Data {
        var input = toolInput
        input["answers"] = answers
        return Self.output(["behavior": "allow", "updatedInput": input])
    }

    /// Empty answer: the hook steps aside and the terminal asks.
    static let passthrough = Data("{}".utf8)

    private static func output(_ decision: [String: Any]) -> Data {
        let out: [String: Any] = ["hookSpecificOutput": ["hookEventName": "PermissionRequest", "decision": decision]]
        return (try? JSONSerialization.data(withJSONObject: out)) ?? passthrough
    }
}

enum ClaudeRequests {
    /// Pending requests whose hook is still waiting, oldest first. Leftovers of
    /// hooks that ended (answered in the terminal, chat closed) are removed.
    static func read() -> [ClaudeRequest] {
        let fm = FileManager.default
        let files = (try? fm.contentsOfDirectory(at: ClaudePaths.requests, includingPropertiesForKeys: nil)) ?? []
        var out: [ClaudeRequest] = []
        for f in files where f.pathExtension == "json" {
            guard let json = ClaudeCodeMonitor.readJSON(f), let r = ClaudeRequest(json: json) else { continue }
            if kill(r.hookPID, 0) != 0 && errno != EPERM {
                try? fm.removeItem(at: f)
                continue
            }
            if fm.fileExists(atPath: ClaudePaths.requests.appendingPathComponent("\(r.id).answer").path) { continue }
            out.append(r)
        }
        return out.sorted { $0.created < $1.created }
    }

    static func send(_ data: Data, to request: ClaudeRequest) {
        let url = ClaudePaths.requests.appendingPathComponent("\(request.id).answer")
        try? data.write(to: url, options: .atomic)
    }
}

// MARK: - Settings file (connect / disconnect)

/// Adds or removes the island's status line and permission hook in
/// ~/.claude/settings.json. Your own status line keeps running behind ours and
/// comes back when you disconnect. A copy of the file is kept once, as
/// settings.json.bak-dynamic-island.
enum ClaudeSetup {
    private static let hookMarker = "--claude-hook"
    private static let lineMarker = "--claude-statusline"

    /// Only the installed app wires itself in (a dev build lives in .build).
    static var executable: String? {
        guard let path = Bundle.main.executablePath, path.contains(".app/") else { return nil }
        return path
    }

    static func isConnected() -> Bool {
        guard let s = load() else { return false }
        let line = ((s["statusLine"] as? [String: Any])?["command"] as? String) ?? ""
        return line.contains(lineMarker) && hookEntries(s).contains { commands($0).contains { $0.contains(hookMarker) } }
    }

    /// Connects, or repairs the paths after the app moved. Returns an error text.
    @discardableResult
    static func connect() -> String? {
        guard let exe = executable else { return "Connect from the installed app (scripts/build-app.sh --install)." }
        var s = load() ?? [:]
        backupOnce()
        let quoted = "\"\(exe)\""

        // Status line: ours in front, yours behind it.
        var line = s["statusLine"] as? [String: Any] ?? [:]
        let current = line["command"] as? String
        var command = "\(quoted) \(lineMarker)"
        if let own = ownStatusLine(current) {
            command += " --then-b64 \(Data(own.utf8).base64EncodedString())"
        }
        line["type"] = "command"
        line["command"] = command
        if line["refreshInterval"] == nil { line["refreshInterval"] = 60 }
        s["statusLine"] = line

        // Permission hook: replace any older copy of ours.
        var hooks = s["hooks"] as? [String: Any] ?? [:]
        var entries = (hooks["PermissionRequest"] as? [[String: Any]] ?? []).filter {
            !commands($0).contains { $0.contains(hookMarker) }
        }
        entries.append(["matcher": "*",
                        "hooks": [["type": "command", "command": "\(quoted) \(hookMarker) permission", "timeout": 600]]])
        hooks["PermissionRequest"] = entries
        s["hooks"] = hooks
        return save(s)
    }

    @discardableResult
    static func disconnect() -> String? {
        guard var s = load() else { return nil }
        if var line = s["statusLine"] as? [String: Any], let current = line["command"] as? String,
           current.contains(lineMarker) {
            if let own = ownStatusLine(current) {
                line["command"] = own
                s["statusLine"] = line
            } else {
                s["statusLine"] = nil
            }
        }
        if var hooks = s["hooks"] as? [String: Any] {
            let entries = (hooks["PermissionRequest"] as? [[String: Any]] ?? []).filter {
                !commands($0).contains { $0.contains(hookMarker) }
            }
            hooks["PermissionRequest"] = entries.isEmpty ? nil : entries
            s["hooks"] = hooks.isEmpty ? nil : hooks
        }
        return save(s)
    }

    /// Your own status line inside whatever is set now: ours or Claude
    /// Island's carry it base64-encoded after --then-b64; anything else is yours.
    static func ownStatusLine(_ command: String?) -> String? {
        guard let command, !command.isEmpty else { return nil }
        let wrapped = command.contains(lineMarker) || command.contains("island_statusline")
        guard wrapped else { return command }
        let parts = command.components(separatedBy: " ")
        guard let i = parts.firstIndex(of: "--then-b64"), i + 1 < parts.count,
              let data = Data(base64Encoded: parts[i + 1].trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))),
              let own = String(data: data, encoding: .utf8), !own.isEmpty else { return nil }
        return own
    }

    private static func hookEntries(_ s: [String: Any]) -> [[String: Any]] {
        ((s["hooks"] as? [String: Any])?["PermissionRequest"] as? [[String: Any]]) ?? []
    }

    private static func commands(_ entry: [String: Any]) -> [String] {
        (entry["hooks"] as? [[String: Any]] ?? []).compactMap { $0["command"] as? String }
    }

    private static func load() -> [String: Any]? {
        guard let data = try? Data(contentsOf: ClaudePaths.settings) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    private static func save(_ s: [String: Any]) -> String? {
        guard let data = try? JSONSerialization.data(withJSONObject: s,
                                                     options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        else { return "Couldn't write Claude Code's settings." }
        do {
            try FileManager.default.createDirectory(at: ClaudePaths.home, withIntermediateDirectories: true)
            try data.write(to: ClaudePaths.settings, options: .atomic)
            return nil
        } catch {
            return "Couldn't write \(ClaudePaths.settings.path)."
        }
    }

    private static func backupOnce() {
        let backup = ClaudePaths.home.appendingPathComponent("settings.json.bak-dynamic-island")
        guard !FileManager.default.fileExists(atPath: backup.path) else { return }
        try? FileManager.default.copyItem(at: ClaudePaths.settings, to: backup)
    }
}

/// The running app's side of the link: the pid file hooks look for, and
/// keeping the settings file pointed at this copy of the app.
@MainActor
enum ClaudeAppLink {
    static func started() {
        try? FileManager.default.createDirectory(at: ClaudePaths.island, withIntermediateDirectories: true)
        try? "\(getpid())".write(to: ClaudePaths.appPID, atomically: true, encoding: .utf8)
        // Connected before, but the app moved (or was rebuilt elsewhere): repair the paths.
        if AppSettings.shared.claudeConnected, let exe = ClaudeSetup.executable,
           let data = try? Data(contentsOf: ClaudePaths.settings),
           let text = String(data: data, encoding: .utf8), !text.contains(exe) || !ClaudeSetup.isConnected() {
            ClaudeSetup.connect()
        }
    }

    static func stopped() {
        guard let text = try? String(contentsOf: ClaudePaths.appPID, encoding: .utf8),
              text.trimmingCharacters(in: .whitespacesAndNewlines) == "\(getpid())" else { return }
        try? FileManager.default.removeItem(at: ClaudePaths.appPID)
    }
}
