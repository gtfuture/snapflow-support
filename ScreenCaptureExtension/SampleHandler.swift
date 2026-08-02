import ReplayKit
import UserNotifications

/// Broadcast Upload Extension that records the ReplayKit screen feed into an
/// MP4 in the App Group container. Frame extraction and stitching happen later
/// in the main app.
final class SampleHandler: RPBroadcastSampleHandler, @unchecked Sendable {

    private var sessionDuration: Double = 0
    private var started = false

    override func broadcastStarted(withSetupInfo setupInfo: [String: NSObject]?) {
        SessionStore.shared.startSession()
        guard let url = SessionStore.shared.movieURL else {
            finishBroadcastGracefully()
            return
        }
        started = ScreenRecorder.shared.start(url: url)
        if !started {
            finishBroadcastGracefully()
        }
    }

    override func broadcastPaused() {}

    override func broadcastResumed() {}

    override func broadcastFinished() {
        finalizeRecording()
    }

    override func processSampleBuffer(_ sampleBuffer: CMSampleBuffer, with sampleBufferType: RPSampleBufferType) {
        switch sampleBufferType {
        case .video:
            let duration = CMTimeGetSeconds(sampleBuffer.presentationTimeStamp)
            if duration > 0 {
                sessionDuration = duration
            }
            if started {
                ScreenRecorder.shared.append(sampleBuffer)
            }
        case .audioApp, .audioMic:
            break
        @unknown default:
            break
        }
    }

    private func finalizeRecording() {
        guard started else {
            finishBroadcastGracefully()
            return
        }
        ScreenRecorder.shared.finish { [weak self] errorMessage in
            if let errorMessage {
                SessionStore.shared.failSession(message: errorMessage)
            } else {
                self?.writeMetadata()
            }
        }
    }

    private func writeMetadata() {
        SessionStore.shared.finishSession(
            duration: sessionDuration,
            width: 0,
            height: 0,
            orientation: "portrait"
        )
        postReadyNotification()
    }

    /// Posts a system notification so the user can tap back into Snapflow even
    /// if they are still in another app.
    private func postReadyNotification() {
        let content = UNMutableNotificationContent()
        content.title = "Scroll capture finished"
        content.body = "Your recording is ready to trim. Tap to open."
        content.sound = .default
        content.categoryIdentifier = "scrollSessionReady"
        if let url = SessionStore.shared.movieURL {
            content.userInfo["sessionURL"] = url.absoluteString
        }
        let request = UNNotificationRequest(
            identifier: "scrollSession.ready",
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(request) { _ in }
    }

    private func finishBroadcastGracefully() {
        SessionStore.shared.finishSession(duration: 0, width: 0, height: 0, orientation: "portrait")
    }
}
