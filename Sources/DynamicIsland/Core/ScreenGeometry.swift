import AppKit

// Notch detection math adapted from DynamicNotchKit (MIT, © 2025 Kai Azim).
// See THIRD_PARTY_NOTICES.md.

extension NSScreen {
    /// True when the display has a camera housing (MacBook Pro/Air 2021+).
    var hasNotch: Bool {
        safeAreaInsets.top > 0 && auxiliaryTopLeftArea != nil && auxiliaryTopRightArea != nil
    }

    /// Exact size of the hardware notch, or nil on notch-less displays.
    var notchSize: CGSize? {
        guard hasNotch,
              let left = auxiliaryTopLeftArea?.width,
              let right = auxiliaryTopRightArea?.width
        else { return nil }
        return CGSize(width: frame.width - left - right, height: safeAreaInsets.top)
    }

    /// Height of the menu bar band (falls back to 24pt when the menu bar auto-hides).
    var menuBarHeight: CGFloat {
        let h = frame.maxY - visibleFrame.maxY
        return h > 0 ? h : 24
    }

    /// Prefer the built-in notched display; otherwise the main screen.
    static var islandScreen: NSScreen? {
        screens.first(where: \.hasNotch) ?? main ?? screens.first
    }
}
