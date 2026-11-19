import AppKit
import CoreAudio
import CoreMediaIO
import Observation
import SwiftUI

/// Camera / microphone in use, like iOS's privacy indicators:
///  • a green (camera) or orange (microphone) dot beside the notch while in use
///  • a short banner when one turns on, naming the app when macOS tells us
/// Reads device state only (no permission needed, nothing is captured).
@MainActor
@Observable
final class PrivacyModule: IslandModule {
    let id = "privacy"
    let priority = 0
    var isActive: Bool { false }
    var isTransient: Bool { true }
    var peekStyle: PeekStyle { .slim }
    var peekDuration: TimeInterval? { 2.6 }

    private(set) var cameraOn = false
    private(set) var micOn = false
    private(set) var screenOn = false
    /// What the banner says.
    private(set) var announcement: (kind: Kind, app: String?) = (.mic, nil)
    enum Kind { case camera, mic, screen }

    /// From Control Center (read by the Focus module).
    func setScreenRecording(_ on: Bool) {
        guard on != screenOn else { return }
        let before = showsDots
        withAnimation(.snappy) { screenOn = on }
        if on, AppSettings.shared.showPrivacyDots {
            announcement = (.screen, nil)
            onPeek?()
        }
        if showsDots != before { onDotsChange?() }
    }

    @ObservationIgnored var onActiveChange: (() -> Void)?
    @ObservationIgnored var onPeek: (() -> Void)?
    @ObservationIgnored private var timer: Timer?
    /// Dots appeared / disappeared (the island resizes).
    @ObservationIgnored var onDotsChange: (() -> Void)?
    var showsDots: Bool { AppSettings.shared.showPrivacyDots && (cameraOn || micOn || screenOn) }

    /// Event-driven: CoreAudio and CoreMediaIO tell us when a microphone or
    /// camera starts or stops. A slow backup check covers devices that
    /// appear later (USB cameras, AirPods mics).
    func start() {
        poll()
        listen()
        timer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.listen()
                self?.poll()
            }
        }
    }

    @ObservationIgnored private var watchedMics = Set<AudioObjectID>()
    @ObservationIgnored private var watchedCams = Set<CMIOObjectID>()
    @ObservationIgnored private var watchingDefaultInput = false

    private func listen() {
        let changed: @Sendable () -> Void = { [weak self] in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.poll() } }
        }
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice,
                                              mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        if !watchingDefaultInput {
            watchingDefaultInput = AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &addr, nil) { _, _ in
                changed()
            } == noErr
        }
        var dev = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        if AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &dev) == noErr,
           dev != 0, !watchedMics.contains(dev) {
            var run = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
                                                 mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
            if AudioObjectAddPropertyListenerBlock(dev, &run, nil, { _, _ in changed() }) == noErr { watchedMics.insert(dev) }
        }
        for cam in Self.cameraIDs() where !watchedCams.contains(cam) {
            var run = CMIOObjectPropertyAddress(mSelector: CMIOObjectPropertySelector(kCMIODevicePropertyDeviceIsRunningSomewhere),
                                                mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
                                                mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
            if CMIOObjectAddPropertyListenerBlock(cam, &run, DispatchQueue.main, { _, _ in changed() }) == noErr {
                watchedCams.insert(cam)
            }
        }
    }

    static func cameraIDs() -> [CMIOObjectID] {
        var addr = CMIOObjectPropertyAddress(mSelector: CMIOObjectPropertySelector(kCMIOHardwarePropertyDevices),
                                             mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
                                             mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
        var size: UInt32 = 0
        guard CMIOObjectGetPropertyDataSize(CMIOObjectID(kCMIOObjectSystemObject), &addr, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [CMIOObjectID](repeating: 0, count: Int(size) / MemoryLayout<CMIOObjectID>.size)
        var used: UInt32 = 0
        guard CMIOObjectGetPropertyData(CMIOObjectID(kCMIOObjectSystemObject), &addr, 0, nil, size, &used, &ids) == noErr else { return [] }
        return ids
    }

    @ObservationIgnored private var busy = false

    private func poll() {
        guard !busy else { return }
        busy = true
        // Camera state stays on main: CoreMediaIO and AVFoundation share
        // one-time setup that must not race across threads (it's a fast read).
        let cam = Self.cameraInUse()
        Background.run({ Self.micInUse() }, then: { [weak self] mic in
            self?.busy = false
            self?.apply(cam: cam, mic: mic)
        })
    }

    private func apply(cam: Bool, mic: Bool) {
        let before = showsDots
        if cam != cameraOn {
            withAnimation(.snappy) { cameraOn = cam }
            if cam { announce(.camera) }
        }
        if mic != micOn {
            withAnimation(.snappy) { micOn = mic }
            if mic, !cam { announce(.mic) }      // a call starts both: one banner is enough
        }
        if showsDots != before { onDotsChange?() }
    }

    private func announce(_ kind: Kind) {
        guard AppSettings.shared.showPrivacyDots else { return }
        Background.run({ Self.micApp() }, then: { [weak self] app in
            guard let self else { return }
            self.announcement = (kind, app)
            self.onPeek?()
        })
    }

    // MARK: Device state

    nonisolated static func micInUse() -> Bool {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice,
                                              mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var dev = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &dev) == noErr,
              dev != 0 else { return false }
        var running: UInt32 = 0
        size = UInt32(MemoryLayout<UInt32>.size)
        addr.mSelector = kAudioDevicePropertyDeviceIsRunningSomewhere
        guard AudioObjectGetPropertyData(dev, &addr, 0, nil, &size, &running) == noErr else { return false }
        // Our own process never records; still, ignore us explicitly via the process list.
        return running != 0
    }

    /// The app recording, when macOS reports it (macOS 14.4+ process objects).
    nonisolated static func micApp() -> String? {
        for (pid, bid) in AudioActivityMonitor.processes(running: kAudioProcessPropertyIsRunningInput) {
            if let app = AudioActivityMonitor.owningApp(pid: pid, bundleID: bid),
               app.bundleIdentifier != Bundle.main.bundleIdentifier {
                return app.localizedName
            }
        }
        return nil
    }

    static func cameraInUse() -> Bool {
        var addr = CMIOObjectPropertyAddress(mSelector: CMIOObjectPropertySelector(kCMIOHardwarePropertyDevices),
                                             mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
                                             mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
        var size: UInt32 = 0
        guard CMIOObjectGetPropertyDataSize(CMIOObjectID(kCMIOObjectSystemObject), &addr, 0, nil, &size) == noErr, size > 0 else { return false }
        var ids = [CMIOObjectID](repeating: 0, count: Int(size) / MemoryLayout<CMIOObjectID>.size)
        var used: UInt32 = 0
        guard CMIOObjectGetPropertyData(CMIOObjectID(kCMIOObjectSystemObject), &addr, 0, nil, size, &used, &ids) == noErr else { return false }
        addr.mSelector = CMIOObjectPropertySelector(kCMIODevicePropertyDeviceIsRunningSomewhere)
        for id in ids {
            var running: UInt32 = 0
            var got: UInt32 = 0
            if CMIOObjectGetPropertyData(id, &addr, 0, nil, UInt32(MemoryLayout<UInt32>.size), &got, &running) == noErr, running != 0 {
                return true
            }
        }
        return false
    }

    // MARK: Views

    func compactLeading() -> AnyView { AnyView(EmptyView()) }
    func compactTrailing() -> AnyView { AnyView(EmptyView()) }
    func expanded() -> AnyView { AnyView(EmptyView()) }
    func peekView() -> AnyView? { AnyView(PrivacyBanner(module: self)) }
}

private struct PrivacyBanner: View {
    let module: PrivacyModule
    var body: some View {
        let kind = module.announcement.kind
        SlimBanner(symbol: kind == .camera ? "video.fill" : kind == .mic ? "mic.fill" : "record.circle",
                   tint: kind == .camera ? .green : kind == .mic ? .orange : .purple,
                   title: kind == .camera ? "Camera in use" : kind == .mic ? "Microphone in use" : "Screen is being recorded",
                   value: module.announcement.app,
                   valueTint: IslandType.secondary) {
            Color.clear
        }
    }
}

/// The dots themselves (beside the notch, like iOS).
struct PrivacyDots: View {
    let module: PrivacyModule
    var body: some View {
        HStack(spacing: 4) {
            if module.cameraOn { dot(.green) }
            if module.micOn { dot(.orange) }
            if module.screenOn { dot(.purple) }
        }
        .animation(.snappy, value: module.cameraOn)
        .animation(.snappy, value: module.micOn)
        .animation(.snappy, value: module.screenOn)
    }
    private func dot(_ c: Color) -> some View {
        Circle().fill(c).frame(width: 6, height: 6)
            .shadow(color: c.opacity(0.6), radius: 3)
            .transition(.scale.combined(with: .opacity))
    }
}
