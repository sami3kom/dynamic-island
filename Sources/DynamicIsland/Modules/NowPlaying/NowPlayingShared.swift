import SwiftUI

// Sizes are relative to the slot they live in (which is derived from the
// hardware notch), not fixed boxes.

// MARK: - Shared pieces

struct ArtworkView: View {
    let image: NSImage?
    let size: CGFloat
    let radius: CGFloat

    var body: some View {
        ZStack {
            if let image {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
            } else {
                Color.white.opacity(0.12)
                Image(systemName: "music.note")
                    .font(.system(size: size * 0.45, weight: .semibold))
                    .foregroundStyle(IslandType.secondary)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
}

/// Equalizer bars: animate while playing, settle to dots when paused.
/// Live equalizer bars. Animated by Core Animation (the window server runs
/// the motion), so the app itself does no per-frame work: about zero CPU
/// while music plays, instead of redrawing the view 60 times a second.
struct EqualizerView: View {
    let isPlaying: Bool
    let color: Color
    let barCount: Int
    let height: CGFloat

    var body: some View {
        let barWidth = max(2, height * 0.2)
        let spacing = max(1.5, height * 0.12)
        EqualizerLayerView(isPlaying: isPlaying && !Motion.reduce, color: NSColor(color), barCount: barCount,
                           barWidth: barWidth, spacing: spacing, height: height)
            .frame(width: CGFloat(barCount) * barWidth + CGFloat(barCount - 1) * spacing, height: height)
            .accessibilityHidden(true)
    }
}

private struct EqualizerLayerView: NSViewRepresentable {
    let isPlaying: Bool
    let color: NSColor
    let barCount: Int
    let barWidth: CGFloat
    let spacing: CGFloat
    let height: CGFloat

    func makeNSView(context: Context) -> EqualizerNSView { EqualizerNSView() }

    func updateNSView(_ v: EqualizerNSView, context: Context) {
        v.configure(count: barCount, width: barWidth, spacing: spacing, height: height,
                    color: color, playing: isPlaying)
    }
}

final class EqualizerNSView: NSView {
    private var bars: [CALayer] = []
    private var state: (Int, CGFloat, CGFloat, CGFloat, Bool)?
    private var color: NSColor = .white

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = false
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }

    func configure(count: Int, width: CGFloat, spacing: CGFloat, height: CGFloat, color: NSColor, playing: Bool) {
        if self.color != color {
            self.color = color
            CATransaction.begin(); CATransaction.setDisableActions(true)
            bars.forEach { $0.backgroundColor = color.cgColor }
            CATransaction.commit()
        }
        guard state.map({ $0 != (count, width, spacing, height, playing) }) ?? true else { return }
        state = (count, width, spacing, height, playing)

        if bars.count != count {
            bars.forEach { $0.removeFromSuperlayer() }
            bars = (0..<count).map { _ in
                let l = CALayer()
                l.backgroundColor = color.cgColor
                layer?.addSublayer(l)
                return l
            }
        }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        for (i, bar) in bars.enumerated() {
            bar.cornerRadius = width / 2
            // Anchored at the vertical center, scaled in Y: grows both ways.
            bar.bounds = CGRect(x: 0, y: 0, width: width, height: height)
            bar.position = CGPoint(x: CGFloat(i) * (width + spacing) + width / 2, y: height / 2)
            bar.removeAllAnimations()
            bar.transform = CATransform3DMakeScale(1, playing ? 0.5 : 0.22, 1)
            guard playing else { continue }
            // Two layered loops per bar with unrelated periods → organic motion.
            let a = CABasicAnimation(keyPath: "transform.scale.y")
            a.fromValue = 0.25
            a.toValue = 1.0
            a.duration = 0.32 + Double((i * 37) % 5) * 0.06
            a.autoreverses = true
            a.repeatCount = .infinity
            a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            a.timeOffset = Double(i) * 0.17
            bar.add(a, forKey: "eq")
        }
        CATransaction.commit()
    }
}

/// Single-line text that scrolls when it doesn't fit (like the iOS lock screen).
struct MarqueeText: View {
    private let content: Text
    private let key: String

    init(text: String, font: Font, color: Color = .white) {
        content = Text(text).font(font).foregroundStyle(color)
        key = text
    }

    /// Rich text (e.g. title + lighter "feat." part). `key` restarts the scroll when it changes.
    init(_ content: Text, key: String) {
        self.content = content
        self.key = key
    }

    @State private var textWidth: CGFloat = 0
    @State private var boxWidth: CGFloat = 0

    private let gap: CGFloat = 36
    private let speed: CGFloat = 28        // points per second
    private let pauseAtStart: Double = 1.6

    var body: some View {
        let overflow = textWidth > boxWidth + 1
        TimelineView(.animation(paused: !overflow || Motion.reduce)) { ctx in
            let cycle = textWidth + gap
            let period = Double(cycle / speed) + pauseAtStart
            let phase = ctx.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: max(period, 0.1))
            let x = overflow ? -CGFloat(max(0, phase - pauseAtStart)) * speed : 0
            HStack(spacing: gap) {
                label
                if overflow { label }
            }
            .offset(x: x)
        }
        // minWidth: 0 is essential: without it the frame never shrinks below the
        // text width, so overflow is never detected and long titles push the layout.
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        .clipped()
        .mask {
            if overflow {
                LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.04),
                                       .init(color: .black, location: 0.92), .init(color: .clear, location: 1)],
                               startPoint: .leading, endPoint: .trailing)
            } else {
                Rectangle()
            }
        }
        .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { boxWidth = $0 }
        .id(key) // restart scroll on text change
    }

    private var label: some View {
        content
            .lineLimit(1)
            .fixedSize()
            .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { textWidth = $0 }
    }
}

