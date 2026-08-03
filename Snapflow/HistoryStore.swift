import Foundation
import ImageIO
import UIKit
import UniformTypeIdentifiers

struct HistoryItem: Codable, Identifiable, Hashable {
    let id: UUID
    let createdAt: Date
    let width: Int
    let height: Int

    var filename: String { "\(id.uuidString).png" }
    var thumbnailFilename: String { "\(id.uuidString)-thumbnail.jpg" }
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
        guard let cgImage = image.cgImage else { throw StitchError.exportFailed }
        let item = HistoryItem(
            id: UUID(),
            createdAt: Date(),
            width: cgImage.width,
            height: cgImage.height
        )
        let imageURL = directory.appendingPathComponent(item.filename)
        try writePNG(cgImage, to: imageURL)
        if let thumbnailData = makeThumbnail(from: imageURL)?.jpegData(compressionQuality: 0.85) {
            try thumbnailData.write(
                to: directory.appendingPathComponent(item.thumbnailFilename),
                options: .atomic
            )
        }
        items.insert(item, at: 0)

        while items.count > 30, let expired = items.last {
            try? FileManager.default.removeItem(at: directory.appendingPathComponent(expired.filename))
            try? FileManager.default.removeItem(at: directory.appendingPathComponent(expired.thumbnailFilename))
            items.removeLast()
        }
        try saveIndex()
    }

    func image(for item: HistoryItem) -> UIImage? {
        let url = directory.appendingPathComponent(item.filename)
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, [
                  kCGImageSourceShouldCache: true,
                  kCGImageSourceShouldCacheImmediately: true
              ] as CFDictionary) else { return nil }
        return UIImage(cgImage: image)
    }

    func thumbnail(for item: HistoryItem) -> UIImage? {
        let thumbnailURL = directory.appendingPathComponent(item.thumbnailFilename)
        if let thumbnail = UIImage(contentsOfFile: thumbnailURL.path) {
            return thumbnail
        }

        let imageURL = directory.appendingPathComponent(item.filename)
        guard let thumbnail = makeThumbnail(from: imageURL) else { return nil }
        if let data = thumbnail.jpegData(compressionQuality: 0.85) {
            try? data.write(to: thumbnailURL, options: .atomic)
        }
        return thumbnail
    }

    func delete(_ item: HistoryItem) {
        try? FileManager.default.removeItem(at: directory.appendingPathComponent(item.filename))
        try? FileManager.default.removeItem(at: directory.appendingPathComponent(item.thumbnailFilename))
        items.removeAll { $0.id == item.id }
        try? saveIndex()
    }

    private func writePNG(_ image: CGImage, to url: URL) throws {
        let temporaryURL = directory.appendingPathComponent("\(UUID().uuidString).tmp")
        defer { try? FileManager.default.removeItem(at: temporaryURL) }

        guard let destination = CGImageDestinationCreateWithURL(
            temporaryURL as CFURL,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else { throw StitchError.exportFailed }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw StitchError.exportFailed }
        try FileManager.default.moveItem(at: temporaryURL, to: url)
    }

    private func makeThumbnail(from url: URL) -> UIImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let downsampled = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: 4096,
                  kCGImageSourceShouldCacheImmediately: true
              ] as CFDictionary) else { return nil }

        let cropHeight = min(downsampled.height, Int((CGFloat(downsampled.width) * 1.25).rounded()))
        guard cropHeight > 0,
              let cropped = downsampled.cropping(to: CGRect(
                  x: 0,
                  y: 0,
                  width: downsampled.width,
                  height: cropHeight
              )) else { return nil }

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: CGSize(width: 360, height: 450), format: format).image { _ in
            UIColor.white.setFill()
            UIRectFill(CGRect(x: 0, y: 0, width: 360, height: 450))
            UIImage(cgImage: cropped).draw(in: CGRect(x: 0, y: 0, width: 360, height: 450))
        }
    }

    private func saveIndex() throws {
        try JSONEncoder().encode(items).write(to: indexURL, options: .atomic)
    }
}
