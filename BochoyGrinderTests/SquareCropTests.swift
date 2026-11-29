import XCTest
import CoreGraphics
import UIKit
@testable import BochoyGrinder

final class SquareCropTests: XCTestCase {

    func test_landscapeImage_initialCropIsCenteredSquare() {
        let rect = SquareCrop.cropRect(
            imageSize: CGSize(width: 1_000, height: 500),
            viewport: 300,
            zoom: 1,
            offset: .zero
        )

        XCTAssertEqual(rect, CGRect(x: 250, y: 0, width: 500, height: 500))
    }

    func test_zoomedImage_cropUsesSmallerCenteredSourceRect() {
        let rect = SquareCrop.cropRect(
            imageSize: CGSize(width: 1_000, height: 500),
            viewport: 300,
            zoom: 2,
            offset: .zero
        )

        XCTAssertEqual(rect, CGRect(x: 375, y: 125, width: 250, height: 250))
    }

    func test_pannedImage_cropMovesOppositeToImageOffset() {
        let rect = SquareCrop.cropRect(
            imageSize: CGSize(width: 1_000, height: 500),
            viewport: 300,
            zoom: 2,
            offset: CGSize(width: 120, height: -60)
        )

        XCTAssertEqual(rect.origin.x, 275, accuracy: 0.001)
        XCTAssertEqual(rect.origin.y, 175, accuracy: 0.001)
        XCTAssertEqual(rect.size, CGSize(width: 250, height: 250))
    }

    func test_panOffset_isClampedToKeepImageCoveringSquare() {
        let offset = SquareCrop.clampedOffset(
            CGSize(width: 500, height: 100),
            imageSize: CGSize(width: 1_000, height: 500),
            viewport: 300,
            zoom: 1
        )

        XCTAssertEqual(offset, CGSize(width: 150, height: 0))
    }

    func test_confirmCrop_rendersSquareJPEG() throws {
        let source = UIGraphicsImageRenderer(size: CGSize(width: 200, height: 100)).image { context in
            UIColor.blue.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 100, height: 100))
            UIColor.red.setFill()
            context.fill(CGRect(x: 100, y: 0, width: 100, height: 100))
        }

        let data = try XCTUnwrap(SquareCrop.render(
            image: source, viewport: 300, zoom: 1, offset: .zero, outputSize: 64
        ))
        let output = try XCTUnwrap(UIImage(data: data))

        XCTAssertEqual(output.size, CGSize(width: 64, height: 64))
    }
}
