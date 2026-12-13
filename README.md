# StreamLab: HLS player and streaming lab for iOS

[![CI](https://github.com/msairisheesh1010/hls-player-ios/actions/workflows/ci.yml/badge.svg)](https://github.com/msairisheesh1010/hls-player-ios/actions/workflows/ci.yml)
![Swift](https://img.shields.io/badge/Swift-5.9-orange)
![iOS](https://img.shields.io/badge/iOS-17%2B-blue)
![License](https://img.shields.io/badge/license-MIT-green)

An iOS app for **playing, inspecting and understanding HTTP Live Streaming (HLS)**. It's built in
SwiftUI on AVFoundation, on top of **HLSKit**, a dependency-free Swift package written from scratch
with an RFC 8216 playlist parser, a playlist validator and an adaptive-bitrate (ABR) simulator.

| Tab | What it does |
|---|---|
| **Player** | Plays any HLS stream with `AVPlayerViewController` (system controls, AirPlay, Picture in Picture) and shows live QoE stats from AVFoundation's access log: **startup time**, current **variant bitrate**, measured **network throughput**, **buffer ahead**, **variant switches**, **stalls** and **dropped frames**. A Swift Charts graph plots bitrate vs. throughput over time. |
| **Inspector** | Fetches a master playlist and shows the **bitrate ladder** (resolution, bandwidth, codecs, frame rate) and the audio and subtitle **renditions**. Tap a variant to drill into its media playlist and segments. Every playlist is **validated** against RFC 8216 and Apple's HLS authoring rules. |
| **ABR Lab** | Runs two classic ABR algorithms over the same simulated network (stable, sudden drop, volatile "commute") and charts chosen bitrate, buffer level, stalls, switches and a **QoE score**. |

## HLSKit

A Swift package with no dependencies and only Foundation imports, so it is easy to unit test.

**`PlaylistParser`** handles master and media playlists: `EXT-X-STREAM-INF`, `EXT-X-MEDIA`,
`EXTINF`, `EXT-X-BYTERANGE`, `EXT-X-DISCONTINUITY`, `EXT-X-ENDLIST`, `EXT-X-PLAYLIST-TYPE` and media
sequence numbers. It resolves relative URIs and tolerates CRLF line endings and byte-order marks.
The attribute-list parser handles quoted values that contain commas, such as
`CODECS="avc1.640028,mp4a.40.2"`, which a naive `split(",")` gets wrong. Errors are typed and carry
line numbers.

**`PlaylistLinter`** is a small subset of Apple's `mediastreamvalidator`:

| Rule | Severity | Why it matters |
|---|---|---|
| `target-duration` | error | RFC 8216: every `EXTINF`, rounded, must be ≤ `EXT-X-TARGETDURATION` |
| `vod-endlist` | error | A VOD playlist without `#EXT-X-ENDLIST` is treated as live |
| `average-bandwidth` | error | `AVERAGE-BANDWIDTH` can't exceed peak `BANDWIDTH` |
| `audio-group` | error | A variant references an `AUDIO` group that doesn't exist |
| `codecs` | warning | Without `CODECS` the player has to download media to know if it can play it |
| `resolution` | warning | Video variants should declare `RESOLUTION` |
| `independent-segments` | warning | Lets players switch variants on any segment |
| `ladder-gap` | warning | Rungs more than 2x apart cause big visible quality jumps |
| `short-segments`, `live-window`, `duplicate-bandwidth` | warning | Request overhead, live-edge stalls, ambiguous ladders |

**ABR simulator** (`ABR.swift`):
- **`ThroughputABR`** picks the highest rung below 80% of the *harmonic mean* of the last 5 segment
  download speeds. The harmonic mean is pulled down by slow samples, so one fast download can't cause
  an over-optimistic jump.
- **`BufferBasedABR`** implements BBA-0 (Huang et al., SIGCOMM 2014). It ignores throughput and maps
  buffer level to bitrate: below a 5 s reservoir it plays the lowest rung, above reservoir + 10 s
  cushion it plays the highest, and it interpolates in between.
- **`ABRSimulator`** works segment by segment. It integrates download time over a piecewise bandwidth
  trace, drains the buffer during downloads, records stalls when the buffer runs dry, and pauses
  downloading when the buffer is full.
- **`QoE`** uses the MPC / Pensieve metric: Σ bitrate (Mbps) − Σ |bitrate change| − 4.3 × rebuffer seconds.

The tests check the classic trade-off on a sudden bandwidth drop. Throughput-based ABR never stalls
but averages lower quality. BBA keeps higher average quality and pays for it with a stall when the
network collapses.

## Tests

`swift test --package-path HLSKit` runs XCTest suites covering:
- master and media parsing, relative URL resolution, byte ranges, discontinuities, CRLF and BOM
  handling, and every typed parse error;
- each lint rule, with a clean playlist producing zero issues;
- download-time integration across bandwidth changes, the top rung reached on a fast network, a stall
  on every segment when the network is slower than the lowest rung, the buffer cap, the sudden-drop
  trade-off, and QoE arithmetic.

CI runs these tests and builds the iOS app on a macOS runner on every push.

## Run it

Requirements: Xcode 15 or later and iOS 17 or later.

```bash
brew install xcodegen      # one time
xcodegen generate          # creates StreamLab.xcodeproj from project.yml
open StreamLab.xcodeproj   # pick an iPhone simulator, Run
```

The Xcode project is generated from `project.yml` rather than committed. That keeps the repo free of
`.pbxproj` merge conflicts.

## Design notes

- **Logic in a package, UI in the app.** Everything testable (parsing, validation, ABR) lives in
  HLSKit with no UIKit or AVFoundation imports, so it runs under `swift test` in about a second.
- **AVFoundation's access log is the source of truth.** `indicatedBitrate` is the variant the player
  chose, `observedBitrate` is measured network throughput, and the gap between them is the ABR safety
  margin you can watch live.
- **A deterministic simulator over real-device testing for algorithms.** The same bandwidth trace makes
  algorithm comparisons fair and repeatable, which real networks can't do.

## Layout

```
HLSKit/                         Swift package (no dependencies)
  Sources/HLSKit/
    Models.swift                Variant, Rendition, MasterPlaylist, MediaPlaylist, Segment
    AttributeList.swift         quoted-comma-safe attribute parser
    PlaylistParser.swift        RFC 8216 parser with typed errors
    PlaylistLinter.swift        spec and authoring-guideline checks
    ABR.swift                   bandwidth traces, ThroughputABR, BBA-0, simulator, QoE
  Tests/HLSKitTests/            XCTest suites
StreamLab/                      SwiftUI app (iOS 17, Observation, Swift Charts)
  PlayerModel.swift             AVPlayer + KVO + access log -> live stats
  PlayerScreen.swift            player, stats tiles, bitrate chart, PiP
  InspectorScreen.swift         ladder, renditions, validation, segment drill-down
  ABRLabScreen.swift            algorithm comparison charts and metrics
project.yml                     XcodeGen spec
```

## License

MIT © Sai Risheesh Meka
