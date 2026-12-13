import Foundation

// MARK: - Network model

/// Piecewise-constant network bandwidth over time. The last piece lasts forever.
public struct BandwidthTrace: Equatable, Sendable {
    public struct Piece: Equatable, Sendable {
        public let duration: Double
        public let kbps: Double

        public init(duration: Double, kbps: Double) {
            self.duration = duration
            self.kbps = kbps
        }
    }

    public let name: String
    public let pieces: [Piece]

    public init(name: String, pieces: [Piece]) {
        precondition(!pieces.isEmpty, "a trace needs at least one piece")
        precondition(pieces.allSatisfy { $0.kbps > 0 && $0.duration > 0 }, "bandwidth and durations must be positive")
        self.name = name
        self.pieces = pieces
    }

    public static func constant(_ kbps: Double, name: String = "constant") -> BandwidthTrace {
        BandwidthTrace(name: name, pieces: [Piece(duration: 1, kbps: kbps)])
    }

    /// Bandwidth at time `t` (seconds).
    public func kbps(at t: Double) -> Double {
        piece(at: t).kbps
    }

    /// Seconds needed to download `kilobits` starting at time `start`, integrating over bandwidth changes.
    public func downloadTime(kilobits: Double, startingAt start: Double) -> Double {
        var remaining = kilobits
        var t = start
        while true {
            let p = piece(at: t)
            let capacity = p.kbps * (p.end - t)
            if capacity >= remaining {
                return t + remaining / p.kbps - start
            }
            remaining -= capacity
            t = p.end
        }
    }

    private func piece(at t: Double) -> (kbps: Double, end: Double) {
        var end = 0.0
        for (i, p) in pieces.enumerated() {
            end += p.duration
            if i == pieces.count - 1 { return (p.kbps, .infinity) }
            if t < end { return (p.kbps, end) }
        }
        return (pieces[pieces.count - 1].kbps, .infinity)
    }

    // A few standard scenarios for the ABR lab.
    public static let stable = BandwidthTrace.constant(8_000, name: "Stable 8 Mbps")
    public static let suddenDrop = BandwidthTrace(name: "Sudden drop", pieces: [
        Piece(duration: 60, kbps: 8_000), Piece(duration: 60, kbps: 900), Piece(duration: 60, kbps: 6_000),
    ])
    public static let commute = BandwidthTrace(name: "Commute (volatile)", pieces: [
        Piece(duration: 15, kbps: 5_000), Piece(duration: 10, kbps: 1_200), Piece(duration: 20, kbps: 7_000),
        Piece(duration: 8, kbps: 600), Piece(duration: 25, kbps: 3_500), Piece(duration: 12, kbps: 9_000),
        Piece(duration: 10, kbps: 800), Piece(duration: 30, kbps: 4_500), Piece(duration: 50, kbps: 2_500),
    ])
    public static let presets: [BandwidthTrace] = [.stable, .suddenDrop, .commute]
}

// MARK: - Algorithms

/// What an ABR algorithm can see when choosing the next segment's bitrate.
public struct ABRContext: Sendable {
    /// Available bitrates in kbps, sorted ascending.
    public let ladderKbps: [Int]
    /// Seconds of video currently buffered ahead of the playhead.
    public let bufferSeconds: Double
    public let maxBufferSeconds: Double
    /// Measured throughput of recent segment downloads, oldest first.
    public let recentThroughputKbps: [Double]
    /// Ladder index used for the previous segment, nil for the first.
    public let lastIndex: Int?
}

public protocol ABRAlgorithm: Sendable {
    var name: String { get }
    /// Index into `context.ladderKbps` for the next segment.
    func chooseIndex(_ context: ABRContext) -> Int
}

/// Rate-based: pick the highest bitrate below a safety fraction of the harmonic mean of recent
/// throughput. The harmonic mean is dragged down by slow samples, so a single fast download does
/// not cause an over-optimistic jump.
public struct ThroughputABR: ABRAlgorithm {
    public let name = "Throughput (harmonic mean)"
    public let safetyFactor: Double

    public init(safetyFactor: Double = 0.8) {
        self.safetyFactor = safetyFactor
    }

    public func chooseIndex(_ context: ABRContext) -> Int {
        let samples = context.recentThroughputKbps.filter { $0 > 0 }
        guard !samples.isEmpty else { return 0 } // no measurements yet: start low
        let harmonic = Double(samples.count) / samples.reduce(0) { $0 + 1 / $1 }
        let budget = harmonic * safetyFactor
        return context.ladderKbps.lastIndex { Double($0) <= budget } ?? 0
    }
}

/// Buffer-based (BBA-0, Huang et al., SIGCOMM 2014): ignore throughput and map buffer level to
/// bitrate. Below the reservoir always play the lowest rung; above reservoir + cushion play the
/// highest; in between interpolate linearly. Trades start-up quality for fewer stalls.
public struct BufferBasedABR: ABRAlgorithm {
    public let name = "Buffer-based (BBA-0)"
    public let reservoir: Double
    public let cushion: Double

    public init(reservoir: Double = 5, cushion: Double = 10) {
        self.reservoir = reservoir
        self.cushion = cushion
    }

    public func chooseIndex(_ context: ABRContext) -> Int {
        let ladder = context.ladderKbps
        guard let low = ladder.first, let high = ladder.last else { return 0 }
        if context.bufferSeconds <= reservoir { return 0 }
        if context.bufferSeconds >= reservoir + cushion { return ladder.count - 1 }
        let target = Double(low) + Double(high - low) * (context.bufferSeconds - reservoir) / cushion
        return ladder.lastIndex { Double($0) <= target } ?? 0
    }
}

// MARK: - Quality of experience

/// QoE in the form used by MPC (Yin et al., SIGCOMM 2015) and Pensieve:
/// total quality minus a penalty per Mbps of bitrate change minus a penalty per second of rebuffering.
public enum QoE {
    public static func score(bitratesKbps: [Int], rebufferSeconds: Double,
                             switchPenalty: Double = 1.0, rebufferPenalty: Double = 4.3) -> Double {
        let mbps = bitratesKbps.map { Double($0) / 1000 }
        let quality = mbps.reduce(0, +)
        let smoothness = zip(mbps, mbps.dropFirst()).reduce(0) { $0 + abs($1.1 - $1.0) }
        return quality - switchPenalty * smoothness - rebufferPenalty * rebufferSeconds
    }
}

// MARK: - Simulator

public struct SimulationConfig: Sendable {
    public var segmentDuration: Double
    public var segmentCount: Int
    public var maxBufferSeconds: Double

    public init(segmentDuration: Double = 4, segmentCount: Int = 60, maxBufferSeconds: Double = 30) {
        self.segmentDuration = segmentDuration
        self.segmentCount = segmentCount
        self.maxBufferSeconds = maxBufferSeconds
    }
}

public struct SimulationResult: Sendable {
    public let algorithm: String
    public let chosenKbps: [Int]
    /// Buffer level (seconds) after each segment finished downloading.
    public let bufferLevels: [Double]
    public let throughputKbps: [Double]
    public let startupSeconds: Double
    public let rebufferSeconds: Double
    public let stallCount: Int
    public let switchCount: Int

    public var averageKbps: Double {
        chosenKbps.isEmpty ? 0 : Double(chosenKbps.reduce(0, +)) / Double(chosenKbps.count)
    }

    public var qoe: Double {
        QoE.score(bitratesKbps: chosenKbps, rebufferSeconds: rebufferSeconds)
    }
}

/// Segment-by-segment playback simulation: download a segment at the chosen bitrate over the
/// bandwidth trace, drain the buffer while downloading, record stalls when it runs dry, and pause
/// downloading when the buffer is full. Deterministic, so algorithms can be compared fairly.
public enum ABRSimulator {
    public static func run(_ algorithm: ABRAlgorithm, ladderKbps: [Int], trace: BandwidthTrace,
                           config: SimulationConfig = SimulationConfig()) -> SimulationResult {
        let ladder = ladderKbps.sorted()
        precondition(!ladder.isEmpty, "ladder must not be empty")

        var clock = 0.0
        var buffer = 0.0
        var playing = false
        var startup = 0.0
        var rebuffer = 0.0
        var stalls = 0
        var lastIndex: Int?
        var chosen: [Int] = []
        var levels: [Double] = []
        var throughputs: [Double] = []

        for _ in 0..<config.segmentCount {
            let context = ABRContext(ladderKbps: ladder, bufferSeconds: buffer,
                                     maxBufferSeconds: config.maxBufferSeconds,
                                     recentThroughputKbps: Array(throughputs.suffix(5)), lastIndex: lastIndex)
            let index = min(max(algorithm.chooseIndex(context), 0), ladder.count - 1)
            let kilobits = Double(ladder[index]) * config.segmentDuration
            let downloadTime = trace.downloadTime(kilobits: kilobits, startingAt: clock)
            throughputs.append(kilobits / downloadTime)

            if playing {
                if downloadTime > buffer + 1e-6 { // tolerance: floating-point noise is not a stall
                    rebuffer += downloadTime - buffer
                    stalls += 1
                    buffer = 0
                } else {
                    buffer -= downloadTime
                }
            }
            clock += downloadTime
            buffer += config.segmentDuration
            if !playing {
                playing = true // start as soon as the first segment is in
                startup = clock
            }
            if buffer > config.maxBufferSeconds { // buffer full: wait before requesting more
                clock += buffer - config.maxBufferSeconds
                buffer = config.maxBufferSeconds
            }

            chosen.append(ladder[index])
            levels.append(buffer)
            lastIndex = index
        }

        let switches = zip(chosen, chosen.dropFirst()).filter { $0.0 != $0.1 }.count
        return SimulationResult(algorithm: algorithm.name, chosenKbps: chosen, bufferLevels: levels,
                                throughputKbps: throughputs, startupSeconds: startup,
                                rebufferSeconds: rebuffer, stallCount: stalls, switchCount: switches)
    }
}
