import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Работа с картинкой кадра: полотно 1920×1080, вписывание с чёрными полями, HEIC.
public enum FrameImage {
    static let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
    static let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue

    /// Рисует картинку в контекст целиком с сохранением пропорций, остальное чёрное.
    static func drawFitted(_ image: CGImage, in context: CGContext, width: Int, height: Int) {
        context.setFillColor(CGColor(gray: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let scale = min(Double(width) / Double(image.width), Double(height) / Double(image.height))
        let drawWidth = Double(image.width) * scale
        let drawHeight = Double(image.height) * scale
        let rect = CGRect(x: (Double(width) - drawWidth) / 2, y: (Double(height) - drawHeight) / 2, width: drawWidth, height: drawHeight)
        context.interpolationQuality = .high
        context.draw(image, in: rect)
    }

    static func makeCanvas() -> CGContext? {
        CGContext(
            data: nil, width: Constants.frameWidth, height: Constants.frameHeight, bitsPerComponent: 8, bytesPerRow: 0,
            space: colorSpace, bitmapInfo: bitmapInfo
        )
    }

    /// Кадр любого размера → полотно 1920×1080.
    public static func letterboxed(_ image: CGImage) -> CGImage? {
        if image.width == Constants.frameWidth, image.height == Constants.frameHeight { return image }
        guard let canvas = makeCanvas() else { return nil }
        drawFitted(image, in: canvas, width: Constants.frameWidth, height: Constants.frameHeight)
        return canvas.makeImage()
    }

    public static func black() -> CGImage? {
        guard let canvas = makeCanvas() else { return nil }
        canvas.setFillColor(CGColor(gray: 0, alpha: 1))
        canvas.fill(CGRect(x: 0, y: 0, width: Constants.frameWidth, height: Constants.frameHeight))
        return canvas.makeImage()
    }

    public static func encodeHEIC(_ image: CGImage, quality: Double = Constants.heicQuality) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data as CFMutableData, UTType.heic.identifier as CFString, 1, nil) else {
            return nil
        }
        let options = [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary
        CGImageDestinationAddImage(destination, image, options)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }

    public static func load(_ url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }
}
