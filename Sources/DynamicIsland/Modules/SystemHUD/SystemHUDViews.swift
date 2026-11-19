import SwiftUI

// Volume / brightness: one slim line under the band.
//   [🔊]  ━━━━━━━━━━━━━━━━━━━━━━━━━━  36
// The bar is the message; the number is quiet. Muted = dimmed bar + slashed icon.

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
    var muted: Bool { hud.kind == .volume && hud.output.isMuted }
}

// MARK: - Banner

struct HUDBanner: View {
    let hud: SystemHUDModule

    var body: some View {
        let level = Level(hud: hud)
        SlimBanner(symbol: level.symbol,
                   tint: .white.opacity(level.muted ? 0.6 : 1),
                   value: "\(level.percent)") {
            LevelBar(value: CGFloat(level.value), dimmed: level.muted)
                .padding(.horizontal, 2)
        }
        .animation(.snappy(duration: 0.2), value: level.percent)
        .animation(.snappy, value: level.symbol)
    }
}

// MARK: - Expanded: "Sound & Display"
//   🔊  ━━━━━━━━━━━━━━━━━━━━  36
//   ☀︎  ━━━━━━━━━━━━━━━━━━━━  50
//   MacBook Air Speakers                (caption: where sound goes)

struct HUDExpanded: View {
    let hud: SystemHUDModule

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HUDSliderRow(
                symbol: hud.output.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                value: hud.output.isMuted ? 0 : hud.output.volume,
                enabled: hud.output.canSetVolume,
                onSymbolTap: hud.output.toggleMute,
                onChange: { hud.output.setVolume($0) }
            )
            if hud.display.isAvailable {
                HUDSliderRow(
                    symbol: "sun.max.fill",
                    value: hud.display.brightness,
                    enabled: true,
                    onSymbolTap: nil,
                    onChange: { hud.display.set($0) }
                )
            }
            if let name = hud.output.current?.name {
                Label(name, systemImage: hud.output.current?.symbol ?? "speaker.fill")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(IslandType.tertiary)
                    .lineLimit(1)
                    .padding(.top, 4)
            }
        }
        .padding(.top, 2)
        .padding(.bottom, 2)
    }
}

private struct HUDSliderRow: View {
    let symbol: String
    let value: Float
    let enabled: Bool
    let onSymbolTap: (() -> Void)?
    let onChange: (Float) -> Void

    @State private var dragValue: Float?
    @State private var hovering = false

    var body: some View {
        let shown = dragValue ?? value
        HStack(spacing: 10) {
            Button { onSymbolTap?() } label: {
                Image(systemName: symbol)
                    .font(.system(size: 12, weight: .semibold))
                    .contentTransition(.symbolEffect(.replace))
                    .foregroundStyle(.white.opacity(0.75))
                    .frame(width: 20, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(onSymbolTap == nil)

            GeometryReader { geo in
                let w = geo.size.width
                let active = hovering || dragValue != nil
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.14))
                    Capsule().fill(.white.opacity(active ? 1 : 0.9))
                        .frame(width: max(0, w * CGFloat(shown)))
                }
                .frame(height: active ? 8 : 5)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { v in
                            guard enabled else { return }
                            let f = Float(min(max(v.location.x / w, 0), 1))
                            if (f == 0 || f == 1), dragValue != f { Haptics.tick() }
                            dragValue = f
                            onChange(f)
                        }
                        .onEnded { _ in dragValue = nil }
                )
                .onHover { hovering = $0 }
                .animation(.spring(response: 0.25, dampingFraction: 0.8), value: active)
            }
            .frame(height: 26)
            .opacity(enabled ? 1 : 0.4)

            Text("\(Int((shown * 100).rounded()))")
                .font(IslandType.value)
                .foregroundStyle(IslandType.secondary)
                .contentTransition(.numericText(value: Double(shown)))
                .frame(width: 26, alignment: .trailing)
        }
        .animation(.snappy(duration: 0.2), value: Int(shown * 100))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(symbol.hasPrefix("sun") ? "Brightness" : "Volume")
        .accessibilityValue("\(Int(shown * 100)) percent")
        .accessibilityAdjustableAction { dir in
            guard enabled else { return }
            onChange(min(max(value + (dir == .increment ? 0.0625 : -0.0625), 0), 1))
        }
    }
}
