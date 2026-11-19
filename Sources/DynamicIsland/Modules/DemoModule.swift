import SwiftUI

/// Fake "now playing" module used to exercise the engine before real wiring.
/// Toggle it from the menu bar item.
@MainActor
final class DemoModule: IslandModule {
    let id = "demo"
    let priority = 10
    var isActive = false
    var onActiveChange: (() -> Void)?
    var onPeek: (() -> Void)?

    func compactLeading() -> AnyView {
        AnyView(
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(LinearGradient(colors: [.pink, .orange], startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: 20, height: 20)
        )
    }

    func compactTrailing() -> AnyView {
        AnyView(WaveformView(barCount: 4, height: 14).frame(width: 22))
    }

    func expanded() -> AnyView {
        AnyView(
            HStack(spacing: 14) {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(LinearGradient(colors: [.pink, .orange], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 64, height: 64)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Demo Track").font(.system(size: 14, weight: .semibold))
                    Text("Skeleton Artist").font(.system(size: 12)).foregroundStyle(IslandType.secondary)
                    Capsule().fill(.white.opacity(0.2))
                        .overlay(alignment: .leading) {
                            Capsule().fill(.white).frame(width: 90)
                        }
                        .frame(height: 4)
                        .padding(.top, 8)
                }
                Spacer(minLength: 0)
                WaveformView(barCount: 5, height: 22).frame(width: 30)
            }
        )
    }
}

/// Animated equalizer bars (reusable effect).
struct WaveformView: View {
    let barCount: Int
    let height: CGFloat

    var body: some View {
        TimelineView(.animation(minimumInterval: 0.18)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            HStack(spacing: 2) {
                ForEach(0..<barCount, id: \.self) { i in
                    let v = 0.3 + 0.7 * abs(sin(t * 3 + Double(i) * 1.3))
                    Capsule()
                        .fill(Color.orange)
                        .frame(width: 3, height: height * v)
                        .animation(.easeInOut(duration: 0.18), value: v)
                }
            }
            .frame(height: height)
        }
    }
}
