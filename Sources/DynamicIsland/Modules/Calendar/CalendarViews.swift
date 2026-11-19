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
                            .foregroundStyle(.white.opacity(0.6))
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

struct CalendarExpanded: View {
    let module: CalendarModule

    var body: some View {
        TimelineView(.periodic(from: .now, by: 5)) { ctx in
            card(now: ctx.date)
        }
    }

    private func card(now: Date) -> some View {
        let mon = module.monitor
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("Today")
                    .font(.system(size: 14, weight: .semibold))
                Text(now.formatted(.dateTime.weekday(.wide).day().month(.wide)))
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.5))
                Spacer()
                Button(action: module.openCalendarApp) {
                    Image(systemName: "calendar")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.6))
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(.white.opacity(0.08)))
                }
                .buttonStyle(.plain)
                .help("Open Calendar")
            }

            switch mon.access {
            case .denied:
                AccessPrompt { mon.openPrivacySettings() }
            case .unknown:
                AccessPrompt { Task { await mon.requestAccess() } }
            case .granted:
                if let m = module.current ?? mon.next {
                    NextMeetingBlock(meeting: m, now: now) { module.join(m) }
                    let rest = mon.today.filter { $0.id != m.id && $0.start > now }.prefix(3)
                    if !rest.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(Array(rest)) { r in UpcomingRow(meeting: r) }
                        }
                        .padding(.top, 2)
                    }
                } else {
                    Text("No more events today")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white.opacity(0.55))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 6)
                }
            }
        }
        .padding(.top, 2)
        .padding(.bottom, 2)
    }
}

private struct NextMeetingBlock: View {
    let meeting: CalendarMonitor.Meeting
    let now: Date
    let onJoin: () -> Void

    var body: some View {
        let started = meeting.start <= now
        HStack(alignment: .top, spacing: 10) {
            RoundedRectangle(cornerRadius: 2)
                .fill(Color(nsColor: meeting.calendarColor))
                .frame(width: 4)
            VStack(alignment: .leading, spacing: 3) {
                Text(meeting.title)
                    .font(.system(size: 14, weight: .semibold))
                    .lineLimit(2)
                Text(CalendarFormat.range(meeting))
                    .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.6))
                if let loc = meeting.location {
                    Label(loc, systemImage: "mappin.and.ellipse")
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.5))
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 8) {
                Text(CalendarFormat.countdown(meeting, now: now))
                    .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(started ? .green : .white.opacity(0.85))
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Capsule().fill(started ? Color.green.opacity(0.15) : .white.opacity(0.08)))
                if meeting.joinURL != nil {
                    JoinButton(service: meeting.service, action: onJoin)
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.white.opacity(0.06)))
    }
}

private struct UpcomingRow: View {
    let meeting: CalendarMonitor.Meeting
    var body: some View {
        HStack(spacing: 8) {
            Text(CalendarFormat.time(meeting.start))
                .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                .foregroundStyle(.white.opacity(0.5))
                .frame(width: 46, alignment: .leading)
            Circle().fill(Color(nsColor: meeting.calendarColor)).frame(width: 6, height: 6)
            Text(meeting.title)
                .font(.system(size: 12, weight: .medium))
                .lineLimit(1)
            Spacer(minLength: 4)
            if meeting.joinURL != nil {
                Image(systemName: "video.fill")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.white.opacity(0.4))
            }
        }
    }
}

private struct AccessPrompt: View {
    let action: () -> Void
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "calendar.badge.exclamationmark")
                .font(.system(size: 18))
                .foregroundStyle(.orange)
            Text("Allow Calendar access to see your next meeting here.")
                .font(.system(size: 11.5))
                .foregroundStyle(.white.opacity(0.7))
            Spacer()
            Button("Allow…", action: action)
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.white.opacity(0.06)))
    }
}
