import Foundation

/// Video resolution from a `RESOLUTION=1920x1080` attribute.
public struct Resolution: Equatable, Hashable, Sendable, CustomStringConvertible {
    public let width: Int
    public let height: Int

    public init(width: Int, height: Int) {
        self.width = width
        self.height = height
    }

    public var description: String { "\(width)x\(height)" }
}

/// One rung of the bitrate ladder in a master playlist (`#EXT-X-STREAM-INF`).
public struct Variant: Equatable, Sendable, Identifiable {
    public var id: URL { uri }
    public let uri: URL
    /// Peak bitrate in bits per second.
    public let bandwidth: Int
    /// Average bitrate in bits per second, if the playlist declares it.
    public let averageBandwidth: Int?
    public let resolution: Resolution?
    public let codecs: [String]
    public let frameRate: Double?
    public let audioGroup: String?
}

/// An alternate rendition (`#EXT-X-MEDIA`): audio tracks, subtitles, captions.
public struct Rendition: Equatable, Sendable {
    public let type: String
    public let groupID: String
    public let name: String
    public let language: String?
    public let isDefault: Bool
    public let uri: URL?
}

public struct MasterPlaylist: Equatable, Sendable {
    public let version: Int?
    public let independentSegments: Bool
    public let variants: [Variant]
    public let renditions: [Rendition]
}

public struct ByteRange: Equatable, Sendable {
    public let length: Int
    public let offset: Int?
}

/// One media segment (`#EXTINF` + URI).
public struct Segment: Equatable, Sendable {
    public let uri: URL
    public let duration: Double
    public let title: String?
    public let sequenceNumber: Int
    public let byteRange: ByteRange?
    /// True if an `#EXT-X-DISCONTINUITY` tag precedes this segment.
    public let discontinuity: Bool
}

public enum PlaylistType: String, Equatable, Sendable {
    case vod = "VOD"
    case event = "EVENT"
}

public struct MediaPlaylist: Equatable, Sendable {
    public let version: Int?
    public let targetDuration: Int
    public let mediaSequence: Int
    public let playlistType: PlaylistType?
    public let segments: [Segment]
    public let hasEndList: Bool

    public var totalDuration: Double { segments.reduce(0) { $0 + $1.duration } }

    /// A playlist without `#EXT-X-ENDLIST` can still grow, so players treat it as live.
    public var isLive: Bool { !hasEndList }
}

public enum Playlist: Equatable, Sendable {
    case master(MasterPlaylist)
    case media(MediaPlaylist)
}
