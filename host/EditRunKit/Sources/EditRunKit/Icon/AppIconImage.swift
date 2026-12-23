import AgentKit
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum AppIconImageError: Error, Equatable, AudienceDescribing {
    /// Not an image, damaged, or a kind that isn't accepted.
    case unreadable
    /// More pixels, or more bytes, than it is safe to decode.
    case tooLarge
    case notSquare(width: Int, height: Int)

    /// Whole sentences: the Edit Icon sheet shows them in an alert, the build log after a colon.
    public func description(for audience: TextAudience) -> String {
        let text = switch self {
        case .unreadable:
            LocalizedStringResource("The file is damaged or isn't an image Appwright can read. Try a PNG or JPEG.", bundle: .module)
        case .tooLarge:
            LocalizedStringResource("The image is too large. Try a smaller copy.", bundle: .module)
        case .notSquare(let width, let height):
            LocalizedStringResource("The image is \(String(width)) × \(String(height)) pixels. An app icon has to be square.",
                                    bundle: .module, comment: "The values are a width and a height")
        }
        return text.string(for: audience)
    }
}

/// Turns any picture into an app icon, and reads the ones projects hold (`ProjectRootFile.appIcon`). Images can come from
/// strangers: the kind and the dimensions are checked from the header, before a single pixel is decoded. Everything here
/// decodes, so call it off the main thread.
public enum AppIconImage {
    /// The side of a stored icon, in pixels.
    public static let side = 1_024
    /// The largest file worth reading into memory. Callers with a file check this before they load it.
    public static let maxSourceBytes = 100 * 1_024 * 1_024

    /// How large an image may be before it is decoded.
    public struct Limit: Sendable {
        let maxDimension: Int
        let maxPixels: Int

        /// For a picture a person chose: enough for a 48-megapixel phone photo. Decoded, this many pixels take 256 MB.
        public static let picked = Limit(maxDimension: 30_000, maxPixels: 64_000_000)
        /// For an icon file a project holds or brings with it, which a stranger may have made: 4096 × 4096. It is decoded
        /// unasked, at every launch and after every build.
        public static let stored = Limit(maxDimension: 4_096, maxPixels: 4_096 * 4_096)

        func allows(width: Int, height: Int) -> Bool {
            guard width > 0, height > 0, width <= maxDimension, height <= maxDimension else { return false }
            return width * height <= maxPixels
        }
    }

    /// What was done to the picture that its owner may want to know.
    public enum Warning: Equatable, Sendable {
        /// It wasn't square: only its centre was kept.
        case cropped
        /// It was smaller than `side`, so it may look blurry. The value is the side of the square that was scaled up.
        case upscaled(from: Int)
    }

    public struct Normalized: Equatable, Sendable {
        /// `side` × `side`, sRGB, no alpha, none of the picture's metadata.
        public let png: Data
        public let warnings: [Warning]
    }

    /// The centre square of a picture, upright, on white, at the size icons are stored in.
    /// Pass `.stored` for an image nobody looked at first, such as one an import found.
    public static func normalize(_ data: Data, limit: Limit = .picked) throws(AppIconImageError) -> Normalized {
        let source = try Source(data, types: pictureTypes, limit: limit)
        let (long, short) = (max(source.width, source.height), min(source.width, source.height))
        // Large enough that the short side still covers the icon.
        let png = try png(source.thumbnail(maxPixels: min(long, side * long / short + 1)), pixels: side)
        let warnings: [Warning] = (long == short ? [] : [.cropped]) + (short < side ? [.upscaled(from: short)] : [])
        return Normalized(png: png, warnings: warnings)
    }

    /// The image in an icon file, no larger than `side`: `data` has to be a square PNG or JPEG within `Limit.stored`.
    /// ImageIO fills in what a cut-off file is missing, so one with a good header passes. Decode once, then make every
    /// size with `png(_:pixels:)` and `scaled(_:pixels:)`.
    public static func icon(_ data: Data) throws(AppIconImageError) -> CGImage {
        let source = try Source(data, types: iconTypes, limit: .stored)
        guard source.width == source.height else { throw .notSquare(width: source.width, height: source.height) }
        return try source.thumbnail(maxPixels: side)
    }

    /// The whole picture, upright and in its own shape, with no side longer than `maxPixels`. Never scaled up.
    public static func thumbnail(_ data: Data, maxPixels: Int) throws(AppIconImageError) -> CGImage {
        try Source(data, types: pictureTypes, limit: .picked).thumbnail(maxPixels: maxPixels)
    }

    // MARK: Decoding

    /// What Photos, Files and web downloads hand over. A short list, so a file can't reach ImageIO's rarer decoders.
    private static let pictureTypes: Set<UTType> = [.png, .jpeg, .heic, .heif, .webP, .tiff, .gif, .bmp]
    private static let iconTypes: Set<UTType> = [.png, .jpeg]

    /// An image whose header has been read and found acceptable; nothing is decoded yet.
    private struct Source {
        let image: CGImageSource
        let index: Int
        let width: Int
        let height: Int

        init(_ data: Data, types: Set<UTType>, limit: Limit) throws(AppIconImageError) {
            let options = [kCGImageSourceShouldCache: false] as CFDictionary
            guard data.count <= maxSourceBytes else { throw .tooLarge }
            guard !data.isEmpty, let image = CGImageSourceCreateWithData(data as CFData, options),
                  let type = (CGImageSourceGetType(image) as String?).flatMap({ UTType($0) }), types.contains(type),
                  CGImageSourceGetCount(image) > 0 else { throw .unreadable }
            let index = CGImageSourceGetPrimaryImageIndex(image)
            guard let properties = CGImageSourceCopyPropertiesAtIndex(image, index, options) as? [CFString: Any],
                  let width = properties[kCGImagePropertyPixelWidth] as? Int, width > 0,
                  let height = properties[kCGImagePropertyPixelHeight] as? Int, height > 0 else { throw .unreadable }
            // ImageIO holds all of an interlaced PNG in memory, whatever size it is asked for.
            let png = properties[kCGImagePropertyPNGDictionary] as? [CFString: Any]
            let isInterlaced = png?[kCGImagePropertyPNGInterlaceType] as? Int ?? 0 != 0
            guard limit.allows(width: width, height: height),
                  !isInterlaced || Limit.stored.allows(width: width, height: height) else { throw .tooLarge }
            self.image = image
            self.index = index
            self.width = width
            self.height = height
        }

        /// Scaled down while decoding where the format allows it, with the photo's orientation applied.
        func thumbnail(maxPixels: Int) throws(AppIconImageError) -> CGImage {
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixels, kCGImageSourceShouldCacheImmediately: true,
            ]
            guard let decoded = CGImageSourceCreateThumbnailAtIndex(image, index, options as CFDictionary) else { throw .unreadable }
            return decoded
        }
    }

    // MARK: Drawing

    /// The centre square of `image` as an opaque PNG of exactly `pixels` × `pixels`.
    public static func png(_ image: CGImage, pixels: Int) throws(AppIconImageError) -> Data {
        let square = try scaled(image, pixels: pixels)
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { throw .unreadable }
        CGImageDestinationAddImage(destination, square, nil)
        guard CGImageDestinationFinalize(destination) else { throw .unreadable }
        return data as Data
    }

    /// The centre square of `image` at `pixels` × `pixels`, drawn on white, in sRGB, without an alpha channel.
    public static func scaled(_ image: CGImage, pixels side: Int) throws(AppIconImageError) -> CGImage {
        let crop = min(image.width, image.height)
        let centre = CGRect(x: (image.width - crop) / 2, y: (image.height - crop) / 2, width: crop, height: crop)
        guard let cropped = image.cropping(to: centre), let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { throw .unreadable }
        let bounds = CGRect(x: 0, y: 0, width: side, height: side)
        context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        context.fill(bounds)
        context.interpolationQuality = .high
        context.draw(cropped, in: bounds)
        guard let drawn = context.makeImage() else { throw .unreadable }
        return drawn
    }
}
