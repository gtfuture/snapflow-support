import AVFoundation
import AVKit
import SwiftUI

/// Trim page: user confirms the effective time range of the recorded video.
/// Shows a live video preview, a thumbnail filmstrip, and draggable start/end
/// handles on a timeline. The user confirms before any analysis happens.
struct TrimView: View {
    let movieURL: URL
    let onCancel: () -> Void
    let onComplete: ([UIImage]) -> Void

    @State private var player: AVPlayer?
    @State private var asset: AVAsset?
    @State private var duration: Double = 0
    @State private var thumbnails: [UIImage] = []

    @State private var startTime: Double = 0
    @State private var endTime: Double = 0
    @State private var isAnalyzing = false
    @State private var errorMessage: String?
    @State private var isPlaying = false
    @State private var currentTime: Double = 0

    private let timeFormatter: DateComponentsFormatter = {
        let f = DateComponentsFormatter()
        f.allowedUnits = [.minute, .second]
        f.zeroFormattingBehavior = [.pad]
        return f
    }()

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                previewArea
                filmstrip
                timelineArea
                infoRow
                Spacer()
                confirmButton
            }
            .padding(.horizontal, 16)
            .navigationTitle("Trim Recording")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { onCancel() }
                }
            }
            .alert("Error", isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
        }
        .task { await loadVideo() }
    }

    // MARK: - Video loading

    private func loadVideo() async {
        let asset = AVURLAsset(url: movieURL)
        self.asset = asset
        let seconds = try? await asset.load(.duration).seconds
        let dur = seconds ?? 0
        duration = dur
        endTime = dur
        startTime = 0

        let player = AVPlayer(playerItem: AVPlayerItem(asset: asset))
        self.player = player
        self.thumbnails = await generateThumbnails(for: asset, count: 6)

        // Player time observation
        player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.05, preferredTimescale: 600),
            queue: .main
        ) { time in
            Task { @MainActor in
                currentTime = time.seconds
            }
        }
        NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: nil,
            queue: .main
        ) { _ in
            Task { @MainActor in
                isPlaying = false
                player.seek(to: CMTime(seconds: startTime, preferredTimescale: 600))
            }
        }
    }

    private func generateThumbnails(for asset: AVAsset, count: Int) async -> [UIImage] {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 90, height: 160)
        var images: [UIImage] = []
        for i in 0..<count {
            let t = Double(i) / Double(max(count - 1, 1)) * duration
            let time = CMTime(seconds: t, preferredTimescale: 600)
            if let cg = try? generator.copyCGImage(at: time, actualTime: nil) {
                images.append(UIImage(cgImage: cg))
            }
        }
        return images
    }

    // MARK: - Sections

    private var previewArea: some View {
        Group {
            if let player {
                VideoPlayerView(player: player)
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .aspectRatio(9 / 19, contentMode: .fit)
        .frame(maxHeight: 420)
        .background(Color.black)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .onTapGesture {
            togglePlayback()
        }
    }

    private var filmstrip: some View {
        HStack(spacing: 4) {
            ForEach(Array(thumbnails.enumerated()), id: \.offset) { _, image in
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(height: 44)
                    .frame(maxWidth: .infinity)
                    .clipped()
                    .clipShape(RoundedRectangle(cornerRadius: 4))
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var timelineArea: some View {
        TrimTimeline(
            duration: duration,
            startTime: $startTime,
            endTime: $endTime,
            currentTime: currentTime,
            thumbnails: thumbnails
        )
        .frame(height: 56)
    }

    private var infoRow: some View {
        HStack {
            Text(formatTime(startTime))
                .font(.caption.monospacedDigit())
            Spacer()
            Text("Effective \(formatDuration(endTime - startTime))")
                .font(.footnote)
                .foregroundStyle(.secondary)
            Text("~\(estimatedFrames) key frames")
                .font(.footnote)
                .foregroundStyle(.secondary)
            Spacer()
            Text(formatTime(endTime))
                .font(.caption.monospacedDigit())
        }
    }

    private var confirmButton: some View {
        Button {
            analyze()
        } label: {
            if isAnalyzing {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("Analyzing…")
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
            } else {
                Text("Confirm and Analyze")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
            }
        }
        .buttonStyle(.borderedProminent)
        .disabled(isAnalyzing || endTime - startTime < 0.3)
        .padding(.bottom, 12)
    }

    // MARK: - Actions

    private func togglePlayback() {
        guard let player else { return }
        if isPlaying {
            player.pause()
            isPlaying = false
        } else {
            player.seek(to: CMTime(seconds: currentTime, preferredTimescale: 600))
            player.play()
            isPlaying = true
        }
    }

    private func analyze() {
        let range = startTime...endTime
        isAnalyzing = true
        Task { @MainActor in
            let result = await FrameExtractor.extractFrames(from: movieURL, in: range)
            isAnalyzing = false
            if result.frames.count >= 2 {
                onComplete(result.frames)
            } else {
                errorMessage = AppLanguage.localize(
                    "Not enough frames in the selected range. Please widen the trim."
                )
            }
        }
    }

    private var estimatedFrames: Int {
        let effective = endTime - startTime
        guard effective > 0 else { return 0 }
        return max(1, Int(effective / 1.8))
    }

    private func formatTime(_ t: Double) -> String {
        String(format: "%05.1f", t)
    }

    private func formatDuration(_ d: Double) -> String {
        String(format: "%.1f s", d)
    }
}

/// AVPlayer wrapper for SwiftUI.
private struct VideoPlayerView: UIViewRepresentable {
    let player: AVPlayer

    func makeUIView(context: Context) -> PlayerView {
        let view = PlayerView()
        view.player = player
        return view
    }

    func updateUIView(_ uiView: PlayerView, context: Context) {
        uiView.player = player
    }
}

private final class PlayerView: UIView {
    var player: AVPlayer? {
        get { playerLayer.player }
        set { playerLayer.player = newValue }
    }

    private var playerLayer: AVPlayerLayer {
        layer as! AVPlayerLayer
    }

    override class var layerClass: AnyClass { AVPlayerLayer.self }
}
