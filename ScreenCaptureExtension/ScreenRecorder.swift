import AVFoundation
import Foundation
import ReplayKit

/// Records the ReplayKit video sample stream directly into an MP4 file inside
/// the App Group container using AVAssetWriter. No decoding is performed here;
/// the main app handles smart frame extraction from the recorded video.
final class ScreenRecorder: @unchecked Sendable {

    static let shared = ScreenRecorder()

    private var writer: AVAssetWriter?
    private var videoInput: AVAssetWriterInput?
    private var writerSessionStarted = false
    private var lastPTS: CMTime = .zero
    private var failureMessage: String?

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
        failureMessage = nil
        return true
    }

    /// Appends a video sample buffer to the current recording.
    func append(_ sampleBuffer: CMSampleBuffer) {
        guard let writer, writer.status == .unknown || writer.status == .writing else {
            return
        }

        if !writerSessionStarted {
            guard let formatDescription = sampleBuffer.formatDescription else { return }
            let dimensions = CMVideoFormatDescriptionGetDimensions(formatDescription)
            guard dimensions.width > 0, dimensions.height > 0 else { return }
            let outputSettings: [String: Any] = [
                AVVideoCodecKey: AVVideoCodecType.h264,
                AVVideoWidthKey: Int(dimensions.width),
                AVVideoHeightKey: Int(dimensions.height)
            ]
            guard writer.canApply(outputSettings: outputSettings, forMediaType: .video) else {
                failureMessage = "The device cannot encode this screen size as H.264."
                return
            }
            let input = AVAssetWriterInput(
                mediaType: .video,
                outputSettings: outputSettings,
                sourceFormatHint: formatDescription
            )
            input.expectsMediaDataInRealTime = true
            guard writer.canAdd(input) else {
                failureMessage = "The video writer rejected the ReplayKit input."
                return
            }
            writer.add(input)
            videoInput = input
            writerSessionStarted = writer.startWriting()
            guard writerSessionStarted else {
                failureMessage = writer.error?.localizedDescription ?? "The video writer could not start."
                return
            }
            writer.startSession(atSourceTime: sampleBuffer.presentationTimeStamp)
        }

        guard let videoInput, videoInput.isReadyForMoreMediaData else { return }
        if !videoInput.append(sampleBuffer) {
            failureMessage = writer.error?.localizedDescription ?? "A captured frame could not be written."
        }
    }

    /// Finishes the recording, then calls the completion handler.
    func finish(completion: @escaping @Sendable (String?) -> Void) {
        guard let writer, writerSessionStarted else {
            completion(failureMessage ?? "No video frames were written.")
            return
        }
        videoInput?.markAsFinished()
        writer.finishWriting { [weak self] in
            guard let self else {
                completion("The video writer ended unexpectedly.")
                return
            }
            let error = self.writer?.status == .completed
                ? nil
                : (self.writer?.error?.localizedDescription ?? self.failureMessage ?? "The video could not be finalized.")
            self.cleanup()
            completion(error)
        }
    }

    private func cleanup() {
        writer = nil
        videoInput = nil
        writerSessionStarted = false
    }
}
