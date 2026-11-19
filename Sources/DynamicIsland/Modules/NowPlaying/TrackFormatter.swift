import Foundation

/// Turns raw player metadata into clean, typographic parts — no dashes or
/// separators are ever shown. Version info becomes badges, featured artists
/// are split out, and video-site noise is removed.
///
///   "Wish You Were Here - 2011 Remaster"   → title "Wish You Were Here", badge REMASTERED
///   "Song (feat. Drake) [Official Video]"  → title "Song", featuring "Drake"
///   album "Folklore (Deluxe Version)"       → album "Folklore", badge DELUXE
///   album == title                          → badge SINGLE
struct FormattedTrack: Equatable {
    var title: String
    var featuring: String?
    var artist: String?
    var album: String?
    var badges: [String]
}

enum TrackFormatter {
    /// Removed entirely (no information for the listener).
    private static let noise = [
        "official music video", "official video", "official audio", "official lyric video",
        "lyric video", "lyrics", "lyric", "audio", "visualizer", "visualiser", "music video",
        "video clip", "clip officiel", "hd", "hq", "4k", "explicit", "clean",
    ]

    /// Kept as a badge (keyword → badge label).
    private static let versions: [(String, String)] = [
        ("remaster", "REMASTERED"), ("live", "LIVE"), ("acoustic", "ACOUSTIC"),
        ("remix", "REMIX"), ("radio edit", "RADIO EDIT"), ("extended", "EXTENDED"),
        ("instrumental", "INSTRUMENTAL"), ("demo", "DEMO"), ("mono", "MONO"),
        ("unplugged", "UNPLUGGED"), ("sped up", "SPED UP"), ("slowed", "SLOWED"),
        ("deluxe", "DELUXE"), ("anniversary", "ANNIVERSARY"), ("expanded", "EXPANDED"),
    ]

    static func format(title rawTitle: String?, artist rawArtist: String?, album rawAlbum: String?) -> FormattedTrack {
        var badges: [String] = []
        var featuring: [String] = []

        var title = clean(rawTitle ?? "", badges: &badges, featuring: &featuring)
        var artist = rawArtist?.trimmingCharacters(in: .whitespaces)
        var album = rawAlbum.map { clean($0, badges: &badges, featuring: &featuring) }

        if album?.isEmpty == true { album = nil }

        // Video-site style "Artist - Song": no album means the player gave us a
        // video title + channel name, so the title's own artist wins.
        if let (left, right) = splitOnDash(title) {
            let a = artist?.lowercased() ?? ""
            if album == nil || a.isEmpty || a.hasSuffix("vevo") || a.hasSuffix(" - topic") || left.lowercased() == a {
                artist = left
                title = right
            }
        }
        if let a = artist, a.lowercased().hasSuffix(" - topic") {
            artist = String(a.dropLast(8))
        }
        if artist?.isEmpty == true { artist = nil }
        // A single's album just repeats the title — the SINGLE badge says it already.
        if badges.contains("SINGLE"), album?.lowercased() == title.lowercased() { album = nil }

        // De-duplicate badges, keep order.
        var seen = Set<String>()
        badges = badges.filter { seen.insert($0).inserted }

        return FormattedTrack(
            title: title.isEmpty ? (rawTitle ?? "") : title,
            featuring: featuring.isEmpty ? nil : featuring.joined(separator: ", "),
            artist: artist,
            album: album,
            badges: Array(badges.prefix(2)))
    }

    // MARK: Helpers

    /// Strips bracket groups and " - suffix" parts, collecting badges / featured artists.
    private static func clean(_ input: String, badges: inout [String], featuring: inout [String]) -> String {
        var s = input

        // 1. Bracketed groups: (…) and […]
        let groupPattern = #"\s*[\(\[]([^\)\]]*)[\)\]]"#
        if let re = try? NSRegularExpression(pattern: groupPattern) {
            let ns = s as NSString
            var result = ""
            var last = 0
            for m in re.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
                result += ns.substring(with: NSRange(location: last, length: m.range.location - last))
                let inner = ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespaces)
                if !classify(inner, badges: &badges, featuring: &featuring) {
                    result += ns.substring(with: m.range)   // keep meaningful groups, e.g. "(Part 2)"
                }
                last = m.range.location + m.range.length
            }
            result += ns.substring(from: last)
            s = result
        }

        // 2. " - Suffix" parts (e.g. "- 2011 Remaster", "- Single", "- Live at Wembley")
        while let (left, right) = splitOnDash(s, fromEnd: true) {
            if right.lowercased() == "single" { badges.append("SINGLE"); s = left; continue }
            if right.lowercased() == "ep" { badges.append("EP"); s = left; continue }
            if classify(right, badges: &badges, featuring: &featuring) { s = left } else { break }
        }

        // 3. Inline "feat. X" without brackets
        if let r = s.range(of: #"\s+(feat\.?|ft\.?|featuring)\s+"#, options: [.regularExpression, .caseInsensitive]) {
            featuring.append(String(s[r.upperBound...]).trimmingCharacters(in: .whitespaces))
            s = String(s[..<r.lowerBound])
        }

        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Returns true if `part` was consumed (noise, version badge or featuring).
    private static func classify(_ part: String, badges: inout [String], featuring: inout [String]) -> Bool {
        let lower = part.lowercased()
        if let r = part.range(of: #"^(feat\.?|ft\.?|featuring|with)\s+"#, options: [.regularExpression, .caseInsensitive]) {
            featuring.append(String(part[r.upperBound...]))
            return true
        }
        if noise.contains(where: { lower == $0 || lower.hasPrefix($0 + " ") }) { return true }
        // Whole words only ("live" must not match "Alive"); "remaster" also matches "remastered".
        if let v = versions.first(where: {
            lower.range(of: "\\b\($0.0)(ed|s)?\\b", options: .regularExpression) != nil
        }) {
            badges.append(v.1)
            return true
        }
        return false
    }

    /// Splits "A - B" (hyphen, en dash or em dash surrounded by spaces).
    private static func splitOnDash(_ s: String, fromEnd: Bool = false) -> (String, String)? {
        let pattern = #"\s+[-–—]\s+"#
        guard let re = try? NSRegularExpression(pattern: pattern) else { return nil }
        let ns = s as NSString
        let matches = re.matches(in: s, range: NSRange(location: 0, length: ns.length))
        guard let m = fromEnd ? matches.last : matches.first else { return nil }
        let left = ns.substring(to: m.range.location).trimmingCharacters(in: .whitespaces)
        let right = ns.substring(from: m.range.location + m.range.length).trimmingCharacters(in: .whitespaces)
        guard !left.isEmpty, !right.isEmpty else { return nil }
        return (left, right)
    }
}
