import Charts
import HLSKit
import SwiftUI

/// Runs both ABR algorithms over the same simulated network and compares them side by side.
struct ABRLabScreen: View {
    /// A typical 5-rung ladder (kbps), similar in shape to Apple's authoring guidelines.
    private let ladder = [400, 800, 1_600, 3_000, 6_000]
    private let algorithms: [ABRAlgorithm] = [ThroughputABR(), BufferBasedABR()]

    @State private var traceIndex = 1
    @State private var results: [SimulationResult] = []

    private var trace: BandwidthTrace { BandwidthTrace.presets[traceIndex] }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Picker("Network", selection: $traceIndex) {
                        ForEach(BandwidthTrace.presets.indices, id: \.self) { i in
                            Text(BandwidthTrace.presets[i].name).tag(i)
                        }
                    }
                    .pickerStyle(.segmented)

                    Text("Ladder: \(ladder.map { String($0) }.joined(separator: " / ")) kbps · 4 s segments · 30 s max buffer")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    chartCard("Chosen bitrate vs. available bandwidth") {
                        Chart {
                            ForEach(bandwidthPoints) { p in
                                AreaMark(x: .value("Time (s)", p.time), y: .value("kbps", p.kbps))
                                    .foregroundStyle(.gray.opacity(0.2))
                                    .interpolationMethod(.stepEnd)
                            }
                            ForEach(bitratePoints) { p in
                                LineMark(x: .value("Time (s)", p.time), y: .value("kbps", p.kbps),
                                         series: .value("Algorithm", p.algorithm))
                                    .foregroundStyle(by: .value("Algorithm", p.algorithm))
                                    .interpolationMethod(.stepEnd)
                            }
                        }
                        .chartYAxisLabel("kbps")
                    }

                    chartCard("Buffer level") {
                        Chart(bufferPoints) { p in
                            LineMark(x: .value("Time (s)", p.time), y: .value("seconds", p.kbps),
                                     series: .value("Algorithm", p.algorithm))
                                .foregroundStyle(by: .value("Algorithm", p.algorithm))
                        }
                        .chartYAxisLabel("seconds")
                    }

                    metricsTable
                    explanation
                }
                .padding()
            }
            .navigationTitle("ABR Lab")
            .onAppear(perform: run)
            .onChange(of: traceIndex) { run() }
        }
    }

    private func run() {
        results = algorithms.map { ABRSimulator.run($0, ladderKbps: ladder, trace: trace) }
    }

    // MARK: - Chart data

    private struct Point: Identifiable {
        let id = UUID()
        let time: Double
        let kbps: Double
        let algorithm: String
    }

    /// Plot each result against wall-clock time, approximated as segment index x segment duration.
    private var bitratePoints: [Point] {
        results.flatMap { r -> [Point] in
            r.chosenKbps.enumerated().map { i, kbps in
                Point(time: Double(i) * 4, kbps: Double(kbps), algorithm: shortName(r.algorithm))
            }
        }
    }

    private var bufferPoints: [Point] {
        results.flatMap { r -> [Point] in
            r.bufferLevels.enumerated().map { i, level in
                Point(time: Double(i) * 4, kbps: level, algorithm: shortName(r.algorithm))
            }
        }
    }

    private var bandwidthPoints: [Point] {
        stride(from: 0.0, through: 240, by: 2).map { Point(time: $0, kbps: trace.kbps(at: $0), algorithm: "Network") }
    }

    private func shortName(_ name: String) -> String {
        name.components(separatedBy: " (").first ?? name
    }

    // MARK: - Metrics

    private var metricsTable: some View {
        Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 8) {
            GridRow {
                Text("Algorithm").bold()
                Text("Avg").bold()
                Text("Stalls").bold()
                Text("Rebuffer").bold()
                Text("Switches").bold()
                Text("QoE").bold()
            }
            Divider()
            ForEach(results, id: \.algorithm) { r in
                GridRow {
                    Text(shortName(r.algorithm))
                    Text(String(format: "%.0f kbps", r.averageKbps))
                    Text("\(r.stallCount)")
                    Text(String(format: "%.1f s", r.rebufferSeconds))
                    Text("\(r.switchCount)")
                    Text(String(format: "%.1f", r.qoe))
                }
                .monospacedDigit()
            }
        }
        .font(.callout)
        .padding()
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 12))
    }

    private var explanation: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("How to read this").font(.headline)
            Text("Throughput-based ABR follows the measured download speed, so it reacts fast to a drop but stays conservative. Buffer-based ABR (BBA-0) chooses quality from how much video is buffered, so it plays higher quality while the buffer is full but can stall when bandwidth collapses suddenly.")
            Text("QoE = sum of bitrate (Mbps) − |bitrate changes| − 4.3 × rebuffer seconds (the MPC / Pensieve metric).")
                .foregroundStyle(.secondary)
        }
        .font(.callout)
    }

    private func chartCard<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline)
            content().frame(height: 220)
        }
    }
}
