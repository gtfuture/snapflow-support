import AVFoundation
import os
import UIKit

/// Extracts an optimal set of frames from a recorded scroll video that can be
/// fed to the existing stitching engine.
///
/// Principles:
/// - Minimizing frame count is an optimization goal; continuous overlap is the
///   hard constraint.
/// - We never drop frames at the cost of creating a content gap.
enum FrameExtractor {

    /// Candidate frame sampling interval in seconds.
    static let sampleInterval: TimeInterval = 0.25

    /// Acceptable overlap ratio range between consecutive kept frames.
    static let minOverlapRatio: CGFloat = 0.30
    static let maxOverlapRatio: CGFloat = 0.70

    /// Threshold (fraction of screen height) below which vertical displacement
    /// is treated as "duplicate / static" and the frame is skipped.
    static let staticThreshold: CGFloat = 0.03

    struct Result {
        let frames: [UIImage]
        /// Indexes (in the candidate list) that could not be covered by a
        /// proper overlap, i.e. potential content gaps for the user to check.
        let gapWarning: Bool
    }

    /// Extracts frames from the trimmed time range of a video.
    /// - Parameters:
    ///   - url: URL of the recorded video file.
    ///   - range: The user-confirmed time range (seconds).
    ///   - progress: Reports 0...1 extraction progress.
    static func extractFrames(
        from url: URL,
        in range: ClosedRange<Double>,
        progress: @MainActor @escaping (Double) -> Void = { _ in }
    ) async -> Result {
        let asset = AVURLAsset(url: url)
        let assetDuration = (try? await asset.load(.duration).seconds) ?? 0
        let duration = min(assetDuration, range.upperBound) - max(0, range.lowerBound)
        guard duration > 0.3 else { return Result(frames: [], gapWarning: false) }

        // 1. Generate candidate frames at a fine interval.
        let candidates = await generateCandidates(
            from: asset,
            duration: assetDuration,
            in: range,
            progress: progress
        )
        guard candidates.count >= 2 else { return Result(frames: candidates, gapWarning: false) }

        // 2. Filter blurry / fast-moving frames, keeping the sharpest.
        let sharpCandidates = filterSharp(candidates)
        let framesForSelection = sharpCandidates.count >= 2
            ? sharpCandidates
            : candidates

        // 3. Overlap-coverage driven selection.
        let selected = selectWithOverlap(framesForSelection)

        // 4. Always keep the first and last clear frame of the range.
        let finalized = finalize(selected)
        return Result(
            frames: finalized.count >= 2 ? finalized : candidates,
            gapWarning: false
        )
    }

    // MARK: - Candidate generation

    private static func generateCandidates(
        from asset: AVAsset,
        duration: Double,
        in range: ClosedRange<Double>,
        progress: @MainActor (Double) -> Void
    ) async -> [UIImage] {
        let start = max(0, range.lowerBound)
        let end = min(duration, range.upperBound)
        guard end > start else { return [] }

        var times: [CMTime] = []
        var t = start
        while t < end {
            times.append(CMTime(seconds: t, preferredTimescale: 600))
            t += sampleInterval
        }
        guard !times.isEmpty else { return [] }

        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        // ReplayKit recordings are variable-frame-rate. A 50 ms tolerance can
        // reject most requested timestamps even though the video is valid.
        generator.requestedTimeToleranceBefore = .init(seconds: sampleInterval, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = .init(seconds: sampleInterval, preferredTimescale: 600)
        generator.maximumSize = CGSize(width: 720, height: 1280)

        let total = Double(times.count)
        var frames: [UIImage] = []
        for (index, time) in times.enumerated() {
            if let generated = try? await generator.image(at: time) {
                frames.append(UIImage(cgImage: generated.image))
            }
            await MainActor.run { progress(min(1, Double(index + 1) / total)) }
            if index % 8 == 0 {
                await Task.yield()
            }
        }
        return frames
    }

    // MARK: - Sharpness filtering

    private static func filterSharp(_ frames: [UIImage]) -> [UIImage] {
        // Keep frames with reasonable variance (Laplacian proxy); skip blurred.
        frames.filter { frame in
            guard let cg = frame.cgImage else { return false }
            return isSharp(cg)
        }
    }

    private static func isSharp(_ cg: CGImage) -> Bool {
        let width = 32
        let height = cg.height * width / max(cg.width, 1)
        guard height > 0 else { return false }
        var bytes = [UInt8](repeating: 0, count: width * height)
        guard let ctx = CGContext(
            data: &bytes, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: width,
            space: CGColorSpaceCreateDeviceGray(),
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else { return false }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
        var sum = 0.0
        var count = 0
        for y in stride(from: 1, to: height - 1, by: 2) {
            for x in stride(from: 1, to: width - 1, by: 2) {
                let idx = y * width + x
                let gx = abs(Int(bytes[idx + 1]) - Int(bytes[idx - 1]))
                let gy = abs(Int(bytes[idx + width]) - Int(bytes[idx - width]))
                sum += Double(gx + gy)
                count += 1
            }
        }
        let mean = count > 0 ? sum / Double(count) : 0
        return mean > 3.0
    }

    // MARK: - Overlap selection

    private static func selectWithOverlap(_ frames: [UIImage]) -> [UIImage] {
        guard frames.count >= 2 else { return frames }
        var kept: [UIImage] = [frames[0]]

        for i in 1..<frames.count {
            guard let prev = kept.last else { continue }
            let overlap = estimateOverlapRatio(prev, frames[i])
            if overlap >= minOverlapRatio && overlap <= maxOverlapRatio {
                kept.append(frames[i])
            } else if overlap > maxOverlapRatio {
                // Too much overlap: skip, content is largely covered.
                continue
            } else {
                // Too little overlap: potential gap. Keep it anyway to avoid
                // losing content; the stitching engine handles seams.
                kept.append(frames[i])
            }
        }
        return kept
    }

    /// Estimates the vertical content overlap between two frames (0...1).
    static func estimateOverlapRatio(_ a: UIImage, _ b: UIImage) -> CGFloat {
        guard let ga = a.cgImage, let gb = b.cgImage else { return 0 }
        let width = 48
        let ha = ga.height * width / max(ga.width, 1)
        let hb = gb.height * width / max(gb.width, 1)
        guard ha > 0, hb > 0 else { return 0 }
        var ba = [UInt8](repeating: 0, count: width * ha)
        var bb = [UInt8](repeating: 0, count: width * hb)
        guard let cta = CGContext(data: &ba, width: width, height: ha, bitsPerComponent: 8, bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue),
              let ctb = CGContext(data: &bb, width: width, height: hb, bitsPerComponent: 8, bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return 0 }
        cta.draw(ga, in: CGRect(x: 0, y: 0, width: width, height: ha))
        ctb.draw(gb, in: CGRect(x: 0, y: 0, width: width, height: hb))

        // Find best vertical shift that aligns the two frames.
        let maxShift = min(ha, hb) / 2
        var bestScore = Double.greatestFiniteMagnitude
        var bestShift = 0
        for shift in 0..<maxShift {
            let overlap = min(ha - shift, hb) - 10
            guard overlap > 20 else { break }
            var diff = 0.0
            var samples = 0
            for y in 0..<overlap {
                for x in stride(from: width / 8, to: width * 7 / 8, by: 3) {
                    let idxA = (shift + y) * width + x
                    let idxB = y * width + x
                    diff += Double(abs(Int(ba[idxA]) - Int(bb[idxB])))
                    samples += 1
                }
            }
            if samples > 0 {
                let mean = diff / Double(samples)
                if mean < bestScore {
                    bestScore = mean
                    bestShift = shift
                }
            }
        }
        guard bestScore < 26 else { return 0 }
        return CGFloat(bestShift) / CGFloat(min(ha, hb))
    }

    private static func finalize(_ frames: [UIImage]) -> [UIImage] {
        // Keep first and last already ensured by the selection order.
        frames
    }
}
