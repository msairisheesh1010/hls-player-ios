import AVKit
import Charts
import SwiftUI

struct PlayerScreen: View {
    @State private var model = PlayerModel()
    @State private var customURL = ""

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    PlayerView(player: model.player)
                        .aspectRatio(16 / 9, contentMode: .fit)
                        .background(Color.black)
                        .clipShape(RoundedRectangle(cornerRadius: 12))

                    streamPicker

                    if let error = model.errorMessage {
                        Label(error, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.red)
                            .font(.footnote)
                    }

                    statsGrid
                    bitrateChart
                }
                .padding()
            }
            .navigationTitle("Player")
        }
    }

    private var streamPicker: some View {
        VStack(alignment: .leading, spacing: 8) {
            Menu {
                ForEach(SampleStream.all) { stream in
                    Button(stream.name) { model.load(stream.url) }
                }
            } label: {
                Label("Play a sample stream", systemImage: "list.and.film")
            }
            .buttonStyle(.borderedProminent)

            HStack {
                TextField("https://…/master.m3u8", text: $customURL)
                    .textFieldStyle(.roundedBorder)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                Button("Play") {
                    if let url = URL(string: customURL.trimmingCharacters(in: .whitespaces)) { model.load(url) }
                }
                .disabled(URL(string: customURL) == nil || customURL.isEmpty)
            }
        }
    }

    private var statsGrid: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150))], spacing: 12) {
            StatTile(title: "Status", value: model.status)
            StatTile(title: "Startup time", value: model.startupSeconds.map { String(format: "%.2f s", $0) } ?? "–")
            StatTile(title: "Variant bitrate", value: kbps(model.indicatedKbps))
            StatTile(title: "Network throughput", value: kbps(model.observedKbps))
            StatTile(title: "Buffer ahead", value: String(format: "%.1f s", model.bufferAhead))
            StatTile(title: "Variant switches", value: "\(model.variantSwitches)")
            StatTile(title: "Stalls", value: "\(model.stallCount)")
            StatTile(title: "Dropped frames", value: "\(model.droppedFrames)")
        }
    }

    private var bitrateChart: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Bitrate over time").font(.headline)
            Chart(model.samples) { s in
                LineMark(x: .value("Time (s)", s.time), y: .value("kbps", s.indicatedKbps),
                         series: .value("Series", "Variant bitrate"))
                    .foregroundStyle(by: .value("Series", "Variant bitrate"))
                    .interpolationMethod(.stepEnd)
                LineMark(x: .value("Time (s)", s.time), y: .value("kbps", s.observedKbps),
                         series: .value("Series", "Network throughput"))
                    .foregroundStyle(by: .value("Series", "Network throughput"))
            }
            .chartYAxisLabel("kbps")
            .frame(height: 220)
        }
    }

    private func kbps(_ value: Double) -> String {
        value <= 0 ? "–" : value >= 1000 ? String(format: "%.2f Mbps", value / 1000) : String(format: "%.0f kbps", value)
    }
}

struct StatTile: View {
    let title: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.title3.monospacedDigit()).bold().lineLimit(1).minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
    }
}

/// AVPlayerViewController gives the system playback controls, AirPlay and Picture in Picture.
struct PlayerView: UIViewControllerRepresentable {
    let player: AVPlayer

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let controller = AVPlayerViewController()
        controller.player = player
        controller.allowsPictureInPicturePlayback = true
        controller.canStartPictureInPictureAutomaticallyFromInline = true
        return controller
    }

    func updateUIViewController(_ controller: AVPlayerViewController, context: Context) {
        if controller.player !== player { controller.player = player }
    }
}
