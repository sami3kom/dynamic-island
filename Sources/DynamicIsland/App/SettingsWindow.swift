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

private struct SettingsView: View {
    let controller: IslandController
    @Bindable private var settings = AppSettings.shared

    var body: some View {
        Form {
            Section("Appearance") {
                Picker("Style", selection: Binding(
                    get: { controller.stylePreference },
                    set: { controller.stylePreference = $0 }
                )) {
                    ForEach(IslandStylePreference.allCases, id: \.self) { Text($0.title).tag($0) }
                }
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
            }
        }
        .formStyle(.grouped)
        .frame(width: 460)
        .fixedSize(horizontal: false, vertical: true)
    }
}
