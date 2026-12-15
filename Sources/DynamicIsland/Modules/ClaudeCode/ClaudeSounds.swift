import AppKit

/// Claude Island's sound cues (MIT, see THIRD_PARTY_NOTICES), synthesised in
/// memory once: each note is a few decaying sine partials with soft fades and
/// a small room echo.
///   done  → a short rising chime (E5 G5 C6) when a chat finishes
///   needs → two rising notes (E5 A5) when a chat waits for you
@MainActor
enum ClaudeSounds {
    enum Cue: String { case done, needs }

    private static let rate = 44_100.0
    /// (ratio, level, decay factor)
    private static let timbre: [(Double, Double, Double)] = [(1.0, 1.0, 1.0), (2.0, 0.22, 1.8), (3.0, 0.07, 2.6), (4.2, 0.03, 4.5)]
    /// (delay s, level)
    private static let echoes: [(Double, Double)] = [(0.023, 0.10), (0.041, 0.06), (0.067, 0.03)]
    /// peak dBFS, [(Hz, start s, decay /s)]
    private static let cues: [Cue: (Double, [(Double, Double, Double)])] = [
        .done: (-17, [(659.25, 0.00, 7.5), (783.99, 0.085, 7.0), (1046.50, 0.17, 4.5)]),
        .needs: (-15, [(659.25, 0.00, 7.0), (880.00, 0.13, 5.5)]),
    ]

    private static var sounds: [Cue: NSSound] = [:]
    private static var last: [Cue: Date] = [:]

    static func play(_ cue: Cue) {
        // A burst of chats finishing together plays once.
        if let t = last[cue], Date().timeIntervalSince(t) < 1 { return }
        last[cue] = Date()
        if sounds[cue] == nil, let data = wav(cue) { sounds[cue] = NSSound(data: data) }
        sounds[cue]?.stop()
        sounds[cue]?.play()
    }

    private static func note(_ freq: Double, _ decay: Double) -> [Double] {
        let n = Int(min(2.0, log(1000) / decay) * rate)        // rings until about 60 dB down
        let fadeIn = Int(0.004 * rate), fadeOut = Int(0.030 * rate)
        var out = [Double](repeating: 0, count: n)
        for i in 0..<n {
            let t = Double(i) / rate
            var v = 0.0
            for (ratio, level, k) in timbre { v += level * exp(-decay * k * t) * sin(2 * .pi * freq * ratio * t) }
            // raised-cosine fades: no click at either end
            if i < fadeIn { v *= 0.5 - 0.5 * cos(.pi * Double(i) / Double(fadeIn)) }
            if i > n - fadeOut { v *= 0.5 - 0.5 * cos(.pi * Double(n - i) / Double(fadeOut)) }
            out[i] = v
        }
        return out
    }

    /// The cue as a 16-bit mono WAV.
    private static func wav(_ cue: Cue) -> Data? {
        guard let (peakDB, notes) = cues[cue] else { return nil }
        let parts = notes.map { (Int($0.1 * rate), note($0.0, $0.2)) }
        let length = (parts.map { $0.0 + $0.1.count }.max() ?? 0) + Int(echoes.last!.0 * rate) + 1
        var mix = [Double](repeating: 0, count: length)
        for (at, part) in parts {
            for (delay, level) in [(0.0, 1.0)] + echoes {
                let offset = at + Int(delay * rate)
                for (i, v) in part.enumerated() where offset + i < length { mix[offset + i] += level * v }
            }
        }
        let peak = mix.map(abs).max() ?? 1
        let gain = pow(10, peakDB / 20) / max(peak, 1e-9)

        var data = Data()
        func u32(_ v: UInt32) { var x = v.littleEndian; data.append(Data(bytes: &x, count: 4)) }
        func u16(_ v: UInt16) { var x = v.littleEndian; data.append(Data(bytes: &x, count: 2)) }
        let bytes = UInt32(length * 2)
        data.append(Data("RIFF".utf8)); u32(36 + bytes); data.append(Data("WAVE".utf8))
        data.append(Data("fmt ".utf8)); u32(16); u16(1); u16(1); u32(UInt32(rate)); u32(UInt32(rate) * 2); u16(2); u16(16)
        data.append(Data("data".utf8)); u32(bytes)
        for v in mix { u16(UInt16(bitPattern: Int16(max(-32767, min(32767, (v * gain * 32767).rounded()))))) }
        return data
    }
}
