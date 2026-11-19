import AppKit
import Observation
import SwiftUI
import UniformTypeIdentifiers

/// Module 5: File Shelf.
///  • Drag files toward the notch → the island opens on two drop targets:
///    Shelf (keep for later) and AirDrop (send right away).
///  • Shelf keeps REFERENCES to the files (nothing is copied or moved); it
///    survives relaunch, and files that disappear are pruned.
///  • Drag items back out to any app or folder; click to open; context menu
///    for Reveal in Finder / AirDrop / Remove; AirDrop all; Clear.
@MainActor
@Observable
final class ShelfModule: IslandModule {
    struct Item: Identifiable, Equatable {
        let url: URL
        var id: String { url.path }
        var name: String { url.lastPathComponent }
        var icon: NSImage { NSWorkspace.shared.icon(forFile: url.path) }
    }

    let id = "shelf"
    let priority = 20                       // lowest: only shows when nothing else does

    private(set) var items: [Item] = []
    /// A file drag is in progress over the island (drop targets shown).
    private(set) var isDropMode = false
    /// Which drop target the drag is over (for highlighting).
    var hoveringTarget: DropTarget?

    enum DropTarget { case shelf, airdrop }

    @ObservationIgnored var onActiveChange: (() -> Void)?
    @ObservationIgnored var onPeek: (() -> Void)?

    private var settings: AppSettings { AppSettings.shared }
    private static let storeKey = "shelfItems"

    var isActive: Bool { settings.shelfEnabled && !items.isEmpty }
    var pageTitle: String? { "Shelf" }
    var isAvailableAsPage: Bool { settings.shelfEnabled }
    var consumesHorizontalScroll: Bool { items.count > 4 }

    func start() {
        let paths = UserDefaults.standard.stringArray(forKey: Self.storeKey) ?? []
        items = paths.map { URL(fileURLWithPath: $0) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
            .map(Item.init)
        if items.count != paths.count { save() }
        onActiveChange?()
    }

    // MARK: Drag mode (driven by the controller's drag detection)

    func setDropMode(_ on: Bool) {
        guard on != isDropMode else { return }
        withAnimation(.snappy) {
            isDropMode = on
            if !on { hoveringTarget = nil }
        }
    }

    // MARK: Adding / removing

    func add(_ urls: [URL]) {
        let wasActive = isActive
        let existing = Set(items.map(\.id))
        let new = urls.filter { !existing.contains($0.path) }.map(Item.init)
        guard !new.isEmpty else { return }
        withAnimation(.snappy) { items.append(contentsOf: new) }
        save()
        if wasActive != isActive { onActiveChange?() }
    }

    func remove(_ item: Item) {
        let wasActive = isActive
        withAnimation(.snappy) { items.removeAll { $0.id == item.id } }
        save()
        if wasActive != isActive { onActiveChange?() }
    }

    func clear() {
        withAnimation(.snappy) { items.removeAll() }
        save()
        onActiveChange?()
    }

    private func save() {
        UserDefaults.standard.set(items.map(\.url.path), forKey: Self.storeKey)
    }

    // MARK: Actions

    func open(_ item: Item) { NSWorkspace.shared.open(item.url) }

    func reveal(_ item: Item) { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }

    func airDrop(_ urls: [URL]) {
        guard !urls.isEmpty, let service = NSSharingService(named: .sendViaAirDrop) else { return }
        NSApp.activate(ignoringOtherApps: true)   // the AirDrop picker needs a key window
        service.perform(withItems: urls)
    }

    /// Loads file URLs from a drop and routes them to the target.
    func handleDrop(_ providers: [NSItemProvider], target: DropTarget) -> Bool {
        let fileProviders = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        guard !fileProviders.isEmpty else { return false }
        let group = DispatchGroup()
        let lock = NSLock()
        var urls: [URL] = []
        for p in fileProviders {
            group.enter()
            _ = p.loadObject(ofClass: URL.self) { url, _ in
                if let url, url.isFileURL { lock.withLock { urls.append(url) } }
                group.leave()
            }
        }
        group.notify(queue: .main) { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                switch target {
                case .shelf: self.add(urls)
                case .airdrop: self.airDrop(urls)
                }
                self.setDropMode(false)
            }
        }
        return true
    }

    // MARK: Dev hooks

    func debugAddSamples() {
        let candidates = ["~/Desktop", "~/Downloads", "~/Documents"].map { NSString(string: $0).expandingTildeInPath }
        var urls: [URL] = []
        for dir in candidates {
            let list = (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []
            for name in list where !name.hasPrefix(".") {
                urls.append(URL(fileURLWithPath: dir).appendingPathComponent(name))
                if urls.count >= 4 { break }
            }
            if urls.count >= 4 { break }
        }
        add(urls)
    }

    // MARK: Views

    func compactLeading() -> AnyView { AnyView(ShelfCompactLeading()) }
    func compactTrailing() -> AnyView { AnyView(ShelfCompactTrailing(count: items.count)) }
    func expanded() -> AnyView { AnyView(ShelfExpanded(shelf: self)) }
}
