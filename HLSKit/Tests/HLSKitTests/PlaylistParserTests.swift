import XCTest
@testable import HLSKit

final class PlaylistParserTests: XCTestCase {
    let base = URL(string: "https://cdn.example.com/show/master.m3u8")!
    let parser = PlaylistParser()

    let master = """
    #EXTM3U
    #EXT-X-VERSION:6
    #EXT-X-INDEPENDENT-SEGMENTS
    #EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="aud",NAME="English",LANGUAGE="en",DEFAULT=YES,URI="audio/en.m3u8"
    #EXT-X-STREAM-INF:BANDWIDTH=2177116,AVERAGE-BANDWIDTH=2168183,CODECS="avc1.640020,mp4a.40.2",RESOLUTION=960x540,FRAME-RATE=60.000,AUDIO="aud"
    v5/prog_index.m3u8
    #EXT-X-STREAM-INF:BANDWIDTH=8001098,AVERAGE-BANDWIDTH=7968416,CODECS="avc1.64002a,mp4a.40.2",RESOLUTION=1920x1080,FRAME-RATE=60.000,AUDIO="aud"
    https://other.example.com/v9/prog_index.m3u8
    """

    func testParsesMasterPlaylist() throws {
        guard case let .master(m) = try parser.parse(master, baseURL: base) else {
            return XCTFail("expected a master playlist")
        }
        XCTAssertEqual(m.version, 6)
        XCTAssertTrue(m.independentSegments)
        XCTAssertEqual(m.variants.count, 2)

        let v = m.variants[0]
        XCTAssertEqual(v.bandwidth, 2_177_116)
        XCTAssertEqual(v.averageBandwidth, 2_168_183)
        XCTAssertEqual(v.resolution, Resolution(width: 960, height: 540))
        XCTAssertEqual(v.codecs, ["avc1.640020", "mp4a.40.2"]) // comma inside quotes kept together
        XCTAssertEqual(v.frameRate, 60)
        XCTAssertEqual(v.audioGroup, "aud")
        XCTAssertEqual(v.uri.absoluteString, "https://cdn.example.com/show/v5/prog_index.m3u8")
        XCTAssertEqual(m.variants[1].uri.absoluteString, "https://other.example.com/v9/prog_index.m3u8")

        XCTAssertEqual(m.renditions.count, 1)
        XCTAssertEqual(m.renditions[0].language, "en")
        XCTAssertTrue(m.renditions[0].isDefault)
        XCTAssertEqual(m.renditions[0].uri?.absoluteString, "https://cdn.example.com/show/audio/en.m3u8")
    }

    func testParsesVodMediaPlaylist() throws {
        let text = """
        #EXTM3U
        #EXT-X-VERSION:7
        #EXT-X-TARGETDURATION:6
        #EXT-X-MEDIA-SEQUENCE:100
        #EXT-X-PLAYLIST-TYPE:VOD
        #EXTINF:6.006,intro
        seg100.mp4
        #EXT-X-DISCONTINUITY
        #EXTINF:5.5,
        #EXT-X-BYTERANGE:1000@2000
        seg101.mp4
        #EXTINF:2.0,
        seg102.mp4
        #EXT-X-ENDLIST
        """
        guard case let .media(p) = try parser.parse(text, baseURL: base) else {
            return XCTFail("expected a media playlist")
        }
        XCTAssertEqual(p.targetDuration, 6)
        XCTAssertEqual(p.playlistType, .vod)
        XCTAssertTrue(p.hasEndList)
        XCTAssertFalse(p.isLive)
        XCTAssertEqual(p.segments.count, 3)
        XCTAssertEqual(p.segments.map(\.sequenceNumber), [100, 101, 102])
        XCTAssertEqual(p.segments[0].title, "intro")
        XCTAssertNil(p.segments[1].title)
        XCTAssertTrue(p.segments[1].discontinuity)
        XCTAssertFalse(p.segments[2].discontinuity)
        XCTAssertEqual(p.segments[1].byteRange, ByteRange(length: 1000, offset: 2000))
        XCTAssertEqual(p.totalDuration, 13.506, accuracy: 1e-9)
        XCTAssertEqual(p.segments[2].uri.absoluteString, "https://cdn.example.com/show/seg102.mp4")
    }

    func testHandlesWindowsLineEndingsAndByteOrderMark() throws {
        let text = "\u{FEFF}#EXTM3U\r\n#EXT-X-TARGETDURATION:4\r\n#EXTINF:4,\r\na.ts\r\n"
        guard case let .media(p) = try parser.parse(text, baseURL: base) else {
            return XCTFail("expected a media playlist")
        }
        XCTAssertEqual(p.segments.count, 1)
        XCTAssertTrue(p.isLive)
    }

    func testRejectsBadInput() {
        XCTAssertThrowsError(try parser.parse("", baseURL: base)) {
            XCTAssertEqual($0 as? PlaylistParseError, .empty)
        }
        XCTAssertThrowsError(try parser.parse("#EXTINF:4,\na.ts", baseURL: base)) {
            XCTAssertEqual($0 as? PlaylistParseError, .missingHeader)
        }
        XCTAssertThrowsError(try parser.parse("#EXTM3U\n#EXTINF:4,\na.ts", baseURL: base)) {
            XCTAssertEqual($0 as? PlaylistParseError, .missingTargetDuration)
        }
        XCTAssertThrowsError(try parser.parse("#EXTM3U\n#EXT-X-TARGETDURATION:4\na.ts", baseURL: base)) {
            XCTAssertEqual($0 as? PlaylistParseError, .uriWithoutTag(line: 3))
        }
        XCTAssertThrowsError(try parser.parse("#EXTM3U\n#EXT-X-STREAM-INF:CODECS=\"avc1\"\nv.m3u8", baseURL: base)) {
            XCTAssertEqual($0 as? PlaylistParseError, .invalidValue(tag: "BANDWIDTH", line: 2))
        }
    }

    func testAttributeListKeepsQuotedCommas() {
        let a = AttributeList.parse(#"BANDWIDTH=1,CODECS="a,b,c",NAME="x=y",DEFAULT=NO"#)
        XCTAssertEqual(a["BANDWIDTH"], "1")
        XCTAssertEqual(a["CODECS"], "a,b,c")
        XCTAssertEqual(a["NAME"], "x=y")
        XCTAssertEqual(a["DEFAULT"], "NO")
    }
}
