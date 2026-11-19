import AppKit
import SwiftUI

/// Geometry of the black shape for one state.
struct IslandGeometry: Equatable {
    /// Outer size of the shape (includes notch shoulders).
    var size: CGSize
    /// Concave top "shoulders" (notch style only).
    var shoulder: CGFloat
    /// Bottom corner radius (notch) / uniform radius (island).
    var radius: CGFloat
}

/// Every size is DERIVED from the real hardware notch (or the menu bar on
/// notch-less screens) — no arbitrary boxes.
///
/// Measured on MacBook Air 13" (Mac15,12) at 1280×832: notch = 156 × 28 pt.
/// iPhone references: island pill 126 × 37 (ratio 3.4), expanded radius ≈ 44.
struct IslandMetrics {
    let style: ResolvedIslandStyle
    let menuBarHeight: CGFloat
    /// Exact hardware notch size (notch style) or the virtual pill (island style).
    let core: CGSize
    /// True when `core` is the real hardware notch.
    let isHardwareNotch: Bool
    /// Height of the screen's camera housing (0 on notch-less screens),
    /// whatever style is chosen.
    let screenNotchHeight: CGFloat

    /// Size preference (Settings → Look).
    var sizeScale: CGFloat = 1

    init(screen: NSScreen, preference: IslandStylePreference, sizeScale: CGFloat = 1) {
        self.sizeScale = sizeScale
        let resolved: ResolvedIslandStyle
        switch preference {
        case .auto: resolved = screen.hasNotch ? .notch : .island
        case .notch: resolved = .notch
        case .island: resolved = .island
        }
        style = resolved
        menuBarHeight = screen.menuBarHeight
        screenNotchHeight = screen.notchSize?.height ?? 0

        switch resolved {
        case .notch:
            if let n = screen.notchSize {
                core = n
                isHardwareNotch = true
            } else {
                // Notch style forced on a notch-less screen: emulate a MacBook notch
                // (156/1280 of the width, menu-bar tall).
                core = CGSize(width: (screen.frame.width * 0.122).rounded(), height: screen.menuBarHeight)
                isHardwareNotch = false
            }
        case .island:
            // iPhone pill ratio, sized to the menu bar band.
            let h = max(screen.menuBarHeight - 2, 22)
            core = CGSize(width: (h * 3.4).rounded(), height: h)
            isHardwareNotch = false
        }
    }

    // MARK: Derived dimensions

    /// One compact side ≈ a square slot as tall as the notch, plus breathing room
    /// (iPhone compact leading/trailing are ~island-height wide).
    var compactSide: CGFloat { (core.height * 1.5).rounded() }

    /// Expanded width ≈ 2.4× the notch (374pt on a 156pt notch — iPhone's
    /// expanded island is 371pt), clamped.
    var expandedWidth: CGFloat { (min(max(core.width * 2.4, 350), 430) * sizeScale).rounded() }

    /// Peek banner: wider than compact, narrower than expanded (≈ 2.05× notch).
    var peekWidth: CGFloat { (max(min(max(core.width * 2.05, 300), 360), core.width + compactSide * 2 + 24) * sizeScale).rounded() }
    /// Height of the banner row below the notch: rich = two lines + 32pt tile,
    /// slim = one line (volume, charging).
    func peekContentHeight(_ style: PeekStyle) -> CGFloat {
        style == .rich ? (core.height * 1.5).rounded() : (core.height * 0.86).rounded()   // 42 / 24pt
    }

    /// Secondary-activity bubble: a small notch-like tab (notch style) or a
    /// circle (island style), beside the compact island.
    var bubbleSize: CGSize {
        style == .notch ? CGSize(width: core.height + 8, height: core.height) : CGSize(width: core.height, height: core.height)
    }
    var bubbleGap: CGFloat { 6 }

    /// Space reserved at the top of expanded content (camera housing / pill padding).
    var expandedTopClearance: CGFloat {
        // Island style on a notched Mac: content must still clear the camera.
        style == .notch ? core.height : max(10, screenNotchHeight - topInset + 2)
    }

    /// Padding around expanded content (also the corner-radius base:
    /// outer radius = inner radius + padding).
    var expandedPadding: CGFloat { (core.height * 0.5).rounded() }   // 14pt

    var topInset: CGFloat { style == .island ? 3 : 0 }

    /// Panel is fixed at the largest possible size + spring overshoot room.
    var panelSize: CGSize {
        CGSize(width: expandedWidth * 1.5 + 160, height: 460)   // room for a widened card (Mirror)
    }

    // MARK: Geometry per state

    func geometry(for state: IslandState, expandedContentHeight: CGFloat,
                  compactSide sideOverride: CGFloat? = nil, peekStyle: PeekStyle = .rich,
                  expandedWidth widthOverride: CGFloat? = nil) -> IslandGeometry {
        let expandedWidth = widthOverride ?? self.expandedWidth
        let compactSide = sideOverride ?? self.compactSide
        let peekContentHeight = peekContentHeight(peekStyle)
        let peekPad: CGFloat = peekStyle == .rich ? 8 : 7
        switch style {
        case .notch:
            switch state {
            case .collapsed:
                // Exactly the hardware notch → invisible.
                return IslandGeometry(size: core, shoulder: 0, radius: (core.height * 0.3).rounded())
            case .compact:
                let s: CGFloat = 6
                return IslandGeometry(
                    size: CGSize(width: core.width + compactSide * 2 + s * 2, height: core.height),
                    shoulder: s,
                    radius: (core.height * 0.4).rounded())
            case .peek:
                let s: CGFloat = 9
                return IslandGeometry(
                    size: CGSize(width: peekWidth + s * 2, height: core.height + peekContentHeight + peekPad),
                    shoulder: s,
                    radius: peekStyle == .rich ? 8 + 10 : 14)   // 32pt tile radius 8 + inset 10
            case .expanded:
                let s: CGFloat = 12
                let h = expandedTopClearance + expandedContentHeight + expandedPadding
                return IslandGeometry(
                    size: CGSize(width: expandedWidth + s * 2, height: h),
                    shoulder: s,
                    radius: 12 + expandedPadding)   // inner artwork radius (12) + padding
            }
        case .island:
            switch state {
            case .collapsed:
                return IslandGeometry(size: core, shoulder: 0, radius: core.height / 2)
            case .compact:
                return IslandGeometry(
                    size: CGSize(width: core.width + compactSide * 2, height: core.height),
                    shoulder: 0, radius: core.height / 2)
            case .peek:
                let h = peekContentHeight + (peekStyle == .rich ? 12 : 10)
                return IslandGeometry(size: CGSize(width: peekWidth, height: h), shoulder: 0, radius: h / 2)
            case .expanded:
                let h = expandedTopClearance + expandedContentHeight + expandedPadding
                return IslandGeometry(
                    size: CGSize(width: expandedWidth, height: h),
                    shoulder: 0, radius: 36)
            }
        }
    }

    /// Gap kept empty in the middle of compact state (the camera lives there).
    var compactCenterGap: CGFloat {
        style == .notch ? core.width : core.width * 0.5
    }

    /// Shape rect in screen coordinates.
    func screenRect(for g: IslandGeometry, on screen: NSScreen) -> CGRect {
        CGRect(x: screen.frame.midX - g.size.width / 2,
               y: screen.frame.maxY - topInset - g.size.height,
               width: g.size.width,
               height: g.size.height)
    }
}

/// Motion tokens. Springs, never linear — that's the "Apple feel".
enum Motion {
    /// macOS "Reduce motion": springs become short fades, loops stop.
    static var reduce: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    private static let calm = Animation.easeInOut(duration: 0.2)

    static var open: Animation { reduce ? calm : .spring(response: 0.42, dampingFraction: 0.72) }
    static var close: Animation { reduce ? calm : .spring(response: 0.36, dampingFraction: 0.92) }
    /// Anything that changes a card's size (sound section, swap row, Mirror).
    static var resize: Animation { reduce ? calm : .spring(response: 0.35, dampingFraction: 0.85) }
    static var page: Animation { reduce ? calm : .spring(response: 0.42, dampingFraction: 0.86) }
    /// Scroll-up to dismiss: shorter and firmer than a normal close.
    static var quickClose: Animation { reduce ? .easeOut(duration: 0.15) : .spring(response: 0.24, dampingFraction: 0.95) }
    static let hover = Animation.easeOut(duration: 0.15)
    static let control = Animation.snappy(duration: 0.25)
    static let slider = Animation.spring(response: 0.25, dampingFraction: 0.85)
    static let contentIn = Animation.easeOut(duration: 0.22).delay(0.08)
    static let contentOut = Animation.easeIn(duration: 0.12)

    static let hoverOpenDelay: TimeInterval = 0.12
    static let hoverCloseDelay: TimeInterval = 0.25
    /// How long a "peek" (e.g. track change) stays up.
    static let peekDuration: TimeInterval = 3.2
}
