import AppKit
import EventKit
import Observation

/// Today's timed events from EventKit, normalized for the island.
/// Updates on calendar changes (EKEventStoreChanged) and on a 30 s tick for
/// countdowns. Read-only: never writes to the user's calendars.
@MainActor
@Observable
final class CalendarMonitor {
    struct Meeting: Identifiable, Equatable {
        let id: String
        let title: String
        let start: Date
        let end: Date
        let calendarColor: NSColor
        let calendarName: String
        let location: String?
        let joinURL: URL?
        let service: MeetingService?

        func isOngoing(at now: Date) -> Bool { start <= now && now < end }
        func minutesUntilStart(from now: Date) -> Int { Int(ceil(start.timeIntervalSince(now) / 60)) }

        static func == (a: Meeting, b: Meeting) -> Bool {
            a.id == b.id && a.title == b.title && a.start == b.start && a.end == b.end && a.joinURL == b.joinURL
        }
    }

    enum Access: Equatable { case unknown, granted, denied }

    private(set) var access: Access = .unknown
    /// Remaining timed events of today (ongoing + upcoming), sorted.
    private(set) var today: [Meeting] = []
    /// Tomorrow's timed events, sorted.
    private(set) var tomorrow: [Meeting] = []
    /// Ticks every 30 s so countdowns re-render.
    private(set) var now = Date()

    /// Called whenever events or the clock tick change.
    @ObservationIgnored var onUpdate: (() -> Void)?

    @ObservationIgnored private let store = EKEventStore()
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var started = false

    var next: Meeting? { today.first { $0.end > now } }

    func start() {
        guard !started else { return }
        started = true
        Task { await requestAccess() }
        NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reload() }
        }
        // New day, new time zone, clock set, or back from sleep: reload.
        for name in [Notification.Name.NSCalendarDayChanged, .NSSystemTimeZoneDidChange, .NSSystemClockDidChange] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.reload() }
            }
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reload() }
        }
        // Align ticks to the half-minute so "in 5 min" flips on time.
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.now = Date()
                if Calendar.current.startOfDay(for: self.now) != self.loadedDay { self.reload() }
                self.onUpdate?()
            }
        }
    }

    func requestAccess() async {
        do {
            let ok = try await store.requestFullAccessToEvents()
            access = ok ? .granted : .denied
        } catch {
            access = .denied
        }
        reload()
    }

    /// Tests only: replace today's list with one fake meeting (calendar untouched).
    func debugInject(_ m: Meeting) {
        today = [m] + today.filter { $0.start > m.start }
        now = Date()
        onUpdate?()
    }

    func openPrivacySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Day the lists were loaded for (reload when it changes).
    private var loadedDay = Date.distantPast

    func reload() {
        now = Date()
        loadedDay = Calendar.current.startOfDay(for: now)
        // Access granted later in System Settings is picked up here.
        if access != .granted, EKEventStore.authorizationStatus(for: .event) == .fullAccess { access = .granted }
        guard access == .granted else {
            today = []
            tomorrow = []
            onUpdate?()
            return
        }
        let cal = Calendar.current
        let endOfDay = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: now)) ?? now.addingTimeInterval(86_400)
        let predicate = store.predicateForEvents(withStart: now.addingTimeInterval(-6 * 3600), end: endOfDay, calendars: nil)
        let list = store.events(matching: predicate)
            .filter { !$0.isAllDay && $0.endDate > now && $0.status != .canceled && !Self.declined($0) }
            .sorted { $0.startDate < $1.startDate }
            .map(Self.meeting)
        if list != today { today = list }
        let endOfTomorrow = cal.date(byAdding: .day, value: 1, to: endOfDay) ?? endOfDay.addingTimeInterval(86_400)
        let next = store.events(matching: store.predicateForEvents(withStart: endOfDay, end: endOfTomorrow, calendars: nil))
            .filter { !$0.isAllDay && $0.status != .canceled && !Self.declined($0) && $0.startDate >= endOfDay }
            .sorted { $0.startDate < $1.startDate }
            .map(Self.meeting)
        if next != tomorrow { tomorrow = next }
        onUpdate?()
    }

    // MARK: Mapping

    private static func declined(_ e: EKEvent) -> Bool {
        e.attendees?.first(where: { $0.isCurrentUser })?.participantStatus == .declined
    }

    private static func meeting(_ e: EKEvent) -> Meeting {
        let (url, service) = MeetingLinkDetector.find(in: e)
        return Meeting(
            id: e.calendarItemIdentifier + "\(e.startDate.timeIntervalSince1970)",
            title: (e.title?.isEmpty == false ? e.title! : "Untitled"),
            start: e.startDate,
            end: e.endDate,
            calendarColor: e.calendar?.color ?? .systemBlue,
            calendarName: e.calendar?.title ?? "",
            location: Self.cleanLocation(e.location, joinURL: url),
            joinURL: url,
            service: service)
    }

    /// Hide locations that are just the meeting link.
    private static func cleanLocation(_ loc: String?, joinURL: URL?) -> String? {
        guard let loc = loc?.trimmingCharacters(in: .whitespacesAndNewlines), !loc.isEmpty else { return nil }
        if loc.hasPrefix("http") { return nil }
        if let joinURL, loc.contains(joinURL.host ?? "\u{0}") { return nil }
        return loc
    }
}

// MARK: - Meeting links

enum MeetingService: String {
    case zoom = "Zoom", meet = "Google Meet", teams = "Teams", webex = "Webex", facetime = "FaceTime", other = "Video call"

    /// Short label for buttons ("Join Meet", "Join Zoom").
    var shortName: String {
        switch self {
        case .meet: "Meet"
        case .other: ""
        default: rawValue
        }
    }

    var symbol: String {
        switch self {
        case .facetime: "video.fill"
        default: "video.fill"
        }
    }
}

enum MeetingLinkDetector {
    private static let patterns: [(String, MeetingService)] = [
        (#"https?://[\w.-]*zoom\.us/(j|my|w)/[^\s<>"']+"#, .zoom),
        (#"https?://meet\.google\.com/[a-z]{3}-[a-z]{4}-[a-z]{3}[^\s<>"']*"#, .meet),
        (#"https?://teams\.(microsoft|live)\.com/(l/meetup-join|meet)/[^\s<>"']+"#, .teams),
        (#"https?://[\w.-]*webex\.com/[^\s<>"']+"#, .webex),
        (#"https?://facetime\.apple\.com/join[^\s<>"']+"#, .facetime),
    ]

    /// Looks in the event URL, location and notes (in that order).
    static func find(in e: EKEvent) -> (URL?, MeetingService?) {
        let haystacks = [e.url?.absoluteString, e.location, e.notes].compactMap { $0 }
        for text in haystacks {
            for (pattern, service) in patterns {
                if let r = text.range(of: pattern, options: [.regularExpression, .caseInsensitive]),
                   let url = URL(string: String(text[r]).trimmingCharacters(in: CharacterSet(charactersIn: ".,;)>"))) {
                    return (url, service)
                }
            }
        }
        if let u = e.url, u.scheme?.hasPrefix("http") == true { return (u, .other) }
        return (nil, nil)
    }
}
