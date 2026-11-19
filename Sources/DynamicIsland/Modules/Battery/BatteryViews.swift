import SwiftUI

// iPhone language: green while charging, yellow in Low Power Mode, red when
// low, white otherwise. Compact = label on the left, % + battery on the right.

// MARK: - Battery glyph (drawn, so the fill is exact and animatable)

struct BatteryGlyph: View {
    let percent: Int
    let color: Color
    var showBolt = false
    var width: CGFloat = 24

    @State private var pulse = false

    var body: some View {
        let height = width * 0.48
        let lw = max(1, width / 22)
        HStack(spacing: width * 0.04) {
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: height * 0.32, style: .continuous)
                    .strokeBorder(.white.opacity(0.45), lineWidth: lw)
                RoundedRectangle(cornerRadius: height * 0.2, style: .continuous)
                    .fill(color)
                    .padding(lw * 2)
                    .frame(width: max(lw * 6, width * CGFloat(min(max(percent, 0), 100)) / 100))
                    .animation(.spring(response: 0.6, dampingFraction: 0.85), value: percent)
                if showBolt {
                    Image(systemName: "bolt.fill")
                        .font(.system(size: height * 0.72, weight: .heavy))
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.5), radius: 1)
                        .frame(maxWidth: .infinity)
                        .scaleEffect(pulse ? 1.12 : 0.92)
                        .animation(Motion.reduce ? nil : .easeInOut(duration: 0.9).repeatForever(autoreverses: true), value: pulse)
                        .onAppear { pulse = true }
                }
            }
            .frame(width: width, height: height)
            Capsule()
                .fill(.white.opacity(0.45))
                .frame(width: lw * 1.6, height: height * 0.36)
        }
    }
}

// MARK: - Event styling

@MainActor
private struct Look {
    let module: BatteryModule
    var state: BatteryMonitor.State { module.monitor.state }

    /// The battery as it is right now (the card always shows this).
    var liveColor: Color {
        if state.isLowPowerMode { return .yellow }
        if state.isCharging || state.isCharged { return .green }
        return state.percent <= 20 ? .red : .white
    }

    var color: Color {
        // No event banner showing: color by the live state.
        guard module.isShowing else { return liveColor }
        return switch module.event {
        case .charging, .charged: .green
        case .onHold: .green.opacity(0.75)
        case .lowPower(true): .yellow
        case .low(let t): t <= 10 ? .red : .orange
        default: state.isLowPowerMode ? .yellow : (state.percent <= 20 ? .red : .white)
        }
    }

    var label: String {
        switch module.event {
        case .charging: "Charging"
        case .onHold: "On Hold"
        case .unplugged: "On Battery"
        case .charged: "Charged"
        case .lowPower(let on): on ? "Low Power Mode" : "Low Power Off"
        case .low: "Low Battery"
        }
    }

    var symbol: String {
        switch module.event {
        case .charging: "bolt.fill"
        case .onHold: "pause.circle.fill"
        case .unplugged: "powerplug.portrait"
        case .charged: "checkmark.circle.fill"
        case .lowPower: "leaf.fill"
        case .low: "exclamationmark.triangle.fill"
        }
    }

    var showBolt: Bool { module.event == .charging }
}

// MARK: - Banner (slim)
//   ⚡ Charging                                   30%  [▮▮▯]

struct BatteryBanner: View {
    let module: BatteryModule
    var body: some View {
        let look = Look(module: module)
        let s = module.monitor.state
        HStack(spacing: 9) {
            Image(systemName: look.symbol)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(look.color)
                .contentTransition(.symbolEffect(.replace))
                .symbolEffect(.bounce, value: module.event)
                .frame(width: 18)
            Text(look.label)
                .font(IslandType.slimTitle)
                .foregroundStyle(look.color)
                .lineLimit(1)
                .contentTransition(.opacity)
            Spacer(minLength: 6)
            Text("\(s.percent)%")
                .font(IslandType.value)
                .foregroundStyle(look.color)
                .contentTransition(.numericText(value: Double(s.percent)))
            BatteryGlyph(percent: s.percent, color: look.color, showBolt: look.showBolt, width: 23)
        }
        .frame(maxHeight: .infinity)
        .animation(.snappy, value: module.event)
        .animation(.snappy, value: s.percent)
    }
}

// MARK: - Low battery peek

struct BatteryLowPeek: View {
    let module: BatteryModule
    var body: some View {
        let s = module.monitor.state
        let look = Look(module: module)
        RichBanner(title: "Low Battery", subtitle: detail(s)) {
            ZStack {
                Circle().fill(look.color.opacity(0.18))
                BatteryGlyph(percent: s.percent, color: look.color, width: 20)
            }
        } accessory: {
            Text("\(s.percent)%")
                .font(.system(size: 15, weight: .semibold).monospacedDigit())
                .foregroundStyle(look.color)
        }
    }

    private func detail(_ s: BatteryMonitor.State) -> String {
        if let m = s.minutesToEmpty { return "About \(BatteryFormat.duration(m)) left" }
        return s.isLowPowerMode ? "Low Power Mode is on" : "Connect to power"
    }
}

// MARK: - Expanded card

struct BatteryExpanded: View {
    let module: BatteryModule

    @State private var accessories: [AccessoryBatteries.Accessory] = []

    /// How full, what it's doing; then connected accessories (if any).
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            mac
            if !accessories.isEmpty {
                VStack(spacing: 8) {
                    ForEach(accessories) { AccessoryRow(item: $0) }
                }
                .transition(.opacity)
            }
        }
        .animation(.snappy, value: accessories)
        .task { accessories = await AccessoryBatteries.fetch() }
    }

    private var mac: some View {
        let s = module.monitor.state
        let color = Look(module: module).liveColor
        return HStack(alignment: .center, spacing: 16) {
            BatteryGlyph(percent: s.percent, color: color, showBolt: s.isCharging, width: 50)
            VStack(alignment: .leading, spacing: 1) {
                Text("\(s.percent)%")
                    .font(.system(size: 26, weight: .semibold).monospacedDigit())
                    .contentTransition(.numericText(value: Double(s.percent)))
                Text(statusLine(s))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(color == .white ? IslandType.secondary : color.opacity(0.9))
                    .contentTransition(.opacity)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 6)
        .animation(.snappy, value: s.percent)
    }

    private func statusLine(_ s: BatteryMonitor.State) -> String {
        if s.isCharging { return "Charging" }
        if s.isOnHold { return "On Hold" }
        if s.isPluggedIn { return s.isCharged ? "Charged" : "Connected to Power" }
        return s.isLowPowerMode ? "Low Power Mode" : "On Battery"
    }
}

/// 🖱 Magic Mouse ━━━━━━━━━━━━━  72%
private struct AccessoryRow: View {
    let item: AccessoryBatteries.Accessory
    var body: some View {
        let tint: Color = item.percent <= 20 ? .red : .white.opacity(0.85)
        HStack(spacing: 10) {
            Image(systemName: item.symbol)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(IslandType.secondary)
                .frame(width: 20)
            Text(item.name)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(0.8))
                .lineLimit(1)
            Spacer(minLength: 8)
            LevelBar(value: CGFloat(item.percent) / 100, tint: tint)
                .frame(width: 70)
            Text("\(item.percent)%")
                .font(IslandType.value)
                .foregroundStyle(IslandType.secondary)
                .frame(width: 36, alignment: .trailing)
        }
    }
}

enum BatteryFormat {
    /// 145 → "2 h 25 min", 40 → "40 min" (no separators).
    static func duration(_ minutes: Int) -> String {
        let h = minutes / 60, m = minutes % 60
        if h == 0 { return "\(m) min" }
        return m == 0 ? "\(h) h" : "\(h) h \(m) min"
    }
}
