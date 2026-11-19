import SwiftUI

// The two banner layouts every module uses for announcements, so a volume
// change, a charger and a meeting all read as one family:
//
//   slim   [icon]  Title  ━━━━━━━━━━━━━━━━━━━━   value        one line, 24pt
//   rich   [tile]  Title                          accessory    two lines, 42pt
//                  Subtitle
//
// Hierarchy comes from weight and opacity, never from separators.

enum IslandType {
    static let title = Font.system(size: 13, weight: .semibold)
    static let subtitle = Font.system(size: 11, weight: .medium)
    static let slimTitle = Font.system(size: 12, weight: .semibold)
    static let value = Font.system(size: 12, weight: .semibold).monospacedDigit()
    static let secondary = Color.white.opacity(0.58)
}

/// One line: icon, optional title, flexible middle (e.g. a level bar), value.
struct SlimBanner<Middle: View>: View {
    let symbol: String
    var tint: Color = .white
    var title: String?
    var value: String?
    var valueTint: Color = IslandType.secondary
    @ViewBuilder var middle: () -> Middle

    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: symbol)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(tint)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 18)
            if let title {
                Text(title)
                    .font(IslandType.slimTitle)
                    .foregroundStyle(tint)
                    .lineLimit(1)
                    .fixedSize()
                    .contentTransition(.opacity)
            }
            middle()
                .frame(maxWidth: .infinity)
            if let value {
                Text(value)
                    .font(IslandType.value)
                    .foregroundStyle(valueTint)
                    .contentTransition(.numericText())
                    .frame(minWidth: 26, alignment: .trailing)
                    .fixedSize()
            }
        }
        .frame(maxHeight: .infinity)
    }
}

/// Tile, two lines of text, accessory on the right.
struct RichBanner<Tile: View, Accessory: View>: View {
    let title: String
    var subtitle: String?
    var titleFirst = true
    @ViewBuilder var tile: () -> Tile
    @ViewBuilder var accessory: () -> Accessory

    var body: some View {
        HStack(spacing: 10) {
            tile().frame(width: 32, height: 32)
            VStack(alignment: .leading, spacing: 1) {
                if titleFirst {
                    Text(title).font(IslandType.title).lineLimit(1)
                    if let subtitle { Text(subtitle).font(IslandType.subtitle).foregroundStyle(IslandType.secondary).lineLimit(1) }
                } else {
                    if let subtitle { Text(subtitle).font(IslandType.subtitle).foregroundStyle(IslandType.secondary).lineLimit(1) }
                    Text(title).font(IslandType.title).lineLimit(1)
                }
            }
            Spacer(minLength: 6)
            accessory()
        }
        .padding(.horizontal, 2)
    }
}

/// Round tile with a glyph (route, battery…).
struct BannerGlyphTile: View {
    let symbol: String
    var tint: Color = .white
    @State private var appeared = false
    var body: some View {
        ZStack {
            Circle().fill(tint.opacity(tint == .white ? 0.12 : 0.18))
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(tint)
                .symbolEffect(.bounce, value: appeared)
        }
        .onAppear { appeared = true }
    }
}

/// Thin level bar used by slim banners (volume, brightness, battery).
struct LevelBar: View {
    let value: CGFloat
    var tint: Color = .white
    var dimmed = false

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.16))
                Capsule().fill(tint.opacity(dimmed ? 0.35 : 0.95))
                    .frame(width: max(geo.size.height, geo.size.width * min(max(value, 0), 1)))
                    .opacity(value <= 0 ? 0 : 1)
            }
        }
        .frame(height: 4)
        .animation(.spring(response: 0.25, dampingFraction: 0.85), value: value)
    }
}
