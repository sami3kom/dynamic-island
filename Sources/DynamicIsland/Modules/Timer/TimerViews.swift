import SwiftUI

private let timerTint = Color.orange

// MARK: - Band

struct TimerCompactLeading: View {
    let timer: TimerModule
    var body: some View {
        GeometryReader { geo in
            let h = geo.size.height
            let inset = ((h - h * 0.68) / 2).rounded()
            TimelineView(.periodic(from: .now, by: 0.25)) { ctx in
                TimerRing(progress: timer.progress(at: ctx.date), tint: timerTint,
                          symbol: timer.mode == .stopwatch ? "stopwatch.fill" : "timer")
                    .frame(width: h * 0.62, height: h * 0.62)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .padding(.leading, inset + 4)
        }
    }
}

struct TimerCompactTrailing: View {
    let timer: TimerModule
    var body: some View {
        GeometryReader { geo in
            let h = geo.size.height
            let inset = ((h - h * 0.68) / 2).rounded()
            TimelineView(.periodic(from: .now, by: timer.mode == .stopwatch ? 0.1 : 0.5)) { ctx in
                Text(timer.mode == .stopwatch ? TimerFormat.stopwatch(timer.elapsed(at: ctx.date))
                                              : TimerFormat.clock(timer.remaining(at: ctx.date)))
                    .font(.system(size: h * 0.42, weight: .semibold).monospacedDigit())
                    .foregroundStyle(timer.isRunning ? timerTint : timerTint.opacity(0.5))
                    .lineLimit(1)
                    .fixedSize()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
            .padding(.trailing, inset + 6)
        }
    }
}

/// Bubble while music has the band.
struct TimerMinimal: View {
    let timer: TimerModule
    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { ctx in
            TimerRing(progress: timer.progress(at: ctx.date), tint: timerTint, symbol: nil)
                .frame(width: 17, height: 17)
        }
    }
}

private struct TimerRing: View {
    let progress: Double
    let tint: Color
    let symbol: String?
    var body: some View {
        ZStack {
            Circle().stroke(tint.opacity(0.22), lineWidth: 2)
            Circle()
                .trim(from: 0, to: 1 - progress)
                .stroke(tint, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.linear(duration: 0.25), value: progress)
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: 7, weight: .bold))
                    .foregroundStyle(tint)
            }
        }
    }
}

// MARK: - Card

struct TimerExpanded: View {
    let timer: TimerModule

    var body: some View {
        Group {
            if timer.mode == .idle {
                idle
            } else {
                running
            }
        }
        .padding(.vertical, 4)
        .animation(.snappy, value: timer.mode)
    }

    /// Presets as large, quiet numbers; the stopwatch at the end.
    private var idle: some View {
        HStack(spacing: 6) {
            ForEach(TimerModule.presets, id: \.self) { m in
                PresetButton(top: "\(m)", bottom: "min") { timer.startTimer(minutes: m) }
            }
            PresetButton(top: nil, bottom: "Stopwatch", symbol: "stopwatch") { timer.startStopwatch() }
        }
    }

    private var running: some View {
        HStack(spacing: 14) {
            TimelineView(.periodic(from: .now, by: timer.mode == .stopwatch ? 0.1 : 0.25)) { ctx in
                HStack(spacing: 14) {
                    TimerRing(progress: timer.progress(at: ctx.date), tint: timerTint, symbol: nil)
                        .frame(width: 34, height: 34)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(timer.mode == .stopwatch ? TimerFormat.stopwatch(timer.elapsed(at: ctx.date))
                                                      : TimerFormat.clock(timer.remaining(at: ctx.date)))
                            .font(.system(size: 30, weight: .light).monospacedDigit())
                            .foregroundStyle(timer.isRunning ? .white : .white.opacity(0.5))
                        Text(timer.mode == .stopwatch ? "Stopwatch" : "\(Int(timer.total / 60)) min timer")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(IslandType.tertiary)
                    }
                }
            }
            Spacer(minLength: 0)
            if timer.mode == .timer {
                RoundAction(symbol: "plus", label: "+1 min", tint: .white) { timer.addMinute() }
            }
            RoundAction(symbol: timer.isRunning ? "pause.fill" : "play.fill", label: nil, tint: timerTint) { timer.toggle() }
            RoundAction(symbol: "xmark", label: nil, tint: .white) { timer.cancel() }
        }
    }
}

private struct PresetButton: View {
    let top: String?
    let bottom: String
    var symbol: String? = nil
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            VStack(spacing: 1) {
                if let top {
                    Text(top).font(.system(size: 20, weight: .medium).monospacedDigit())
                } else if let symbol {
                    Image(systemName: symbol).font(.system(size: 17, weight: .medium)).frame(height: 24)
                }
                Text(bottom).font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(IslandType.tertiary)
                    .lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundStyle(hover ? timerTint : .white.opacity(0.9))
            .frame(maxWidth: .infinity)
            .frame(height: 50)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.white.opacity(hover ? 0.09 : 0.05)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { h in withAnimation(.easeInOut(duration: 0.15)) { hover = h } }
    }
}

private struct RoundAction: View {
    let symbol: String
    let label: String?
    let tint: Color
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            Group {
                if let label {
                    Text(label).font(.system(size: 11, weight: .semibold)).padding(.horizontal, 10)
                } else {
                    Image(systemName: symbol).font(.system(size: 12, weight: .bold)).frame(width: 34)
                }
            }
            .foregroundStyle(tint == .white ? .white.opacity(0.85) : tint)
            .frame(height: 34)
            .background(Capsule().fill(tint.opacity(hover ? 0.24 : 0.14)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label ?? SymbolLabel.for(symbol))
        .onHover { h in withAnimation(.easeInOut(duration: 0.15)) { hover = h } }
    }
}

// MARK: - Done banner

struct TimerDonePeek: View {
    var body: some View {
        RichBanner(title: "Timer", subtitle: "Done") {
            BannerGlyphTile(symbol: "timer", tint: timerTint)
        } accessory: {
            EmptyView()
        }
    }
}
