import SwiftUI

enum ClaudeTint {
    static let working = Color(red: 0.85, green: 0.47, blue: 0.34)     // Claude's coral
    static let needsYou = Color(red: 0.99, green: 0.82, blue: 0.20)
    static let done = Color(red: 0.42, green: 0.80, blue: 0.37)
    static let idle = Color(red: 0.45, green: 0.62, blue: 0.95)
    static let forgotten = Color.white.opacity(0.35)

    static func of(_ chat: ClaudeChat, now: Date = Date()) -> Color {
        switch chat.status {
        case .busy: return working
        case .waiting: return needsYou
        case .idle:
            let idleFor = now.timeIntervalSince(chat.since)
            if idleFor < 15 * 60 { return done }
            return idleFor < 2 * 3600 ? idle : forgotten
        }
    }

    /// Green → yellow → orange → red as a limit or the context fills.
    static func level(_ pct: Double, stops: (Double, Double, Double) = (50, 75, 90)) -> Color {
        if pct >= stops.2 { return Color(red: 0.94, green: 0.31, blue: 0.31) }
        if pct >= stops.1 { return Color(red: 0.97, green: 0.55, blue: 0.24) }
        if pct >= stops.0 { return needsYou }
        return done
    }
}

enum ClaudeFormat {
    /// Working time: "42s", "3:07", "1:02:05".
    static func clock(_ t: TimeInterval) -> String {
        let s = max(0, Int(t)), h = s / 3600, m = (s % 3600) / 60, sec = s % 60
        if h > 0 { return String(format: "%d:%02d:%02d", h, m, sec) }
        return m > 0 ? String(format: "%d:%02d", m, sec) : "\(sec)s"
    }
    /// Idle time, coarse: "now", "4m", "2h", "3d".
    static func ago(_ t: TimeInterval) -> String {
        let s = max(0, Int(t))
        if s < 60 { return "now" }
        if s < 3600 { return "\(s / 60)m" }
        if s < 86400 { return "\(s / 3600)h" }
        return "\(s / 86400)d"
    }
    /// Until a limit resets: "2h 10m", "35m", "3d 4h".
    static func until(_ date: Date?, now: Date = Date()) -> String? {
        guard let date else { return nil }
        let s = max(0, Int(date.timeIntervalSince(now)))
        let d = s / 86400, h = (s % 86400) / 3600, m = (s % 3600) / 60
        if d > 0 { return "\(d)d \(h)h" }
        if h > 0 { return "\(h)h \(m)m" }
        return "\(m)m"
    }
}

// MARK: - The Claude star

/// Claude's starburst: rays of two lengths around a centre.
struct ClaudeStarShape: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let c = CGPoint(x: rect.midX, y: rect.midY)
        let r = min(rect.width, rect.height) / 2
        let rays = 12
        for i in 0..<rays {
            let a = Double(i) / Double(rays) * 2 * .pi - .pi / 2
            let outer = r * (i.isMultiple(of: 2) ? 1 : 0.72)
            p.move(to: CGPoint(x: c.x + cos(a) * r * 0.16, y: c.y + sin(a) * r * 0.16))
            p.addLine(to: CGPoint(x: c.x + cos(a) * outer, y: c.y + sin(a) * outer))
        }
        return p
    }
}

/// The star, turning slowly while Claude works. Redraws only while it turns.
struct ClaudeStar: View {
    let tint: Color
    var spinning = false
    var size: CGFloat = 16

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !spinning)) { ctx in
            let angle = spinning ? ctx.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 4) / 4 * 360 : 0
            ClaudeStarShape()
                .stroke(tint, style: StrokeStyle(lineWidth: max(1.4, size * 0.13), lineCap: .round))
                .frame(width: size, height: size)
                .rotationEffect(.degrees(angle))
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

// MARK: - Band

struct ClaudeCompactLeading: View {
    let module: ClaudeCodeModule
    var body: some View {
        GeometryReader { geo in
            let h = geo.size.height
            let inset = ((h - h * 0.68) / 2).rounded()
            let lead = module.lead
            ClaudeStar(tint: lead.map { ClaudeTint.of($0) } ?? ClaudeTint.working,
                       spinning: lead?.status == .busy, size: h * 0.56)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .padding(.leading, inset + 4)
        }
    }
}

struct ClaudeCompactTrailing: View {
    let module: ClaudeCodeModule
    var body: some View {
        GeometryReader { geo in
            let h = geo.size.height
            let inset = ((h - h * 0.68) / 2).rounded()
            Group {
                if module.waiting != nil {
                    Image(systemName: "exclamationmark.bubble.fill")
                        .font(.system(size: h * 0.44, weight: .semibold))
                        .foregroundStyle(ClaudeTint.needsYou)
                        .symbolEffect(.pulse, options: .repeating)
                } else if let lead = module.lead {
                    TimelineView(.periodic(from: .now, by: 1)) { ctx in
                        HStack(spacing: 4) {
                            if module.working.count > 1 {
                                Text("\(module.working.count)")
                                    .font(.system(size: h * 0.32, weight: .bold).monospacedDigit())
                                    .foregroundStyle(.black)
                                    .padding(.horizontal, 4)
                                    .background(Capsule().fill(ClaudeTint.working))
                            }
                            Text(ClaudeFormat.clock(ctx.date.timeIntervalSince(lead.since)))
                                .font(.system(size: h * 0.42, weight: .semibold).monospacedDigit())
                                .foregroundStyle(ClaudeTint.working)
                        }
                        .lineLimit(1)
                        .fixedSize()
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
            .padding(.trailing, inset + 6)
        }
    }
}

/// Bubble beside the island while music has the band.
struct ClaudeMinimal: View {
    let module: ClaudeCodeModule
    var body: some View {
        let lead = module.lead
        ClaudeStar(tint: lead.map { ClaudeTint.of($0) } ?? ClaudeTint.working,
                   spinning: lead?.status == .busy, size: 15)
    }
}

// MARK: - Banner

struct ClaudePeek: View {
    let announcement: ClaudeCodeModule.Announcement
    var body: some View {
        let needsYou = announcement.kind == .needsYou
        RichBanner(title: announcement.title, subtitle: announcement.detail) {
            ZStack {
                Circle().fill((needsYou ? ClaudeTint.needsYou : ClaudeTint.done).opacity(0.18))
                ClaudeStar(tint: needsYou ? ClaudeTint.needsYou : ClaudeTint.done, size: 17)
            }
        } accessory: {
            Image(systemName: needsYou ? "exclamationmark.bubble.fill" : "checkmark.circle.fill")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(needsYou ? ClaudeTint.needsYou : ClaudeTint.done)
        }
    }
}

// MARK: - Card

struct ClaudeExpanded: View {
    let module: ClaudeCodeModule
    private let maxRows = 4

    var body: some View {
        VStack(spacing: 8) {
            if let limits = module.limits {
                HStack(spacing: 8) {
                    LimitPill(name: "Session", used: limits.session, resets: limits.sessionResets)
                    LimitPill(name: "Week", used: limits.week, resets: limits.weekResets)
                }
            }
            if module.chats.isEmpty {
                Text("No Claude Code chat is open")
                    .font(IslandType.footnote)
                    .foregroundStyle(IslandType.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
            } else {
                VStack(spacing: 4) {
                    ForEach(module.chats.prefix(maxRows)) { chat in
                        ChatRow(chat: chat) { module.open(chat) }
                    }
                }
                if module.chats.count > maxRows {
                    Text("+\(module.chats.count - maxRows) more")
                        .font(IslandType.caption)
                        .foregroundStyle(IslandType.tertiary)
                }
            }
        }
        .padding(.vertical, 4)
        .onAppear { module.refresh() }
    }
}

private struct LimitPill: View {
    let name: String
    let used: Double?
    let resets: Date?

    var body: some View {
        HStack(spacing: 7) {
            ZStack {
                Circle().stroke(IslandType.track, lineWidth: 2.5)
                if let used {
                    Circle()
                        .trim(from: 0, to: min(1, used / 100))
                        .stroke(ClaudeTint.level(used), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
            }
            .frame(width: 16, height: 16)
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 4) {
                    Text(name).font(.system(size: 11, weight: .semibold)).foregroundStyle(IslandType.primary)
                    Text(used.map { "\(Int($0.rounded()))%" } ?? "–")
                        .font(IslandType.value)
                        .foregroundStyle(used.map { ClaudeTint.level($0) } ?? IslandType.tertiary)
                }
                if let left = ClaudeFormat.until(resets) {
                    Text("Resets in \(left)")
                        .font(IslandType.caption)
                        .foregroundStyle(IslandType.tertiary)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(IslandType.fill))
        .accessibilityElement(children: .combine)
    }
}

private struct ChatRow: View {
    let chat: ClaudeChat
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            TimelineView(.periodic(from: .now, by: chat.status == .idle ? 30 : 1)) { ctx in
                let tint = ClaudeTint.of(chat, now: ctx.date)
                HStack(spacing: 10) {
                    ClaudeStar(tint: tint, spinning: chat.status == .busy, size: 16)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(chat.title)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(chat.status == .idle && tint == ClaudeTint.forgotten
                                             ? IslandType.secondary : IslandType.primary)
                            .lineLimit(1)
                        Text(line)
                            .font(IslandType.footnote)
                            .foregroundStyle(chat.status == .waiting ? ClaudeTint.needsYou : IslandType.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 6)
                    VStack(alignment: .trailing, spacing: 1) {
                        Text(chat.status == .idle ? ClaudeFormat.ago(ctx.date.timeIntervalSince(chat.since))
                                                  : ClaudeFormat.clock(ctx.date.timeIntervalSince(chat.since)))
                            .font(IslandType.value)
                            .foregroundStyle(chat.status == .busy ? ClaudeTint.working : IslandType.tertiary)
                        if let f = chat.contextFraction {
                            Text("\(Int((f * 100).rounded()))% context")
                                .font(IslandType.caption)
                                .foregroundStyle(ClaudeTint.level(f * 100, stops: (40, 60, 80)))
                        }
                    }
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(chat.status == .waiting ? ClaudeTint.needsYou.opacity(hover ? 0.18 : 0.12)
                                                  : (hover ? IslandType.fillHover : IslandType.fill))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hover = h } }
        .help("Open this chat's terminal")
        .accessibilityLabel("\(chat.title), \(chat.activity)")
        .accessibilityHint("Brings its terminal to the front")
    }

    private var line: String {
        let detail = chat.status == .busy ? chat.detail : ""
        return detail.isEmpty ? "\(chat.activity) · \(chat.project)" : "\(chat.activity) · \(detail)"
    }
}
