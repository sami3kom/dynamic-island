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
                    .foregroundStyle(.white.opacity(0.6))
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
}

/// Equalizer bars: animate while playing, settle to dots when paused.
struct EqualizerView: View {
    let isPlaying: Bool
    let color: Color
    let barCount: Int
    let height: CGFloat

    var body: some View {
        TimelineView(.animation(minimumInterval: 0.16, paused: !isPlaying)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            HStack(spacing: max(1.5, height * 0.12)) {
                ForEach(0..<barCount, id: \.self) { i in
                    // Two incommensurate waves per bar → organic, never-repeating motion.
                    let f1 = 2.3 + Double(i) * 0.9, f2 = 5.1 - Double(i) * 0.6
                    let v = isPlaying
                        ? 0.25 + 0.75 * abs(sin(t * f1 + Double(i) * 1.7) * 0.65 + sin(t * f2) * 0.35)
                        : 0.22
                    Capsule()
                        .fill(color)
                        .frame(width: max(2, height * 0.2), height: max(3, height * v))
                        .animation(.easeInOut(duration: 0.16), value: v)
                }
            }
            .frame(height: height)
        }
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
        TimelineView(.animation(paused: !overflow)) { ctx in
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

