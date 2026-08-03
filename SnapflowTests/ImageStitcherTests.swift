import XCTest
@testable import Snapflow

final class LocalizationTests: XCTestCase {
    func testStitchErrorLocalizesToEnglish() {
        let error = StitchError.tooFewImages
        let enResult = error.errorDescription(using: .en)
        let zhResult = error.errorDescription(using: .zhHans)
        XCTAssertEqual(enResult, "Please select at least two screenshots.", "EN got: \(enResult ?? "nil")")
        XCTAssertEqual(zhResult, "请至少选择两张截图。", "ZH got: \(zhResult ?? "nil")")
    }

    func testStitchErrorLocalizesInterpolation() {
        let error = StitchError.noOverlap(after: 3)
        XCTAssertEqual(
            error.errorDescription(using: .en),
            "No continuous content found between screenshot 3 and the next. Check the order or remove unrelated screenshots."
        )
    }
}

final class ImageStitcherTests: XCTestCase {
    func testShareExporterBoundsTallImageForThirdPartyExtensions() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let image = solidImage(size: CGSize(width: 64, height: 15_156), color: .white)

        let url = try ShareImageExporter.write(image, directory: directory)
        let sharedImage = try XCTUnwrap(UIImage(contentsOfFile: url.path)?.cgImage)

        XCTAssertEqual(url.pathExtension, "jpg")
        XCTAssertEqual(sharedImage.width, 34)
        XCTAssertEqual(sharedImage.height, 8_000)
    }

    func testShareExporterScalesImageBeyondCrossAppLimit() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let image = try ImageStitcher.concatenate([
            solidImage(size: CGSize(width: 64, height: 10_000), color: .red),
            solidImage(size: CGSize(width: 64, height: 10_000), color: .blue)
        ])

        let url = try ShareImageExporter.write(image, directory: directory)
        let sharedImage = try XCTUnwrap(UIImage(contentsOfFile: url.path)?.cgImage)

        XCTAssertEqual(sharedImage.width, 26)
        XCTAssertEqual(sharedImage.height, 8_000)
        XCTAssertGreaterThan(redComponent(of: sharedImage, x: 10, y: 10), 100)
        XCTAssertGreaterThan(blueComponent(of: sharedImage, x: 10, y: 7_990), 100)
    }

    func testConcatenatesBeyondUIKitTextureHeightWithoutBlackOutput() throws {
        let first = solidImage(size: CGSize(width: 64, height: 15_000), color: .red)
        let second = solidImage(size: CGSize(width: 64, height: 15_000), color: .blue)

        let result = try XCTUnwrap(ImageStitcher.concatenate([first, second]).cgImage)

        XCTAssertEqual(result.height, 30_000)
        XCTAssertGreaterThan(redComponent(of: result, x: 10, y: 10), 100)
        XCTAssertGreaterThan(blueComponent(of: result, x: 10, y: 29_990), 100)
    }

    func testStitchRejectsImagesWithoutSharedContent() throws {
        let first = solidImage(size: CGSize(width: 100, height: 200), color: .red)
        let second = solidImage(size: CGSize(width: 50, height: 150), color: .blue)

        XCTAssertThrowsError(try ImageStitcher.stitch([first, second])) { error in
            guard case StitchError.noOverlap(after: 1) = error else {
                return XCTFail("Expected no-overlap error, got \(error)")
            }
        }
    }

    func testConcatenatesImagesWithoutSharedContent() throws {
        let first = solidImage(size: CGSize(width: 100, height: 200), color: .red)
        let second = solidImage(size: CGSize(width: 50, height: 150), color: .blue)

        let result = try ImageStitcher.concatenate([first, second])

        XCTAssertEqual(result.cgImage?.width, 100)
        XCTAssertEqual(result.cgImage?.height, 500)
    }

    func testWebContentConcatenationRemovesFixedSideColumns() throws {
        let first = stripedImage(width: 100, height: 200)
        let second = stripedImage(width: 100, height: 150)

        let result = try ImageStitcher.concatenateWebContent([first, second])

        XCTAssertEqual(result.cgImage?.width, 43)
        XCTAssertEqual(result.cgImage?.height, 350)
    }

    func testStitchRemovesSharedOverlap() throws {
        let source = stripedImage(width: 80, height: 300)
        let first = crop(source, y: 0, height: 200)
        let second = crop(source, y: 120, height: 180)

        let result = try ImageStitcher.stitch([first, second])

        XCTAssertEqual(result.cgImage?.width, 80)
        XCTAssertEqual(result.cgImage?.height, 300)
    }

    func testStitchRemovesFixedFooterFromDifferentHeightScreenshots() throws {
        let source = stripedImage(width: 80, height: 300)
        let first = imageWithFooter(crop(source, y: 0, height: 200), footerHeight: 20)
        let second = imageWithFooter(crop(source, y: 120, height: 180), footerHeight: 20)

        let result = try ImageStitcher.stitch([first, second])

        XCTAssertEqual(result.cgImage?.width, 80)
        // The repeated input bar is interface chrome, not conversation content.
        XCTAssertEqual(result.cgImage?.height, 300)
    }

    func testStitchFindsFixedFooterAcrossMinorBottomEdgeDifferences() throws {
        let source = stripedImage(width: 80, height: 300)
        let first = imageWithFooter(crop(source, y: 0, height: 200), footerHeight: 20)
        let second = imageWithFooter(
            crop(source, y: 120, height: 180),
            footerHeight: 20,
            bottomEdgeColor: .lightGray
        )

        let result = try ImageStitcher.stitch([first, second])

        XCTAssertEqual(result.cgImage?.height, 300)
    }

    func testOrdersShuffledContinuousScreenshots() throws {
        let source = stripedImage(width: 80, height: 420)
        let first = crop(source, y: 0, height: 200)
        let second = crop(source, y: 120, height: 200)
        let third = crop(source, y: 240, height: 180)

        let ordered = try XCTUnwrap(ImageStitcher.ordered([third, first, second]))

        XCTAssertEqual(ordered.map(\.cgImage), [first, second, third].map(\.cgImage))
    }

    func testKeepsManualOrderingWhenNoCompleteChainExists() throws {
        let first = solidImage(size: CGSize(width: 80, height: 200), color: .red)
        let second = solidImage(size: CGSize(width: 80, height: 200), color: .blue)

        XCTAssertNil(try ImageStitcher.ordered([second, first]))
    }

    private func solidImage(size: CGSize, color: UIColor) -> UIImage {
        UIGraphicsImageRenderer(size: size, format: pixelFormat()).image { context in
            color.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
    }

    private func stripedImage(width: Int, height: Int) -> UIImage {
        UIGraphicsImageRenderer(
            size: CGSize(width: width, height: height),
            format: pixelFormat()
        ).image { context in
            for y in 0..<height {
                UIColor(
                    red: CGFloat(y % 251) / 250,
                    green: CGFloat((y / 251) % 251) / 250,
                    blue: CGFloat((y * 19 + y / 251) % 251) / 250,
                    alpha: 1
                ).setFill()
                context.fill(CGRect(x: 0, y: y, width: width, height: 1))
            }
        }
    }

    private func crop(_ image: UIImage, y: Int, height: Int) -> UIImage {
        UIImage(cgImage: image.cgImage!.cropping(to: CGRect(x: 0, y: y, width: image.cgImage!.width, height: height))!)
    }

    private func imageWithFooter(
        _ image: UIImage,
        footerHeight: Int,
        bottomEdgeColor: UIColor? = nil
    ) -> UIImage {
        UIGraphicsImageRenderer(
            size: CGSize(width: image.size.width, height: image.size.height + CGFloat(footerHeight)),
            format: pixelFormat()
        ).image { context in
            image.draw(at: .zero)
            UIColor(white: 0.94, alpha: 1).setFill()
            context.fill(
                CGRect(x: 0, y: image.size.height, width: image.size.width, height: CGFloat(footerHeight))
            )
            UIColor.darkGray.setFill()
            context.fill(
                CGRect(x: 8, y: image.size.height + 5, width: image.size.width - 16, height: 10)
            )
            if let bottomEdgeColor {
                bottomEdgeColor.setFill()
                context.fill(
                    CGRect(x: 0, y: image.size.height + CGFloat(footerHeight - 2), width: image.size.width, height: 2)
                )
            }
        }
    }

    private func pixelFormat() -> UIGraphicsImageRendererFormat {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return format
    }

    private func redComponent(of image: CGImage, x: Int, y: Int) -> UInt8 {
        pixel(of: image, x: x, y: y)[0]
    }

    private func blueComponent(of image: CGImage, x: Int, y: Int) -> UInt8 {
        pixel(of: image, x: x, y: y)[2]
    }

    private func pixel(of image: CGImage, x: Int, y: Int) -> [UInt8] {
        var pixel = [UInt8](repeating: 0, count: 4)
        let context = CGContext(
            data: &pixel,
            width: 1,
            height: 1,
            bitsPerComponent: 8,
            bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.translateBy(x: -CGFloat(x), y: -CGFloat(image.height - y - 1))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return pixel
    }
}

@MainActor
final class HistoryStoreTests: XCTestCase {
    func testAddReadAndDelete() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = HistoryStore(directory: directory)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(
            size: CGSize(width: 20, height: 40),
            format: format
        ).image { context in
            UIColor.green.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 20, height: 40))
        }

        try store.add(image)

        let item = try XCTUnwrap(store.items.first)
        XCTAssertEqual(item.width, 20)
        XCTAssertEqual(item.height, 40)
        XCTAssertNotNil(store.image(for: item))
        XCTAssertNotNil(store.thumbnail(for: item))

        store.delete(item)
        XCTAssertTrue(store.items.isEmpty)
        XCTAssertNil(store.image(for: item))
        XCTAssertNil(store.thumbnail(for: item))
    }

    func testFullWidthTallImageCanBeDecodedAndPreviewed() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = HistoryStore(directory: directory)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let image = UIGraphicsImageRenderer(
            size: CGSize(width: 1_290, height: 15_156),
            format: format
        ).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 1_290, height: 15_156))
            UIColor.systemBlue.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 1_290, height: 200))
            UIColor.systemRed.setFill()
            context.fill(CGRect(x: 0, y: 14_956, width: 1_290, height: 200))
        }

        try store.add(image)

        let item = try XCTUnwrap(store.items.first)
        let decoded = try XCTUnwrap(store.image(for: item)?.cgImage)
        let thumbnail = try XCTUnwrap(store.thumbnail(for: item)?.cgImage)
        XCTAssertEqual(decoded.width, 1_290)
        XCTAssertEqual(decoded.height, 15_156)
        XCTAssertGreaterThan(blueComponent(of: decoded, x: 10, y: 10), 100)
        XCTAssertGreaterThan(redComponent(of: decoded, x: 10, y: 15_100), 100)
        XCTAssertEqual(thumbnail.width, 360)
        XCTAssertEqual(thumbnail.height, 450)
    }

    private func redComponent(of image: CGImage, x: Int, y: Int) -> UInt8 {
        pixel(of: image, x: x, y: y)[0]
    }

    private func blueComponent(of image: CGImage, x: Int, y: Int) -> UInt8 {
        pixel(of: image, x: x, y: y)[2]
    }

    private func pixel(of image: CGImage, x: Int, y: Int) -> [UInt8] {
        var pixel = [UInt8](repeating: 0, count: 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let context = CGContext(
            data: &pixel,
            width: 1,
            height: 1,
            bitsPerComponent: 8,
            bytesPerRow: 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.translateBy(x: -CGFloat(x), y: -CGFloat(image.height - y - 1))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return pixel
    }
}
