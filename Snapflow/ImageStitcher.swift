import UIKit

enum StitchError: LocalizedError {
    case tooFewImages
    case unreadableImage
    case invalidSize
    case exportFailed
    case noOverlap(after: Int)
    case imageTooLarge

    var errorDescription: String? {
        errorDescription(using: AppLanguage.current)
    }

    func errorDescription(using language: AppLanguage) -> String? {
        switch self {
        case .tooFewImages:
            return AppLanguage.localize("Please select at least two screenshots.", using: language)
        case .unreadableImage:
            return AppLanguage.localize("One image could not be read.", using: language)
        case .invalidSize:
            return AppLanguage.localize("Invalid screenshot dimensions.", using: language)
        case .exportFailed:
            return AppLanguage.localize("The long image could not be exported.", using: language)
        case .imageTooLarge:
            return AppLanguage.localize("The total image size is too large. The operation was stopped to protect memory. Please reduce the number of screenshots and try again.", using: language)
        case let .noOverlap(position):
            let template = AppLanguage.localize("No continuous content found between screenshot %lld and the next. Check the order or remove unrelated screenshots.", using: language)
            return String(format: template, position)
        }
    }
}

private enum PixelError: Error {
    case tooSmall
}

/// Maximum output pixels for the stitched canvas. 4 bytes/pixel RGBA means
/// 100M pixels ≈ 400 MB. Kept conservative so pathological inputs fail with a
/// readable error instead of an out-of-memory crash.
private let maxOutputPixels = 100_000_000

enum ImageStitcher {
    static func concatenate(_ images: [UIImage]) throws -> UIImage {
        guard images.count >= 2 else { throw StitchError.tooFewImages }
        let normalized = try normalize(images)
        return try render(normalized, appendStarts: Array(repeating: 0, count: images.count - 1), header: 0, footer: 0)
    }

    static func concatenateWebContent(_ images: [UIImage]) throws -> UIImage {
        guard images.count >= 2 else { throw StitchError.tooFewImages }
        let contentImages = try images.map { image -> UIImage in
            guard let source = image.cgImage, source.width > 0, source.height > 0 else {
                throw StitchError.invalidSize
            }

            // Desktop web pages commonly keep navigation and recommendation columns
            // fixed while only the central feed scrolls. Keep that scrolling column.
            let left = source.width * 22 / 100
            let right = source.width * 65 / 100
            let cropRect = CGRect(x: left, y: 0, width: right - left, height: source.height)
            guard let cropped = source.cropping(to: cropRect) else {
                throw StitchError.invalidSize
            }
            return UIImage(cgImage: cropped)
        }
        return try concatenate(contentImages)
    }

    static func ordered(_ images: [UIImage]) throws -> [UIImage]? {
        guard images.count >= 2 else { throw StitchError.tooFewImages }
        let normalized = try normalize(images)
        var matches: [[(score: Double, appendStart: Int)?]] = Array(
            repeating: Array(repeating: nil, count: images.count),
            count: images.count
        )

        for upper in images.indices {
            for lower in images.indices where upper != lower {
                matches[upper][lower] = try findMatch(
                    (normalized[upper], normalized[lower]),
                    sampleWidthLimit: 160,
                    scanStep: 2
                )
            }
        }

        var best: (indices: [Int], score: Double)?
        for start in images.indices {
            var indices = [start]
            var unused = Set(images.indices)
            unused.remove(start)
            var score = 0.0

            while let upper = indices.last, !unused.isEmpty {
                guard let next = unused.compactMap({ lower -> (Int, Double)? in
                    guard let match = matches[upper][lower] else { return nil }
                    return (lower, match.score)
                }).min(by: { $0.1 < $1.1 }) else {
                    break
                }
                indices.append(next.0)
                unused.remove(next.0)
                score += next.1
            }

            if unused.isEmpty, score < (best?.score ?? .infinity) {
                best = (indices, score)
            }
        }

        guard let best else { return nil }
        return best.indices.map { images[$0] }
    }

    static func stitch(_ images: [UIImage]) throws -> UIImage {
        guard images.count >= 2 else { throw StitchError.tooFewImages }
        let normalized = try normalize(images)

        let persistent = findPersistentRegions(normalized)

        let appendStarts = try zip(normalized, normalized.dropFirst()).enumerated().map { index, pair in
            guard let appendStart = try findAppendStart(pair) else {
                throw StitchError.noOverlap(after: index + 1)
            }
            return appendStart
        }
        return try render(normalized, appendStarts: appendStarts, header: persistent.header, footer: persistent.footer)
    }

    private static func findPersistentRegions(_ normalized: [CGImage]) -> (header: Int, footer: Int) {
        guard normalized.count >= 2 else { return (0, 0) }
        let sampleWidth = 80

        guard let sample = try? normalized.map({ try grayscalePixels(of: $0, width: sampleWidth) }) else {
            return (0, 0)
        }
        let sampleHeights = normalized.map { $0.height * sampleWidth / $0.width }
        let minSampleHeight = sampleHeights.min() ?? 0

        let maxCheck = minSampleHeight / 3
        let headerRows = persistentRows(
            sample,
            sampleHeights: sampleHeights,
            edge: .top,
            width: sampleWidth,
            maxCheck: maxCheck
        )
        let footerRows = persistentRows(
            sample,
            sampleHeights: sampleHeights,
            edge: .bottom,
            width: sampleWidth,
            maxCheck: maxCheck
        )

        return (
            min(normalized[0].height, headerRows * normalized[0].width / sampleWidth),
            min(normalized[0].height, footerRows * normalized[0].width / sampleWidth)
        )
    }

    private static func persistentRows(
        _ samples: [[UInt8]],
        sampleHeights: [Int],
        edge: VerticalEdge,
        width: Int,
        maxCheck: Int
    ) -> Int {
        // System bars and translucent toolbars can differ by a few scanlines
        // between screenshots. Keep scanning across a short mismatch instead
        // of treating the first different pixel row as the end of fixed UI.
        let mismatchTolerance = max(2, width / 20)
        var persistentRows = 0
        var mismatchRun = 0

        for offset in 0..<maxCheck {
            if allRowsSimilar(
                samples,
                sampleHeights: sampleHeights,
                offset: offset,
                edge: edge,
                width: width
            ) {
                persistentRows = offset + 1
                mismatchRun = 0
            } else {
                mismatchRun += 1
                if mismatchRun > mismatchTolerance { break }
            }
        }
        return persistentRows
    }

    private static func allRowsSimilar(
        _ samples: [[UInt8]],
        sampleHeights: [Int],
        offset: Int,
        edge: VerticalEdge,
        width: Int
    ) -> Bool {
        guard samples.count == sampleHeights.count else {
            return false
        }
        let rows = sampleHeights.map { height in
            switch edge {
            case .top: offset
            case .bottom: height - 1 - offset
            }
        }
        guard let first = samples.first,
              let firstRow = rows.first,
              firstRow >= 0,
              firstRow * width + width <= first.count else { return false }

        for idx in 1..<samples.count {
            let targetRow = rows[idx]
            guard targetRow >= 0, targetRow * width + width <= samples[idx].count else { return false }
            let diff = rowDifference(first, samples[idx], row: firstRow, row2: targetRow, width: width)
            if diff > 18 { return false }
        }
        return true
    }

    private enum VerticalEdge {
        case top
        case bottom
    }

    private static func rowDifference(_ a: [UInt8], _ b: [UInt8], row: Int, row2: Int, width: Int) -> Double {
        var total = 0
        let startA = row * width
        let startB = row2 * width
        for x in stride(from: 0, to: width, by: 2) {
            total += abs(Int(a[startA + x]) - Int(b[startB + x]))
        }
        return Double(total) / Double(width / 2)
    }

    private static func render(_ normalized: [CGImage], appendStarts: [Int], header: Int = 0, footer: Int = 0) throws -> UIImage {
        let targetWidth = normalized[0].width
        let count = normalized.count

        let seamTrims = appendStarts.map { $0 == 0 ? 0 : min(max(2, targetWidth / 400), $0) }

        var topTrims = [Int](repeating: 0, count: count)
        var bottomTrims = [Int](repeating: 0, count: count)
        for i in 1..<count {
            topTrims[i] = max(header, appendStarts[i - 1] - seamTrims[i - 1])
        }
        for i in 0..<(count - 1) {
            bottomTrims[i] = seamTrims[i] + footer
        }

        let drawHeights = (0..<count).map { normalized[$0].height - topTrims[$0] - bottomTrims[$0] }
        let totalHeight = drawHeights.reduce(0, +)
        guard totalHeight > 0 else { throw StitchError.invalidSize }
        guard targetWidth * totalHeight <= maxOutputPixels else { throw StitchError.imageTooLarge }

        guard let context = CGContext(
            data: nil,
            width: targetWidth,
            height: totalHeight,
            bitsPerComponent: 8,
            bytesPerRow: targetWidth * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { throw StitchError.imageTooLarge }

        context.setFillColor(UIColor.white.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: targetWidth, height: totalHeight))

        var y = 0
        for i in 0..<count {
            let image = normalized[i]
            let drawHeight = drawHeights[i]
            guard drawHeight > 0 else { continue }
            let source = CGRect(x: 0, y: topTrims[i], width: image.width, height: drawHeight)
            guard let cropped = image.cropping(to: source) else { continue }
            context.draw(
                cropped,
                in: CGRect(
                    x: 0,
                    y: totalHeight - y - drawHeight,
                    width: targetWidth,
                    height: drawHeight
                )
            )
            y += drawHeight
        }

        guard let output = context.makeImage() else { throw StitchError.exportFailed }
        return UIImage(cgImage: output)
    }

    private static func normalize(_ images: [UIImage]) throws -> [CGImage] {
        let cgImages = try images.map { image -> CGImage in
            guard let cg = image.cgImage, cg.width > 0, cg.height > 0 else {
                throw StitchError.invalidSize
            }
            guard cg.width * cg.height <= maxOutputPixels else {
                throw StitchError.imageTooLarge
            }
            return cg
        }

        let widths = cgImages.map(\.width)
        let targetWidth = bestTargetWidth(widths)

        return cgImages.map { cgImage in
            if cgImage.width == targetWidth,
               let uiImage = images.first(where: { $0.cgImage === cgImage }),
               uiImage.imageOrientation == .up {
                return cgImage
            }
            if cgImage.width == targetWidth {
                return cgImage
            }
            let height = Int((Double(cgImage.height) * Double(targetWidth) / Double(cgImage.width)).rounded())
            return resize(UIImage(cgImage: cgImage), width: targetWidth, height: height)
        }
    }

    private static func bestTargetWidth(_ widths: [Int]) -> Int {
        guard let minWidth = widths.min(), let maxWidth = widths.max() else { return 0 }
        if maxWidth - minWidth <= maxWidth / 20 {
            return maxWidth
        }
        var counts: [Int: Int] = [:]
        for w in widths { counts[w, default: 0] += 1 }
        let maxCount = counts.values.max() ?? 0
        return counts.filter({ $0.value == maxCount }).keys.max() ?? minWidth
    }

    private static func resize(_ image: UIImage, width: Int, height: Int) -> CGImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(
            size: CGSize(width: CGFloat(width), height: CGFloat(height)),
            format: format
        ).image { _ in
            image.draw(in: CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height)))
        }.cgImage!
    }

    private static func findAppendStart(_ pair: (CGImage, CGImage)) throws -> Int? {
        try findMatch(pair)?.appendStart
    }

    private static func findMatch(
        _ pair: (CGImage, CGImage),
        sampleWidthLimit: Int = 160,
        scanStep: Int = 1
    ) throws -> (score: Double, appendStart: Int)? {
        let (upper, lower) = pair
        guard upper.width == lower.width else { return nil }
        let sampleWidth = min(sampleWidthLimit, upper.width)
        let upperSample = try grayscalePixels(of: upper, width: sampleWidth)
        let lowerSample = try grayscalePixels(of: lower, width: sampleWidth)
        let upperSampleHeight = upper.height * sampleWidth / upper.width
        let lowerSampleHeight = lower.height * sampleWidth / lower.width
        guard upperSampleHeight >= 40, lowerSampleHeight >= 40 else { return nil }
        var best = (score: Double.infinity, lowerStart: 0, overlap: 0)

        for lowerStart in stride(from: 0, through: lowerSampleHeight / 4, by: scanStep) {
            for upperStart in stride(
                from: upperSampleHeight / 5,
                through: upperSampleHeight - 40,
                by: scanStep
            ) {
                let overlap = min(upperSampleHeight - upperStart, lowerSampleHeight - lowerStart)
                guard overlap >= 30 else { continue }
                let score = difference(
                    upperSample,
                    lowerSample,
                    width: sampleWidth,
                    upperStart: upperStart,
                    lowerStart: lowerStart,
                    overlap: overlap
                )
                if score < best.score {
                    best = (score, lowerStart, overlap)
                }
            }
        }

        guard best.score <= 26 else { return nil }
        let appendStart = best.lowerStart + best.overlap
        return (
            best.score,
            min(lower.height, Int((Double(appendStart) * Double(lower.width) / Double(sampleWidth)).rounded()))
        )
    }

    private static func grayscalePixels(of image: CGImage, width: Int) throws -> [UInt8] {
        let height = image.height * width / image.width
        guard height > 0 else { throw PixelError.tooSmall }
        var bytes = [UInt8](repeating: 0, count: width * height)
        guard let context = CGContext(
            data: &bytes,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width,
            space: CGColorSpaceCreateDeviceGray(),
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else { throw StitchError.invalidSize }
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return bytes
    }

    private static func difference(
        _ upper: [UInt8],
        _ lower: [UInt8],
        width: Int,
        upperStart: Int,
        lowerStart: Int,
        overlap: Int
    ) -> Double {
        let xRange = (width / 20)..<(width * 17 / 20)
        let xStep = 3
        let yStep = max(1, overlap / 40)
        var total = 0
        var samples = 0

        for y in stride(from: 0, to: overlap, by: yStep) {
            for x in stride(from: xRange.lowerBound, to: xRange.upperBound, by: xStep) {
                let upperIndex = (upperStart + y) * width + x
                let lowerIndex = (lowerStart + y) * width + x
                total += abs(Int(upper[upperIndex]) - Int(lower[lowerIndex]))
                samples += 1
            }
        }
        return samples == 0 ? .infinity : Double(total) / Double(samples)
    }
}
