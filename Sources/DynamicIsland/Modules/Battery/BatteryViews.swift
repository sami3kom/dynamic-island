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
                        .animation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true), value: pulse)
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

    var color: Color {
        // Opened from the switcher (no event showing): color by the live state.
        guard module.isActive else {
            if state.isLowPowerMode { return .yellow }
            if state.isCharging || state.isCharged { return .green }
            return state.percent <= 20 ? .red : .white
        }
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
        case .lowPower(let on): on ? "Low Power" : "Power Mode"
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

// MARK: - Compact

struct BatteryCompactLeading: View {
    let module: BatteryModule
    var body: some View {
        let look = Look(module: module)
        GeometryReader { geo in
            let h = geo.size.height
            let inset = ((h - h * 0.68) / 2).rounded()
            HStack(spacing: 5) {
                Image(systemName: look.symbol)
                    .font(.system(size: h * 0.4, weight: .semibold))
                    .foregroundStyle(look.color)
                    .contentTransition(.symbolEffect(.replace))
                    .symbolEffect(.bounce, value: module.event)
                Text(look.label)
                    .font(.system(size: h * 0.4, weight: .semibold))
                    .foregroundStyle(look.color)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .contentTransition(.opacity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .padding(.leading, inset + 4)
            .animation(.snappy, value: module.event)
        }
    }
}

struct BatteryCompactTrailing: View {
    let module: BatteryModule
    var body: some View {
        let look = Look(module: module)
        let s = module.monitor.state
        GeometryReader { geo in
            let h = geo.size.height
            let inset = ((h - h * 0.68) / 2).rounded()
            HStack(spacing: 6) {
                Text("\(s.percent)%")
                    .font(.system(size: h * 0.4, weight: .semibold).monospacedDigit())
                    .foregroundStyle(look.color)
                    .contentTransition(.numericText(value: Double(s.percent)))
                BatteryGlyph(percent: s.percent, color: look.color, showBolt: look.showBolt, width: h * 0.85)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
            .padding(.trailing, inset + 4)
            .animation(.snappy, value: s.percent)
        }
    }
}

// MARK: - Low battery peek

struct BatteryLowPeek: View {
    let module: BatteryModule
    var body: some View {
        let s = module.monitor.state
        let look = Look(module: module)
        HStack(spacing: 10) {
            ZStack {
                Circle().fill(look.color.opacity(0.18))
                BatteryGlyph(percent: s.percent, color: look.color, width: 20)
            }
            .frame(width: 32, height: 32)
            VStack(alignment: .leading, spacing: 1) {
                Text("Low Battery")
                    .font(.system(size: 13, weight: .semibold))
                Text(detail(s))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.58))
                    .lineLimit(1)
            }
            Spacer(minLength: 6)
            Text("\(s.percent)%")
                .font(.system(size: 15, weight: .semibold).monospacedDigit())
                .foregroundStyle(look.color)
        }
        .padding(.horizontal, 2)
    }

    private func detail(_ s: BatteryMonitor.State) -> String {
        if let m = s.minutesToEmpty { return "About \(BatteryFormat.duration(m)) left" }
        return s.isLowPowerMode ? "Low Power Mode is on" : "Connect to power"
    }
}

// MARK: - Expanded card

struct BatteryExpanded: View {
    let module: BatteryModule

    var body: some View {
        let s = module.monitor.state
        let h = module.monitor.health
        let look = Look(module: module)
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 14) {
                BatteryGlyph(percent: s.percent, color: look.color, showBolt: s.isCharging, width: 54)
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(s.percent)%")
                        .font(.system(size: 24, weight: .semibold).monospacedDigit())
                        .contentTransition(.numericText(value: Double(s.percent)))
                    Text(statusLine(s))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white.opacity(0.6))
                }
                Spacer()
                if s.isLowPowerMode {
                    Label("Low Power", systemImage: "leaf.fill")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.yellow)
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(Capsule().fill(.yellow.opacity(0.15)))
                }
            }

            // Details: two columns, label over value (no separators).
            LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading),
                                GridItem(.flexible(), alignment: .leading)], spacing: 10) {
                if let w = s.adapterWatts, s.isPluggedIn {
                    Detail(title: "Power adapter", value: "\(w) W", symbol: "powerplug.portrait.fill")
                }
                if let c = h.maximumCapacity {
                    Detail(title: "Maximum capacity", value: "\(c)%", symbol: "heart.fill")
                }
                if let n = h.cycleCount {
                    Detail(title: "Cycle count", value: "\(n)", symbol: "arrow.triangle.2.circlepath")
                }
                if let t = h.temperatureC {
                    Detail(title: "Temperature", value: String(format: "%.0f °C", t), symbol: "thermometer.medium")
                }
            }
        }
        .padding(.top, 4)
        .padding(.bottom, 2)
    }

    private func statusLine(_ s: BatteryMonitor.State) -> String {
        if s.isCharging {
            if let m = s.minutesToFull { return "Charging, full in \(BatteryFormat.duration(m))" }
            return "Charging"
        }
        if s.isOnHold { return "Charging on hold to protect the battery" }
        if s.isPluggedIn { return s.isCharged ? "Fully charged" : "Connected to power" }
        if let m = s.minutesToEmpty { return "About \(BatteryFormat.duration(m)) left" }
        return "On battery"
    }
}

private struct Detail: View {
    let title: String
    let value: String
    let symbol: String
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white.opacity(0.5))
                .frame(width: 16)
            VStack(alignment: .leading, spacing: 0) {
                Text(title)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.white.opacity(0.45))
                Text(value)
                    .font(.system(size: 12.5, weight: .semibold).monospacedDigit())
            }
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
