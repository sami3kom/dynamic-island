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

    /// Display the island lives on, per the "Show on" setting.
    @MainActor
    static var islandScreen: NSScreen? {
        switch AppSettings.shared.display {
        case .notch:
            return screens.first(where: \.hasNotch) ?? screens.first
        case .primary:
            return screens.first            // the one with the menu bar
        case .pointer:
            let p = NSEvent.mouseLocation
            return screens.first { NSMouseInRect(p, $0.frame, false) } ?? screens.first
        }
    }

    /// Stable identity (NSScreen objects are recreated on display changes).
    var displayID: CGDirectDisplayID {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID) ?? 0
    }
}

/// Which display shows the island.
enum IslandDisplayChoice: String, CaseIterable {
    case notch, primary, pointer
    var title: String {
        switch self {
        case .notch: "Built-in display (with the notch)"
        case .primary: "Main display (with the menu bar)"
        case .pointer: "Display with the pointer"
        }
    }
}
