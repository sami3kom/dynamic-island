import Foundation

/// Work that talks to OTHER processes (Accessibility, CoreMediaIO,
/// CoreBrightness…) runs here, never on the main thread. A slow or hung app
/// can then never freeze the island, swallow clicks at the top of the
/// screen, or delay the volume keys.
enum Background {
    static let queue = DispatchQueue(label: "dynamicisland.background", qos: .userInitiated)

    /// Run `work` off the main thread, then hand the result back on main.
    static func run<T>(_ work: @escaping @Sendable () -> T, then: @escaping @MainActor (T) -> Void) {
        queue.async {
            let box = UncheckedBox(work())
            DispatchQueue.main.async { MainActor.assumeIsolated { then(box.value) } }
        }
    }
}

/// Carries non-Sendable values (AX elements, images) across the hop.
struct UncheckedBox<T>: @unchecked Sendable {
    let value: T
    init(_ v: T) { value = v }
}

/// Accessibility calls into another app give up after this long (default is 6 s).
let axTimeout: Float = 0.3
