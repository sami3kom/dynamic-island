import AppKit

/// Talks to the system "Now Playing" service through mediaremote-adapter
/// (BSD-3, © Jonas van den Berg — see Vendor/MediaRemoteAdapter/LICENSE).
///
/// Why a Perl process? Since macOS 15.4 only Apple-signed binaries may use
/// MediaRemote. `/usr/bin/perl` is one of them, so the adapter script loads a
/// helper framework inside Perl and streams JSON lines to our stdout pipe.
@MainActor
final class MediaRemoteBridge {
    /// Commands accepted by `send` (IDs from the adapter README).
    enum Command: Int {
        case play = 0, pause = 1, togglePlayPause = 2, next = 4, previous = 5
        case toggleShuffle = 6, toggleRepeat = 7
    }

    /// Called with the full, merged now-playing dictionary (empty = nothing playing).
    var onUpdate: (([String: Any]) -> Void)?

    private var process: Process?
    private var buffer = Data()
    private var state: [String: Any] = [:]
    private var stopped = false
    /// Consecutive quick crashes → exponential backoff (2s, 4s … 60s).
    private var restartDelay: TimeInterval = 2
    private var startedAt = Date()
    /// One-shot command processes kept alive until they exit (proper reaping).
    private var running = Set<Process>()

    // MARK: Locating the vendored adapter

    private struct Paths {
        let script: String
        let framework: String
    }

    /// App bundle → Resources/MediaRemoteAdapter; dev build → <repo>/Vendor/MediaRemoteAdapter.
    private static let paths: Paths? = {
        var candidates: [URL] = []
        if let res = Bundle.main.resourceURL {
            candidates.append(res.appendingPathComponent("MediaRemoteAdapter"))
        }
        // Sources/DynamicIsland/Modules/NowPlaying/<this file> → repo root
        let repo = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
        candidates.append(repo.appendingPathComponent("Vendor/MediaRemoteAdapter"))

        for dir in candidates {
            let script = dir.appendingPathComponent("mediaremote-adapter.pl").path
            let framework = dir.appendingPathComponent("MediaRemoteAdapter.framework").path
            if FileManager.default.fileExists(atPath: script),
               FileManager.default.fileExists(atPath: framework) {
                return Paths(script: script, framework: framework)
            }
        }
        return nil
    }()

    // MARK: Streaming

    func start() {
        stopped = false
        // Fresh session: the first stream message is a full (non-diff) snapshot.
        buffer.removeAll()
        state.removeAll()
        startedAt = Date()
        guard let paths = Self.paths else {
            NSLog("[NowPlaying] mediaremote-adapter not found — Now Playing disabled")
            return
        }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        // --micros: numeric durations/timestamps; --debounce merges bursts of tiny updates.
        p.arguments = [paths.script, paths.framework, "stream", "--micros", "--debounce=60"]

        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice

        out.fileHandleForReading.readabilityHandler = { [weak self] fh in
            let chunk = fh.availableData
            // End of file: stop reading (an EOF handle would fire forever).
            guard !chunk.isEmpty else { fh.readabilityHandler = nil; return }
            // DispatchQueue.main keeps chunks strictly in order (Tasks don't guarantee it).
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.consume(chunk) } }
        }
        p.terminationHandler = { [weak self] _ in
            out.fileHandleForReading.readabilityHandler = nil
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, !self.stopped else { return }
                    // Ran a while → reset backoff; died immediately → back off.
                    if Date().timeIntervalSince(self.startedAt) > 30 { self.restartDelay = 2 }
                    let delay = self.restartDelay
                    self.restartDelay = min(self.restartDelay * 2, 60)
                    DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                        MainActor.assumeIsolated { if !self.stopped { self.start() } }
                    }
                }
            }
        }

        do {
            try p.run()
            process = p
        } catch {
            NSLog("[NowPlaying] failed to launch adapter: \(error)")
        }
    }

    func stop() {
        stopped = true
        (process?.standardOutput as? Pipe)?.fileHandleForReading.readabilityHandler = nil
        process?.terminate()
        process = nil
    }

    func send(_ command: Command) {
        run(["send", String(command.rawValue)])
    }

    /// Seek to an absolute position (seconds).
    func seek(to seconds: TimeInterval) {
        run(["seek", String(Int(max(seconds, 0) * 1_000_000))])
    }

    /// 1 = off, 2 = albums, 3 = tracks
    func setShuffle(_ mode: Int) { run(["shuffle", String(mode)]) }

    /// 1 = off, 2 = track, 3 = playlist
    func setRepeat(_ mode: Int) { run(["repeat", String(mode)]) }

    /// Ask for the current truth once (used to verify optimistic UI).
    /// Artwork is skipped for speed; the cached artwork is kept.
    func fetchSnapshot() {
        guard let paths = Self.paths else { return }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        p.arguments = [paths.script, paths.framework, "get", "--micros", "--no-artwork"]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        // Read while it runs (a full pipe would block the helper forever).
        let collected = UncheckedBox(NSMutableData())
        out.fileHandleForReading.readabilityHandler = { fh in
            let d = fh.availableData
            if d.isEmpty { fh.readabilityHandler = nil } else { collected.value.append(d) }
        }
        p.terminationHandler = { [weak self] proc in
            out.fileHandleForReading.readabilityHandler = nil
            let data = collected.value as Data
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.running.remove(proc)
                    guard let obj = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else { return }
                    if let snap = obj as? [String: Any] {
                        let art = self.state["artworkData"]
                        let mime = self.state["artworkMimeType"]
                        let sameTrack = (snap["title"] as? String) == (self.state["title"] as? String)
                        self.state = snap.filter { !($0.value is NSNull) }
                        if sameTrack { self.state["artworkData"] = art; self.state["artworkMimeType"] = mime }
                    } else {
                        self.state = [:]   // `null` → nothing playing
                    }
                    self.onUpdate?(self.state)
                }
            }
        }
        launch(p)
    }

    private func run(_ args: [String]) {
        guard let paths = Self.paths else { return }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        p.arguments = [paths.script, paths.framework] + args
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        p.terminationHandler = { [weak self] proc in
            DispatchQueue.main.async { MainActor.assumeIsolated { _ = self?.running.remove(proc) } }
        }
        launch(p)
    }

    private func launch(_ p: Process) {
        running.insert(p)   // before run(): a very fast exit must find it in the set
        do {
            try p.run()
        } catch {
            running.remove(p)
            NSLog("[NowPlaying] command failed: \(error)")
        }
    }

    // MARK: Parsing (one JSON object per line)

    private func consume(_ chunk: Data) {
        buffer.append(chunk)
        while let nl = buffer.firstIndex(of: 0x0A) {
            let line = buffer[buffer.startIndex..<nl]
            buffer.removeSubrange(buffer.startIndex...nl)
            guard !line.isEmpty,
                  let obj = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                  let payload = obj["payload"] as? [String: Any]
            else { continue }

            let isDiff = obj["diff"] as? Bool ?? false
            if isDiff {
                // Merge: changed keys overwrite, null keys are removed.
                for (k, v) in payload {
                    if v is NSNull { state.removeValue(forKey: k) } else { state[k] = v }
                }
            } else {
                state = payload.filter { !($0.value is NSNull) }
            }
            onUpdate?(state)
        }
    }
}
