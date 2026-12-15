import AppKit
import SwiftUI

/// Settings window (gear on the open island, menu bar icon → Settings…, two-finger click menu, or ⌘,).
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

/// The cards, in order, each with on/off. Grab a row by its name or grip and
/// drag it: the others slide out of the way as you go (like iOS).
/// Built as ONE form row with its own gesture, because the grouped Form's
/// list on macOS ignores .onMove.
private struct CardOrderList: View {
    @Bindable var settings: AppSettings
    let name: (String) -> String

    private let rowHeight: CGFloat = 32
    @State private var dragging: String?
    @State private var dragStartIndex = 0
    @State private var dragTranslation: CGFloat = 0

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(settings.pageOrder.enumerated()), id: \.element) { i, id in
                row(id: id, index: i)
                    .overlay(alignment: .top) {
                        if i > 0 && dragging == nil { Divider() }
                    }
                    .offset(y: dragging == id ? offset(for: i) : 0)
                    .zIndex(dragging == id ? 1 : 0)
            }
        }
    }

    /// Where the dragged row sits relative to its current slot.
    private func offset(for index: Int) -> CGFloat {
        dragTranslation - CGFloat(index - dragStartIndex) * rowHeight
    }

    private func row(id: String, index: Int) -> some View {
        let lifted = dragging == id
        return HStack(spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "line.3.horizontal")
                    .foregroundStyle(lifted ? .secondary : .tertiary)
                Text(name(id))
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
            .onHover { inside in
                if inside { NSCursor.openHand.push() } else { NSCursor.pop() }
            }
            .gesture(
                DragGesture(minimumDistance: 2, coordinateSpace: .global)
                    .onChanged { v in drag(id: id, translation: v.translation.height) }
                    .onEnded { _ in
                        withAnimation(.snappy) { dragging = nil; dragTranslation = 0 }
                        NSCursor.pop()
                    }
            )
            Toggle(name(id), isOn: Binding(
                get: { !settings.hiddenPages.contains(id) },
                set: { on in
                    if on { settings.hiddenPages.removeAll { $0 == id } }
                    else if !settings.hiddenPages.contains(id) { settings.hiddenPages.append(id) }
                }))
                .labelsHidden()
                .toggleStyle(.switch)
        }
        .frame(height: rowHeight)
        .background {
            if lifted {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(.background.secondary)
                    .shadow(color: .black.opacity(0.25), radius: 6, y: 2)
                    .padding(.horizontal, -8)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityHint("Use the Move Up and Move Down actions to change its place")
        .accessibilityAction(named: "Move Up") { move(id, by: -1) }
        .accessibilityAction(named: "Move Down") { move(id, by: 1) }
    }

    private func drag(id: String, translation: CGFloat) {
        guard let index = settings.pageOrder.firstIndex(of: id) else { return }
        if dragging != id {
            dragging = id
            dragStartIndex = index
            NSCursor.closedHand.push()
        }
        dragTranslation = translation
        // Past half a row: swap with the neighbour (may need several on a fast drag).
        var current = index
        var o = offset(for: current)
        while o > rowHeight / 2, current < settings.pageOrder.count - 1 {
            withAnimation(.snappy) { settings.pageOrder.swapAt(current, current + 1) }
            current += 1
            o = offset(for: current)
        }
        while o < -rowHeight / 2, current > 0 {
            withAnimation(.snappy) { settings.pageOrder.swapAt(current, current - 1) }
            current -= 1
            o = offset(for: current)
        }
    }

    private func move(_ id: String, by delta: Int) {
        guard let i = settings.pageOrder.firstIndex(of: id) else { return }
        let j = i + delta
        guard settings.pageOrder.indices.contains(j) else { return }
        withAnimation(.snappy) { settings.pageOrder.swapAt(i, j) }
    }
}

private struct SettingsView: View {
    static func cardName(_ id: String) -> String {
        switch id {
        case "nowPlaying": "Now Playing"
        case "claude": "Claude Code"
        case "activities": "Live Activities"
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
    @State private var claudeError: String?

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
                Picker("Second activity", selection: $settings.bubbleOnLeft) {
                    Text("Left of the island").tag(true)
                    Text("Right of the island").tag(false)
                }
                Toggle("Open when the pointer rests on the island", isOn: $settings.openOnHover)
                Picker("Opening speed", selection: $settings.hoverSpeed) {
                    ForEach(HoverSpeed.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .disabled(!settings.openOnHover)
            }

            Section {
                Toggle("Swipe sideways to skip tracks", isOn: $settings.swipeSkipsTracks)
                Toggle("Force click to play or pause", isOn: $settings.forceClickPlayPause)
            } header: {
                Text("Gestures")
            } footer: {
                Text("Scroll up on the island to close it. On the open island, swiping sideways moves between cards; with a mouse, turn the wheel (scrolling up on the first card closes the island). A two-finger click opens a quick menu. Force click means pressing firmly until you feel a second click.")
                    .foregroundStyle(.secondary)
            }

            Section {
                Toggle("Smart order", isOn: $settings.smartPageOrder)
                CardOrderList(settings: settings, name: Self.cardName)
            } header: {
                Text("Cards")
            } footer: {
                Text("Drag a card to change its place. Swipe with two fingers on the open island to move between cards. With Smart order, music that's playing, a running timer, a meeting coming up or files on the shelf jump to the front; the rest follow your order.")
                    .foregroundStyle(.secondary)
            }

            Section {
                Toggle("Show Claude Code chats", isOn: $settings.showClaudeCode)
                Toggle("Connect to Claude Code", isOn: Binding(
                    get: { settings.claudeConnected },
                    set: { on in
                        claudeError = on ? ClaudeSetup.connect() : ClaudeSetup.disconnect()
                        settings.claudeConnected = on && claudeError == nil
                    }))
                    .disabled(!settings.showClaudeCode)
                if let claudeError {
                    Text(claudeError).font(.callout).foregroundStyle(.orange)
                }
                Toggle("Banner when a chat needs you", isOn: $settings.claudeNeedsYouBanner)
                    .disabled(!settings.showClaudeCode)
                Toggle("Sound when a chat needs you", isOn: $settings.claudeSound)
                    .disabled(!settings.showClaudeCode)
                Toggle("Banner when a chat finishes", isOn: $settings.claudeDoneBanner)
                    .disabled(!settings.showClaudeCode)
                Toggle("Sound when a chat finishes", isOn: $settings.claudeDoneSound)
                    .disabled(!settings.showClaudeCode)
            } header: {
                Text("Claude Code")
            } footer: {
                Text("The island wakes up while a chat works and goes back to sleep when none does. Click a chat to bring its terminal forward. Connect adds the island's status line and permission hook to Claude Code's settings: your plan limits show on the card, and you can allow, deny or answer Claude's questions from the island. Your own status line keeps working. New chats pick it up.")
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
                Toggle("Output and volume", isOn: $settings.showVolume)
                Toggle("Show virtual audio devices", isOn: $settings.showVirtualDevices)
                    .disabled(!settings.showVolume)
                Toggle("Show other apps playing audio", isOn: $settings.showAlsoPlaying)
                Toggle("One source at a time", isOn: $settings.onePlayerAtATime)
            }
        }
        .formStyle(.grouped)
        .frame(width: 460)
        // Scrolls inside a window that always fits the screen.
        .frame(height: min(640, (NSScreen.main?.visibleFrame.height ?? 700) - 60))
    }
}
