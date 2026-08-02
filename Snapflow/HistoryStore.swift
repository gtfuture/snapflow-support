import Foundation
import UIKit

struct HistoryItem: Codable, Identifiable, Hashable {
    let id: UUID
    let createdAt: Date
    let width: Int
    let height: Int

    var filename: String { "\(id.uuidString).png" }
}

@MainActor
final class HistoryStore: ObservableObject {
    @Published private(set) var items: [HistoryItem] = []

    private let directory: URL
    private let indexURL: URL

    init(directory customDirectory: URL? = nil, fileManager: FileManager = .default) {
        let base = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        directory = customDirectory ?? base.appendingPathComponent("SnapflowHistory", isDirectory: true)
        indexURL = directory.appendingPathComponent("index.json")

        do {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            if fileManager.fileExists(atPath: indexURL.path) {
                items = try JSONDecoder().decode([HistoryItem].self, from: Data(contentsOf: indexURL))
            }
        } catch {
            items = []
        }
    }

    func add(_ image: UIImage) throws {
        guard let data = image.pngData(), let cgImage = image.cgImage else {
            throw StitchError.exportFailed
        }
        let item = HistoryItem(
            id: UUID(),
            createdAt: Date(),
            width: cgImage.width,
            height: cgImage.height
        )
        try data.write(to: directory.appendingPathComponent(item.filename), options: .atomic)
        items.insert(item, at: 0)

        while items.count > 30, let expired = items.last {
            try? FileManager.default.removeItem(at: directory.appendingPathComponent(expired.filename))
            items.removeLast()
        }
        try saveIndex()
    }

    func image(for item: HistoryItem) -> UIImage? {
        UIImage(contentsOfFile: directory.appendingPathComponent(item.filename).path)
    }

    func delete(_ item: HistoryItem) {
        try? FileManager.default.removeItem(at: directory.appendingPathComponent(item.filename))
        items.removeAll { $0.id == item.id }
        try? saveIndex()
    }

    private func saveIndex() throws {
        try JSONEncoder().encode(items).write(to: indexURL, options: .atomic)
    }
}
