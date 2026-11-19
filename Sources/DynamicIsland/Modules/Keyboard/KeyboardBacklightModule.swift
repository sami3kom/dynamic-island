import AppKit
import Observation
import SwiftUI

/// Keyboard backlight level through CoreBrightness (private, loaded at runtime;
/// absent → the feature simply stays off).
final class KeyboardBacklight: @unchecked Sendable {
    static let shared = KeyboardBacklight()
    private var client: NSObject?
    private var keyboardID: UInt64?

    private init() {
        guard dlopen("/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness", RTLD_NOW) != nil,
              let cls = NSClassFromString("KeyboardBrightnessClient") as? NSObject.Type else { return }
        let c = cls.init()
        let sel = NSSelectorFromString("copyKeyboardBacklightIDs")
        guard c.responds(to: sel), let ids = c.perform(sel)?.takeRetainedValue() as? [NSNumber], let first = ids.first else { return }
        client = c
        keyboardID = first.uint64Value
    }

    var isAvailable: Bool { client != nil }

    var level: Float? {
        guard let client, let keyboardID else { return nil }
        let sel = NSSelectorFromString("brightnessForKeyboard:")
        guard client.responds(to: sel) else { return nil }
        typealias Get = @convention(c) (AnyObject, Selector, UInt64) -> Float
        let f = unsafeBitCast(client.method(for: sel), to: Get.self)
        return f(client, sel, keyboardID)
    }

    func set(_ value: Float) {
        guard let client, let keyboardID else { return }
        // The committing variant is the one that actually changes the light.
        let sel = NSSelectorFromString("setBrightness:fadeSpeed:commit:forKeyboard:")
        guard client.responds(to: sel) else { return }
        typealias Set = @convention(c) (AnyObject, Selector, Float, Int32, Bool, UInt64) -> Bool
        let f = unsafeBitCast(client.method(for: sel), to: Set.self)
        _ = f(client, sel, min(max(value, 0), 1), 0, true, keyboardID)
    }
}

/// Banner when the keyboard backlight changes (keys, Control Center, auto).
@MainActor
@Observable
final class KeyboardBacklightModule: IslandModule {
    let id = "keyboard"
    let priority = 0
    var isActive: Bool { false }
    var isTransient: Bool { true }
    var peekStyle: PeekStyle { .slim }
    var peekDuration: TimeInterval? { 1.6 }

    private(set) var level: Float = 0

    @ObservationIgnored var onActiveChange: (() -> Void)?
    @ObservationIgnored var onPeek: (() -> Void)?
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var last: Float?
    /// Banners only follow a deliberate change (keys / Control Center slider
    /// shows as a big jump), never ambient-light drift.
    @ObservationIgnored private var keyedAt = Date.distantPast

    func start() {
        guard KeyboardBacklight.shared.isAvailable else { return }
        NotificationCenter.default.addObserver(forName: .keyboardBacklightChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.keyedAt = Date()
                self?.poll()
            }
        }
        timer = Timer.scheduledTimer(withTimeInterval: 2.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
    }

    @ObservationIgnored private var busy = false

    private func poll() {
        guard !busy else { return }
        busy = true
        Background.run({ KeyboardBacklight.shared.level }, then: { [weak self] v in
            self?.busy = false
            if let v { self?.apply(v) }
        })
    }

    private func apply(_ v: Float) {
        defer { last = v }
        guard let last, abs(v - last) > 0.015 else { return }
        let deliberate = Date().timeIntervalSince(keyedAt) < 1.5 || abs(v - last) > 0.15
        guard deliberate else { return }
        withAnimation(.snappy(duration: 0.2)) { level = v }
        if AppSettings.shared.showKeyboardBacklight { onPeek?() }
    }

    func compactLeading() -> AnyView { AnyView(EmptyView()) }
    func compactTrailing() -> AnyView { AnyView(EmptyView()) }
    func expanded() -> AnyView { AnyView(EmptyView()) }
    func peekView() -> AnyView? { AnyView(KeyboardBanner(module: self)) }
}

private struct KeyboardBanner: View {
    let module: KeyboardBacklightModule
    var body: some View {
        SlimBanner(symbol: module.level < 0.01 ? "light.min" : "light.max",
                   value: "\(Int((module.level * 100).rounded()))") {
            LevelBar(value: CGFloat(module.level)).padding(.horizontal, 2)
        }
    }
}

extension Notification.Name {
    static let keyboardBacklightChanged = Notification.Name("dynamicisland.keyboardBacklightChanged")
}
