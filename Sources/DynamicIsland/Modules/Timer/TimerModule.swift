import AppKit
import Observation
import SwiftUI

/// Timers and a stopwatch, living in the island like an iPhone Live Activity.
///  • Card: presets (1, 3, 5, 10, 25 min) and a stopwatch.
///  • Running: countdown in the band (or the bubble while music plays).
///  • Done: banner + sound + trackpad tap.
@MainActor
@Observable
final class TimerModule: IslandModule {
    enum Mode: Equatable { case idle, timer, stopwatch }

    let id = "timer"
    let priority = 45                       // below music: shows as the bubble then

    private(set) var mode: Mode = .idle
    private(set) var isRunning = false
    /// Timer: total length. Stopwatch: unused.
    private(set) var total: TimeInterval = 0
    /// Time accumulated before the current run segment.
    private var banked: TimeInterval = 0
    private var segmentStart: Date?
    private(set) var justFinished = false

    @ObservationIgnored var onActiveChange: (() -> Void)?
    @ObservationIgnored var onPeek: (() -> Void)?
    @ObservationIgnored private var doneTimer: Timer?

    var isActive: Bool { mode != .idle }
    var pageTitle: String? { "Timer" }
    var isAvailableAsPage: Bool { true }
    var compactSideWidth: CGFloat? { 66 }
    var peekDuration: TimeInterval? { 5 }

    static let presets: [Int] = [1, 3, 5, 10, 25]

    /// Elapsed (stopwatch) or elapsed of the timer.
    func elapsed(at date: Date = Date()) -> TimeInterval {
        banked + (segmentStart.map { date.timeIntervalSince($0) } ?? 0)
    }

    func remaining(at date: Date = Date()) -> TimeInterval { max(0, total - elapsed(at: date)) }

    /// 0…1 of the timer used up (stopwatch: seconds hand).
    func progress(at date: Date = Date()) -> Double {
        switch mode {
        case .timer: return total > 0 ? min(1, elapsed(at: date) / total) : 0
        case .stopwatch: return elapsed(at: date).truncatingRemainder(dividingBy: 60) / 60
        case .idle: return 0
        }
    }

    // MARK: Control

    func startTimer(minutes: Int) {
        mode = .timer
        total = TimeInterval(minutes * 60)
        banked = 0
        justFinished = false
        resume()
        onActiveChange?()
        Haptics.tick()
    }

    func startStopwatch() {
        mode = .stopwatch
        total = 0
        banked = 0
        justFinished = false
        resume()
        onActiveChange?()
        Haptics.tick()
    }

    func addMinute() {
        guard mode == .timer else { return }
        total += 60
        scheduleDone()
    }

    func toggle() { isRunning ? pause() : resume() }

    func pause() {
        guard isRunning else { return }
        banked = elapsed()
        segmentStart = nil
        isRunning = false
        doneTimer?.invalidate()
    }

    func resume() {
        guard !isRunning else { return }
        observeWake()
        segmentStart = Date()
        isRunning = true
        scheduleDone()
    }

    func cancel() {
        doneTimer?.invalidate()
        withAnimation(.snappy) {
            mode = .idle
            isRunning = false
            banked = 0
            segmentStart = nil
        }
        onActiveChange?()
    }

    private func scheduleDone() {
        doneTimer?.invalidate()
        guard mode == .timer, isRunning else { return }
        doneTimer = Timer.scheduledTimer(withTimeInterval: max(0.05, remaining()), repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.finish() }
        }
    }

    private var wakeObserver: NSObjectProtocol?

    /// Sleep pauses NSTimers; the timer is wall-clock based, so re-arm on wake.
    private func observeWake() {
        guard wakeObserver == nil else { return }
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.scheduleDone() }
        }
    }

    private func finish() {
        guard remaining() <= 0.5 else { scheduleDone(); return }
        justFinished = true
        NSSound(named: "Glass")?.play()
        Haptics.tap()
        onPeek?()
        cancel()
        justFinished = true
    }

    // MARK: Views

    func compactLeading() -> AnyView { AnyView(TimerCompactLeading(timer: self)) }
    func compactTrailing() -> AnyView { AnyView(TimerCompactTrailing(timer: self)) }
    func expanded() -> AnyView { AnyView(TimerExpanded(timer: self)) }
    func peekView() -> AnyView? { justFinished ? AnyView(TimerDonePeek()) : nil }
    func minimalView() -> AnyView? { AnyView(TimerMinimal(timer: self)) }
}

enum TimerFormat {
    /// 65 → "1:05", 3725 → "1:02:05"
    static func clock(_ t: TimeInterval) -> String {
        let s = Int(t.rounded(.up)), h = s / 3600, m = (s % 3600) / 60, sec = s % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, sec) : String(format: "%d:%02d", m, sec)
    }
    /// Stopwatch with tenths: "1:05.3"
    static func stopwatch(_ t: TimeInterval) -> String {
        let m = Int(t) / 60, s = Int(t) % 60, tenth = Int((t * 10).truncatingRemainder(dividingBy: 10))
        return String(format: "%d:%02d.%d", m, s, tenth)
    }
}
