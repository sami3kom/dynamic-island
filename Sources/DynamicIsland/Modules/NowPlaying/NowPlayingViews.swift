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

// MARK: - Minimal (bubble beside the island when another activity leads)

struct NowPlayingMinimal: View {
    let model: NowPlayingModule
    var body: some View {
        EqualizerView(isPlaying: model.isPlaying, color: model.accent, barCount: 3, height: 11)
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
                RoutePeek(device: device)
                    .transition(.opacity.combined(with: .scale(scale: 0.9)))
            } else {
                trackRow
                    .transition(.opacity.combined(with: .scale(scale: 0.9)))
            }
        }
        .animation(.snappy, value: model.peekReason)
    }

    private var trackRow: some View {
        RichBanner(title: model.track.title, subtitle: model.track.artist) {
            ArtworkView(image: model.artwork, size: 32, radius: 8)
                .islandMatched("artwork")
                .id(model.trackID)
        } accessory: {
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

/// "Connected / AirPods Pro", like the iPhone's headphone banner.
struct RoutePeek: View {
    let device: AudioOutputManager.Device

    var body: some View {
        RichBanner(title: device.name, subtitle: "Connected", titleFirst: false) {
            BannerGlyphTile(symbol: device.symbol)
        } accessory: {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 16))
                .foregroundStyle(.green)
        }
    }
}

// MARK: - Expanded

/// One seamless card, no background color, no boxes:
///   artwork · title / artist / album      (hover tints the text; click shows
///                                          or minimizes the playing window)
///   progress
///   transport
///   🔈 ━━━━━━━━━━━━━━  MacBook Air ⌄      (output list opens right below)
struct NowPlayingExpanded: View {
    let model: NowPlayingModule
    @State private var headerHover = false
    @State private var pressed = false
    @State private var showDevices = false
    private var settings: AppSettings { AppSettings.shared }

    var body: some View {
        VStack(spacing: 0) {
            header
            Group { if model.isLive { LiveIndicator(accent: model.accent) } else { ScrubBar(model: model) } }
                .padding(.top, 12)
            controls
                .padding(.top, 2)
            if settings.showVolume, model.output.current != nil {
                SoundSection(output: model.output, accent: model.accent, showDevices: $showDevices)
                    .padding(.top, 8)
            }
            if settings.showAlsoPlaying, !model.otherSources.isEmpty {
                AlsoPlayingRow(sources: model.otherSources)
                    .padding(.top, 10)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .animation(.snappy, value: model.otherSources.map(\.id))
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

    // MARK: Header: click → show / minimize the window that is playing

    private var header: some View {
        Button {
            withAnimation(.easeOut(duration: 0.1)) { pressed = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.14) {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { pressed = false }
            }
            model.togglePlayingWindow()
        } label: {
            HStack(alignment: .center, spacing: 12) {
                ArtworkView(image: model.artwork, size: 52, radius: 12)
                    .islandMatched("artwork")
                    .overlay(alignment: .bottomTrailing) {
                        if let icon = model.appIcon {
                            Image(nsImage: icon).resizable()
                                .frame(width: 17, height: 17)
                                .shadow(color: .black.opacity(0.5), radius: 2, y: 1)
                                .offset(x: 4, y: 4)
                        }
                    }
                    .scaleEffect(pressed ? 0.94 : 1)
                    .id(model.trackID)
                    .transition(.asymmetric(insertion: .scale(scale: 0.85).combined(with: .opacity),
                                            removal: .opacity))

                TrackInfoBlock(track: model.track,
                               favorite: model.supportsFavorite ? model.isFavorite : nil,
                               accent: model.accent,
                               highlight: headerHover,
                               onFavorite: model.toggleFavorite)
                    .animation(.easeInOut(duration: 0.25), value: model.trackID)
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { h in withAnimation(.easeInOut(duration: 0.22)) { headerHover = h } }
        .help("Show or minimize \(model.appName ?? "the player")")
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
}

// MARK: - Sound: volume + output, at the bottom of the card

/// 🔈 ━━━━━━━━━━━━━━━━  MacBook Air ⌄
/// Clicking the device name unfolds the outputs right below (the card grows).
private struct SoundSection: View {
    let output: AudioOutputManager
    let accent: Color
    @Binding var showDevices: Bool
    @State private var nameHover = false

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 10) {
                Button(action: output.toggleMute) {
                    Image(systemName: output.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .contentTransition(.symbolEffect(.replace))
                        .foregroundStyle(.white.opacity(output.isMuted ? 0.9 : 0.5))
                        .frame(width: 18, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(output.isMuted ? "Unmute" : "Mute")

                if output.canSetVolume {
                    VolumeSlider(value: output.isMuted ? 0 : output.volume) { output.setVolume($0) }
                } else {
                    Text("Volume is set on the device")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.white.opacity(0.4))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                Button {
                    withAnimation(.spring(response: 0.36, dampingFraction: 0.86)) { showDevices.toggle() }
                } label: {
                    HStack(spacing: 5) {
                        if let d = output.current {
                            Image(systemName: d.symbol)
                                .font(.system(size: 10.5, weight: .semibold))
                                .contentTransition(.symbolEffect(.replace))
                            Text(d.name)
                                .font(.system(size: 11, weight: .medium))
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        Image(systemName: "chevron.down")
                            .font(.system(size: 8, weight: .bold))
                            .rotationEffect(.degrees(showDevices ? 180 : 0))
                    }
                    .foregroundStyle(showDevices || nameHover || (output.current?.kind.isAnnounceable ?? false)
                                     ? accent : .white.opacity(0.5))
                    .frame(maxWidth: 130, alignment: .trailing)
                    .fixedSize(horizontal: true, vertical: false)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { h in withAnimation(.easeInOut(duration: 0.2)) { nameHover = h } }
                .help("Choose where sound plays")
            }

            if showDevices {
                VStack(spacing: 2) {
                    ForEach(output.devices) { d in
                        DeviceRow(device: d, isCurrent: d.id == output.currentID, accent: accent) {
                            output.select(d)
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                                withAnimation(.spring(response: 0.36, dampingFraction: 0.86)) { showDevices = false }
                            }
                        }
                        .frame(height: 34)
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(.horizontal, 2)
        .animation(.snappy, value: output.currentID)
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
    /// Pointer over the header: the text takes the track's color (that's
    /// the "this is clickable" cue, instead of a box).
    var highlight = false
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
                            color: highlight ? accent.opacity(0.85) : .white.opacity(0.62))
            }
            if let album = track.album {
                MarqueeText(text: album, font: .system(size: 11, weight: .regular),
                            color: highlight ? accent.opacity(0.6) : .white.opacity(0.38))
            }
        }
    }

    private var titleText: Text {
        var t = Text(track.title)
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(highlight ? accent : .white)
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

// MARK: - Volume slider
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

// MARK: - Output device row (inline list under the volume)

private struct DeviceRow: View {
    let device: AudioOutputManager.Device
    let isCurrent: Bool
    let accent: Color
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: device.symbol)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(isCurrent ? accent : .white.opacity(hover ? 0.9 : 0.6))
                    .frame(width: 20)
                Text(device.name)
                    .font(.system(size: 12, weight: isCurrent ? .semibold : .medium))
                    .foregroundStyle(isCurrent ? accent : .white.opacity(hover ? 1 : 0.8))
                    .lineLimit(1)
                Spacer(minLength: 6)
                if isCurrent {
                    Image(systemName: "checkmark")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(accent)
                        .transition(.scale.combined(with: .opacity))
                } else {
                    Text(device.kind.subtitle)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.white.opacity(0.35))
                        .lineLimit(1)
                }
            }
            .padding(.leading, 0)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { h in withAnimation(.easeInOut(duration: 0.15)) { hover = h } }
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
