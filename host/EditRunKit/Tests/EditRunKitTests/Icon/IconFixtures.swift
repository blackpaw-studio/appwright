import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Images drawn at run time, and a way to read their pixels back.
enum IconFixtures {
    struct RGB: Equatable {
        let r: Int, g: Int, b: Int
        static let red = RGB(r: 255, g: 0, b: 0), green = RGB(r: 0, g: 255, b: 0), blue = RGB(r: 0, g: 0, b: 255)
        static let white = RGB(r: 255, g: 255, b: 255)

        /// Scaling, JPEG and colour matching move a channel a little; what matters is which colour it is.
        func isClose(to other: RGB, tolerance: Int = 12) -> Bool {
            abs(r - other.r) <= tolerance && abs(g - other.g) <= tolerance && abs(b - other.b) <= tolerance
        }
    }

    /// Vertical stripes of equal width, left to right. A nil stripe is left transparent.
    static func stripes(_ colors: [RGB?], width: Int, height: Int, type: UTType = .png, orientation: Int? = nil) -> Data {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        for (index, color) in colors.enumerated() {
            guard let color else { continue }
            context.setFillColor(CGColor(srgbRed: CGFloat(color.r) / 255, green: CGFloat(color.g) / 255,
                                         blue: CGFloat(color.b) / 255, alpha: 1))
            let left = width * index / colors.count, right = width * (index + 1) / colors.count
            context.fill(CGRect(x: left, y: 0, width: right - left, height: height))
        }
        return encode(context.makeImage()!, type: type, orientation: orientation)
    }

    static func encode(_ image: CGImage, type: UTType, orientation: Int? = nil) -> Data {
        let data = NSMutableData()
        let destination = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil)!
        let properties = orientation.map { [kCGImagePropertyOrientation: $0] as CFDictionary }
        CGImageDestinationAddImage(destination, image, properties)
        CGImageDestinationFinalize(destination)
        return data as Data
    }

    /// A black 1-bit PNG: valid, and tiny for its dimensions. `isTruncated` keeps the header and drops the pixels.
    static func blackPNG(width: Int, height: Int, isTruncated: Bool = false, isInterlaced: Bool = false) -> Data {
        // Adam7's seven passes as (first column, first row, column step, row step); one pass is the whole image otherwise.
        let passes = isInterlaced ? [(0, 0, 8, 8), (4, 0, 8, 8), (0, 4, 4, 8), (2, 0, 4, 4), (0, 2, 2, 4), (1, 0, 2, 2), (0, 1, 1, 2)]
            : [(0, 0, 1, 1)]
        let bytes = passes.reduce(0) { total, pass in
            let columns = (width - pass.0 + pass.2 - 1) / pass.2, rows = (height - pass.1 + pass.3 - 1) / pass.3
            return total + rows * (1 + (columns + 7) / 8)  // each row starts with a filter byte
        }
        func bigEndian(_ value: Int) -> Data { withUnsafeBytes(of: UInt32(value).bigEndian) { Data($0) } }
        func chunk(_ type: String, _ body: Data) -> Data {
            let typed = Data(type.utf8) + body
            return bigEndian(body.count) + typed + bigEndian(Int(crc32(typed)))
        }
        let header = bigEndian(width) + bigEndian(height) + Data([1, 0, 0, 0, isInterlaced ? 1 : 0])
        let raw = Data(count: isTruncated ? 0 : bytes)
        let deflated = raw.isEmpty ? Data([0x03, 0x00]) : try! (raw as NSData).compressed(using: .zlib) as Data
        let adler = raw.count % 65_521 << 16 | 1  // of all zeroes
        return Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) + chunk("IHDR", header)
            + chunk("IDAT", Data([0x78, 0x9C]) + deflated + bigEndian(adler)) + chunk("IEND", Data())
    }

    private static func crc32(_ data: Data) -> UInt32 {
        ~data.reduce(~UInt32(0)) { crc, byte in
            (0..<8).reduce(crc ^ UInt32(byte)) { value, _ in value & 1 == 1 ? (value >> 1) ^ 0xEDB8_8320 : value >> 1 }
        }
    }

    static func decode(_ data: Data) -> CGImage? {
        CGImageSourceCreateWithData(data as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
    }

    /// The colour at a position given as fractions of the image, from the top left.
    static func color(in image: CGImage, x: Double, y: Double) -> RGB {
        var pixel = [UInt8](repeating: 0, count: 4)
        let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let column = min(Int(x * Double(image.width)), image.width - 1), row = min(Int(y * Double(image.height)), image.height - 1)
        context.draw(image.cropping(to: CGRect(x: column, y: row, width: 1, height: 1))!, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return RGB(r: Int(pixel[0]), g: Int(pixel[1]), b: Int(pixel[2]))
    }

    static func hasAlpha(_ image: CGImage) -> Bool {
        ![.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo)
    }
}
