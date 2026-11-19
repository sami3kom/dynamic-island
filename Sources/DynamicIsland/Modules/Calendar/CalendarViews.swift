import SwiftUI

// One fact per line, no separators. The calendar's own color identifies the
// meeting (like Calendar.app); green means "now", the Join button is the
// only filled control.

// MARK: - Formatting

enum CalendarFormat {
    /// "In 8 min", "In 1 h 5 min", "Now", "Started 3 min ago"
    static func countdown(_ m: CalendarMonitor.Meeting, now: Date) -> String {
        let mins = m.minutesUntilStart(from: now)
        if mins > 0 {
            let h = mins / 60, r = mins % 60
            if h == 0 { return "In \(mins) min" }
            return r == 0 ? "In \(h) h" : "In \(h) h \(r) min"
        }
        let ago = Int(now.timeIntervalSince(m.start) / 60)
        return ago < 1 ? "Now" : "Started \(ago) min ago"
    }

    /// Compact trailing: "8 min", "1 h", "Now"
    static func short(_ m: CalendarMonitor.Meeting, now: Date) -> String {
        let mins = m.minutesUntilStart(from: now)
        if mins <= 0 { return "Now" }
        return mins < 60 ? "\(mins) min" : "\(mins / 60) h"
    }

    static func time(_ d: Date) -> String { d.formatted(date: .omitted, time: .shortened) }

    /// "14:00 to 15:00"
    static func range(_ m: CalendarMonitor.Meeting) -> String { "\(time(m.start)) to \(time(m.end))" }
}

// MARK: - Compact

struct CalendarCompactLeading: View {
    let module: CalendarModule
    var body: some View {
        GeometryReader { geo in
            let h = geo.size.height
            let inset = ((h - h * 0.68) / 2).rounded()
            if let m = module.current {
                HStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(Color(nsColor: m.calendarColor))
                        .frame(width: 3, height: h * 0.5)
                    Text(m.title)
                        .font(.system(size: h * 0.4, weight: .semibold))
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .padding(.leading, inset + 4)
            }
        }
    }
}

struct CalendarCompactTrailing: View {
    let module: CalendarModule
    var body: some View {
        GeometryReader { geo in
            let h = geo.size.height
            let inset = ((h - h * 0.68) / 2).rounded()
            if let m = module.current {
              TimelineView(.periodic(from: .now, by: 5)) { ctx in
                let now = ctx.date
                let started = m.start <= now
                HStack(spacing: 5) {
                    if m.joinURL != nil {
                        Image(systemName: "video.fill")
                            .font(.system(size: h * 0.34, weight: .semibold))
                            .foregroundStyle(IslandType.secondary)
                    }
                    Text(CalendarFormat.short(m, now: now))
                        .font(.system(size: h * 0.4, weight: .semibold).monospacedDigit())
                        .foregroundStyle(started ? .green : .white)
                        .contentTransition(.numericText())
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
                .padding(.trailing, inset + 6)
                .animation(.snappy, value: CalendarFormat.short(m, now: now))
              }
            }
        }
    }
}

// MARK: - Minimal (bubble while music has the band)

/// Minutes left inside a ring that drains in the calendar's color; green dot
/// once it has started.
struct CalendarMinimal: View {
    let module: CalendarModule
    private var lead: Double { Double(AppSettings.shared.calendarLeadMinutes) }

    var body: some View {
        if let m = module.current {
            TimelineView(.periodic(from: .now, by: 5)) { ctx in
                let mins = m.minutesUntilStart(from: ctx.date)
                let color = Color(nsColor: m.calendarColor)
                ZStack {
                    Circle().stroke(.white.opacity(0.14), lineWidth: 2)
                    Circle()
                        .trim(from: 0, to: mins > 0 ? min(1, CGFloat(Double(mins) / lead)) : 1)
                        .stroke(mins > 0 ? color : .green, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    if mins > 0 {
                        Text("\(min(mins, 99))")
                            .font(.system(size: 8.5, weight: .bold).monospacedDigit())
                            .contentTransition(.numericText())
                    } else {
                        Circle().fill(.green).frame(width: 5, height: 5)
                    }
                }
                .frame(width: 17, height: 17)
                .animation(.snappy, value: mins)
            }
        }
    }
}

// MARK: - Peek

struct CalendarPeek: View {
    let module: CalendarModule
    var body: some View {
        if let m = module.current {
            let now = Date()
            HStack(spacing: 10) {
                DateTile(date: m.start, color: Color(nsColor: m.calendarColor))
                VStack(alignment: .leading, spacing: 1) {
                    Text(m.title)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                    Text(subtitle(m, now: now))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(module.announcement == .starting ? .green : .white.opacity(0.58))
                        .lineLimit(1)
                }
                Spacer(minLength: 6)
                if m.joinURL != nil {
                    JoinButton(service: m.service, compact: true) { module.join(m) }
                }
            }
            .padding(.horizontal, 2)
        }
    }

    private func subtitle(_ m: CalendarMonitor.Meeting, now: Date) -> String {
        switch module.announcement {
        case .starting: return "Starting now"
        case .oneMinute: return "In 1 min"
        case .soon: return CalendarFormat.countdown(m, now: now)
        }
    }
}

/// Mini calendar tile: color band + day number.
private struct DateTile: View {
    let date: Date
    let color: Color
    var body: some View {
        VStack(spacing: 0) {
            Rectangle().fill(color).frame(height: 8)
            Text(date.formatted(.dateTime.day()))
                .font(.system(size: 14, weight: .semibold).monospacedDigit())
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(.white.opacity(0.12))
        }
        .frame(width: 32, height: 32)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

struct JoinButton: View {
    let service: MeetingService?
    var compact = false
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: "video.fill").font(.system(size: compact ? 10 : 11, weight: .bold))
                Text(compact ? "Join" : "Join \(service?.shortName ?? "")".trimmingCharacters(in: .whitespaces))
                    .font(.system(size: compact ? 11.5 : 12.5, weight: .semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, compact ? 10 : 14)
            .padding(.vertical, compact ? 5 : 7)
            .background(Capsule().fill(Color.green.opacity(hover ? 1 : 0.85)))
            .contentShape(Capsule())
            .fixedSize()
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(service.map { "Join on \($0.rawValue)" } ?? "Join")
    }
}

// MARK: - Expanded agenda card

/// Today and Tomorrow side by side, like the iPhone's calendar widget:
///   TODAY          TOMORROW
///   19             20
///   ▌Standup       ▌Design Review
///   ▌3:00 PM Join  ▌10:00 AM
/// The calendar's color marks each event; the next one gets the Join button.
struct CalendarExpanded: View {
    let module: CalendarModule

    var body: some View {
        TimelineView(.periodic(from: .now, by: 5)) { ctx in
            card(now: ctx.date)
        }
    }

    @ViewBuilder
    private func card(now: Date) -> some View {
        let mon = module.monitor
        Group {
            switch mon.access {
            case .denied:
                AccessPrompt(text: "Calendar access is off", button: "Open Settings") { mon.openPrivacySettings() }
            case .unknown:
                AccessPrompt(text: "See your next meeting here", button: "Allow Access") { Task { await mon.requestAccess() } }
            case .granted:
                let tomorrowDate = Calendar.current.date(byAdding: .day, value: 1, to: now) ?? now
                HStack(alignment: .top, spacing: 14) {
                    DayColumn(label: "Today", date: now, accent: .red,
                              events: mon.today.filter { $0.end > now }, now: now,
                              highlightID: (module.current ?? mon.next)?.id,
                              onJoin: { module.join($0) })
                    DayColumn(label: "Tomorrow", date: tomorrowDate, accent: .white.opacity(0.5),
                              events: mon.tomorrow, now: now, highlightID: nil,
                              onJoin: { module.join($0) })
                }
            }
        }
        .padding(.top, 2)
        .padding(.bottom, 4)
        .contentShape(Rectangle())
        .onTapGesture(perform: module.openCalendarApp)
        .help("Open Calendar")
    }
}

private struct DayColumn: View {
    let label: String
    let date: Date
    let accent: Color
    let events: [CalendarMonitor.Meeting]
    let now: Date
    let highlightID: String?
    let onJoin: (CalendarMonitor.Meeting) -> Void
    private let maxShown = 3

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 0) {
                Text(label.uppercased())
                    .font(.system(size: 10, weight: .bold))
                    .tracking(0.6)
                    .foregroundStyle(accent)
                Text(date.formatted(.dateTime.day()))
                    .font(.system(size: 24, weight: .regular).monospacedDigit())
                    .foregroundStyle(.white)
            }
            if events.isEmpty {
                Text("No events")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(IslandType.tertiary)
            } else {
                ForEach(events.prefix(maxShown)) { m in
                    EventRow(meeting: m, now: now, isNext: m.id == highlightID) { onJoin(m) }
                }
                if events.count > maxShown {
                    Text("\(events.count - maxShown) more")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(IslandType.tertiary)
                        .padding(.leading, 9)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }
}

private struct EventRow: View {
    let meeting: CalendarMonitor.Meeting
    let now: Date
    let isNext: Bool
    let onJoin: () -> Void

    var body: some View {
        let color = Color(nsColor: meeting.calendarColor)
        let started = meeting.start <= now
        HStack(alignment: .top, spacing: 6) {
            Capsule().fill(color).frame(width: 3)
            VStack(alignment: .leading, spacing: 1) {
                Text(meeting.title)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                HStack(spacing: 6) {
                    Text(isNext ? CalendarFormat.countdown(meeting, now: now) : CalendarFormat.time(meeting.start))
                        .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                        .foregroundStyle(isNext && started ? .green : .white.opacity(0.55))
                        .lineLimit(1)
                    if isNext, meeting.joinURL != nil {
                        Button(action: onJoin) {
                            Text("Join")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(.black)
                                .padding(.horizontal, 7).padding(.vertical, 1.5)
                                .background(Capsule().fill(.green))
                        }
                        .buttonStyle(.plain)
                        .help("Join \(meeting.service?.shortName ?? "the call")")
                    }
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// Same quiet prompt style as Mirror's.
private struct AccessPrompt: View {
    let text: String
    let button: String
    let action: () -> Void
    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "calendar")
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(IslandType.secondary)
            Text(text)
                .font(IslandType.body)
                .foregroundStyle(IslandType.secondary)
            Button(button, action: action)
                .buttonStyle(.plain)
                .font(.system(size: 11.5, weight: .semibold))
                .padding(.horizontal, 12).padding(.vertical, 5)
                .background(Capsule().fill(IslandType.fillHover))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
    }
}
