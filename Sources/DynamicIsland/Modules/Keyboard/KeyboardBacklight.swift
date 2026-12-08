import AppKit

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
