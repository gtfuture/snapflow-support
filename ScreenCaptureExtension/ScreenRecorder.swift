import AVFoundation
import Foundation
import ReplayKit

/// Records the ReplayKit video sample stream directly into an MP4 file inside
/// the App Group container using AVAssetWriter. No decoding is performed here;
/// the main app handles smart frame extraction from the recorded video.
final class ScreenRecorder {

    nonisolated(unsafe) static let shared = ScreenRecorder()

    private var writer: AVAssetWriter?
    private var videoInput: AVAssetWriterInput?
    private var writerSessionStarted = false
    private var lastPTS: CMTime = .zero

    private init() {}

    /// Begins recording to a fresh session.mp4 in the shared container.
    /// Returns the target URL on success.
    @discardableResult
    func start(url: URL) -> Bool {
        try? FileManager.default.removeItem(at: url)
        let fileManager = FileManager.default
        try? fileManager.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )

        guard let writer = try? AVAssetWriter(outputURL: url, fileType: .mp4) else {
            return false
        }
        self.writer = writer
        writerSessionStarted = false
        lastPTS = .zero
        return true
    }

    /// Appends a video sample buffer to the current recording.
    func append(_ sampleBuffer: CMSampleBuffer) {
        guard let writer, writer.status == .unknown || writer.status == .writing else {
            return
        }

        if !writerSessionStarted {
            guard let formatDescription = sampleBuffer.formatDescription else { return }
            let input = AVAssetWriterInput(
                mediaType: .video,
                outputSettings: nil,
                sourceFormatHint: formatDescription
            )
            input.expectsMediaDataInRealTime = true
            writer.add(input)
            videoInput = input
            writerSessionStarted = writer.startWriting()
            guard writerSessionStarted else { return }
            writer.startSession(atSourceTime: sampleBuffer.presentationTimeStamp)
        }

        guard let videoInput, videoInput.isReadyForMoreMediaData else { return }
        videoInput.append(sampleBuffer)
    }

    /// Finishes the recording, then calls the completion handler.
    func finish(completion: @escaping () -> Void) {
        guard let writer, writerSessionStarted else {
            completion()
            return
        }
        videoInput?.markAsFinished()
        writer.finishWriting { [weak self] in
            self?.cleanup()
            completion()
        }
    }

    private func cleanup() {
        writer = nil
        videoInput = nil
        writerSessionStarted = false
    }
}
