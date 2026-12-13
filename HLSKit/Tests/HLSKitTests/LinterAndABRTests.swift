import XCTest
@testable import HLSKit

final class PlaylistLinterTests: XCTestCase {
    let base = URL(string: "https://cdn.example.com/master.m3u8")!

    private func rules(_ issues: [LintIssue]) -> Set<String> {
        Set(issues.map(\.rule))
    }

    func testCleanMasterHasNoIssues() throws {
        let text = """
        #EXTM3U
        #EXT-X-INDEPENDENT-SEGMENTS
        #EXT-X-STREAM-INF:BANDWIDTH=1000000,CODECS="avc1.64001f,mp4a.40.2",RESOLUTION=640x360
        a.m3u8
        #EXT-X-STREAM-INF:BANDWIDTH=1800000,CODECS="avc1.64001f,mp4a.40.2",RESOLUTION=960x540
        b.m3u8
        """
        guard case let .master(m) = try PlaylistParser().parse(text, baseURL: base) else { return XCTFail() }
        XCTAssertEqual(PlaylistLinter.lint(m), [])
    }

    func testMasterProblemsAreReported() throws {
        let text = """
        #EXTM3U
        #EXT-X-STREAM-INF:BANDWIDTH=500000,AVERAGE-BANDWIDTH=900000,AUDIO="missing"
        low.m3u8
        #EXT-X-STREAM-INF:BANDWIDTH=4000000,CODECS="avc1.640028"
        high.m3u8
        """
        guard case let .master(m) = try PlaylistParser().parse(text, baseURL: base) else { return XCTFail() }
        let found = rules(PlaylistLinter.lint(m))
        XCTAssertEqual(found, ["independent-segments", "codecs", "average-bandwidth", "audio-group",
                               "resolution", "ladder-gap"])
    }

    func testMediaPlaylistRules() throws {
        let text = """
        #EXTM3U
        #EXT-X-TARGETDURATION:4
        #EXT-X-PLAYLIST-TYPE:VOD
        #EXTINF:4.4,
        ok-rounds-down.ts
        #EXTINF:4.6,
        too-long.ts
        #EXTINF:1.0,
        short.ts
        #EXTINF:4.0,
        last.ts
        """
        guard case let .media(p) = try PlaylistParser().parse(text, baseURL: base) else { return XCTFail() }
        let issues = PlaylistLinter.lint(p)
        XCTAssertEqual(rules(issues), ["target-duration", "vod-endlist", "short-segments"])
        XCTAssertEqual(issues.filter { $0.rule == "target-duration" }.count, 1, "4.4s rounds to 4 and is allowed")
    }
}

final class ABRTests: XCTestCase {
    let ladder = [400, 800, 1_600, 3_000, 6_000]
    let algorithms: [ABRAlgorithm] = [ThroughputABR(), BufferBasedABR()]

    func testDownloadTimeIntegratesAcrossBandwidthChanges() {
        let trace = BandwidthTrace(name: "t", pieces: [.init(duration: 10, kbps: 1_000), .init(duration: 100, kbps: 100)])
        // 10 s at 1000 kbps moves 10,000 kbit; the remaining 2,000 kbit at 100 kbps takes 20 s.
        XCTAssertEqual(trace.downloadTime(kilobits: 12_000, startingAt: 0), 30, accuracy: 1e-9)
        XCTAssertEqual(trace.downloadTime(kilobits: 500, startingAt: 5), 0.5, accuracy: 1e-9)
        XCTAssertEqual(trace.kbps(at: 10), 100)
        XCTAssertEqual(trace.kbps(at: 500), 100, "the last piece extends forever")
    }

    func testFastNetworkReachesTopRungWithoutStalling() {
        for algo in algorithms {
            let r = ABRSimulator.run(algo, ladderKbps: ladder, trace: .constant(10_000))
            XCTAssertEqual(r.chosenKbps.count, 60)
            XCTAssertEqual(r.chosenKbps.last, 6_000, algo.name)
            XCTAssertEqual(r.stallCount, 0, algo.name)
            XCTAssertEqual(r.chosenKbps.first, 400, "\(algo.name) starts on the lowest rung")
        }
    }

    func testNetworkSlowerThanLowestRungStallsEverySegment() {
        // 1600 kbit per segment at 300 kbps = 5.33 s to fetch 4 s of video: every segment after the first stalls.
        for algo in algorithms {
            let r = ABRSimulator.run(algo, ladderKbps: ladder, trace: .constant(300))
            XCTAssertEqual(Set(r.chosenKbps), [400], algo.name)
            XCTAssertEqual(r.stallCount, 59, algo.name)
            XCTAssertEqual(r.rebufferSeconds, 59 * (1_600.0 / 300 - 4), accuracy: 1e-6)
        }
    }

    func testBufferNeverExceedsMaximum() {
        let r = ABRSimulator.run(BufferBasedABR(), ladderKbps: ladder, trace: .constant(50_000))
        XCTAssertLessThanOrEqual(r.bufferLevels.max() ?? 0, 30 + 1e-9)
    }

    func testSuddenDropShowsTheClassicTradeOff() {
        let rate = ABRSimulator.run(ThroughputABR(), ladderKbps: ladder, trace: .suddenDrop)
        let buffer = ABRSimulator.run(BufferBasedABR(), ladderKbps: ladder, trace: .suddenDrop)
        // Rate-based reacts to the measured drop immediately and never stalls, but plays lower quality.
        XCTAssertEqual(rate.stallCount, 0)
        // Buffer-based keeps quality high for longer and pays for it with a stall when bandwidth collapses.
        XCTAssertGreaterThan(buffer.averageKbps, rate.averageKbps)
        XCTAssertGreaterThan(buffer.stallCount, 0)
    }

    func testQoEPenalisesSwitchesAndRebuffering() {
        // quality 1 + 3 + 1 = 5 Mbps, switching |2| + |2| = 4, rebuffer 1 s * 4.3
        XCTAssertEqual(QoE.score(bitratesKbps: [1_000, 3_000, 1_000], rebufferSeconds: 1), -3.3, accuracy: 1e-9)
        XCTAssertEqual(QoE.score(bitratesKbps: [2_000, 2_000], rebufferSeconds: 0), 4, accuracy: 1e-9)
    }

    func testSwitchCount() {
        let r = ABRSimulator.run(ThroughputABR(), ladderKbps: ladder, trace: .constant(10_000))
        XCTAssertEqual(r.switchCount, 1, "one jump from the starting rung straight to the top")
    }
}
