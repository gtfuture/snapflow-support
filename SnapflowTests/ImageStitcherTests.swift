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

        store.delete(item)
        XCTAssertTrue(store.items.isEmpty)
        XCTAssertNil(store.image(for: item))
    }
}
