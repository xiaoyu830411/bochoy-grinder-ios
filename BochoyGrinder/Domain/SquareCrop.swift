import Foundation
import CoreGraphics
import UIKit

/// 相册／拍照图片的方形裁剪几何；缩放倍数相对于 aspect-fill 初始尺寸。
enum SquareCrop {
    static func cropRect(
        imageSize: CGSize, viewport: CGFloat, zoom: CGFloat, offset: CGSize
    ) -> CGRect {
        let scale = max(viewport / imageSize.width, viewport / imageSize.height) * max(1, zoom)
        let side = viewport / scale
        return CGRect(
            x: (imageSize.width - side) / 2 - offset.width / scale,
            y: (imageSize.height - side) / 2 - offset.height / scale,
            width: side,
            height: side
        )
    }

    static func render(
        image: UIImage, viewport: CGFloat, zoom: CGFloat, offset: CGSize, outputSize: CGFloat = 1_024
    ) -> Data? {
        let clamped = clampedOffset(offset, imageSize: image.size, viewport: viewport, zoom: zoom)
        let sourceRect = cropRect(
            imageSize: image.size, viewport: viewport, zoom: zoom, offset: clamped
        )
        let outputScale = outputSize / sourceRect.width
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let output = UIGraphicsImageRenderer(
            size: CGSize(width: outputSize, height: outputSize), format: format
        ).image { _ in
            image.draw(in: CGRect(
                x: -sourceRect.origin.x * outputScale,
                y: -sourceRect.origin.y * outputScale,
                width: image.size.width * outputScale,
                height: image.size.height * outputScale
            ))
        }
        return output.jpegData(compressionQuality: 0.9)
    }

    static func clampedOffset(
        _ offset: CGSize, imageSize: CGSize, viewport: CGFloat, zoom: CGFloat
    ) -> CGSize {
        let scale = max(viewport / imageSize.width, viewport / imageSize.height) * max(1, zoom)
        let maximumX = max(0, (imageSize.width * scale - viewport) / 2)
        let maximumY = max(0, (imageSize.height * scale - viewport) / 2)
        return CGSize(
            width: min(max(offset.width, -maximumX), maximumX),
            height: min(max(offset.height, -maximumY), maximumY)
        )
    }
}
