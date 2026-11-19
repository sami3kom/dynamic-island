import Foundation

/// The three visual states, mirroring the iPhone Dynamic Island.
///
/// - collapsed: nothing to show. Notch style = looks like the bare hardware notch.
///              Island style = small resting pill.
/// - compact:   a module is active. Content sits LEFT and RIGHT of the notch
///              (iPhone "compact leading / trailing").
/// - peek:      system-initiated announcement (next song started on its own,
///              another app took over). Medium banner, auto-dismisses.
/// - expanded:  hover/click. Grows downward into the full card (iPhone long-press).
enum IslandState: Int, Comparable {
    case collapsed = 0
    case compact = 1
    case peek = 2
    case expanded = 3

    static func < (lhs: IslandState, rhs: IslandState) -> Bool { lhs.rawValue < rhs.rawValue }
}

/// What the user asked for.
enum IslandStylePreference: String, CaseIterable {
    /// Notch style on screens with a notch, island style elsewhere.
    case auto
    /// iPhone 13 / MacBook style: attached to the top edge, flat top, rounded bottom.
    case notch
    /// iPhone 14 Pro+ Dynamic Island style: detached floating capsule.
    case island

    var title: String {
        switch self {
        case .auto: "Auto"
        case .notch: "Notch (iPhone 13 style)"
        case .island: "Island (iPhone 14 Pro+ style)"
        }
    }
}

/// The style actually used after resolving `.auto` against the current screen.
enum ResolvedIslandStyle {
    case notch
    case island
}
