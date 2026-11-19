import AppKit
import SwiftUI

/// Settings window (menu bar icon → Settings…, or ⌘,).
@MainActor
final class SettingsWindowController {
    private var window: NSWindow?

    func show(controller: IslandController) {
        if window == nil {
            let host = NSHostingController(rootView: SettingsView(controller: controller))
            let w = NSWindow(contentViewController: host)
            w.title = "Dynamic Island Settings"
            w.styleMask = [.titled, .closable]
            w.isReleasedWhenClosed = false
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

/// One card in the order list: on/off, and up / down.
private struct CardRow: View {
    let name: String
    @Binding var isOn: Bool
    let canMoveUp: Bool
    let canMoveDown: Bool
    let move: (Int) -> Void

    var body: some View {
        HStack {
            Toggle(name, isOn: $isOn)
            Spacer()
            Button { move(-1) } label: { Image(systemName: "chevron.up") }
                .buttonStyle(.borderless).disabled(!canMoveUp)
            Button { move(1) } label: { Image(systemName: "chevron.down") }
                .buttonStyle(.borderless).disabled(!canMoveDown)
        }
    }
}

private struct SettingsView: View {
    static func cardName(_ id: String) -> String {
        switch id {
        case "nowPlaying": "Now Playing"
        case "calendar": "Calendar"
        case "timer": "Timer"
        case "shelf": "Shelf"
        case "mirror": "Mirror"
        case "battery": "Battery"
        default: id
        }
    }

    let controller: IslandController
    @Bindable private var settings = AppSettings.shared
    @State private var launchAtLogin = LaunchAtLogin.isEnabled

    var body: some View {
        Form {
            Section {
                if LaunchAtLogin.isAvailable {
                    Toggle("Launch at login", isOn: Binding(
                        get: { launchAtLogin },
                        set: { launchAtLogin = LaunchAtLogin.set($0) }
                    ))
                }
                Picker("Show on", selection: $settings.display) {
                    ForEach(IslandDisplayChoice.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                Picker("Style", selection: Binding(
                    get: { controller.stylePreference },
                    set: { controller.stylePreference = $0 }
                )) {
                    ForEach(IslandStylePreference.allCases, id: \.self) { Text($0.title).tag($0) }
                }
            } header: {
                Text("General")
            } footer: {
                if !LaunchAtLogin.isAvailable {
                    Text("Launch at login is available in the installed app (scripts/build-app.sh).")
                        .foregroundStyle(.secondary)
                }
            }

            Section("Look") {
                Picker("Size", selection: $settings.islandSize) {
                    ForEach(IslandSize.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                Toggle("Open when the pointer rests on the island", isOn: $settings.openOnHover)
                Picker("Opening speed", selection: $settings.hoverSpeed) {
                    ForEach(HoverSpeed.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .disabled(!settings.openOnHover)
            }

            Section {
                Picker("Two-finger scroll up and down", selection: $settings.scrollAction) {
                    ForEach(ScrollAction.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                Toggle("Swipe sideways to skip tracks", isOn: $settings.swipeSkipsTracks)
                Toggle("Force click to play or pause", isOn: $settings.forceClickPlayPause)
            } header: {
                Text("Gestures")
            } footer: {
                Text("On the open island, swiping sideways moves between cards. A two-finger click opens a quick menu. Force click means pressing firmly until you feel a second click.")
                    .foregroundStyle(.secondary)
            }

            Section {
                Toggle("Smart order: what's live comes first", isOn: $settings.smartPageOrder)
                ForEach(Array(settings.pageOrder.enumerated()), id: \.element) { i, id in
                    CardRow(name: Self.cardName(id),
                            isOn: Binding(get: { !settings.hiddenPages.contains(id) },
                                          set: { on in
                                              if on { settings.hiddenPages.removeAll { $0 == id } }
                                              else if !settings.hiddenPages.contains(id) { settings.hiddenPages.append(id) }
                                          }),
                            canMoveUp: i > 0, canMoveDown: i < settings.pageOrder.count - 1,
                            move: { delta in
                                var o = settings.pageOrder
                                o.swapAt(i, i + delta)
                                withAnimation(.snappy) { settings.pageOrder = o }
                            })
                }
            } header: {
                Text("Cards")
            } footer: {
                Text("Swipe with two fingers on the open island to move between cards. With Smart order, music that's playing, a running timer, a meeting coming up or files on the shelf jump to the front; the rest follow your order.")
                    .foregroundStyle(.secondary)
            }

            Section {
                Toggle("Hide the island in full-screen apps", isOn: $settings.hideInFullScreen)
                Toggle("Still show volume and brightness", isOn: $settings.hudInFullScreen)
                    .disabled(!settings.hideInFullScreen)
            } header: {
                Text("Full Screen")
            } footer: {
                Text("Videos, games and full-screen spaces get the whole screen. The island comes back as soon as you leave full screen.")
                    .foregroundStyle(.secondary)
            }

            Section {
                Toggle("When the next track starts on its own", isOn: $settings.peekOnTrackChange)
                Toggle("When using media keys or headphone controls", isOn: $settings.peekOnMediaKey)
                Toggle("When headphones or speakers connect", isOn: $settings.peekOnRouteChange)
                LabeledContent("Stays visible") {
                    HStack {
                        Slider(value: $settings.peekDuration, in: 1.5...6, step: 0.5)
                            .frame(width: 160)
                        Text(String(format: "%.1f s", settings.peekDuration))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .frame(width: 44, alignment: .trailing)
                    }
                }
            } header: {
                Text("Peek")
            } footer: {
                Text("A short banner under the notch when something changes without you touching the island.")
                    .foregroundStyle(.secondary)
            }

            Section {
                Toggle("Show volume and brightness in the island", isOn: $settings.replaceSystemHUD)
                if settings.replaceSystemHUD {
                    // Re-checked every 2s so it flips to ✓ right after granting.
                    TimelineView(.periodic(from: .now, by: 2)) { _ in
                        if SystemKeyInterceptor.hasPermission {
                            Label("Accessibility access granted. macOS's own volume bar is hidden while the island runs.",
                                  systemImage: "checkmark.circle.fill")
                                .foregroundStyle(.green)
                                .font(.callout)
                        } else {
                            HStack {
                                Label("Needs Accessibility access to hide macOS's volume and brightness bar.",
                                      systemImage: "exclamationmark.triangle.fill")
                                    .foregroundStyle(.orange)
                                    .font(.callout)
                                Spacer()
                                Button("Grant Access…") { SystemKeyInterceptor.requestPermission() }
                            }
                        }
                    }
                }
            } header: {
                Text("System HUD")
            } footer: {
                Text("The island takes over the volume and brightness keys while it runs. If it quits, macOS's own bar comes back automatically. Hover the island while it shows to get both sliders.")
                    .foregroundStyle(.secondary)
            }

            Section("Calendar") {
                Toggle("Show upcoming meetings", isOn: $settings.calendarEnabled)
                Picker("Countdown starts", selection: $settings.calendarLeadMinutes) {
                    Text("5 minutes before").tag(5)
                    Text("10 minutes before").tag(10)
                    Text("15 minutes before").tag(15)
                    Text("30 minutes before").tag(30)
                }
                .disabled(!settings.calendarEnabled)
                Toggle("Announce when a meeting starts", isOn: $settings.calendarPeekAtStart)
                    .disabled(!settings.calendarEnabled)
            }

            Section {
                Toggle("File shelf", isOn: $settings.shelfEnabled)
            } header: {
                Text("Shelf")
            } footer: {
                Text("Drag files onto the notch to keep them for later or send them with AirDrop. Files stay where they are; the shelf only remembers them.")
                    .foregroundStyle(.secondary)
            }

            Section {
                Toggle("Camera and microphone dots", isOn: $settings.showPrivacyDots)
                Toggle("Notifications in the island", isOn: $settings.showNotifications)
                Toggle("Hide macOS's own banner when the island shows it", isOn: $settings.hideSystemBanners)
                    .disabled(!settings.showNotifications)
                Toggle("Focus on and off", isOn: $settings.showFocus)
                Toggle("Download progress", isOn: $settings.showDownloads)
                Toggle("Keyboard backlight", isOn: $settings.showKeyboardBacklight)
                Toggle("AirPods battery when they connect", isOn: $settings.showAirPodsBattery)
                Toggle("Synced lyrics in the player", isOn: $settings.showLyrics)
                Toggle("Trackpad haptics", isOn: $settings.haptics)
            } header: {
                Text("Live Activities")
            } footer: {
                Text("Notifications and Focus need Accessibility access. Lyrics come from LRCLIB (lrclib.net); only the song title, artist and length are sent.")
                    .foregroundStyle(.secondary)
            }

            Section("Battery") {
                Toggle("When the charger connects or disconnects", isOn: $settings.batteryShowPower)
                Toggle("When fully charged", isOn: $settings.batteryShowCharged)
                Toggle("Low battery alerts at 20%, 10% and 5%", isOn: $settings.batteryLowAlerts)
            }

            Section("Now Playing") {
                Picker("Hide when paused after", selection: $settings.pauseHideDelay) {
                    Text("10 seconds").tag(10.0)
                    Text("20 seconds").tag(20.0)
                    Text("1 minute").tag(60.0)
                    Text("5 minutes").tag(300.0)
                    Text("Never").tag(0.0)
                }
                Toggle("Show output and volume (scroll on the island to change volume)", isOn: $settings.showVolume)
                Toggle("Show virtual audio devices", isOn: $settings.showVirtualDevices)
                    .disabled(!settings.showVolume)
                Toggle("Show other apps playing audio", isOn: $settings.showAlsoPlaying)
                Toggle("Play one source at a time (pauses Spotify or Music when something else starts)",
                       isOn: $settings.onePlayerAtATime)
            }
        }
        .formStyle(.grouped)
        .frame(width: 460)
        // Scrolls inside a window that always fits the screen.
        .frame(height: min(640, (NSScreen.main?.visibleFrame.height ?? 700) - 60))
    }
}
