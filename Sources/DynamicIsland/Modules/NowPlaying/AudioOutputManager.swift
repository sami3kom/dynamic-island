import AudioToolbox
import CoreAudio
import Observation

/// System audio output: list devices, switch the default output, read/set
/// volume and mute. Stays in sync through CoreAudio property listeners
/// (keyboard volume keys, Control Center, plugging AirPods in…).
@MainActor
@Observable
final class AudioOutputManager {
    /// What kind of output a device is — drives its icon and subtitle.
    enum Kind: Equatable {
        case builtInSpeakers, headphoneJack
        case airpods, airpodsPro, airpodsMax, beats, bluetoothHeadphones, bluetoothSpeaker
        case homePod, homePodMini, appleTV, airplay
        case display, usb, virtual, other

        var symbol: String {
            switch self {
            case .builtInSpeakers: "laptopcomputer"
            case .headphoneJack: "headphones"
            case .airpods: "airpods"
            case .airpodsPro: "airpodspro"
            case .airpodsMax: "airpodsmax"
            case .beats: "beats.headphones"
            case .bluetoothHeadphones: "headphones"
            case .bluetoothSpeaker: "hifispeaker.fill"
            case .homePod: "homepod.fill"
            case .homePodMini: "homepodmini.fill"
            case .appleTV: "appletv.fill"
            case .airplay: "airplayaudio"
            case .display: "display"
            case .usb: "hifispeaker.fill"
            case .virtual: "waveform"
            case .other: "speaker.wave.2.fill"
            }
        }

        var subtitle: String {
            switch self {
            case .builtInSpeakers: "Built-in speakers"
            case .headphoneJack: "Headphone jack"
            case .airpods, .airpodsPro, .airpodsMax, .beats, .bluetoothHeadphones, .bluetoothSpeaker: "Bluetooth"
            case .homePod, .homePodMini, .appleTV, .airplay: "AirPlay"
            case .display: "Display"
            case .usb: "USB"
            case .virtual: "Virtual device"
            case .other: "Output"
            }
        }

        /// Personal / external outputs worth announcing when they connect.
        var isAnnounceable: Bool {
            switch self {
            case .builtInSpeakers, .virtual, .other, .display: false
            default: true
            }
        }
    }

    struct Device: Identifiable, Equatable {
        let id: AudioDeviceID
        let name: String
        let kind: Kind
        var symbol: String { kind.symbol }
    }

    /// All real outputs (virtual ones hidden unless enabled or currently in use).
    /// Computed, so toggling the setting updates the picker live.
    var devices: [Device] {
        let showVirtual = AppSettings.shared.showVirtualDevices
        return allDevices
            .filter { showVirtual || $0.kind != .virtual || $0.id == currentID }
            .sorted { Self.rank($0.kind) < Self.rank($1.kind) }
    }
    private(set) var currentID: AudioDeviceID = 0
    private(set) var volume: Float = 0          // 0…1
    private(set) var isMuted = false
    private(set) var canSetVolume = false

    var current: Device? { allDevices.first { $0.id == currentID } }

    /// One instance for the whole app (Now Playing + System HUD share it).
    static let shared = AudioOutputManager()

    /// Volume / mute changed from OUTSIDE the island (keys, Control Center…).
    @ObservationIgnored var onExternalVolumeChange: ((_ volume: Float, _ muted: Bool) -> Void)?

    /// Any change of output device or of its capabilities (volume settable…).
    @ObservationIgnored var onDeviceChange: (() -> Void)?

    /// Called when the default output changes (e.g. AirPods connected).
    /// `byUser` is true when the change came from our own picker.
    @ObservationIgnored var onRouteChange: ((Device, _ byUser: Bool) -> Void)?

    private var allDevices: [Device] = []
    @ObservationIgnored private var listenedDevices = Set<AudioDeviceID>()
    @ObservationIgnored private var started = false
    @ObservationIgnored private var localSetUntil = Date.distantPast
    @ObservationIgnored private var selectedByUserAt = Date.distantPast

    private static let system = AudioObjectID(kAudioObjectSystemObject)

    func start() {
        guard !started else { return }
        started = true
        refreshDevices()
        refreshDefault(announce: false)
        listen(Self.system, kAudioHardwarePropertyDevices, scope: kAudioObjectPropertyScopeGlobal) { [weak self] in
            self?.refreshDevices()
        }
        listen(Self.system, kAudioHardwarePropertyDefaultOutputDevice, scope: kAudioObjectPropertyScopeGlobal) { [weak self] in
            self?.refreshDefault(announce: true)
        }
    }

    // MARK: Actions

    func select(_ device: Device) {
        guard device.id != currentID else { return }
        selectedByUserAt = Date()
        var id = device.id
        var addr = Self.address(kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal)
        AudioObjectSetPropertyData(Self.system, &addr, 0, nil, UInt32(MemoryLayout<AudioDeviceID>.size), &id)
        // System sounds follow, like the Sound menu does.
        var sysAddr = Self.address(kAudioHardwarePropertyDefaultSystemOutputDevice, kAudioObjectPropertyScopeGlobal)
        AudioObjectSetPropertyData(Self.system, &sysAddr, 0, nil, UInt32(MemoryLayout<AudioDeviceID>.size), &id)
    }

    func setVolume(_ value: Float) {
        let v = min(max(value, 0), 1)
        localSetUntil = Date().addingTimeInterval(0.4)
        volume = v
        var scalar = Float32(v)
        var addr = Self.address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyScopeOutput)
        AudioObjectSetPropertyData(currentID, &addr, 0, nil, UInt32(MemoryLayout<Float32>.size), &scalar)
        if isMuted, v > 0 { setMuted(false) }
    }

    func toggleMute() { setMuted(!isMuted) }

    func setMute(_ muted: Bool) { setMuted(muted) }

    private func setMuted(_ muted: Bool) {
        var m: UInt32 = muted ? 1 : 0
        var addr = Self.address(kAudioDevicePropertyMute, kAudioDevicePropertyScopeOutput)
        guard AudioObjectHasProperty(currentID, &addr) else { return }
        AudioObjectSetPropertyData(currentID, &addr, 0, nil, UInt32(MemoryLayout<UInt32>.size), &m)
        isMuted = muted
    }

    // MARK: Refresh

    private func refreshDevices() {
        let list = Self.deviceIDs().compactMap { id -> Device? in
            guard Self.outputChannels(id) > 0, !Self.isHidden(id) else { return nil }
            let name = Self.name(id)
            return Device(id: id, name: name, kind: Self.kind(name: name, transport: Self.transport(id)))
        }
        if list != allDevices { allDevices = list }
    }

    private static func rank(_ k: Kind) -> Int {
        switch k {
        case .builtInSpeakers, .headphoneJack: 0
        case .airpods, .airpodsPro, .airpodsMax, .beats, .bluetoothHeadphones, .bluetoothSpeaker: 1
        case .homePod, .homePodMini, .appleTV, .airplay: 2
        case .display, .usb, .other: 3
        case .virtual: 4
        }
    }

    private func refreshDefault(announce: Bool) {
        var id = AudioDeviceID(0)
        _ = Self.read(Self.system, kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal, &id)
        let changed = id != currentID
        currentID = id
        refreshDevices()
        refreshVolume()
        onDeviceChange?()
        if announce, changed, let dev = current {
            onRouteChange?(dev, Date().timeIntervalSince(selectedByUserAt) < 2)
        }
        guard id != 0, !listenedDevices.contains(id) else { return }
        listenedDevices.insert(id)
        let update: () -> Void = { [weak self] in
            guard let self, self.currentID == id else { return }
            self.refreshVolume()
        }
        listen(id, kAudioHardwareServiceDeviceProperty_VirtualMainVolume, scope: kAudioDevicePropertyScopeOutput, update)
        listen(id, kAudioDevicePropertyMute, scope: kAudioDevicePropertyScopeOutput, update)
    }

    private func refreshVolume() {
        var addr = Self.address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyScopeOutput)
        var settable: DarwinBoolean = false
        if AudioObjectHasProperty(currentID, &addr),
           AudioObjectIsPropertySettable(currentID, &addr, &settable) == noErr {
            canSetVolume = settable.boolValue
        } else {
            canSetVolume = false
        }
        let before = (volume, isMuted)
        let isLocal = Date() < localSetUntil
        if !isLocal {
            var v = Float32(0)
            if Self.read(currentID, kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyScopeOutput, &v) {
                volume = v
            }
        }
        var m = UInt32(0)
        isMuted = Self.read(currentID, kAudioDevicePropertyMute, kAudioDevicePropertyScopeOutput, &m) && m == 1
        if started, !isLocal, abs(before.0 - volume) > 0.001 || before.1 != isMuted {
            onExternalVolumeChange?(volume, isMuted)
        }
    }

    // MARK: Classification

    private static func kind(name: String, transport: UInt32) -> Kind {
        let n = name.lowercased()
        if n.contains("airpods max") { return .airpodsMax }
        if n.contains("airpods pro") { return .airpodsPro }
        if n.contains("airpods") { return .airpods }
        if n.contains("beats") || n.contains("powerbeats") { return .beats }
        if n.contains("homepod mini") { return .homePodMini }
        if n.contains("homepod") { return .homePod }
        if n.contains("apple tv") { return .appleTV }
        // Virtual drivers often report odd transports; catch the usual suspects by name.
        let virtualNames = ["blackhole", "soundflower", "loopback", "teams audio", "zoomaudio", "zoom audio",
                            "background music", "ui sounds", "krisp", "camo", "obs", "aggregate", "multi-output"]
        if virtualNames.contains(where: { n.contains($0) }) { return .virtual }

        switch transport {
        case kAudioDeviceTransportTypeBuiltIn:
            return (n.contains("headphone") || n.contains("casque")) ? .headphoneJack : .builtInSpeakers
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE:
            return (n.contains("speaker") || n.contains("boom") || n.contains("flip") || n.contains("sonos"))
                ? .bluetoothSpeaker : .bluetoothHeadphones
        case kAudioDeviceTransportTypeAirPlay:
            return .airplay
        case kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort:
            return .display
        case kAudioDeviceTransportTypeUSB, kAudioDeviceTransportTypeThunderbolt:
            return .usb
        case kAudioDeviceTransportTypeVirtual, kAudioDeviceTransportTypeAggregate, kAudioDeviceTransportTypeAutoAggregate:
            return .virtual
        default:
            return .other
        }
    }

    // MARK: CoreAudio helpers

    private func listen(_ obj: AudioObjectID, _ sel: AudioObjectPropertySelector,
                        scope: AudioObjectPropertyScope, _ action: @escaping () -> Void) {
        var addr = Self.address(sel, scope)
        AudioObjectAddPropertyListenerBlock(obj, &addr, DispatchQueue.main) { _, _ in
            MainActor.assumeIsolated { action() }
        }
    }

    private static func address(_ sel: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: sel, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    private static func read<T>(_ obj: AudioObjectID, _ sel: AudioObjectPropertySelector,
                                _ scope: AudioObjectPropertyScope, _ value: inout T) -> Bool {
        var addr = address(sel, scope)
        guard AudioObjectHasProperty(obj, &addr) else { return false }
        var size = UInt32(MemoryLayout<T>.size)
        return withUnsafeMutablePointer(to: &value) {
            AudioObjectGetPropertyData(obj, &addr, 0, nil, &size, $0) == noErr
        }
    }

    private static func deviceIDs() -> [AudioDeviceID] {
        var addr = address(kAudioHardwarePropertyDevices, kAudioObjectPropertyScopeGlobal)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &addr, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(system, &addr, 0, nil, &size, &ids) == noErr else { return [] }
        return ids
    }

    private static func outputChannels(_ id: AudioDeviceID) -> Int {
        var addr = address(kAudioDevicePropertyStreamConfiguration, kAudioDevicePropertyScopeOutput)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &addr, 0, nil, &size) == noErr, size > 0 else { return 0 }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, raw) == noErr else { return 0 }
        let list = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        return list.reduce(0) { $0 + Int($1.mNumberChannels) }
    }

    private static func isHidden(_ id: AudioDeviceID) -> Bool {
        var v = UInt32(0)
        return read(id, kAudioDevicePropertyIsHidden, kAudioObjectPropertyScopeGlobal, &v) && v == 1
    }

    private static func name(_ id: AudioDeviceID) -> String {
        var cf: Unmanaged<CFString>?
        guard read(id, kAudioObjectPropertyName, kAudioObjectPropertyScopeGlobal, &cf), let s = cf else { return "Output" }
        return s.takeRetainedValue() as String
    }

    private static func transport(_ id: AudioDeviceID) -> UInt32 {
        var t = UInt32(0)
        _ = read(id, kAudioDevicePropertyTransportType, kAudioObjectPropertyScopeGlobal, &t)
        return t
    }
}
