import AppKit
import ApplicationServices

/// Click-to-toggle the window (and browser tab) that is playing, like a Dock icon:
///   • not in front / minimized → bring that exact window/tab to the front
///   • already in front          → minimize it
///
/// - Browsers (Chrome family, Safari): AppleScript finds the tab whose title
///   contains the track title. macOS asks once for Automation permission.
/// - Other apps (Spotify, Music…): Accessibility finds the matching window if
///   granted; otherwise falls back to activate / hide the whole app.
enum WindowFocuser {
    /// Chromium-based browsers sharing Chrome's AppleScript dictionary.
    private static let chromeFamily: Set<String> = [
        "com.google.Chrome", "com.google.Chrome.beta", "com.google.Chrome.canary",
        "org.chromium.Chromium", "net.imput.helium",
        "com.brave.Browser", "com.brave.Browser.beta", "com.brave.Browser.nightly",
        "com.microsoft.edgemac", "com.microsoft.edgemac.Beta", "com.microsoft.edgemac.Dev",
        "com.vivaldi.Vivaldi", "com.operasoftware.Opera", "com.operasoftware.OperaGX",
    ]
    private static let safari = "com.apple.Safari"
    private static let queue = DispatchQueue(label: "dynamicisland.focus")

    static func toggle(bundleID: String, title: String?, onlyShow: Bool = false) {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first else {
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
                NSWorkspace.shared.openApplication(at: url, configuration: .init())
            }
            return
        }
        // Our panel never takes focus, so "frontmost" is the app the user was in.
        let isFront = !onlyShow && NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier
        let needle = (title ?? "").trimmingCharacters(in: .whitespaces)

        if chromeFamily.contains(bundleID) || bundleID == safari {
            let script = bundleID == safari
                ? safariScript(title: needle, minimizeIfFront: isFront)
                : chromeScript(bundleID: bundleID, title: needle, minimizeIfFront: isFront)
            queue.async {
                var error: NSDictionary?
                let ok = NSAppleScript(source: script)?.executeAndReturnError(&error).booleanValue ?? false
                if !ok {
                    // No permission / no match → app-level fallback.
                    DispatchQueue.main.async { appLevelToggle(app, isFront: isFront) }
                }
            }
            return
        }

        if AXIsProcessTrusted() {
            // Off the main thread: a busy player can't freeze the island.
            let box = UncheckedBox(app)
            queue.async { axToggle(box.value, title: needle, isFront: isFront) }
        } else {
            appLevelToggle(app, isFront: isFront)
        }
    }

    // MARK: App-level fallback (no permissions needed)

    private static func appLevelToggle(_ app: NSRunningApplication, isFront: Bool) {
        if isFront {
            app.hide()
        } else {
            app.unhide()
            _ = app.activate()
        }
    }

    // MARK: Accessibility (Spotify, Music, VLC…)

    private static func axToggle(_ app: NSRunningApplication, title: String, isFront: Bool) {
        let axApp = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(axApp, 1.0)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(axApp, kAXWindowsAttribute as CFString, &value) == .success,
              let windows = value as? [AXUIElement], !windows.isEmpty else {
            appLevelToggle(app, isFront: isFront)
            return
        }

        func string(_ el: AXUIElement, _ attr: String) -> String? {
            var v: CFTypeRef?
            AXUIElementCopyAttributeValue(el, attr as CFString, &v)
            return v as? String
        }
        func bool(_ el: AXUIElement, _ attr: String) -> Bool {
            var v: CFTypeRef?
            AXUIElementCopyAttributeValue(el, attr as CFString, &v)
            return (v as? Bool) ?? false
        }

        // Window showing the track, else the app's main/first window.
        let lower = title.lowercased()
        let matched = windows.first { !lower.isEmpty && (string($0, kAXTitleAttribute)?.lowercased().contains(lower) ?? false) }
        let target = matched
            ?? windows.first { bool($0, kAXMainAttribute) }
            ?? windows[0]

        let minimized = bool(target, kAXMinimizedAttribute)
        // Minimize only when we're sure: this exact window is the focused one
        // of the frontmost app. Single-window players (Spotify, Music) count.
        let sure = matched != nil || windows.count == 1
        if isFront && !minimized && bool(target, kAXMainAttribute) && bool(target, kAXFocusedAttribute) && sure {
            AXUIElementSetAttributeValue(target, kAXMinimizedAttribute as CFString, kCFBooleanTrue)
        } else {
            AXUIElementSetAttributeValue(target, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
            AXUIElementPerformAction(target, kAXRaiseAction as CFString)
            app.unhide()
            _ = app.activate()
        }
    }

    // MARK: AppleScript (browsers)

    private static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
    }

    private static func chromeScript(bundleID: String, title: String, minimizeIfFront: Bool) -> String {
        let t = escape(title)
        return """
        tell application id "\(bundleID)"
            if \(minimizeIfFront) and (count of windows) > 0 then
                set fw to front window
                if (minimized of fw is false) and ("\(t)" is not "") and (title of active tab of fw contains "\(t)") then
                    set minimized of fw to true
                    return true
                end if
            end if
            repeat with w in windows
                set i to 0
                repeat with tb in tabs of w
                    set i to i + 1
                    if "\(t)" is not "" and title of tb contains "\(t)" then
                        set minimized of w to false
                        set active tab index of w to i
                        set index of w to 1
                        activate
                        return true
                    end if
                end repeat
            end repeat
        end tell
        return false
        """
    }

    private static func safariScript(title: String, minimizeIfFront: Bool) -> String {
        let t = escape(title)
        return """
        tell application "Safari"
            if \(minimizeIfFront) and (count of windows) > 0 then
                set fw to front window
                if (miniaturized of fw is false) and ("\(t)" is not "") and (name of current tab of fw contains "\(t)") then
                    set miniaturized of fw to true
                    return true
                end if
            end if
            repeat with w in windows
                repeat with tb in tabs of w
                    if "\(t)" is not "" and name of tb contains "\(t)" then
                        set miniaturized of w to false
                        set current tab of w to tb
                        set index of w to 1
                        activate
                        return true
                    end if
                end repeat
            end repeat
        end tell
        return false
        """
    }
}
