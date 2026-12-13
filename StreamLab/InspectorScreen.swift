import HLSKit
import SwiftUI

/// Fetches a playlist, parses it with HLSKit and shows the bitrate ladder, renditions and lint issues.
struct InspectorScreen: View {
    @State private var urlText = SampleStream.all[0].url.absoluteString
    @State private var master: MasterPlaylist?
    @State private var media: MediaPlaylist?
    @State private var issues: [LintIssue] = []
    @State private var errorText: String?
    @State private var loading = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    TextField("Playlist URL", text: $urlText, axis: .vertical)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                    Menu("Sample streams") {
                        ForEach(SampleStream.all) { s in
                            Button(s.name) { urlText = s.url.absoluteString }
                        }
                    }
                    Button {
                        Task { await load() }
                    } label: {
                        if loading { ProgressView() } else { Text("Fetch and inspect") }
                    }
                    .disabled(loading)
                }

                if let errorText {
                    Section("Error") { Text(errorText).foregroundStyle(.red) }
                }

                if let master {
                    MasterSections(playlist: master)
                }
                if let media {
                    MediaSummarySection(playlist: media)
                }
                if master != nil || media != nil {
                    IssuesSection(issues: issues)
                }
            }
            .navigationTitle("Inspector")
        }
    }

    private func load() async {
        guard let url = URL(string: urlText.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            errorText = "Not a valid URL"
            return
        }
        loading = true
        defer { loading = false }
        do {
            switch try await PlaylistLoader.load(url) {
            case .master(let m):
                master = m
                media = nil
                issues = PlaylistLinter.lint(m)
            case .media(let p):
                media = p
                master = nil
                issues = PlaylistLinter.lint(p)
            }
            errorText = nil
        } catch {
            errorText = String(describing: error)
            master = nil
            media = nil
        }
    }
}

enum PlaylistLoader {
    static func load(_ url: URL) async throws -> Playlist {
        let (data, response) = try await URLSession.shared.data(from: url)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw URLError(.badServerResponse)
        }
        return try PlaylistParser().parse(String(decoding: data, as: UTF8.self), baseURL: url)
    }
}

private struct MasterSections: View {
    let playlist: MasterPlaylist

    var body: some View {
        Section("Bitrate ladder (\(playlist.variants.count) variants)") {
            ForEach(playlist.variants.sorted { $0.bandwidth < $1.bandwidth }) { v in
                NavigationLink {
                    MediaPlaylistScreen(url: v.uri)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(v.resolution?.description ?? "audio only").bold()
                            Spacer()
                            Text("\(v.bandwidth / 1000) kbps").monospacedDigit()
                        }
                        Text(v.codecs.joined(separator: ", "))
                            .font(.caption).foregroundStyle(.secondary)
                        if let fps = v.frameRate {
                            Text(String(format: "%.2f fps", fps)).font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        if !playlist.renditions.isEmpty {
            Section("Renditions") {
                ForEach(Array(playlist.renditions.enumerated()), id: \.offset) { _, r in
                    HStack {
                        Text(r.type).font(.caption.bold()).padding(4)
                            .background(.blue.opacity(0.15), in: RoundedRectangle(cornerRadius: 4))
                        Text(r.name)
                        Spacer()
                        Text(r.language ?? "").foregroundStyle(.secondary)
                        if r.isDefault { Image(systemName: "star.fill").foregroundStyle(.yellow) }
                    }
                }
            }
        }
    }
}

private struct MediaSummarySection: View {
    let playlist: MediaPlaylist

    var body: some View {
        Section("Media playlist") {
            LabeledContent("Type", value: playlist.isLive ? "Live" : (playlist.playlistType?.rawValue ?? "VOD"))
            LabeledContent("Segments", value: "\(playlist.segments.count)")
            LabeledContent("Total duration", value: String(format: "%.1f s", playlist.totalDuration))
            LabeledContent("Target duration", value: "\(playlist.targetDuration) s")
            LabeledContent("Media sequence", value: "\(playlist.mediaSequence)")
            LabeledContent("Discontinuities", value: "\(playlist.segments.filter(\.discontinuity).count)")
        }
    }
}

private struct IssuesSection: View {
    let issues: [LintIssue]

    var body: some View {
        Section("Validation (\(issues.count) issues)") {
            if issues.isEmpty {
                Label("No issues found", systemImage: "checkmark.seal.fill").foregroundStyle(.green)
            }
            ForEach(issues) { issue in
                Label {
                    VStack(alignment: .leading) {
                        Text(issue.message)
                        Text(issue.rule).font(.caption2).foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(systemName: issue.severity == .error ? "xmark.octagon.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(issue.severity == .error ? Color.red : Color.orange)
                }
            }
        }
    }
}

/// Drill-down into one variant's media playlist.
private struct MediaPlaylistScreen: View {
    let url: URL
    @State private var playlist: MediaPlaylist?
    @State private var issues: [LintIssue] = []
    @State private var errorText: String?

    var body: some View {
        List {
            if let errorText {
                Text(errorText).foregroundStyle(.red)
            }
            if let playlist {
                MediaSummarySection(playlist: playlist)
                IssuesSection(issues: issues)
                Section("Segments") {
                    ForEach(playlist.segments.prefix(200), id: \.sequenceNumber) { s in
                        HStack {
                            Text("#\(s.sequenceNumber)").monospacedDigit().foregroundStyle(.secondary)
                            Text(s.uri.lastPathComponent).lineLimit(1)
                            Spacer()
                            Text(String(format: "%.3f s", s.duration)).monospacedDigit()
                        }
                        .font(.caption)
                    }
                }
            } else if errorText == nil {
                ProgressView()
            }
        }
        .navigationTitle(url.deletingLastPathComponent().lastPathComponent)
        .task {
            do {
                guard case let .media(p) = try await PlaylistLoader.load(url) else {
                    errorText = "Expected a media playlist"
                    return
                }
                playlist = p
                issues = PlaylistLinter.lint(p)
            } catch {
                errorText = String(describing: error)
            }
        }
    }
}
