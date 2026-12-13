import Foundation

public struct LintIssue: Equatable, Sendable, Identifiable {
    public enum Severity: String, Sendable {
        case error
        case warning
    }

    public let id = UUID()
    public let severity: Severity
    public let rule: String
    public let message: String

    public static func == (lhs: LintIssue, rhs: LintIssue) -> Bool {
        lhs.severity == rhs.severity && lhs.rule == rhs.rule && lhs.message == rhs.message
    }
}

/// Checks playlists against RFC 8216 and Apple's HLS authoring guidelines, a small subset of what
/// Apple's `mediastreamvalidator` reports. Errors break playback or violate the spec; warnings hurt
/// quality or compatibility.
public enum PlaylistLinter {

    public static func lint(_ playlist: MasterPlaylist) -> [LintIssue] {
        var issues: [LintIssue] = []
        if playlist.variants.isEmpty {
            issues.append(error("no-variants", "Master playlist has no variant streams"))
            return issues
        }
        if !playlist.independentSegments {
            issues.append(warning("independent-segments",
                                  "Missing #EXT-X-INDEPENDENT-SEGMENTS; players may not be able to switch on any segment"))
        }
        for v in playlist.variants {
            let name = v.uri.lastPathComponent
            if v.codecs.isEmpty {
                issues.append(warning("codecs", "\(name): CODECS attribute missing, so the player must download media to find out if it can play it"))
            }
            if v.resolution == nil && v.codecs.contains(where: { $0.hasPrefix("avc1") || $0.hasPrefix("hvc1") || $0.hasPrefix("dvh1") }) {
                issues.append(warning("resolution", "\(name): video variant without RESOLUTION"))
            }
            if let avg = v.averageBandwidth, avg > v.bandwidth {
                issues.append(error("average-bandwidth", "\(name): AVERAGE-BANDWIDTH \(avg) exceeds peak BANDWIDTH \(v.bandwidth)"))
            }
            if let group = v.audioGroup,
               !playlist.renditions.contains(where: { $0.type == "AUDIO" && $0.groupID == group }) {
                issues.append(error("audio-group", "\(name): AUDIO group \"\(group)\" has no #EXT-X-MEDIA rendition"))
            }
        }

        let bandwidths = playlist.variants.map(\.bandwidth)
        if Set(bandwidths).count != bandwidths.count {
            issues.append(warning("duplicate-bandwidth", "Two or more variants declare the same BANDWIDTH"))
        }
        // Big jumps between rungs force the player into large quality swings when the network changes.
        let ladder = bandwidths.sorted()
        for (low, high) in zip(ladder, ladder.dropFirst()) where low > 0 && Double(high) / Double(low) > 2.0 {
            issues.append(warning("ladder-gap",
                                  "Ladder jumps from \(low / 1000) to \(high / 1000) kbps (more than 2x); consider an intermediate rung"))
        }
        return issues
    }

    public static func lint(_ playlist: MediaPlaylist) -> [LintIssue] {
        var issues: [LintIssue] = []
        if playlist.segments.isEmpty {
            issues.append(error("no-segments", "Media playlist has no segments"))
            return issues
        }
        // RFC 8216 4.3.3.1: each EXTINF duration, rounded to the nearest integer, must be <= target duration.
        for s in playlist.segments where Int(s.duration.rounded()) > playlist.targetDuration {
            issues.append(error("target-duration",
                                "Segment \(s.sequenceNumber) is \(s.duration)s, longer than EXT-X-TARGETDURATION \(playlist.targetDuration)s"))
        }
        if playlist.playlistType == .vod && !playlist.hasEndList {
            issues.append(error("vod-endlist", "PLAYLIST-TYPE is VOD but #EXT-X-ENDLIST is missing"))
        }
        // Very short segments (other than the last) mean many more requests and unstable bitrate estimates.
        let target = Double(playlist.targetDuration)
        let short = playlist.segments.dropLast().filter { $0.duration < target * 0.5 }
        if !short.isEmpty {
            issues.append(warning("short-segments",
                                  "\(short.count) segment(s) are under half the target duration"))
        }
        if playlist.isLive && playlist.segments.count < 3 {
            issues.append(warning("live-window", "Live playlist exposes fewer than 3 segments; players may stall at the live edge"))
        }
        return issues
    }

    private static func error(_ rule: String, _ message: String) -> LintIssue {
        LintIssue(severity: .error, rule: rule, message: message)
    }

    private static func warning(_ rule: String, _ message: String) -> LintIssue {
        LintIssue(severity: .warning, rule: rule, message: message)
    }
}
