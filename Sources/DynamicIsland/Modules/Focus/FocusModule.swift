import AppKit
import ApplicationServices
import Observation
import SwiftUI

/// Banner when a Focus (Do Not Disturb, Work, Sleep…) turns on or off.
/// macOS shows a Focus item in the menu bar while one is on; we read it
/// through Accessibility (the Focus database itself is locked away).
@MainActor
@Observable
final class FocusModule: IslandModule {
    let id = "focus"
    let priority = 0
    var isActive: Bool { false }
    var isTransient: Bool { true }
    var peekStyle: PeekStyle { .slim }
    var peekDuration: TimeInterval? { 2.4 }

    private(set) var isOn = false
    private(set) var name: String?

    @ObservationIgnored var onActiveChange: (() -> Void)?
    @ObservationIgnored var onPeek: (() -> Void)?
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var primed = false
    /// Control Center also says when the screen is being recorded / shared.
    @ObservationIgnored var onScreenRecording: ((Bool) -> Void)?
    /// iPhone Live Activities shown in the menu bar (macOS 26): id + description.
    @ObservationIgnored var onPhoneActivities: (([(String, String)]) -> Void)?
    @ObservationIgnored private var lastPhone: [String] = []
    @ObservationIgnored private var lastScreen = false

    func start() {
        timer = Timer.scheduledTimer(withTimeInterval: 2.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
    }

    @ObservationIgnored private var busy = false

    private func poll() {
        guard !busy, AXIsProcessTrusted() else { return }
        busy = true
        Background.run({ Self.read() }, then: { [weak self] result in
            guard let self else { return }
            self.busy = false
            let (on, label, screen) = (result.0, result.1, result.2)
            let phone = Self.phoneActivities()
            if phone.map(\.1) != self.lastPhone {
                self.lastPhone = phone.map(\.1)
                self.onPhoneActivities?(phone)
            }
            if screen != self.lastScreen {
                self.lastScreen = screen
                self.onScreenRecording?(screen)
            }
            defer { self.primed = true }
            guard on != self.isOn || (on && label != self.name) else { return }
            self.isOn = on
            self.name = label
            if self.primed, AppSettings.shared.showFocus { self.onPeek?() }
        })
    }

    /// Focus menu-bar item of Control Center: present = a Focus is on.
    /// Menu bar items of the Live Activities service (experimental; macOS 26
    /// mirrors iPhone Live Activities there). Description is e.g. "Uber, 4 min".
    static func phoneActivities() -> [(String, String)] {
        var out: [(String, String)] = []
        for app in NSWorkspace.shared.runningApplications {
            guard let b = app.bundleIdentifier?.lowercased(), b.contains("liveactivit") || b.contains("activityui") else { continue }
            let el = AXUIElementCreateApplication(app.processIdentifier)
            AXUIElementSetMessagingTimeout(el, axTimeout)
            var bar: CFTypeRef?
            guard AXUIElementCopyAttributeValue(el, "AXExtrasMenuBar" as CFString, &bar) == .success, let bar else { continue }
            var kids: CFTypeRef?
            AXUIElementCopyAttributeValue(bar as! AXUIElement, kAXChildrenAttribute as CFString, &kids)
            for (i, item) in ((kids as? [AXUIElement]) ?? []).enumerated() {
                var d: CFTypeRef?
                AXUIElementCopyAttributeValue(item, kAXDescriptionAttribute as CFString, &d)
                if let s = d as? String, !s.isEmpty { out.append(("\(b)#\(i)", s)) }
            }
        }
        return out
    }

    nonisolated private static func read() -> (Bool, String?, Bool) {
        guard let cc = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.controlcenter").first else { return (false, nil, false) }
        let app = AXUIElementCreateApplication(cc.processIdentifier)
        AXUIElementSetMessagingTimeout(app, axTimeout)
        var bar: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, "AXExtrasMenuBar" as CFString, &bar) == .success,
              let barEl = bar else { return (false, nil, false) }
        var kids: CFTypeRef?
        AXUIElementCopyAttributeValue(barEl as! AXUIElement, kAXChildrenAttribute as CFString, &kids)
        var focus: (Bool, String?) = (false, nil)
        var screen = false
        for item in (kids as? [AXUIElement]) ?? [] {
            var ident: CFTypeRef?
            AXUIElementCopyAttributeValue(item, kAXIdentifierAttribute as CFString, &ident)
            guard let id = (ident as? String)?.lowercased() else { continue }
            var desc: CFTypeRef?
            AXUIElementCopyAttributeValue(item, kAXDescriptionAttribute as CFString, &desc)
            let d = (desc as? String).flatMap { $0.isEmpty ? nil : $0 }
            if id.contains("focus") { focus = (true, d == "Focus" ? nil : d) }
            // "Control Center, Screen Recording is in use" (also screen sharing).
            if id.contains("controlcenter"), let d, d.localizedCaseInsensitiveContains("screen recording")
                || d.localizedCaseInsensitiveContains("screen sharing") { screen = true }
            if id.contains("screencapture") || id.contains("screenrecording") { screen = true }
        }
        return (focus.0, focus.1, screen)
    }

    // MARK: Views

    func compactLeading() -> AnyView { AnyView(EmptyView()) }
    func compactTrailing() -> AnyView { AnyView(EmptyView()) }
    func expanded() -> AnyView { AnyView(EmptyView()) }
    func peekView() -> AnyView? { AnyView(FocusBanner(module: self)) }
}

private struct FocusBanner: View {
    let module: FocusModule
    var body: some View {
        SlimBanner(symbol: module.isOn ? "moon.fill" : "moon",
                   tint: module.isOn ? Color(red: 0.62, green: 0.55, blue: 1) : .white.opacity(0.7),
                   title: module.isOn ? "Focus On" : "Focus Off",
                   value: module.isOn ? module.name : nil) {
            Color.clear
        }
    }
}
