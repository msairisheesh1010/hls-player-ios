import Foundation

public enum PlaylistParseError: Error, Equatable, CustomStringConvertible {
    case empty
    case missingHeader
    case missingTargetDuration
    case invalidValue(tag: String, line: Int)
    case uriWithoutTag(line: Int)

    public var description: String {
        switch self {
        case .empty: return "Playlist is empty"
        case .missingHeader: return "First line must be #EXTM3U"
        case .missingTargetDuration: return "Media playlist has no #EXT-X-TARGETDURATION"
        case let .invalidValue(tag, line): return "Invalid \(tag) on line \(line)"
        case let .uriWithoutTag(line): return "URI on line \(line) has no preceding #EXT-X-STREAM-INF or #EXTINF"
        }
    }
}

/// Parser for HLS playlists (RFC 8216). Detects whether the text is a master (multivariant) or
/// media playlist and resolves every relative URI against `baseURL`.
public struct PlaylistParser: Sendable {
    public init() {}

    public func parse(_ text: String, baseURL: URL) throws -> Playlist {
        var body = text
        if body.hasPrefix("\u{FEFF}") { body.removeFirst() } // byte-order mark from some encoders
        let lines = body.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }

        guard let first = lines.first(where: { !$0.isEmpty }) else { throw PlaylistParseError.empty }
        guard first == "#EXTM3U" else { throw PlaylistParseError.missingHeader }

        if lines.contains(where: { $0.hasPrefix(Tag.streamInf) }) {
            return .master(try parseMaster(lines, baseURL: baseURL))
        }
        return .media(try parseMedia(lines, baseURL: baseURL))
    }

    // MARK: - Master playlist

    private func parseMaster(_ lines: [String], baseURL: URL) throws -> MasterPlaylist {
        var version: Int?
        var independent = false
        var variants: [Variant] = []
        var renditions: [Rendition] = []
        var pending: (attrs: [String: String], line: Int)?

        for (index, line) in lines.enumerated() {
            let lineNo = index + 1
            if line.hasPrefix(Tag.version) {
                version = Int(line.dropFirst(Tag.version.count))
            } else if line == Tag.independentSegments {
                independent = true
            } else if line.hasPrefix(Tag.streamInf) {
                pending = (AttributeList.parse(line.dropFirst(Tag.streamInf.count)), lineNo)
            } else if line.hasPrefix(Tag.media) {
                let a = AttributeList.parse(line.dropFirst(Tag.media.count))
                guard let type = a["TYPE"], let group = a["GROUP-ID"], let name = a["NAME"] else {
                    throw PlaylistParseError.invalidValue(tag: "EXT-X-MEDIA", line: lineNo)
                }
                renditions.append(Rendition(
                    type: type,
                    groupID: group,
                    name: name,
                    language: a["LANGUAGE"],
                    isDefault: a["DEFAULT"] == "YES",
                    uri: a["URI"].flatMap { resolve($0, against: baseURL) }
                ))
            } else if !line.isEmpty && !line.hasPrefix("#") {
                guard let inf = pending else { throw PlaylistParseError.uriWithoutTag(line: lineNo) }
                guard let bandwidth = inf.attrs["BANDWIDTH"].flatMap({ Int($0) }) else {
                    throw PlaylistParseError.invalidValue(tag: "BANDWIDTH", line: inf.line)
                }
                guard let uri = resolve(line, against: baseURL) else {
                    throw PlaylistParseError.invalidValue(tag: "URI", line: lineNo)
                }
                variants.append(Variant(
                    uri: uri,
                    bandwidth: bandwidth,
                    averageBandwidth: inf.attrs["AVERAGE-BANDWIDTH"].flatMap { Int($0) },
                    resolution: inf.attrs["RESOLUTION"].flatMap(parseResolution),
                    codecs: inf.attrs["CODECS"].map(parseCodecs) ?? [],
                    frameRate: inf.attrs["FRAME-RATE"].flatMap { Double($0) },
                    audioGroup: inf.attrs["AUDIO"]
                ))
                pending = nil
            }
        }
        return MasterPlaylist(version: version, independentSegments: independent,
                              variants: variants, renditions: renditions)
    }

    // MARK: - Media playlist

    private func parseMedia(_ lines: [String], baseURL: URL) throws -> MediaPlaylist {
        var version: Int?
        var targetDuration: Int?
        var mediaSequence = 0
        var playlistType: PlaylistType?
        var segments: [Segment] = []
        var hasEndList = false

        var pendingDuration: Double?
        var pendingTitle: String?
        var pendingByteRange: ByteRange?
        var pendingDiscontinuity = false

        for (index, line) in lines.enumerated() {
            let lineNo = index + 1
            if line.hasPrefix(Tag.version) {
                version = Int(line.dropFirst(Tag.version.count))
            } else if line.hasPrefix(Tag.targetDuration) {
                guard let t = Int(line.dropFirst(Tag.targetDuration.count)) else {
                    throw PlaylistParseError.invalidValue(tag: "EXT-X-TARGETDURATION", line: lineNo)
                }
                targetDuration = t
            } else if line.hasPrefix(Tag.mediaSequence) {
                guard let s = Int(line.dropFirst(Tag.mediaSequence.count)) else {
                    throw PlaylistParseError.invalidValue(tag: "EXT-X-MEDIA-SEQUENCE", line: lineNo)
                }
                mediaSequence = s
            } else if line.hasPrefix(Tag.playlistType) {
                playlistType = PlaylistType(rawValue: String(line.dropFirst(Tag.playlistType.count)))
            } else if line.hasPrefix(Tag.inf) {
                // #EXTINF:<duration>,[<title>]
                let rest = line.dropFirst(Tag.inf.count)
                let parts = rest.split(separator: ",", maxSplits: 1, omittingEmptySubsequences: false)
                guard let first = parts.first, let duration = Double(first), duration >= 0 else {
                    throw PlaylistParseError.invalidValue(tag: "EXTINF", line: lineNo)
                }
                pendingDuration = duration
                let title = parts.count > 1 ? String(parts[1]) : ""
                pendingTitle = title.isEmpty ? nil : title
            } else if line.hasPrefix(Tag.byteRange) {
                // #EXT-X-BYTERANGE:<length>[@<offset>]
                let parts = line.dropFirst(Tag.byteRange.count).split(separator: "@")
                guard let first = parts.first, let length = Int(first) else {
                    throw PlaylistParseError.invalidValue(tag: "EXT-X-BYTERANGE", line: lineNo)
                }
                pendingByteRange = ByteRange(length: length, offset: parts.count > 1 ? Int(parts[1]) : nil)
            } else if line == Tag.discontinuity {
                pendingDiscontinuity = true
            } else if line == Tag.endList {
                hasEndList = true
            } else if !line.isEmpty && !line.hasPrefix("#") {
                guard let duration = pendingDuration else { throw PlaylistParseError.uriWithoutTag(line: lineNo) }
                guard let uri = resolve(line, against: baseURL) else {
                    throw PlaylistParseError.invalidValue(tag: "URI", line: lineNo)
                }
                segments.append(Segment(
                    uri: uri,
                    duration: duration,
                    title: pendingTitle,
                    sequenceNumber: mediaSequence + segments.count,
                    byteRange: pendingByteRange,
                    discontinuity: pendingDiscontinuity
                ))
                pendingDuration = nil
                pendingTitle = nil
                pendingByteRange = nil
                pendingDiscontinuity = false
            }
        }
        guard let target = targetDuration else { throw PlaylistParseError.missingTargetDuration }
        return MediaPlaylist(version: version, targetDuration: target, mediaSequence: mediaSequence,
                             playlistType: playlistType, segments: segments, hasEndList: hasEndList)
    }

    // MARK: - Helpers

    private func resolve(_ uri: String, against base: URL) -> URL? {
        URL(string: uri, relativeTo: base)?.absoluteURL
    }

    private func parseResolution(_ s: String) -> Resolution? {
        let parts = s.lowercased().split(separator: "x")
        guard parts.count == 2, let w = Int(parts[0]), let h = Int(parts[1]) else { return nil }
        return Resolution(width: w, height: h)
    }

    private func parseCodecs(_ s: String) -> [String] {
        s.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    private enum Tag {
        static let version = "#EXT-X-VERSION:"
        static let independentSegments = "#EXT-X-INDEPENDENT-SEGMENTS"
        static let streamInf = "#EXT-X-STREAM-INF:"
        static let media = "#EXT-X-MEDIA:"
        static let targetDuration = "#EXT-X-TARGETDURATION:"
        static let mediaSequence = "#EXT-X-MEDIA-SEQUENCE:"
        static let playlistType = "#EXT-X-PLAYLIST-TYPE:"
        static let inf = "#EXTINF:"
        static let byteRange = "#EXT-X-BYTERANGE:"
        static let discontinuity = "#EXT-X-DISCONTINUITY"
        static let endList = "#EXT-X-ENDLIST"
    }
}
