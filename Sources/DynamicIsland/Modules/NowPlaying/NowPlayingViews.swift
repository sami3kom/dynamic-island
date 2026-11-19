import SwiftUI

// Layout rules (iPhone Dynamic Island):
//  • Concentric corners: inner radius = outer radius − inset.
//  • In compact, the inset from the island edge is the SAME horizontally and
//    vertically, so the artwork sits like a pebble in the corner.
//  • One accent color per track (from the artwork), used sparingly:
//    equalizer, progress fill, active toggles, ambient glow.

// MARK: - Compact (left / right of the notch)

struct NowPlayingCompactLeading: View {
    let model: NowPlayingModule
    var body: some View {
        GeometryReader { geo in
            let h = geo.size.height
            let side = (h * 0.68).rounded()          // 19pt on a 28pt notch
            let inset = ((h - side) / 2).rounded()    // equal on all sides
            ArtworkView(image: model.artwork, size: side, radius: max(4, h * 0.4 - inset))
                .islandMatched("artwork")
                .id(model.trackID)
                .transition(.scale(scale: 0.6).combined(with: .opacity))
                .scaleEffect(model.isPlaying ? 1 : 0.88)
                .opacity(model.isPlaying ? 1 : 0.65)
                .animation(.snappy, value: model.isPlaying)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .padding(.leading, inset + 2)
        }
    }
}

struct NowPlayingCompactTrailing: View {
    let model: NowPlayingModule
    var body: some View {
        GeometryReader { geo in
            let h = geo.size.height
            let inset = ((h - h * 0.68) / 2).rounded()
            EqualizerView(isPlaying: model.isPlaying, color: model.accent,
                          barCount: 4, height: (h * 0.45).rounded())
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
                .padding(.trailing, inset + 4)
        }
    }
}

// MARK: - Peek (system-initiated)

/// One row under the notch. Two layouts:
///  • track:  artwork · title / artist · what happened (equalizer, ⏸, ▶, ⏭)
///  • route:  device glyph · "Connected" / device name   (AirPods, speakers…)
struct NowPlayingPeek: View {
    let model: NowPlayingModule

    var body: some View {
        Group {
            if case .route(let device) = model.peekReason {
                RoutePeek(device: device, accent: model.accent)
                    .transition(.opacity.combined(with: .scale(scale: 0.9)))
            } else {
                trackRow
                    .transition(.opacity.combined(with: .scale(scale: 0.9)))
            }
        }
        .animation(.snappy, value: model.peekReason)
        .padding(.horizontal, 2)
    }

    private var trackRow: some View {
        HStack(spacing: 10) {
            ArtworkView(image: model.artwork, size: 32, radius: 8)
                .islandMatched("artwork")
                .id(model.trackID)
            VStack(alignment: .leading, spacing: 1) {
                Text(model.track.title)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                if let artist = model.track.artist {
                    Text(artist)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.58))
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 6)
            reasonGlyph
                .frame(width: 22, height: 22)
        }
    }

    @ViewBuilder
    private var reasonGlyph: some View {
        switch model.peekReason {
        case .newTrack, .route:
            EqualizerView(isPlaying: model.isPlaying, color: model.accent, barCount: 4, height: 14)
        case .paused:   glyph("pause.fill")
        case .resumed:  glyph("play.fill")
        case .next:     glyph("forward.fill")
        case .previous: glyph("backward.fill")
        }
    }

    private func glyph(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(model.accent)
            .transition(.scale(scale: 0.5).combined(with: .opacity))
    }
}

/// "Connected · AirPods Pro" — like the iPhone's headphone banner.
private struct RoutePeek: View {
    let device: AudioOutputManager.Device
    let accent: Color
    @State private var appeared = false

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                Circle().fill(.white.opacity(0.12))
                Image(systemName: device.symbol)
                    .font(.system(size: 15, weight: .medium))
                    .symbolEffect(.bounce, value: appeared)
            }
            .frame(width: 32, height: 32)
            VStack(alignment: .leading, spacing: 1) {
                Text("Connected")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.58))
                Text(device.name)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
            }
            Spacer(minLength: 6)
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 16))
                .foregroundStyle(.green)
        }
        .onAppear { appeared = true }
    }
}

// MARK: - Expanded

/// Two pages that slide horizontally (like iOS's AirPlay picker):
///   Player:  scrub · transport · volume
///   Output:  ‹ Output · device list
struct NowPlayingExpanded: View {
    let model: NowPlayingModule
    @State private var headerHover = false
    @State private var showOutput = false
    private var settings: AppSettings { AppSettings.shared }

    var body: some View {
        VStack(spacing: 0) {
            header
            ZStack(alignment: .top) {
                if showOutput {
                    OutputPage(output: model.output, accent: model.accent) { setOutput(false) }
                        .transition(.asymmetric(
                            insertion: .move(edge: .trailing).combined(with: .opacity),
                            removal: .move(edge: .trailing).combined(with: .opacity)))
                } else {
                    playerPage
                        .transition(.asymmetric(
                            insertion: .move(edge: .leading).combined(with: .opacity),
                            removal: .move(edge: .leading).combined(with: .opacity)))
                }
            }
            .padding(.top, 10)
            .clipped()
        }
        .animation(.snappy, value: model.otherSources.map(\.id))
        .background(alignment: .topLeading) { ambient }
        // Keep shuffle/repeat/♥ in sync with changes made inside the player app
        // while the card is open (cheap: one AppleScript call every 2s).
        .task {
            while !Task.isCancelled {
                model.refreshModes()
                model.refreshFavorite()
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    private func setOutput(_ on: Bool) {
        withAnimation(.spring(response: 0.38, dampingFraction: 0.86)) { showOutput = on }
    }

    // MARK: Player page

    private var playerPage: some View {
        VStack(spacing: 0) {
            Group { if model.isLive { LiveIndicator(accent: model.accent) } else { ScrubBar(model: model) } }
            controls
                .padding(.top, 2)
            if settings.showAlsoPlaying, !model.otherSources.isEmpty {
                AlsoPlayingRow(sources: model.otherSources)
                    .padding(.top, 10)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
    }

    // MARK: Header — artwork + info (click → show/minimize the player), route button

    private var header: some View {
        HStack(alignment: .center, spacing: 8) {
            Button(action: model.togglePlayingWindow) {
                HStack(alignment: .center, spacing: 11) {
                    ArtworkView(image: model.artwork, size: 48, radius: 11)
                        .islandMatched("artwork")
                        .overlay(alignment: .bottomTrailing) {
                            if let icon = model.appIcon {
                                Image(nsImage: icon).resizable()
                                    .frame(width: 17, height: 17)
                                    .shadow(color: .black.opacity(0.5), radius: 2, y: 1)
                                    .offset(x: 4, y: 4)
                            }
                        }
                        .shadow(color: model.accent.opacity(0.35), radius: 10, y: 3)
                        .id(model.trackID)
                        .transition(.asymmetric(insertion: .scale(scale: 0.85).combined(with: .opacity),
                                                removal: .opacity))

                    TrackInfoBlock(track: model.track,
                                   favorite: model.supportsFavorite ? model.isFavorite : nil,
                                   accent: model.accent,
                                   onFavorite: model.toggleFavorite)
                        .animation(.easeInOut(duration: 0.25), value: model.trackID)
                }
                .padding(6)
                .background(
                    RoundedRectangle(cornerRadius: 17, style: .continuous)   // 11 + 6 (concentric)
                        .fill(.white.opacity(headerHover ? 0.07 : 0))
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(-6)          // hover plate bleeds into the padding; content stays aligned
            .onHover { h in withAnimation(.easeOut(duration: 0.15)) { headerHover = h } }
            .help("Show or minimize \(model.appName ?? "the player")")

            // Right column: live equalizer on top, output route below (iOS AirPlay spot).
            VStack(alignment: .trailing) {
                EqualizerView(isPlaying: model.isPlaying, color: model.accent, barCount: 5, height: 16)
                    .frame(width: 24, height: 18)
                Spacer(minLength: 0)
                if settings.showVolume {
                    RouteButton(device: model.output.current,
                                volume: model.output.canSetVolume ? model.output.volume : nil,
                                isMuted: model.output.isMuted,
                                isOpen: showOutput, accent: model.accent) {
                        setOutput(!showOutput)
                    }
                }
            }
            .frame(height: 48)
        }
    }

    // MARK: Controls

    private var controls: some View {
        HStack(spacing: 0) {
            ToggleButton(symbol: "shuffle", isOn: model.shuffleOn,
                         accent: model.accent, action: model.toggleShuffle)
                .opacity(model.supportsShuffle ? 1 : 0).disabled(!model.supportsShuffle)
                .help(model.shuffleOn ? "Shuffle on" : "Shuffle off")
            Spacer()
            ControlButton(symbol: "backward.fill", size: 15) { model.send(.previous) }
            Spacer()
            ControlButton(symbol: model.isPlaying ? "pause.fill" : "play.fill", size: 22) {
                model.send(.togglePlayPause)
            }
            Spacer()
            ControlButton(symbol: "forward.fill", size: 15) { model.send(.next) }
            Spacer()
            ToggleButton(symbol: model.repeatState == .one ? "repeat.1" : "repeat",
                         isOn: model.repeatState != .off,
                         accent: model.accent, action: model.cycleRepeat)
                .opacity(model.supportsRepeat ? 1 : 0).disabled(!model.supportsRepeat)
                .help(model.repeatState == .off ? "Repeat off" : model.repeatState == .all ? "Repeat all" : "Repeat one")
        }
        .padding(.horizontal, 2)
    }

    // MARK: Ambient color

    /// Accent wash from the top-left + blurred artwork. Clipped by the island.
    private var ambient: some View {
        ZStack(alignment: .topLeading) {
            RadialGradient(colors: [model.accent.opacity(0.28), .clear],
                           center: .topLeading, startRadius: 0, endRadius: 260)
                .frame(width: 520, height: 320)
                .offset(x: -60, y: -80)
            if let art = model.artwork {
                Image(nsImage: art)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: 160, height: 160)
                    .blur(radius: 55)
                    .opacity(0.3)
                    .offset(x: -50, y: -70)
            }
        }
        .allowsHitTesting(false)
        .animation(.easeInOut(duration: 0.6), value: model.trackID)
    }
}

// MARK: - Track info: hierarchy instead of separators

/// Three typographic levels, one fact per line — never joined with dashes or dots:
///   Title  feat. Guest   [LIVE]      ← primary, semibold; guest in lighter weight; badges
///   Artist                           ← secondary
///   Album                            ← tertiary, smaller
private struct TrackInfoBlock: View {
    let track: FormattedTrack
    /// nil = player has no favorites (♥ hidden).
    var favorite: Bool? = nil
    var accent: Color = .white
    var onFavorite: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                MarqueeText(titleText, key: track.title + (track.featuring ?? ""))
                    .layoutPriority(1)
                ForEach(track.badges, id: \.self) { TrackBadge(label: $0) }
                if let fav = favorite {
                    Button(action: onFavorite) {
                        Image(systemName: fav ? "heart.fill" : "heart")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(fav ? accent : .white.opacity(0.45))
                            .contentTransition(.symbolEffect(.replace))
                            .symbolEffect(.bounce, value: fav)
                            .frame(width: 18, height: 18)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(fav ? "Remove from Favorites" : "Add to Favorites")
                }
            }
            if let artist = track.artist {
                MarqueeText(text: artist, font: .system(size: 12, weight: .medium),
                            color: .white.opacity(0.62))
            }
            if let album = track.album {
                MarqueeText(text: album, font: .system(size: 11, weight: .regular),
                            color: .white.opacity(0.38))
            }
        }
    }

    private var titleText: Text {
        var t = Text(track.title)
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(.white)
        if let feat = track.featuring {
            t = t + Text("  feat. \(feat)")
                .font(.system(size: 12, weight: .regular))
                .foregroundStyle(.white.opacity(0.5))
        }
        return t
    }
}

/// Small outlined capsule, like Apple Music's version / explicit markers.
private struct TrackBadge: View {
    let label: String
    var body: some View {
        Text(label)
            .font(.system(size: 8, weight: .bold))
            .tracking(0.6)
            .foregroundStyle(.white.opacity(0.6))
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .overlay(RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                .strokeBorder(.white.opacity(0.35), lineWidth: 0.8))
            .fixedSize()
    }
}

// MARK: - Output route button (header, top-right)

/// Shows WHERE audio plays. Lights up in the accent color on personal
/// devices (AirPods, speakers, AirPlay), stays quiet on the Mac's speakers.
private struct RouteButton: View {
    let device: AudioOutputManager.Device?
    /// 0…1 → drawn as a ring around the glyph (nil = device has no volume control).
    let volume: Float?
    let isMuted: Bool
    let isOpen: Bool
    let accent: Color
    let action: () -> Void
    @State private var hover = false

    private var isPersonal: Bool { device?.kind.isAnnounceable ?? false }

    var body: some View {
        Button(action: action) {
            Image(systemName: device?.symbol ?? "airplayaudio")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(isOpen || isPersonal ? accent : .white.opacity(hover ? 0.9 : 0.6))
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 26, height: 26)
                .background(Circle().fill(isOpen ? accent.opacity(0.2) : .white.opacity(hover ? 0.12 : 0.07)))
                .overlay {
                    // Volume ring: level at a glance, animates while scrolling on the island.
                    if let volume {
                        ZStack {
                            Circle().stroke(.white.opacity(0.1), lineWidth: 2)
                            Circle()
                                .trim(from: 0, to: CGFloat(isMuted ? 0 : volume))
                                .stroke(isPersonal || isOpen ? accent : .white.opacity(0.75),
                                        style: StrokeStyle(lineWidth: 2, lineCap: .round))
                                .rotationEffect(.degrees(-90))
                        }
                        .padding(-3)
                        .animation(.spring(response: 0.3, dampingFraction: 0.85), value: volume)
                    }
                }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { h in withAnimation(.easeOut(duration: 0.12)) { hover = h } }
        .help(helpText)
        .animation(.snappy, value: device?.id)
    }

    private var helpText: String {
        let name = device?.name ?? "this Mac"
        guard let volume else { return "Playing on \(name)" }
        return isMuted ? "Playing on \(name), muted" : "Playing on \(name), volume \(Int((volume * 100).rounded()))%. Scroll on the island to change it."
    }
}

// MARK: - Volume (iOS style: 🔈 ━━━━━━ 🔊)

private struct VolumeRow: View {
    let output: AudioOutputManager

    var body: some View {
        HStack(spacing: 10) {
            Button(action: output.toggleMute) {
                Image(systemName: output.isMuted ? "speaker.slash.fill" : "speaker.fill")
                    .font(.system(size: 10, weight: .semibold))
                    .contentTransition(.symbolEffect(.replace))
                    .foregroundStyle(.white.opacity(output.isMuted ? 0.9 : 0.45))
                    .frame(width: 16, height: 22)
            }
            .buttonStyle(.plain)
            .help(output.isMuted ? "Unmute" : "Mute")

            if output.canSetVolume {
                VolumeSlider(value: output.isMuted ? 0 : output.volume) { output.setVolume($0) }
            } else {
                Text("Volume is controlled on \(output.current?.name ?? "the device")")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.white.opacity(0.4))
                    .frame(maxWidth: .infinity)
            }

            Image(systemName: "speaker.wave.3.fill")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.white.opacity(0.45))
                .frame(width: 16, height: 22)
        }
        .padding(.horizontal, 4)
    }
}

/// Knob-less fill bar that thickens under the cursor (iOS Control Center).
private struct VolumeSlider: View {
    let value: Float
    let onChange: (Float) -> Void
    @State private var dragValue: Float?
    @State private var hovering = false

    var body: some View {
        let shown = CGFloat(dragValue ?? value)
        let active = hovering || dragValue != nil
        GeometryReader { geo in
            let w = geo.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.16))
                Capsule().fill(.white.opacity(active ? 1 : 0.85))
                    .frame(width: max(0, w * shown))
            }
            .frame(height: active ? 9 : 5)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { v in
                        let f = Float(min(max(v.location.x / w, 0), 1))
                        dragValue = f
                        onChange(f)
                    }
                    .onEnded { _ in dragValue = nil }
            )
            .onHover { hovering = $0 }
            .animation(.spring(response: 0.25, dampingFraction: 0.8), value: active)
        }
        .frame(height: 22)
    }
}

// MARK: - Output page (slides in over the player controls)

private struct OutputPage: View {
    let output: AudioOutputManager
    let accent: Color
    let onBack: () -> Void

    private let rowHeight: CGFloat = 40
    private let maxVisibleRows = 4

    var body: some View {
        VStack(spacing: 6) {
            HStack {
                Button(action: onBack) {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left").font(.system(size: 11, weight: .bold))
                        Text("Output").font(.system(size: 12.5, weight: .semibold))
                    }
                    .foregroundStyle(.white.opacity(0.85))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Spacer()
            }
            .padding(.horizontal, 2)

            if output.current != nil {
                VolumeRow(output: output)
                    .padding(.bottom, 4)
            }

            let rows = output.devices
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 2) {
                    ForEach(rows) { d in
                        DeviceRow(device: d, isCurrent: d.id == output.currentID, accent: accent) {
                            output.select(d)
                            // Let the checkmark land, then slide back to the player.
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { onBack() }
                        }
                        .frame(height: rowHeight)
                    }
                }
            }
            .frame(height: CGFloat(min(rows.count, maxVisibleRows)) * (rowHeight + 2))
        }
    }
}

private struct DeviceRow: View {
    let device: AudioOutputManager.Device
    let isCurrent: Bool
    let accent: Color
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                ZStack {
                    Circle().fill(isCurrent ? accent : .white.opacity(0.1))
                    Image(systemName: device.symbol)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(isCurrent ? .black.opacity(0.85) : .white.opacity(0.85))
                }
                .frame(width: 30, height: 30)

                VStack(alignment: .leading, spacing: 0) {
                    Text(device.name)
                        .font(.system(size: 12.5, weight: isCurrent ? .semibold : .medium))
                        .lineLimit(1)
                    Text(device.kind.subtitle)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.white.opacity(0.45))
                }
                Spacer(minLength: 6)
                if isCurrent {
                    Image(systemName: "checkmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(accent)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .padding(.horizontal, 6)
            .frame(maxHeight: .infinity)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.white.opacity(hover ? 0.07 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .animation(.snappy, value: isCurrent)
    }
}

// MARK: - Also playing (other apps making sound)

private struct AlsoPlayingRow: View {
    let sources: [AudioActivityMonitor.Source]

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "speaker.wave.2.fill")
                .font(.system(size: 9, weight: .semibold))
            Text("Also playing")
                .font(.system(size: 10, weight: .medium))
            Spacer(minLength: 4)
            ForEach(sources) { s in
                SourceChip(source: s)
            }
        }
        .foregroundStyle(.white.opacity(0.45))
        .padding(.horizontal, 2)
    }
}

private struct SourceChip: View {
    let source: AudioActivityMonitor.Source
    @State private var hover = false

    var body: some View {
        Button {
            WindowFocuser.toggle(bundleID: source.bundleID, title: nil)
        } label: {
            HStack(spacing: 4) {
                Image(nsImage: source.icon).resizable().frame(width: 14, height: 14)
                Text(source.name).font(.system(size: 10, weight: .medium)).lineLimit(1)
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Capsule().fill(.white.opacity(hover ? 0.16 : 0.08)))
            .foregroundStyle(.white.opacity(0.8))
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help("Show \(source.name)")
    }
}

// MARK: - Scrub bar (drag to seek)

private struct ScrubBar: View {
    let model: NowPlayingModule
    @State private var dragFraction: Double?
    @State private var hovering = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { ctx in
            let elapsed = model.elapsed(at: ctx.date)
            let live = model.duration > 0 ? elapsed / model.duration : 0
            let fraction = min(max(dragFraction ?? live, 0), 1)
            let shown = dragFraction.map { $0 * model.duration } ?? elapsed
            let active = hovering || dragFraction != nil

            VStack(spacing: 6) {
                GeometryReader { geo in
                    let w = geo.size.width
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.16))
                        Capsule()
                            .fill(LinearGradient(colors: [model.accent.opacity(active ? 0.75 : 0.6),
                                                          active ? model.accent : .white.opacity(0.9)],
                                                 startPoint: .leading, endPoint: .trailing))
                            .frame(width: max(0, w * fraction))
                            .animation(dragFraction == nil ? .linear(duration: 0.5) : nil, value: fraction)
                    }
                    .frame(height: active ? 7 : 4)
                    .overlay(alignment: .leading) {
                        Circle().fill(.white)
                            .frame(width: 12, height: 12)
                            .shadow(color: .black.opacity(0.4), radius: 2)
                            .offset(x: w * fraction - 6)
                            .opacity(active ? 1 : 0)
                            .scaleEffect(active ? 1 : 0.4)
                    }
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { v in
                                guard model.duration > 0 else { return }
                                dragFraction = min(max(v.location.x / w, 0), 1)
                            }
                            .onEnded { v in
                                guard model.duration > 0 else { return }
                                model.seek(to: min(max(v.location.x / w, 0), 1) * model.duration)
                                dragFraction = nil
                            }
                    )
                    .onHover { hovering = $0 }
                    .animation(.snappy(duration: 0.2), value: active)
                }
                .frame(height: 14)

                HStack {
                    Text(Self.format(shown))
                    Spacer()
                    Text("-" + Self.format(max(model.duration - shown, 0)))
                }
                .font(.system(size: 10, weight: .semibold).monospacedDigit())
                .foregroundStyle(.white.opacity(active ? 0.8 : 0.45))
            }
        }
    }

    static func format(_ t: TimeInterval) -> String {
        let s = Int(t.rounded(.down))
        return s >= 3600
            ? String(format: "%d:%02d:%02d", s / 3600, (s / 60) % 60, s % 60)
            : String(format: "%d:%02d", s / 60, s % 60)
    }
}

// MARK: - Buttons

private struct ControlButton: View {
    let symbol: String
    let size: CGFloat
    let action: () -> Void
    @State private var hovering = false
    @State private var taps = 0

    var body: some View {
        Button {
            taps += 1
            action()
        } label: {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(.white.opacity(0.95))
                .contentTransition(.symbolEffect(.replace))
                .symbolEffect(.bounce, value: taps)
                .frame(width: 40, height: 32)
                .background(Circle().fill(.white.opacity(hovering ? 0.12 : 0)).frame(width: 34, height: 34))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { h in withAnimation(.easeOut(duration: 0.12)) { hovering = h } }
    }
}

private struct ToggleButton: View {
    let symbol: String
    let isOn: Bool
    let accent: Color
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .contentTransition(.symbolEffect(.replace))
                .foregroundStyle(isOn ? accent : .white.opacity(0.5))
                .frame(width: 30, height: 30)
                .background(Circle().fill(isOn ? accent.opacity(0.18) : .white.opacity(hovering ? 0.1 : 0)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.snappy, value: isOn)
    }
}

// MARK: - Live streams (no duration → no scrub bar)

private struct LiveIndicator: View {
    let accent: Color
    @State private var pulse = false

    var body: some View {
        HStack(spacing: 8) {
            Capsule().fill(.white.opacity(0.16)).frame(height: 4)
            HStack(spacing: 5) {
                Circle().fill(Color.red)
                    .frame(width: 6, height: 6)
                    .opacity(pulse ? 0.35 : 1)
                    .animation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true), value: pulse)
                Text("LIVE").font(.system(size: 9.5, weight: .bold)).tracking(0.8)
            }
            .foregroundStyle(.white.opacity(0.8))
            .padding(.horizontal, 7).padding(.vertical, 3)
            .overlay(Capsule().strokeBorder(.white.opacity(0.25), lineWidth: 0.8))
            .fixedSize()
            Capsule().fill(.white.opacity(0.16)).frame(height: 4)
        }
        .frame(height: 34)
        .onAppear { pulse = true }
    }
}
