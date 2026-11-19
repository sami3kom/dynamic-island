import QuickLookThumbnailing
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Compact (only when nothing else is showing)

struct ShelfCompactLeading: View {
    var body: some View {
        GeometryReader { geo in
            let h = geo.size.height
            let inset = ((h - h * 0.68) / 2).rounded()
            Image(systemName: "tray.full.fill")
                .font(.system(size: h * 0.4, weight: .semibold))
                .foregroundStyle(.white.opacity(0.85))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .padding(.leading, inset + 4)
        }
    }
}

struct ShelfCompactTrailing: View {
    let count: Int
    var body: some View {
        GeometryReader { geo in
            let h = geo.size.height
            let inset = ((h - h * 0.68) / 2).rounded()
            Text("\(count)")
                .font(.system(size: h * 0.42, weight: .semibold).monospacedDigit())
                .foregroundStyle(.white.opacity(0.85))
                .contentTransition(.numericText(value: Double(count)))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
                .padding(.trailing, inset + 6)
                .animation(.snappy, value: count)
        }
    }
}

// MARK: - Expanded

struct ShelfExpanded: View {
    let shelf: ShelfModule

    var body: some View {
        Group {
            if shelf.isDropMode {
                DropTargets(shelf: shelf)
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
            } else {
                ShelfCard(shelf: shelf)
                    .transition(.opacity)
            }
        }
        .animation(.snappy, value: shelf.isDropMode)
        // The whole card also accepts drops (lands on the shelf).
        .onDrop(of: [UTType.fileURL], isTargeted: nil) { providers in
            shelf.handleDrop(providers, target: .shelf)
        }
    }
}

/// Two big targets while a file drag is over the island.
private struct DropTargets: View {
    let shelf: ShelfModule

    var body: some View {
        HStack(spacing: 10) {
            target(.shelf, symbol: "tray.and.arrow.down.fill", title: "Shelf", subtitle: "Keep for later", tint: .white)
            target(.airdrop, symbol: "airplayaudio", title: "AirDrop", subtitle: "Send now", tint: .blue)
        }
        .frame(height: 96)
        .padding(.bottom, 2)
    }

    private func target(_ t: ShelfModule.DropTarget, symbol: String, title: String, subtitle: String, tint: Color) -> some View {
        let active = shelf.hoveringTarget == t
        return VStack(spacing: 6) {
            Image(systemName: t == .airdrop ? "dot.radiowaves.left.and.right" : symbol)
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(active ? tint : .white.opacity(0.7))
                .symbolEffect(.bounce, value: active)
                .frame(height: 30)   // same height for both icons → titles line up
            VStack(spacing: 1) {
                Text(title).font(.system(size: 12.5, weight: .semibold))
                Text(subtitle).font(.system(size: 10.5)).foregroundStyle(.white.opacity(0.5))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(active ? tint.opacity(0.18) : .white.opacity(0.05))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: active ? [] : [5, 4]))
                .foregroundStyle(active ? tint.opacity(0.8) : .white.opacity(0.25))
        )
        .scaleEffect(active ? 1.03 : 1)
        .animation(.spring(response: 0.3, dampingFraction: 0.75), value: active)
        .onDrop(of: [UTType.fileURL], isTargeted: Binding(
            get: { shelf.hoveringTarget == t },
            set: { on in
                if on { shelf.hoveringTarget = t } else if shelf.hoveringTarget == t { shelf.hoveringTarget = nil }
            }
        )) { providers in
            shelf.handleDrop(providers, target: t)
        }
    }
}

/// The shelf contents: header with actions, then a row of file tiles.
private struct ShelfCard: View {
    let shelf: ShelfModule

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("Shelf").font(.system(size: 14, weight: .semibold))
                if !shelf.items.isEmpty {
                    Text(shelf.items.count == 1 ? "1 file" : "\(shelf.items.count) files")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.5))
                        .contentTransition(.numericText())
                }
                Spacer()
                if !shelf.items.isEmpty {
                    HeaderButton(symbol: "dot.radiowaves.left.and.right", help: "AirDrop all") {
                        shelf.airDrop(shelf.items.map(\.url))
                    }
                    HeaderButton(symbol: "xmark", help: "Clear the shelf") { shelf.clear() }
                }
            }

            if shelf.items.isEmpty {
                EmptyShelf()
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(shelf.items) { item in
                            FileTile(item: item, shelf: shelf)
                                .transition(.scale(scale: 0.6).combined(with: .opacity))
                        }
                    }
                    .padding(.vertical, 2)
                }
                .frame(height: 84)
                Text("Drag a file out to use it. Click to open.")
                    .font(.system(size: 10))
                    .foregroundStyle(.white.opacity(0.35))
            }
        }
        .padding(.top, 2)
    }
}

private struct EmptyShelf: View {
    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: "tray.and.arrow.down")
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(.white.opacity(0.55))
            Text("Drag files onto the notch to keep them here")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.white.opacity(0.55))
        }
        .frame(maxWidth: .infinity)
        .frame(height: 76)
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(style: StrokeStyle(lineWidth: 1.2, dash: [5, 4]))
                .foregroundStyle(.white.opacity(0.2))
        )
    }
}

private struct FileTile: View {
    let item: ShelfModule.Item
    let shelf: ShelfModule
    @State private var hover = false
    @State private var thumbnail: NSImage?

    var body: some View {
        VStack(spacing: 4) {
            Image(nsImage: thumbnail ?? item.icon)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 40, height: 40)
                .clipShape(RoundedRectangle(cornerRadius: thumbnail == nil ? 0 : 4, style: .continuous))
                .shadow(color: .black.opacity(thumbnail == nil ? 0 : 0.35), radius: 2, y: 1)
            Text(item.name)
                .font(.system(size: 10, weight: .medium))
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .truncationMode(.middle)
                .frame(width: 70)
        }
        .frame(width: 76, height: 80)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.white.opacity(hover ? 0.1 : 0.04)))
        .overlay(alignment: .topTrailing) {
            if hover {
                Button { shelf.remove(item) } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(.white.opacity(0.75), .black.opacity(0.6))
                }
                .buttonStyle(.plain)
                .offset(x: 4, y: -4)
                .help("Remove from shelf")
            }
        }
        .contentShape(Rectangle())
        .onHover { h in withAnimation(.easeOut(duration: 0.12)) { hover = h } }
        .onTapGesture { shelf.open(item) }
        .onDrag { NSItemProvider(contentsOf: item.url) ?? NSItemProvider() }
        .contextMenu {
            Button("Open") { shelf.open(item) }
            Button("Show in Finder") { shelf.reveal(item) }
            Button("AirDrop") { shelf.airDrop([item.url]) }
            Divider()
            Button("Remove from Shelf") { shelf.remove(item) }
        }
        .help(item.url.path)
        .task(id: item.id) { await loadThumbnail() }
    }

    /// Real preview (image, PDF page, video frame…) like Finder; icon until ready.
    private func loadThumbnail() async {
        let scale = NSScreen.main?.backingScaleFactor ?? 2
        let req = QLThumbnailGenerator.Request(fileAt: item.url, size: CGSize(width: 80, height: 80),
                                               scale: scale, representationTypes: .thumbnail)
        if let rep = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: req) {
            withAnimation(.easeOut(duration: 0.2)) { thumbnail = rep.nsImage }
        }
    }
}

private struct HeaderButton: View {
    let symbol: String
    let help: String
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white.opacity(hover ? 0.95 : 0.6))
                .frame(width: 24, height: 24)
                .background(Circle().fill(.white.opacity(hover ? 0.14 : 0.07)))
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(help)
    }
}
