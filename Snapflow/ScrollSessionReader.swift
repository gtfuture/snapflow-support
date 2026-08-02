import AVFoundation
import Foundation
import UIKit

/// Reads a recorded scroll session (session.mp4 + session.json) from the App
/// Group container. The main app shows a trim page once done.txt appears,
/// without immediately analyzing frames.
@MainActor
final class ScrollSessionReader: ObservableObject {

    struct SessionInfo {
        let status: String
        let duration: Double
        let createdAt: Date
        let message: String?
    }

    /// Must match the ScreenCaptureExtension app group identifier.
    static let appGroupIdentifier = "group.com.hanseas.snapflow"
    static let sessionDirectoryName = "ScrollSession"

    @Published private(set) var movieURL: URL?
    @Published private(set) var isComplete = false
    @Published private(set) var sessionInfo: SessionInfo?

    private let fileManager = FileManager.default
    private var pollingTask: Task<Void, Never>?

    private var containerURL: URL? {
        fileManager.containerURL(forSecurityApplicationGroupIdentifier: Self.appGroupIdentifier)
    }

    private var sessionURL: URL? {
        containerURL?.appendingPathComponent(Self.sessionDirectoryName, isDirectory: true)
    }

    /// Starts monitoring the shared directory for a completed recording.
    func startMonitoring() {
        guard pollingTask == nil else { return }
        pollingTask = Task { [weak self] in
            while !Task.isCancelled {
                self?.refresh()
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
        }
    }

    func stopMonitoring() {
        pollingTask?.cancel()
        pollingTask = nil
    }

    func reset() {
        stopMonitoring()
        movieURL = nil
        isComplete = false
        sessionInfo = nil
    }

    /// Deletes the entire session directory (video + metadata).
    func discardSession() {
        guard let url = sessionURL else { return }
        try? fileManager.removeItem(at: url)
        reset()
    }

    private func refresh() {
        guard let url = sessionURL else { return }
        let mp4 = url.appendingPathComponent("session.mp4")
        let done = url.appendingPathComponent("done.txt")
        let completed = fileManager.fileExists(atPath: done.path)
        movieURL = fileManager.fileExists(atPath: mp4.path) ? mp4 : nil

        // Read metadata before publishing completion. HomeView reacts to
        // isComplete immediately and needs the status/message in that turn.
        if completed, sessionInfo == nil {
            let jsonURL = url.appendingPathComponent("session.json")
            if let data = try? Data(contentsOf: jsonURL),
               let raw = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                sessionInfo = SessionInfo(
                    status: raw["status"] as? String ?? "finished",
                    duration: raw["duration"] as? Double ?? 0,
                    createdAt: Date(),
                    message: raw["message"] as? String
                )
            }
        }
        isComplete = completed
    }
}
