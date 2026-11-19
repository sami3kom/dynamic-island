import AppKit
import Observation
import SwiftUI

/// Downloads in progress (Safari, Chrome-family, Firefox, AirDrop into
/// Downloads): a ring in the band while it runs, a banner when it lands.
@MainActor
@Observable
final class DownloadsModule: IslandModule {
    struct Item: Equatable {
        let path: String
        let name: String            // final name (without .crdownload / .download)
        var bytes: Int64
        var total: Int64?           // nil = unknown (ring spins)
        var fraction: Double? { total.flatMap { $0 > 0 ? min(1, Double(bytes) / Double($0)) : nil } }
    }

    let id = "downloads"
    let priority = 42                     // below music → bubble while music plays
    private(set) var active: Item?
    private(set) var finished: URL?

    var isActive: Bool { active != nil && AppSettings.shared.showDownloads }
    var compactSideWidth: CGFloat? { 66 }
    var peekDuration: TimeInterval? { 3.5 }

    @ObservationIgnored var onActiveChange: (() -> Void)?
    @ObservationIgnored var onPeek: (() -> Void)?
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var source: DispatchSourceFileSystemObject?
    /// Folder to watch (tests can point it elsewhere).
    @ObservationIgnored var folder = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first!

    private static let partialExtensions = ["crdownload", "download", "part", "partial", "opdownload"]

    func start() {
        watch()
        scan()
    }

    func watch() {
        source?.cancel()
        let fd = open(folder.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename], queue: .main)
        src.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.scan() } }
        src.setCancelHandler { close(fd) }
        src.resume()
        source = src
    }

    private func scan() {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        let partials = names.filter { Self.partialExtensions.contains(($0 as NSString).pathExtension.lowercased()) }
        let wasActive = isActive
        if let p = partials.sorted().last {
            let path = folder.appendingPathComponent(p).path
            var item = Item(path: path, name: (p as NSString).deletingPathExtension, bytes: Self.size(path), total: nil)
            if p.hasSuffix(".download") { (item.bytes, item.total) = Self.safariProgress(path, fallback: item.bytes) }
            if item != active { withAnimation(.snappy) { active = item } }
        } else if let done = active {
            // Finished (renamed to its final name) or cancelled (gone).
            let final = folder.appendingPathComponent(done.name)
            withAnimation(.snappy) { active = nil }
            if FileManager.default.fileExists(atPath: final.path), AppSettings.shared.showDownloads {
                finished = final
                onPeek?()
            }
        }
        if wasActive != isActive { onActiveChange?() }
        // Progress ticks only while something downloads; otherwise the folder
        // watcher wakes us (zero work when idle).
        if active != nil, timer == nil {
            timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.scan() }
            }
        } else if active == nil {
            timer?.invalidate()
            timer = nil
        }
    }

    func revealFinished() {
        if let f = finished { NSWorkspace.shared.activateFileViewerSelecting([f]) }
    }

    private static func size(_ path: String) -> Int64 {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir) else { return 0 }
        if !isDir.boolValue {
            return ((try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? NSNumber)?.int64Value ?? 0
        }
        let e = FileManager.default.enumerator(atPath: path)
        var total: Int64 = 0
        while let f = e?.nextObject() as? String {
            total += ((try? FileManager.default.attributesOfItem(atPath: path + "/" + f))?[.size] as? NSNumber)?.int64Value ?? 0
        }
        return total
    }

    /// Safari keeps progress in the .download bundle's Info.plist.
    private static func safariProgress(_ path: String, fallback: Int64) -> (Int64, Int64?) {
        guard let d = NSDictionary(contentsOfFile: path + "/Info.plist") else { return (fallback, nil) }
        let done = (d["DownloadEntryProgressBytesSoFar"] as? NSNumber)?.int64Value ?? fallback
        let total = (d["DownloadEntryProgressTotalToLoad"] as? NSNumber)?.int64Value
        return (done, total)
    }

    // MARK: Views

    func compactLeading() -> AnyView { AnyView(DownloadLeading(module: self)) }
    func compactTrailing() -> AnyView { AnyView(DownloadTrailing(module: self)) }
    func expanded() -> AnyView { AnyView(EmptyView()) }
    func peekView() -> AnyView? { finished.map { AnyView(DownloadDoneBanner(url: $0)) } }
    func minimalView() -> AnyView? { AnyView(DownloadRing(fraction: active?.fraction).frame(width: 17, height: 17)) }
}

private struct DownloadRing: View {
    let fraction: Double?
    @State private var spin = false
    var body: some View {
        ZStack {
            Circle().stroke(Color.blue.opacity(0.25), lineWidth: 2)
            Circle()
                .trim(from: 0, to: fraction ?? 0.28)
                .stroke(Color.blue, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                .rotationEffect(.degrees(fraction == nil ? (spin ? 270 : -90) : -90))
                .animation(fraction == nil && !Motion.reduce ? .linear(duration: 1).repeatForever(autoreverses: false) : .snappy, value: spin)
                .animation(.snappy, value: fraction)
            Image(systemName: "arrow.down")
                .font(.system(size: 7, weight: .heavy))
                .foregroundStyle(.blue)
        }
        .onAppear { spin = true }
    }
}

private struct DownloadLeading: View {
    let module: DownloadsModule
    var body: some View {
        GeometryReader { geo in
            let h = geo.size.height
            let inset = ((h - h * 0.68) / 2).rounded()
            DownloadRing(fraction: module.active?.fraction)
                .frame(width: h * 0.62, height: h * 0.62)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .padding(.leading, inset + 4)
        }
    }
}

private struct DownloadTrailing: View {
    let module: DownloadsModule
    var body: some View {
        GeometryReader { geo in
            let h = geo.size.height
            let inset = ((h - h * 0.68) / 2).rounded()
            Text(label)
                .font(.system(size: h * 0.4, weight: .semibold).monospacedDigit())
                .foregroundStyle(.blue)
                .lineLimit(1)
                .fixedSize()
                .contentTransition(.numericText())
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
                .padding(.trailing, inset + 6)
        }
    }
    private var label: String {
        guard let a = module.active else { return "" }
        if let f = a.fraction { return "\(Int(f * 100))%" }
        return ByteCountFormatter.string(fromByteCount: a.bytes, countStyle: .file)
    }
}

private struct DownloadDoneBanner: View {
    let url: URL
    var body: some View {
        RichBanner(title: url.lastPathComponent, subtitle: "Downloaded") {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable()
        } accessory: {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 16))
                .foregroundStyle(.blue)
        }
    }
}
