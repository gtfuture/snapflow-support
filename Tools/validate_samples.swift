import AppKit
import CoreGraphics
import Foundation

struct GrayImage {
    let width: Int
    let height: Int
    let pixels: [UInt8]

    init(url: URL, width targetWidth: Int = 160) throws {
        guard let image = NSImage(contentsOf: url),
              let source = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        width = targetWidth
        height = source.height * targetWidth / source.width
        var storage = [UInt8](repeating: 0, count: width * height)
        guard let context = CGContext(
            data: &storage,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width,
            space: CGColorSpaceCreateDeviceGray(),
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else { throw CocoaError(.coderInvalidValue) }
        context.interpolationQuality = .high
        context.draw(source, in: CGRect(x: 0, y: 0, width: width, height: height))
        pixels = storage
    }
}

func match(_ upper: GrayImage, _ lower: GrayImage) -> (upperStart: Int, lowerStart: Int, score: Double) {
    let xRange = (upper.width / 20)..<(upper.width * 17 / 20)
    var best = (0, 0, Double.infinity)

    for lowerStart in stride(from: 0, through: lower.height / 4, by: 2) {
        for upperStart in stride(from: upper.height / 5, through: upper.height - 40, by: 2) {
            let overlap = min(upper.height - upperStart, lower.height - lowerStart)
            guard overlap >= 30 else { continue }
            let yStep = max(1, overlap / 40)
            let xStep = 3
            var difference = 0
            var samples = 0

            for y in stride(from: 0, to: overlap, by: yStep) {
                for x in stride(from: xRange.lowerBound, to: xRange.upperBound, by: xStep) {
                    difference += abs(
                        Int(upper.pixels[(upperStart + y) * upper.width + x])
                            - Int(lower.pixels[(lowerStart + y) * lower.width + x])
                    )
                    samples += 1
                }
            }
            let score = Double(difference) / Double(samples)
            if score < best.2 { best = (upperStart, lowerStart, score) }
        }
    }
    return best
}

let directory = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "SnapflowTests/Fixtures")
let urls = try FileManager.default.contentsOfDirectory(
    at: directory,
    includingPropertiesForKeys: nil
).filter { $0.pathExtension.lowercased() == "jpg" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
let images = try urls.map { try GrayImage(url: $0) }
var failed = false

for index in 0..<(images.count - 1) {
    let result = match(images[index], images[index + 1])
    if result.score > 26 { failed = true }
    let scale = 1279.0 / Double(images[index].width)
    print(
        "\(urls[index].lastPathComponent) -> \(urls[index + 1].lastPathComponent): "
            + "upperStart=\(Int(Double(result.upperStart) * scale)) "
            + "lowerStart=\(Int(Double(result.lowerStart) * scale)) "
            + "score=\(String(format: "%.2f", result.score))"
    )
}

let shuffledIndices = Array(images.indices.reversed())
let orderingImages = images
let shuffled = shuffledIndices.map { orderingImages[$0] }
var pairScores = Array(
    repeating: Array(repeating: Double.infinity, count: images.count),
    count: images.count
)
for upper in shuffled.indices {
    for lower in shuffled.indices where upper != lower {
        let score = match(shuffled[upper], shuffled[lower]).score
        if score <= 26 { pairScores[upper][lower] = score }
    }
}
var best: ([Int], Double)?
for start in shuffled.indices {
    var path = [start]
    var unused = Set(shuffled.indices)
    unused.remove(start)
    var total = 0.0
    while let upper = path.last, !unused.isEmpty,
          let next = unused.min(by: { pairScores[upper][$0] < pairScores[upper][$1] }),
          pairScores[upper][next].isFinite {
        path.append(next)
        unused.remove(next)
        total += pairScores[upper][next]
    }
    if unused.isEmpty, total < (best?.1 ?? .infinity) { best = (path, total) }
}
let detected = best?.0.map { shuffledIndices[$0] }
if detected != Array(images.indices) {
    failed = true
    print("Automatic order failed: \(detected ?? [])")
} else {
    print("Automatic order passed: \(detected ?? [])")
}

if failed {
    FileHandle.standardError.write(Data("At least one seam exceeded the confidence threshold.\n".utf8))
    exit(1)
}
