import Foundation
import Observation

/// Time-synced lyrics from LRCLIB (lrclib.net, free and open, no account).
/// Only the track title, artist and length are sent. Results are cached.
@MainActor
@Observable
final class LyricsProvider {
    struct Line: Equatable { let time: TimeInterval; let text: String }

    private(set) var lines: [Line] = []
    @ObservationIgnored private var currentKey: String?
    @ObservationIgnored private var cache: [String: [Line]] = [:]
    @ObservationIgnored private var task: Task<Void, Never>?

    var hasLyrics: Bool { !lines.isEmpty }

    func load(title: String?, artist: String?, duration: TimeInterval) {
        guard let title, let artist, !title.isEmpty, duration > 0 else { clear(); return }
        let key = "\(artist.lowercased())|\(title.lowercased())"
        guard key != currentKey else { return }
        currentKey = key
        lines = cache[key] ?? []
        guard cache[key] == nil else { return }
        task?.cancel()
        task = Task { [weak self] in
            let found = await Self.fetch(title: title, artist: artist, duration: duration)
            guard !Task.isCancelled, let self, self.currentKey == key else { return }
            self.cache[key] = found
            self.lines = found
        }
    }

    func clear() {
        task?.cancel()
        currentKey = nil
        lines = []
    }

    /// The line being sung at `t` (nil before the first line or in a gap).
    func line(at t: TimeInterval) -> String? {
        guard let i = lines.lastIndex(where: { $0.time <= t + 0.2 }) else { return nil }
        let text = lines[i].text.trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? nil : text
    }

    // MARK: Network

    private static func fetch(title: String, artist: String, duration: TimeInterval) async -> [Line] {
        var c = URLComponents(string: "https://lrclib.net/api/get")!
        c.queryItems = [.init(name: "track_name", value: title),
                        .init(name: "artist_name", value: artist),
                        .init(name: "duration", value: String(Int(duration.rounded())))]
        if let lines = await get(c.url!), !lines.isEmpty { return lines }
        // Durations often differ by a second or two: retry without it.
        c.queryItems?.removeLast()
        return await get(c.url!) ?? []
    }

    private static func get(_ url: URL) async -> [Line]? {
        var req = URLRequest(url: url, timeoutInterval: 8)
        req.setValue("DynamicIsland/1.0 (local macOS app)", forHTTPHeaderField: "User-Agent")
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let synced = obj["syncedLyrics"] as? String else { return nil }
        return parse(synced)
    }

    /// "[01:23.45] text" lines.
    /// "[01:23.45] text", also "[00:12][00:24] text" (one line, several times).
    static func parse(_ lrc: String) -> [Line] {
        var out: [Line] = []
        for raw in lrc.split(separator: "\n") {
            var rest = Substring(raw)
            var times: [TimeInterval] = []
            while rest.hasPrefix("["), let close = rest.firstIndex(of: "]") {
                let stamp = rest[rest.index(after: rest.startIndex)..<close].split(separator: ":")
                if stamp.count == 2, let m = Double(stamp[0]), let sec = Double(stamp[1]) { times.append(m * 60 + sec) }
                rest = rest[rest.index(after: close)...]
            }
            out += times.map { Line(time: $0, text: String(rest)) }
        }
        return out.sorted { $0.time < $1.time }
    }
}

/// Fetches AirPods battery levels from the system report (no permission needed).
enum AirPodsBattery {
    struct Levels: Equatable { var left: Int?; var right: Int?; var caseLevel: Int?; var single: Int? }

    static func fetch(deviceName: String) async -> Levels? {
        await Task.detached(priority: .utility) {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
            p.arguments = ["SPBluetoothDataType", "-json"]
            let pipe = Pipe()
            p.standardOutput = pipe
            p.standardError = FileHandle.nullDevice
            guard (try? p.run()) != nil else { return nil }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let ctrl = (root["SPBluetoothDataType"] as? [[String: Any]])?.first,
                  let connected = ctrl["device_connected"] as? [[String: Any]] else { return nil }
            func pct(_ v: Any?) -> Int? { (v as? String).flatMap { Int($0.replacingOccurrences(of: "%", with: "")) } }
            let norm = { (s: String) in s.replacingOccurrences(of: "’", with: "'").lowercased() }
            for entry in connected {
                for (name, info) in entry {
                    guard let d = info as? [String: Any] else { continue }
                    let hasBattery = d.keys.contains { $0.hasPrefix("device_batteryLevel") }
                    guard hasBattery, norm(name) == norm(deviceName) || norm(name).contains("airpods") else { continue }
                    let l = Levels(left: pct(d["device_batteryLevelLeft"]), right: pct(d["device_batteryLevelRight"]),
                                   caseLevel: pct(d["device_batteryLevelCase"]), single: pct(d["device_batteryLevelMain"]))
                    return l
                }
            }
            return nil
        }.value
    }
}
