import AVFoundation
import Foundation
import Observation

/// One point on the live bitrate chart.
struct BitrateSample: Identifiable {
    let id = UUID()
    let time: Double
    let indicatedKbps: Double
    let observedKbps: Double
    let bufferSeconds: Double
}

/// Wraps AVPlayer and turns AVFoundation's access log, KVO and notifications into the numbers a
/// streaming engineer watches: startup time, current variant bitrate, measured network throughput,
/// buffer ahead of the playhead, stalls and dropped frames.
@Observable
final class PlayerModel {
    let player = AVPlayer()

    var currentURL: URL?
    var status = "Idle"
    var errorMessage: String?
    var startupSeconds: Double?
    var indicatedKbps: Double = 0
    var observedKbps: Double = 0
    var bufferAhead: Double = 0
    var stallCount = 0
    var droppedFrames = 0
    var variantSwitches = 0
    var samples: [BitrateSample] = []

    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var tokens: [NSObjectProtocol] = []
    @ObservationIgnored private var controlStatusObservation: NSKeyValueObservation?
    @ObservationIgnored private var itemStatusObservation: NSKeyValueObservation?
    @ObservationIgnored private var playRequestedAt = Date()
    @ObservationIgnored private var lastIndicated: Double = 0

    init() {
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.5, preferredTimescale: 600), queue: .main
        ) { [weak self] time in
            self?.sample(at: time)
        }
        controlStatusObservation = player.observe(\.timeControlStatus, options: [.new]) { [weak self] player, _ in
            let status = player.timeControlStatus
            DispatchQueue.main.async { self?.handle(status) }
        }
    }

    deinit {
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        for token in tokens { NotificationCenter.default.removeObserver(token) }
    }

    func load(_ url: URL) {
        resetStats()
        currentURL = url
        let item = AVPlayerItem(url: url)
        observe(item)
        player.replaceCurrentItem(with: item)
        playRequestedAt = Date()
        player.play()
    }

    // MARK: - Observation

    private func observe(_ item: AVPlayerItem) {
        for token in tokens { NotificationCenter.default.removeObserver(token) }
        tokens = []
        let center = NotificationCenter.default
        tokens.append(center.addObserver(forName: .AVPlayerItemPlaybackStalled, object: item, queue: .main) { [weak self] _ in
            self?.status = "Stalled"
        })
        tokens.append(center.addObserver(forName: .AVPlayerItemNewAccessLogEntry, object: item, queue: .main) { [weak self] _ in
            self?.readAccessLog(item)
        })
        itemStatusObservation = item.observe(\.status, options: [.new]) { [weak self] item, _ in
            let message = item.status == .failed ? (item.error?.localizedDescription ?? "Playback failed") : nil
            DispatchQueue.main.async {
                if let message {
                    self?.errorMessage = message
                    self?.status = "Failed"
                }
            }
        }
    }

    private func handle(_ controlStatus: AVPlayer.TimeControlStatus) {
        switch controlStatus {
        case .playing:
            status = "Playing"
            if startupSeconds == nil {
                startupSeconds = Date().timeIntervalSince(playRequestedAt)
            }
        case .waitingToPlayAtSpecifiedRate:
            status = "Buffering"
        case .paused:
            status = "Paused"
        @unknown default:
            status = "Unknown"
        }
    }

    /// The access log has one event per variant played; the last one is the current variant.
    private func readAccessLog(_ item: AVPlayerItem) {
        guard let events = item.accessLog()?.events, let last = events.last else { return }
        if last.indicatedBitrate > 0 {
            if lastIndicated > 0 && last.indicatedBitrate != lastIndicated { variantSwitches += 1 }
            lastIndicated = last.indicatedBitrate
            indicatedKbps = last.indicatedBitrate / 1000
        }
        if last.observedBitrate > 0 { observedKbps = last.observedBitrate / 1000 }
        stallCount = events.reduce(0) { $0 + max($1.numberOfStalls, 0) }
        droppedFrames = events.reduce(0) { $0 + max($1.numberOfDroppedVideoFrames, 0) }
    }

    private func sample(at time: CMTime) {
        guard let item = player.currentItem, time.isNumeric else { return }
        readAccessLog(item)
        let ranges = item.loadedTimeRanges.map(\.timeRangeValue)
        if let range = ranges.first(where: { $0.containsTime(time) }) {
            bufferAhead = max(0, range.end.seconds - time.seconds)
        } else {
            bufferAhead = 0
        }
        samples.append(BitrateSample(time: time.seconds, indicatedKbps: indicatedKbps,
                                     observedKbps: observedKbps, bufferSeconds: bufferAhead))
        if samples.count > 240 { samples.removeFirst(samples.count - 240) } // last 2 minutes
    }

    private func resetStats() {
        status = "Loading"
        errorMessage = nil
        startupSeconds = nil
        indicatedKbps = 0
        observedKbps = 0
        bufferAhead = 0
        stallCount = 0
        droppedFrames = 0
        variantSwitches = 0
        lastIndicated = 0
        samples = []
    }
}
