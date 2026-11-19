import AppKit
import Observation
import SwiftUI

/// Module 4: Calendar.
///  • Countdown in the compact island from `lead` minutes before a meeting
///    until 10 min after it starts — but only when nothing more important is
///    showing (music wins; priority below Now Playing).
///  • Peeks at the lead time, 1 minute before, and at start — these jump in
///    front of music for a moment (priority bumps while announcing).
///  • Expanded: agenda card with Join button and the rest of today.
@MainActor
@Observable
final class CalendarModule: IslandModule {
    enum Announcement: Equatable { case soon, oneMinute, starting }

    let id = "calendar"
    let monitor = CalendarMonitor()

    private(set) var announcement: Announcement = .soon
    private(set) var announcing: CalendarMonitor.Meeting?

    @ObservationIgnored var onActiveChange: (() -> Void)?
    @ObservationIgnored var onPeek: (() -> Void)?
    @ObservationIgnored weak var controller: IslandController?
    @ObservationIgnored private var announced = Set<String>()
    @ObservationIgnored private var fireTimer: Timer?
    @ObservationIgnored private var announceEndTask: Task<Void, Never>?
    @ObservationIgnored private var lastActive = false

    private var settings: AppSettings { AppSettings.shared }

    /// Below Now Playing (50) normally; above it while announcing.
    var priority: Int { announcing != nil ? 95 : 40 }

    /// The meeting the island is about: next one, if inside the window.
    var current: CalendarMonitor.Meeting? {
        if let a = announcing { return a }
        guard settings.calendarEnabled, let m = monitor.next else { return nil }
        let now = monitor.now
        let windowStart = m.start.addingTimeInterval(-Double(settings.calendarLeadMinutes) * 60)
        let windowEnd = m.start.addingTimeInterval(10 * 60)
        return (windowStart...windowEnd).contains(now) ? m : nil
    }

    var isActive: Bool { current != nil }
    var switcherSymbol: String? { "calendar" }
    var isAvailableInSwitcher: Bool { settings.calendarEnabled }

    var compactSideWidth: CGFloat? { 84 }

    func start() {
        monitor.onUpdate = { [weak self] in self?.tick() }
        monitor.start()
    }

    // MARK: Timing

    private func tick() {
        if isActive != lastActive {
            lastActive = isActive
            onActiveChange?()
        }
        scheduleNextAnnouncement()
    }

    /// One precise timer for the next announcement (lead / 1 min / start).
    private func scheduleNextAnnouncement() {
        fireTimer?.invalidate()
        guard settings.calendarEnabled, monitor.access == .granted else { return }
        let now = Date()
        var best: (Date, CalendarMonitor.Meeting, Announcement)?
        for m in monitor.today.prefix(5) {
            let marks: [(Date, Announcement)] = [
                (m.start.addingTimeInterval(-Double(settings.calendarLeadMinutes) * 60), .soon),
                (m.start.addingTimeInterval(-60), .oneMinute),
                (m.start, .starting),
            ]
            for (date, kind) in marks where date > now.addingTimeInterval(-20) && !announced.contains(key(m, kind)) {
                if kind == .starting, !settings.calendarPeekAtStart { continue }
                if best == nil || date < best!.0 { best = (date, m, kind) }
            }
        }
        guard let (date, meeting, kind) = best else { return }
        fireTimer = Timer.scheduledTimer(withTimeInterval: max(0.1, date.timeIntervalSince(now)), repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.announce(meeting, kind) }
        }
    }

    private func key(_ m: CalendarMonitor.Meeting, _ k: Announcement) -> String { "\(m.id)|\(k)" }

    private func announce(_ m: CalendarMonitor.Meeting, _ kind: Announcement) {
        announced.insert(key(m, kind))
        // Skip the "soon" peek when the 1-minute one is right behind it.
        if kind == .soon, m.start.timeIntervalSinceNow < 90 { scheduleNextAnnouncement(); return }
        withAnimation(.snappy) {
            announcement = kind
            announcing = m
        }
        onActiveChange?()      // priority jumped → registry puts us in front
        onPeek?()
        announceEndTask?.cancel()
        announceEndTask = Task { [weak self] in
            guard let self else { return }
            try? await Task.sleep(for: .seconds(max(self.settings.peekDuration + 1.5, 4.5) - 0.05))
            guard !Task.isCancelled else { return }
            if let c = self.controller, c.state == .expanded, c.activeModule?.id == self.id {
                // User is reading the card: keep priority until they leave.
                while let c = self.controller, c.state == .expanded, c.activeModule?.id == self.id, !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(0.8))
                }
            }
            self.announcing = nil
            self.onActiveChange?()   // drop back below music
            self.scheduleNextAnnouncement()
        }
        scheduleNextAnnouncement()
    }

    // MARK: Actions

    func join(_ m: CalendarMonitor.Meeting) {
        guard let url = m.joinURL else { return }
        NSWorkspace.shared.open(url)
    }

    func openCalendarApp() {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.iCal") {
            NSWorkspace.shared.openApplication(at: url, configuration: .init())
        }
    }

    // MARK: Dev hooks

    /// Preview with a fake meeting (never written to any calendar).
    func debugAnnounce(_ kind: String) {
        let start = Date().addingTimeInterval(kind == "starting" ? 0 : kind == "oneMinute" ? 60 : 8 * 60)
        let fake = CalendarMonitor.Meeting(
            id: "debug-\(UUID().uuidString)", title: "Design Review",
            start: start, end: start.addingTimeInterval(45 * 60),
            calendarColor: .systemPurple, calendarName: "Work", location: "Room 4B",
            joinURL: URL(string: "https://zoom.us/j/123456789"), service: .zoom)
        announce(fake, kind == "starting" ? .starting : kind == "oneMinute" ? .oneMinute : .soon)
    }

    /// Real-path test: a fake meeting starting in `seconds`; the scheduler
    /// must fire the 1-minute and start peeks by itself.
    func debugInject(startingIn seconds: TimeInterval) {
        let start = Date().addingTimeInterval(seconds)
        monitor.debugInject(CalendarMonitor.Meeting(
            id: "inject-\(UUID().uuidString)", title: "Standup", start: start, end: start.addingTimeInterval(15 * 60),
            calendarColor: .systemOrange, calendarName: "Work", location: nil,
            joinURL: URL(string: "https://meet.google.com/abc-defg-hij"), service: .meet))
    }

    // MARK: Views

    func compactLeading() -> AnyView { AnyView(CalendarCompactLeading(module: self)) }
    func compactTrailing() -> AnyView { AnyView(CalendarCompactTrailing(module: self)) }
    func expanded() -> AnyView { AnyView(CalendarExpanded(module: self)) }
    func peekView() -> AnyView? { AnyView(CalendarPeek(module: self)) }
}
