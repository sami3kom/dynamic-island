import AppKit
import ApplicationServices
import Observation
import SwiftUI

/// Mirrors macOS notification banners in the island (Messages, Mail, Slack…).
/// Reads the banner Notification Center shows, through Accessibility: app,
/// title, subtitle, body. Click the banner to see it whole; Open jumps to the app.
@MainActor
@Observable
final class NotificationsModule: IslandModule {
    struct Note: Equatable {
        let id: String
        let app: String
        let title: String
        let subtitle: String?
        let body: String?
        let icon: NSImage?
        let appURL: URL?
    }

    let id = "notifications"
    let priority = 0
    var isActive: Bool { false }
    var isTransient: Bool { true }
    var cardTitle: String? { "Notification" }
    var peekDuration: TimeInterval? { 4.5 }

    private(set) var latest: Note?

    @ObservationIgnored var onActiveChange: (() -> Void)?
    @ObservationIgnored var onPeek: (() -> Void)?
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var seen = Set<String>()
    @ObservationIgnored private var primed = false
    @ObservationIgnored private var busy = false
    /// Asked before hiding macOS's banner: can the island show one right now?
    @ObservationIgnored var canShow: (() -> Bool)?

    /// Event-driven: an Accessibility observer on Notification Center wakes
    /// us when a banner appears; then we check quickly for a few seconds
    /// (to read it and close macOS's copy). A slow backup check runs every 3 s.
    func start() {
        timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.attachObserver()
                self?.poll()
            }
        }
        attachObserver()
    }

    @ObservationIgnored private var observer: AXObserver?
    @ObservationIgnored private var observedPID: pid_t = 0
    @ObservationIgnored private var burst: Timer?
    @ObservationIgnored private var burstUntil = Date.distantPast

    private func attachObserver() {
        guard AXIsProcessTrusted(),
              let nc = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.notificationcenterui").first,
              nc.processIdentifier != observedPID else { return }
        let pid = nc.processIdentifier
        var obs: AXObserver?
        let callback: AXObserverCallback = { _, _, _, refcon in
            guard let refcon else { return }
            let me = Unmanaged<NotificationsModule>.fromOpaque(refcon).takeUnretainedValue()
            MainActor.assumeIsolated { me.wake() }
        }
        guard AXObserverCreate(pid, callback, &obs) == .success, let obs else { return }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, axTimeout)
        let me = Unmanaged.passUnretained(self).toOpaque()
        for n in [kAXWindowCreatedNotification, kAXCreatedNotification, kAXLayoutChangedNotification] {
            AXObserverAddNotification(obs, app, n as CFString, me)
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(obs), .defaultMode)
        observer = obs
        observedPID = pid
    }

    /// Something changed in Notification Center: check every 0.25 s for 4 s.
    private func wake() {
        burstUntil = Date().addingTimeInterval(4)
        guard burst == nil else { return }
        poll()
        burst = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] t in
            MainActor.assumeIsolated {
                guard let self else { t.invalidate(); return }
                if Date() > self.burstUntil { t.invalidate(); self.burst = nil; return }
                self.poll()
            }
        }
    }

    /// Reads banners off the main thread; new ones are shown in the island and
    /// (if enabled) macOS's own banner is closed so it doesn't show twice.
    private func poll() {
        guard !busy, AppSettings.shared.showNotifications, AXIsProcessTrusted(),
              let nc = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.notificationcenterui").first
        else { return }
        busy = true
        let pid = nc.processIdentifier
        let known = seen
        let primed = self.primed
        // Hide macOS's copy ONLY when the island will really show it.
        let hide = AppSettings.shared.hideSystemBanners && (canShow?() ?? true)
        Background.run({ () -> UncheckedBox<[Note]> in
            let found = Self.readBanners(pid: pid)
            let fresh = found.filter { !known.contains($0.note.id) }
            // Only the one banner the island is about to show; never when
            // several arrive at once or the Notification Center panel is open.
            if primed, hide, fresh.count == 1, let f = fresh.first, f.isBanner, f.note.app != "Dynamic Island" {
                Closer.shared.mark(f.note.id)
            }
            // macOS ignores Close while the banner is still sliding in: keep
            // asking for a few seconds until it's gone.
            for f in found where Closer.shared.shouldClose(f.note.id) { f.close() }
            return UncheckedBox(found.map(\.note))
        }, then: { [weak self] box in
            guard let self else { return }
            self.busy = false
            let notes = box.value
            let fresh = notes.filter { !self.seen.contains($0.id) }
            notes.forEach { self.seen.insert($0.id) }
            if self.seen.count > 400 { self.seen = Set(notes.map(\.id)) }
            // First look, or the Notification Center panel was opened (many at
            // once): just remember them, don't replay history.
            guard self.primed else { self.primed = true; return }
            guard fresh.count == 1, let note = fresh.first, note.app != "Dynamic Island" else { return }
            withAnimation(.snappy) { self.latest = note }
            self.onPeek?()
        })
    }

    func open() {
        guard let n = latest else { return }
        if let url = n.appURL {
            NSWorkspace.shared.openApplication(at: url, configuration: .init())
        }
    }

    /// Banners we are hiding (touched only on the background queue).
    final class Closer: @unchecked Sendable {
        static let shared = Closer()
        private var pending: [String: Date] = [:]
        func mark(_ id: String) { pending[id] = Date() }
        func shouldClose(_ id: String) -> Bool {
            guard let t = pending[id] else { return false }
            if Date().timeIntervalSince(t) > 4 { pending[id] = nil; return false }
            return true
        }
    }

    // MARK: Reading banners (AXGroup with id=title/subtitle/body texts)

    /// A banner plus a way to close macOS's copy of it.
    struct Found {
        let note: Note
        let element: AXUIElement
        /// A transient banner (not an item inside the open Notification Center panel).
        let isBanner: Bool
        func close() {
            var names: CFArray?
            AXUIElementCopyActionNames(element, &names)
            if let close = (names as? [String])?.first(where: { $0.hasPrefix("Name:Close") }) {
                AXUIElementPerformAction(element, close as CFString)
            }
        }
    }

    nonisolated private static func readBanners(pid: pid_t) -> [Found] {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, axTimeout)
        var out: [Found] = []
        for w in children(app, kAXWindowsAttribute) where string(w, kAXTitleAttribute) == "Notification Center" {
            // A banner window holds one notification; the open panel lists many.
            var items: [Found] = []
            collect(w, depth: 0, banner: true, into: &items)
            let single = items.count == 1
            out += items.map { Found(note: $0.note, element: $0.element, isBanner: single) }
        }
        return out
    }

    nonisolated private static func collect(_ el: AXUIElement, depth: Int, banner: Bool, into out: inout [Found]) {
        guard depth < 8 else { return }
        let kids = children(el, kAXChildrenAttribute)
        var title: String?, subtitle: String?, body: String?
        for k in kids where string(k, kAXRoleAttribute) == kAXStaticTextRole {
            switch string(k, kAXIdentifierAttribute) {
            case "title": title = string(k, kAXValueAttribute)
            case "subtitle": subtitle = string(k, kAXValueAttribute)
            case "body": body = string(k, kAXValueAttribute)
            default: break
            }
        }
        if let title {
            let desc = string(el, kAXDescriptionAttribute) ?? ""
            let appName = desc.components(separatedBy: ", ").first ?? ""
            let ident = (string(el, kAXIdentifierAttribute) ?? "") + "|" + desc + "|" + (body ?? "")
            let url = appURL(named: appName)
            let note = Note(id: ident, app: appName, title: title, subtitle: subtitle, body: body,
                            icon: url.map { NSWorkspace.shared.icon(forFile: $0.path) }, appURL: url)
            out.append(Found(note: note, element: el, isBanner: banner))
            return
        }
        for k in kids { collect(k, depth: depth + 1, banner: banner, into: &out) }
    }

    nonisolated private static func appURL(named name: String) -> URL? {
        if let running = NSWorkspace.shared.runningApplications.first(where: { $0.localizedName == name }),
           let url = running.bundleURL { return url }
        for dir in ["/Applications", "/System/Applications", "/System/Applications/Utilities",
                    NSHomeDirectory() + "/Applications"] {
            let p = "\(dir)/\(name).app"
            if FileManager.default.fileExists(atPath: p) { return URL(fileURLWithPath: p) }
        }
        return nil
    }

    nonisolated private static func children(_ el: AXUIElement, _ attr: String) -> [AXUIElement] {
        var v: CFTypeRef?
        AXUIElementCopyAttributeValue(el, attr as CFString, &v)
        return (v as? [AXUIElement]) ?? []
    }

    nonisolated private static func string(_ el: AXUIElement, _ attr: String) -> String? {
        var v: CFTypeRef?
        AXUIElementCopyAttributeValue(el, attr as CFString, &v)
        return v as? String
    }

    // MARK: Views

    func compactLeading() -> AnyView { AnyView(EmptyView()) }
    func compactTrailing() -> AnyView { AnyView(EmptyView()) }
    func expanded() -> AnyView { AnyView(NotificationCard(module: self)) }
    func peekView() -> AnyView? { latest.map { AnyView(NotificationBanner(note: $0)) } }
}

private struct AppTile: View {
    let icon: NSImage?
    var body: some View {
        if let icon {
            Image(nsImage: icon).resizable().aspectRatio(contentMode: .fit)
        } else {
            BannerGlyphTile(symbol: "bell.fill")
        }
    }
}

private struct NotificationBanner: View {
    let note: NotificationsModule.Note
    var body: some View {
        RichBanner(title: note.title, subtitle: note.body ?? note.subtitle ?? note.app) {
            AppTile(icon: note.icon)
        } accessory: {
            Text("now")
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(IslandType.tertiary)
        }
    }
}

/// Opened from the banner: the whole message and an Open button.
private struct NotificationCard: View {
    let module: NotificationsModule
    var body: some View {
        if let n = module.latest {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 10) {
                    AppTile(icon: n.icon).frame(width: 34, height: 34)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(n.app.uppercased())
                            .font(.system(size: 9.5, weight: .bold)).tracking(0.5)
                            .foregroundStyle(IslandType.tertiary)
                        Text(n.title).font(.system(size: 13, weight: .semibold)).lineLimit(2)
                        if let s = n.subtitle { Text(s).font(IslandType.body).foregroundStyle(IslandType.secondary).lineLimit(2) }
                        if let b = n.body {
                            Text(b).font(.system(size: 12)).foregroundStyle(IslandType.secondary).lineLimit(4)
                        }
                    }
                    Spacer(minLength: 0)
                }
                if n.appURL != nil {
                    Button(action: module.open) {
                        Text("Open \(n.app)")
                            .font(.system(size: 11.5, weight: .semibold))
                            .frame(maxWidth: .infinity).frame(height: 28)
                            .background(Capsule().fill(.white.opacity(0.1)))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 4)
        }
    }
}
