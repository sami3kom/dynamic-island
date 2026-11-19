import AppKit
import CoreAudio
import Observation

/// Which apps are producing sound RIGHT NOW (CoreAudio process objects,
/// macOS 14.2+). Independent from "Now Playing": macOS only reports ONE
/// now-playing app, but any number of apps can be outputting audio.
@MainActor
@Observable
final class AudioActivityMonitor {
    struct Source: Identifiable, Equatable {
        let bundleID: String
        let name: String
        let icon: NSImage
        let pid: pid_t
        var id: String { bundleID }

        static func == (a: Source, b: Source) -> Bool { a.bundleID == b.bundleID }
    }

    private(set) var sources: [Source] = []
    @ObservationIgnored private var timer: Timer?

    func start() {
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    private func refresh() {
        var seen = Set<String>()
        var result: [Source] = []
        for (pid, bid) in Self.processes(running: kAudioProcessPropertyIsRunningOutput) {
            guard let app = Self.owningApp(pid: pid, bundleID: bid),
                  let appBID = app.bundleIdentifier,
                  appBID != Bundle.main.bundleIdentifier,
                  !seen.contains(appBID)
            else { continue }
            seen.insert(appBID)
            result.append(Source(bundleID: appBID,
                                 name: app.localizedName ?? appBID,
                                 icon: app.icon ?? NSImage(),
                                 pid: app.processIdentifier))
        }
        if result != sources { sources = result }
    }

    /// Map an audio process (often a helper, e.g. "com.google.Chrome.helper")
    /// to the user-facing app.
    nonisolated static func owningApp(pid: pid_t, bundleID: String) -> NSRunningApplication? {
        if let app = NSRunningApplication(processIdentifier: pid), app.activationPolicy == .regular {
            return app
        }
        let regular = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
        // Helper bundle IDs start with the parent's bundle ID.
        if let parent = regular
            .filter({ guard let b = $0.bundleIdentifier else { return false }; return bundleID.hasPrefix(b + ".") })
            .max(by: { ($0.bundleIdentifier?.count ?? 0) < ($1.bundleIdentifier?.count ?? 0) }) {
            return parent
        }
        // WebKit's media process plays audio for Safari.
        if bundleID.hasPrefix("com.apple.WebKit") {
            return regular.first { $0.bundleIdentifier == "com.apple.Safari" }
        }
        return nil
    }

    /// Audio processes currently doing input (microphone) or output.
    nonisolated static func processes(running selector: AudioObjectPropertySelector) -> [(pid_t, String)] {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyProcessObjectList,
                                              mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        let system = AudioObjectID(kAudioObjectSystemObject)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &addr, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &addr, 0, nil, &size, &ids) == noErr else { return [] }

        return ids.compactMap { id in
            var running: UInt32 = 0
            guard read(id, selector, &running), running == 1 else { return nil }
            var pid: pid_t = 0
            _ = read(id, kAudioProcessPropertyPID, &pid)
            var cfBID: Unmanaged<CFString>?
            _ = read(id, kAudioProcessPropertyBundleID, &cfBID)
            let bid = (cfBID?.takeRetainedValue() as String?) ?? ""
            return (pid, bid)
        }
    }

    nonisolated private static func read<T>(_ obj: AudioObjectID, _ sel: AudioObjectPropertySelector, _ value: inout T) -> Bool {
        var addr = AudioObjectPropertyAddress(mSelector: sel,
                                              mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        var size = UInt32(MemoryLayout<T>.size)
        return withUnsafeMutablePointer(to: &value) {
            AudioObjectGetPropertyData(obj, &addr, 0, nil, &size, $0) == noErr
        }
    }
}
