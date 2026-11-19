import AppKit

/// Force Touch trackpad feedback. Only felt while a finger rests on the
/// trackpad, which is exactly when it is useful (swiping, dragging).
@MainActor
enum Haptics {
    /// A light tick: a card landed, a slider reached its end.
    static func tick() {
        guard AppSettings.shared.haptics else { return }
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
    }
    /// A firmer tap: something finished (timer done).
    static func tap() {
        guard AppSettings.shared.haptics else { return }
        NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
    }
}
