import AVFoundation
import SwiftUI

@main
struct StreamLabApp: App {
    init() {
        // Playback category so audio keeps playing with the silent switch on, and so
        // Picture in Picture and background audio work.
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
    }

    var body: some Scene {
        WindowGroup {
            TabView {
                PlayerScreen()
                    .tabItem { Label("Player", systemImage: "play.rectangle") }
                InspectorScreen()
                    .tabItem { Label("Inspector", systemImage: "list.bullet.rectangle") }
                ABRLabScreen()
                    .tabItem { Label("ABR Lab", systemImage: "chart.xyaxis.line") }
            }
        }
    }
}

/// Apple's public HLS example streams (developer.apple.com/streaming/examples).
struct SampleStream: Identifiable, Hashable {
    let name: String
    let url: URL
    var id: URL { url }

    static let all: [SampleStream] = [
        SampleStream(name: "Bip bop advanced (fMP4)",
                     url: URL(string: "https://devstreaming-cdn.apple.com/videos/streaming/examples/img_bipbop_adv_example_fmp4/master.m3u8")!),
        SampleStream(name: "Bip bop advanced (TS)",
                     url: URL(string: "https://devstreaming-cdn.apple.com/videos/streaming/examples/img_bipbop_adv_example_ts/master.m3u8")!),
        SampleStream(name: "Bip bop basic 16x9",
                     url: URL(string: "https://devstreaming-cdn.apple.com/videos/streaming/examples/bipbop_16x9/bipbop_16x9_variant.m3u8")!),
    ]
}
