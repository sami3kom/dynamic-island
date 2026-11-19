import Foundation
import IOKit

/// Batteries of things connected to this Mac that a Mac app is allowed to
/// read: Magic Keyboard / Mouse / Trackpad (IOKit) and AirPods (system
/// report). iPhone and Apple Watch levels are kept private by macOS.
enum AccessoryBatteries {
    struct Accessory: Identifiable, Equatable, Sendable {
        var id: String { name }
        let name: String
        let percent: Int
        let symbol: String
    }

    static func fetch() async -> [Accessory] {
        async let hid = Task.detached(priority: .utility) { hidDevices() }.value
        var list = await hid
        if let pods = await AirPodsBattery.fetch(deviceName: "AirPods") {
            let parts = [pods.left, pods.right].compactMap { $0 }
            if let level = parts.min() ?? pods.single {
                list.append(Accessory(name: "AirPods", percent: level, symbol: "airpodspro"))
            }
            if let c = pods.caseLevel { list.append(Accessory(name: "AirPods Case", percent: c, symbol: "airpodspro.chargingcase.wireless.fill")) }
        }
        return list
    }

    /// Bluetooth HID accessories report "BatteryPercent".
    private static func hidDevices() -> [Accessory] {
        var out: [Accessory] = []
        var iter: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("AppleDeviceManagementHIDEventService"), &iter) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iter) }
        var service = IOIteratorNext(iter)
        while service != 0 {
            defer { IOObjectRelease(service); service = IOIteratorNext(iter) }
            guard let pct = IORegistryEntryCreateCFProperty(service, "BatteryPercent" as CFString, kCFAllocatorDefault, 0)?
                    .takeRetainedValue() as? Int,
                  let name = IORegistryEntryCreateCFProperty(service, "Product" as CFString, kCFAllocatorDefault, 0)?
                    .takeRetainedValue() as? String,
                  !out.contains(where: { $0.name == name }) else { continue }
            let lower = name.lowercased()
            let symbol = lower.contains("keyboard") ? "keyboard" : lower.contains("trackpad") ? "rectangle.and.hand.point.up.left" : lower.contains("mouse") ? "magicmouse" : "battery.75percent"
            out.append(Accessory(name: name, percent: pct, symbol: symbol))
        }
        return out
    }
}
