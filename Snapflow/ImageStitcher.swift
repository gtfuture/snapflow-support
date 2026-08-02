import UIKit

enum StitchError: LocalizedError {
    case tooFewImages
    case unreadableImage
    case invalidSize
    case exportFailed
    case noOverlap(after: Int)

    var errorDescription: String? {
        switch self {
        case .tooFewImages: "请至少选择两张截图。"
        case .unreadableImage: "有一张图片无法读取。"
        case .invalidSize: "截图尺寸无效。"
        case .exportFailed: "长图无法导出。"
        case let .noOverlap(position): "第 \(position) 张与下一张没有找到连续内容，请检查顺序或删除不连续的截图。"
        }
    }
}

enum ImageStitcher {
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
        let targetWidth = normalized[0].width
        let appendStarts = try zip(normalized, normalized.dropFirst()).enumerated().map { index, pair in
            guard let appendStart = try findAppendStart(pair) else {
                throw StitchError.noOverlap(after: index + 1)
            }
            return appendStart
        }
        let totalHeight = normalized[0].height + zip(normalized.dropFirst(), appendStarts).reduce(0) {
            $0 + $1.0.height - $1.1
        }
        guard totalHeight > 0 else { throw StitchError.invalidSize }
        let seamTrims = appendStarts.map { min(max(2, targetWidth / 400), $0) }

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(
            size: CGSize(width: CGFloat(targetWidth), height: CGFloat(totalHeight)),
            format: format
        )

        return renderer.image { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: CGFloat(targetWidth), height: CGFloat(totalHeight)))
            var y = 0
            for (index, image) in normalized.enumerated() {
                let appendStart = index == 0 ? 0 : appendStarts[index - 1] - seamTrims[index - 1]
                let bottomTrim = index == normalized.count - 1 ? 0 : seamTrims[index]
                let source = CGRect(
                    x: 0,
                    y: appendStart,
                    width: image.width,
                    height: image.height - appendStart - bottomTrim
                )
                guard let cropped = image.cropping(to: source) else { continue }
                UIImage(cgImage: cropped).draw(
                    in: CGRect(x: 0, y: CGFloat(y), width: CGFloat(targetWidth), height: CGFloat(cropped.height))
                )
                y += cropped.height
            }
        }
    }

    private static func normalize(_ images: [UIImage]) throws -> [CGImage] {
        guard let targetWidth = images.compactMap(\.cgImage).map(\.width).min(), targetWidth > 0 else {
            throw StitchError.invalidSize
        }
        return try images.map { image in
            guard let cgImage = image.cgImage, cgImage.width > 0, cgImage.height > 0 else {
                throw StitchError.invalidSize
            }
            if cgImage.width == targetWidth, image.imageOrientation == .up {
                return cgImage
            }
            let height = Int((Double(cgImage.height) * Double(targetWidth) / Double(cgImage.width)).rounded())
            return resize(image, width: targetWidth, height: height)
        }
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

        // The next screenshot can contain a fixed status/navigation area before scrolling content.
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

        // WeChat recompression makes the hardest real fixture score up to 24.53.
        guard best.score <= 26 else { return nil }
        let appendStart = best.lowerStart + best.overlap
        return (
            best.score,
            min(lower.height, Int((Double(appendStart) * Double(lower.width) / Double(sampleWidth)).rounded()))
        )
    }

    private static func grayscalePixels(of image: CGImage, width: Int) throws -> [UInt8] {
        let height = image.height * width / image.width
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
        // Ignore edge controls such as the persistent “FAQ” tab in the real fixture.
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
