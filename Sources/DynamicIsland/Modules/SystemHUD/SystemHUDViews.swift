import SwiftUI

// Compact HUD, one glance:   [🔊 62 | notch |  ━━━━━━──── ]
// Same insets as Now Playing's compact (equal on every side), numbers roll.

// MARK: - Level helpers

@MainActor
private struct Level {
    let hud: SystemHUDModule

    var value: Float {
        switch hud.kind {
        case .volume: hud.output.isMuted ? 0 : hud.output.volume
        case .brightness: hud.display.brightness
        case .route: hud.output.volume
        }
    }

    var symbol: String {
        switch hud.kind {
        case .brightness:
            return value < 0.5 ? "sun.min.fill" : "sun.max.fill"
        case .route(let d):
            return d.symbol
        case .volume:
            // On AirPods / speakers, show the device like iOS does.
            if let d = hud.output.current, d.kind.isAnnounceable, !hud.output.isMuted, value > 0 {
                return d.symbol
            }
            if hud.output.isMuted || value == 0 { return "speaker.slash.fill" }
            if value < 0.34 { return "speaker.wave.1.fill" }
            if value < 0.67 { return "speaker.wave.2.fill" }
            return "speaker.wave.3.fill"
        }
    }

    var percent: Int { Int((value * 100).rounded()) }
}

// MARK: - Compact

struct HUDCompactLeading: View {
    let hud: SystemHUDModule

    var body: some View {
        let level = Level(hud: hud)
        GeometryReader { geo in
            let h = geo.size.height
            let inset = ((h - h * 0.68) / 2).rounded()
            HStack(spacing: 6) {
                Image(systemName: level.symbol)
                    .font(.system(size: h * 0.42, weight: .semibold))
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: h * 0.62)
                Text("\(level.percent)")
                    .font(.system(size: h * 0.42, weight: .semibold).monospacedDigit())
                    .contentTransition(.numericText(value: Double(level.percent)))
                    .foregroundStyle(.white.opacity(0.85))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .padding(.leading, inset + 4)
            .animation(.snappy(duration: 0.2), value: level.percent)
            .animation(.snappy, value: level.symbol)
        }
    }
}

struct HUDCompactTrailing: View {
    let hud: SystemHUDModule

    var body: some View {
        let level = Level(hud: hud)
        GeometryReader { geo in
            let h = geo.size.height
            let inset = ((h - h * 0.68) / 2).rounded()
            LevelBar(value: CGFloat(level.value), muted: hud.kind == .volume && hud.output.isMuted)
                .frame(height: 5)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.leading, 4)
                .padding(.trailing, inset + 6)
        }
    }
}

/// The bar itself: fills smoothly, dims when muted.
private struct LevelBar: View {
    let value: CGFloat
    let muted: Bool

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.18))
                Capsule().fill(.white.opacity(muted ? 0.35 : 0.95))
                    .frame(width: max(geo.size.height, geo.size.width * min(max(value, 0), 1)))
                    .opacity(value <= 0 ? 0 : 1)
            }
        }
        .animation(.spring(response: 0.25, dampingFraction: 0.85), value: value)
    }
}

// MARK: - Expanded: "Sound & Display"

struct HUDExpanded: View {
    let hud: SystemHUDModule

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HUDSliderRow(
                title: hud.output.current?.name ?? "Sound",
                leadingSymbol: hud.output.isMuted ? "speaker.slash.fill" : "speaker.fill",
                trailingSymbol: "speaker.wave.3.fill",
                value: hud.output.isMuted ? 0 : hud.output.volume,
                enabled: hud.output.canSetVolume,
                onLeadingTap: hud.output.toggleMute,
                onChange: { hud.output.setVolume($0) }
            )
            if hud.display.isAvailable {
                HUDSliderRow(
                    title: "Display",
                    leadingSymbol: "sun.min.fill",
                    trailingSymbol: "sun.max.fill",
                    value: hud.display.brightness,
                    enabled: true,
                    onLeadingTap: nil,
                    onChange: { hud.display.set($0) }
                )
            }
        }
        .padding(.top, 4)
        .padding(.bottom, 2)
    }
}

private struct HUDSliderRow: View {
    let title: String
    let leadingSymbol: String
    let trailingSymbol: String
    let value: Float
    let enabled: Bool
    let onLeadingTap: (() -> Void)?
    let onChange: (Float) -> Void

    @State private var dragValue: Float?
    @State private var hovering = false

    var body: some View {
        let shown = dragValue ?? value
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.75))
                    .lineLimit(1)
                Spacer()
                Text("\(Int((shown * 100).rounded()))%")
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.5))
                    .contentTransition(.numericText(value: Double(shown)))
            }
            HStack(spacing: 10) {
                Button { onLeadingTap?() } label: {
                    Image(systemName: leadingSymbol)
                        .font(.system(size: 10, weight: .semibold))
                        .contentTransition(.symbolEffect(.replace))
                        .foregroundStyle(.white.opacity(0.5))
                        .frame(width: 16, height: 22)
                }
                .buttonStyle(.plain)
                .disabled(onLeadingTap == nil)

                GeometryReader { geo in
                    let w = geo.size.width
                    let active = hovering || dragValue != nil
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.16))
                        Capsule().fill(.white.opacity(active ? 1 : 0.85))
                            .frame(width: max(0, w * CGFloat(shown)))
                    }
                    .frame(height: active ? 9 : 6)
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { v in
                                guard enabled else { return }
                                let f = Float(min(max(v.location.x / w, 0), 1))
                                dragValue = f
                                onChange(f)
                            }
                            .onEnded { _ in dragValue = nil }
                    )
                    .onHover { hovering = $0 }
                    .animation(.spring(response: 0.25, dampingFraction: 0.8), value: active)
                }
                .frame(height: 22)
                .opacity(enabled ? 1 : 0.4)

                Image(systemName: trailingSymbol)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.5))
                    .frame(width: 16, height: 22)
            }
        }
        .animation(.snappy(duration: 0.2), value: Int(shown * 100))
    }
}
