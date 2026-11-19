import AppKit
import Observation
import SwiftUI

/// Live Activities: anything in progress (a ride, a bus, a delivery, a build,
/// an upload, a countdown) shown like on iPhone.
///  • The most urgent one owns the band (ring + time left / percent), or the
///    bubble while music plays. A card lists them all.
///  • Banner when one starts and when it finishes.
/// Sources: the dynamicisland:// link / `island-activity` command (apps,
/// scripts, Shortcuts), and iPhone Live Activities mirrored from the menu bar.
@MainActor
@Observable
final class LiveActivitiesModule: IslandModule {
    struct Activity: Identifiable, Equatable {
        let id: String
        var title: String
        var subtitle: String?
        var symbol: String
        var tint: Color
        var progress: Double?          // 0…1, or nil
        var ends: Date?                // countdown target, or nil
        var appIcon: NSImage?
        var finished = false
        let started = Date()
        var source: Source = .link
        enum Source: Equatable { case link, iPhone }

        static func == (a: Self, b: Self) -> Bool {
            a.id == b.id && a.title == b.title && a.subtitle == b.subtitle && a.progress == b.progress
                && a.ends == b.ends && a.finished == b.finished && a.symbol == b.symbol
        }

        /// 0…1 for the ring (time elapsed toward `ends`, or `progress`).
        func fraction(at now: Date) -> Double? {
            if let progress { return min(max(progress, 0), 1) }
            guard let ends else { return nil }
            let total = ends.timeIntervalSince(started)
            return total > 0 ? min(max(now.timeIntervalSince(started) / total, 0), 1) : 1
        }

        /// "4:12", "1 h 5 min", "56%", "Done".
        func valueText(at now: Date) -> String {
            if finished { return "Done" }
            if let ends {
                let left = max(0, ends.timeIntervalSince(now))
                if left >= 3600 { return BatteryFormat.duration(Int(left / 60)) }
                if left >= 600 { return "\(Int((left / 60).rounded(.up))) min" }
                return TimerFormat.clock(left)
            }
            if let progress { return "\(Int((progress * 100).rounded()))%" }
            return ""
        }
    }

    let id = "activities"
    let priority = 47                         // above timer/downloads, below music
    private(set) var items: [Activity] = []
    /// What the start / finish banner talks about.
    private(set) var announced: Activity?

    var isActive: Bool { !items.isEmpty }
    var pageTitle: String? { "Live Activities" }
    var isAvailableAsPage: Bool { !items.isEmpty }
    var compactSideWidth: CGFloat? { 70 }
    var peekDuration: TimeInterval? { 3.5 }

    /// The one shown in the band: the soonest to end, else the newest.
    var lead: Activity? {
        items.filter { !$0.finished }.min { ($0.ends ?? .distantFuture) < ($1.ends ?? .distantFuture) } ?? items.last
    }

    @ObservationIgnored var onActiveChange: (() -> Void)?
    @ObservationIgnored var onPeek: (() -> Void)?
    @ObservationIgnored private var ticker: Timer?
    private static let maxItems = 5

    // MARK: API (link / command / mirrors)

    /// dynamicisland://start|update|end?id=…&title=…&subtitle=…&symbol=…&tint=…&progress=…&ends=…&app=…
    func handle(url: URL) {
        guard let c = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return }
        let verb = (c.host ?? c.path).lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        var q: [String: String] = [:]
        for item in c.queryItems ?? [] { q[item.name.lowercased()] = String((item.value ?? "").prefix(120)) }
        let id = q["id"] ?? q["title"] ?? "activity"
        switch verb {
        case "start", "update":
            upsert(id: id, title: q["title"], subtitle: q["subtitle"], symbol: q["symbol"], tint: q["tint"],
                   progress: q["progress"].flatMap(Double.init), ends: q["ends"].flatMap(Self.parseEnds),
                   app: q["app"], source: .link, announceStart: verb == "start")
        case "end", "finish", "done":
            finish(id: id, subtitle: q["subtitle"])
        case "clear":
            withAnimation(Motion.resize) { items.removeAll() }
            changed()
        default: break
        }
    }

    func upsert(id: String, title: String?, subtitle: String?, symbol: String?, tint: String?,
                progress: Double?, ends: Date?, app: String?, source: Activity.Source, announceStart: Bool) {
        let wasActive = isActive
        if let i = items.firstIndex(where: { $0.id == id }) {
            var a = items[i]
            if let title { a.title = title }
            if let subtitle { a.subtitle = subtitle }
            if let symbol { a.symbol = symbol }
            if let tint { a.tint = Self.color(tint) }
            if let progress { a.progress = progress }
            if let ends { a.ends = ends }
            a.finished = false
            withAnimation(Motion.control) { items[i] = a }
        } else {
            let icon = app.flatMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }
                .map { NSWorkspace.shared.icon(forFile: $0.path) }
            let a = Activity(id: id, title: title ?? "Activity", subtitle: subtitle, symbol: symbol ?? "circle.dotted",
                             tint: Self.color(tint ?? "blue"), progress: progress, ends: ends, appIcon: icon, source: source)
            withAnimation(Motion.resize) {
                items.append(a)
                if items.count > Self.maxItems { items.removeFirst(items.count - Self.maxItems) }
            }
            if announceStart { announce(a) }
        }
        if wasActive != isActive { onActiveChange?() }
        changed()
    }

    func finish(id: String, subtitle: String? = nil) {
        guard let i = items.firstIndex(where: { $0.id == id }), !items[i].finished else { return }
        items[i].finished = true
        if let subtitle { items[i].subtitle = subtitle }
        announce(items[i])
        Haptics.tap()
        // Linger a moment as "Done", then leave.
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(6))
            guard let self else { return }
            withAnimation(Motion.resize) { self.items.removeAll { $0.id == id && $0.finished } }
            self.onActiveChange?()
            self.changed()
        }
    }

    /// iPhone Live Activities mirrored from the menu bar ("Uber, Arriving in 4 min").
    func mirrorPhone(_ list: [(String, String)]) {
        let ids = Set(list.map { "phone:" + $0.0 })
        for a in items where a.source == .iPhone && !ids.contains(a.id) { finish(id: a.id) }
        for (key, desc) in list {
            let parts = desc.components(separatedBy: ", ")
            upsert(id: "phone:" + key, title: parts.first ?? desc, subtitle: parts.dropFirst().joined(separator: " "),
                   symbol: "iphone", tint: "white", progress: nil, ends: nil, app: nil, source: .iPhone,
                   announceStart: !items.contains { $0.id == "phone:" + key })
        }
    }

    private func announce(_ a: Activity) {
        announced = a
        onPeek?()
    }

    /// A 1 s tick only while a countdown runs (auto-finish at zero).
    private func changed() {
        let counting = items.contains { $0.ends != nil && !$0.finished }
        if counting, ticker == nil {
            ticker = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.tick() }
            }
        } else if !counting {
            ticker?.invalidate()
            ticker = nil
        }
    }

    private func tick() {
        let now = Date()
        for a in items where !a.finished && (a.ends.map { $0 <= now } ?? false) {
            finish(id: a.id)
        }
    }

    // MARK: Parsing

    /// "480" (seconds from now), "8m", "1h", or an ISO 8601 date.
    static func parseEnds(_ s: String) -> Date? {
        let t = s.trimmingCharacters(in: .whitespaces).lowercased()
        if let secs = Double(t) { return Date().addingTimeInterval(secs) }
        if t.hasSuffix("m"), let m = Double(t.dropLast()) { return Date().addingTimeInterval(m * 60) }
        if t.hasSuffix("h"), let h = Double(t.dropLast()) { return Date().addingTimeInterval(h * 3600) }
        return ISO8601DateFormatter().date(from: s)
    }

    static func color(_ name: String) -> Color {
        switch name.lowercased() {
        case "green": .green
        case "red": .red
        case "orange": .orange
        case "yellow": .yellow
        case "purple": .purple
        case "pink": .pink
        case "teal", "cyan": .teal
        case "white", "gray", "grey": .white
        case let hex where hex.count == 6 || hex.hasPrefix("#"):
            Self.hex(hex) ?? .blue
        default: .blue
        }
    }

    private static func hex(_ s: String) -> Color? {
        let h = s.replacingOccurrences(of: "#", with: "")
        guard h.count == 6, let v = Int(h, radix: 16) else { return nil }
        return Color(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
    }

    // MARK: Views

    func compactLeading() -> AnyView { AnyView(ActivityLeading(module: self)) }
    func compactTrailing() -> AnyView { AnyView(ActivityTrailing(module: self)) }
    func expanded() -> AnyView { AnyView(ActivitiesCard(module: self)) }
    func peekView() -> AnyView? { announced.map { AnyView(ActivityBanner(activity: $0)) } }
    func minimalView() -> AnyView? {
        AnyView(TimelineView(.periodic(from: .now, by: 1)) { ctx in
            ActivityRing(fraction: self.lead?.fraction(at: ctx.date), tint: self.lead?.tint ?? .blue, symbol: nil)
                .frame(width: 17, height: 17)
        })
    }
}

// MARK: - Views

private struct ActivityRing: View {
    let fraction: Double?
    let tint: Color
    let symbol: String?
    var body: some View {
        ZStack {
            Circle().stroke(tint.opacity(0.22), lineWidth: 2)
            Circle()
                .trim(from: 0, to: fraction ?? 0.3)
                .stroke(tint, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(Motion.slider, value: fraction)
            if let symbol {
                Image(systemName: symbol).font(.system(size: 7, weight: .bold)).foregroundStyle(tint)
            }
        }
    }
}

private struct ActivityLeading: View {
    let module: LiveActivitiesModule
    var body: some View {
        GeometryReader { geo in
            let h = geo.size.height
            let inset = ((h - h * 0.68) / 2).rounded()
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                if let a = module.lead {
                    ActivityRing(fraction: a.fraction(at: ctx.date), tint: a.tint, symbol: a.symbol)
                        .frame(width: h * 0.62, height: h * 0.62)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .padding(.leading, inset + 4)
        }
    }
}

private struct ActivityTrailing: View {
    let module: LiveActivitiesModule
    var body: some View {
        GeometryReader { geo in
            let h = geo.size.height
            let inset = ((h - h * 0.68) / 2).rounded()
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                if let a = module.lead {
                    Text(a.valueText(at: ctx.date))
                        .font(.system(size: (h * 0.42).rounded(), weight: .semibold).monospacedDigit())
                        .foregroundStyle(a.tint)
                        .lineLimit(1)
                        .fixedSize()
                        .contentTransition(.numericText())
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
            .padding(.trailing, inset + 6)
        }
    }
}

/// Start / finish banner.
private struct ActivityBanner: View {
    let activity: LiveActivitiesModule.Activity
    var body: some View {
        RichBanner(title: activity.title, subtitle: activity.finished ? (activity.subtitle ?? "Done") : activity.subtitle) {
            if let icon = activity.appIcon {
                Image(nsImage: icon).resizable()
            } else {
                BannerGlyphTile(symbol: activity.finished ? "checkmark" : activity.symbol, tint: activity.tint)
            }
        } accessory: {
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                Text(activity.valueText(at: ctx.date))
                    .font(IslandType.value)
                    .foregroundStyle(activity.tint)
            }
        }
    }
}

/// All activities: icon, title / subtitle, progress bar, time left.
private struct ActivitiesCard: View {
    let module: LiveActivitiesModule
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            VStack(spacing: 12) {
                ForEach(module.items) { a in
                    HStack(spacing: 10) {
                        Group {
                            if let icon = a.appIcon { Image(nsImage: icon).resizable() }
                            else { BannerGlyphTile(symbol: a.symbol, tint: a.tint) }
                        }
                        .frame(width: 30, height: 30)
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(alignment: .firstTextBaseline) {
                                Text(a.title).font(IslandType.title).foregroundStyle(IslandType.primary).lineLimit(1)
                                Spacer(minLength: 6)
                                Text(a.valueText(at: ctx.date))
                                    .font(IslandType.value)
                                    .foregroundStyle(a.finished ? IslandType.secondary : a.tint)
                                    .contentTransition(.numericText())
                            }
                            if let s = a.subtitle {
                                Text(s).font(IslandType.footnote).foregroundStyle(IslandType.secondary).lineLimit(1)
                            }
                            if let f = a.fraction(at: ctx.date) {
                                LevelBar(value: CGFloat(f), tint: a.tint)
                            }
                        }
                    }
                    .opacity(a.finished ? 0.6 : 1)
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
            .padding(.vertical, 4)
        }
    }
}
