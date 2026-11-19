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
    var peekDuration: TimeInterval? { 4.5 }

    private(set) var latest: Note?

    @ObservationIgnored var onActiveChange: (() -> Void)?
    @ObservationIgnored var onPeek: (() -> Void)?
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var seen = Set<String>()
    @ObservationIgnored private var primed = false

    func start() {
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
    }

    private func poll() {
        guard AXIsProcessTrusted(),
              let nc = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.notificationcenterui").first
        else { return }
        let notes = Self.readBanners(pid: nc.processIdentifier)
        let fresh = notes.filter { !seen.contains($0.id) }
        notes.forEach { seen.insert($0.id) }
        if seen.count > 400 { seen = Set(notes.map(\.id)) }
        // First look, or the Notification Center panel was opened (many at
        // once): just remember them, don't replay history.
        guard primed else { primed = true; return }
        guard fresh.count <= 2, let note = fresh.last, AppSettings.shared.showNotifications,
              note.app != "Dynamic Island" else { return }
        withAnimation(.snappy) { latest = note }
        onPeek?()
    }

    func open() {
        guard let n = latest else { return }
        if let url = n.appURL {
            NSWorkspace.shared.openApplication(at: url, configuration: .init())
        }
    }

    // MARK: Reading banners (AXGroup with id=title/subtitle/body texts)

    private static func readBanners(pid: pid_t) -> [Note] {
        let app = AXUIElementCreateApplication(pid)
        var out: [Note] = []
        for w in children(app, kAXWindowsAttribute) where string(w, kAXTitleAttribute) == "Notification Center" {
            collect(w, depth: 0, into: &out)
        }
        return out
    }

    private static func collect(_ el: AXUIElement, depth: Int, into out: inout [Note]) {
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
            let ident = string(el, kAXIdentifierAttribute) ?? (desc + (body ?? ""))
            let url = appURL(named: appName)
            out.append(Note(id: ident, app: appName, title: title, subtitle: subtitle, body: body,
                            icon: url.map { NSWorkspace.shared.icon(forFile: $0.path) }, appURL: url))
            return
        }
        for k in kids { collect(k, depth: depth + 1, into: &out) }
    }

    private static func appURL(named name: String) -> URL? {
        if let running = NSWorkspace.shared.runningApplications.first(where: { $0.localizedName == name }),
           let url = running.bundleURL { return url }
        for dir in ["/Applications", "/System/Applications", "/System/Applications/Utilities",
                    NSHomeDirectory() + "/Applications"] {
            let p = "\(dir)/\(name).app"
            if FileManager.default.fileExists(atPath: p) { return URL(fileURLWithPath: p) }
        }
        return nil
    }

    private static func children(_ el: AXUIElement, _ attr: String) -> [AXUIElement] {
        var v: CFTypeRef?
        AXUIElementCopyAttributeValue(el, attr as CFString, &v)
        return (v as? [AXUIElement]) ?? []
    }

    private static func string(_ el: AXUIElement, _ attr: String) -> String? {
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
                .foregroundStyle(.white.opacity(0.4))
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
                            .foregroundStyle(.white.opacity(0.4))
                        Text(n.title).font(.system(size: 13, weight: .semibold)).lineLimit(2)
                        if let s = n.subtitle { Text(s).font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.7)) }
                        if let b = n.body {
                            Text(b).font(.system(size: 12)).foregroundStyle(.white.opacity(0.6)).lineLimit(5)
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
