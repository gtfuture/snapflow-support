import Foundation

/// Manages a recorded scroll session in the App Group container: clears prior
/// sessions, tracks status via session.json, and signals completion with
/// done.txt after the MP4 has been finalized.
final class SessionStore {

    struct Session: Codable {
        let status: String
        let duration: Double
        let width: Int
        let height: Int
        let orientation: String
        let createdAt: Date
    }

    nonisolated(unsafe) static let shared = SessionStore()

    /// The App Group identifier shared between the main app and this extension.
    static let appGroupIdentifier = "group.com.hanseas.snapflow"
    static let sessionDirectoryName = "ScrollSession"

    private let fileManager = FileManager.default

    private init() {}

    private var containerURL: URL? {
        fileManager.containerURL(forSecurityApplicationGroupIdentifier: Self.appGroupIdentifier)
    }

    private var sessionURL: URL? {
        containerURL?.appendingPathComponent(Self.sessionDirectoryName, isDirectory: true)
    }

    var movieURL: URL? {
        sessionURL?.appendingPathComponent("session.mp4")
    }

    private var jsonURL: URL? {
        sessionURL?.appendingPathComponent("session.json")
    }

    private var doneURL: URL? {
        sessionURL?.appendingPathComponent("done.txt")
    }

    /// Prepares a fresh session directory, removing any prior session data.
    func startSession() {
        guard let url = sessionURL else { return }
        try? fileManager.removeItem(at: url)
        try? fileManager.createDirectory(at: url, withIntermediateDirectories: true)
    }

    /// Marks the session complete AFTER the MP4 is finalized. The main app only
    /// enters the trim page once it sees done.txt.
    func finishSession(duration: Double, width: Int, height: Int, orientation: String) {
        guard let url = sessionURL else { return }
        let session = Session(
            status: "finished",
            duration: duration,
            width: width,
            height: height,
            orientation: orientation,
            createdAt: Date()
        )
        if let data = try? JSONEncoder().encode(session) {
            try? data.write(to: url.appendingPathComponent("session.json"))
        }
        try? Data().write(to: url.appendingPathComponent("done.txt"))
    }

    func failSession(message: String) {
        guard let url = sessionURL else { return }
        let payload = ["status": "failed", "message": message]
        if let data = try? JSONSerialization.data(withJSONObject: payload) {
            try? data.write(to: url.appendingPathComponent("session.json"))
        }
        try? Data().write(to: url.appendingPathComponent("done.txt"))
    }
}
