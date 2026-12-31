import CoreGraphics
import FaceCore
import Foundation
import ImageIO
import simd
import UniformTypeIdentifiers

/// How the model is colored in the viewer.
struct ModelSurface: @unchecked Sendable {
    enum Paint {
        case vertices([SIMD3<Float>])
        /// `isLit` is false for photos, because they already contain the light of the room.
        case image(CGImage, TextureLayout, isLit: Bool)
        case plain
    }

    let id: UUID
    let paint: Paint

    init(_ paint: Paint) {
        id = UUID()
        self.paint = paint
    }

    static let plain = ModelSurface(.plain)
}

enum SkinMap: Int, CaseIterable, Sendable {
    case redness, spots, lines
}

enum ImageError: LocalizedError {
    case unreadable, unwritable

    var errorDescription: String? {
        switch self {
        case .unreadable: "A photo of this scan is damaged and cannot be opened."
        case .unwritable: "A photo of this scan could not be saved."
        }
    }
}

/// Converts between pixel bytes, image files and colored skin maps.
enum TexturePainter {
    static func surface(color texture: FaceTexture) -> ModelSurface? {
        image(rgb: texture.color, width: texture.layout.size, height: texture.layout.size)
            .map { ModelSurface(.image($0, texture.layout, isLit: false)) }
    }

    static func image(rgb: [UInt8], width: Int, height: Int) -> CGImage? {
        make(rgb, width, height, channels: 3)
    }

    private static func make(_ bytes: [UInt8], _ width: Int, _ height: Int, channels: Int) -> CGImage? {
        guard bytes.count == width * height * channels, let provider = CGDataProvider(data: Data(bytes) as CFData),
              let space = channels == 1 ? CGColorSpace(name: CGColorSpace.genericGrayGamma2_2) : CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 8 * channels, bytesPerRow: width * channels,
                       space: space, bitmapInfo: CGBitmapInfo(rawValue: 0), provider: provider, decode: nil,
                       shouldInterpolate: true, intent: .defaultIntent)
    }

    static func write(rgb: [UInt8], width: Int, height: Int, to url: URL) throws {
        try write(make(rgb, width, height, channels: 3), to: url)
    }

    /// Each map is a separate gray file, because color compression would mix them.
    static func write(channel: Int, of rgb: [UInt8], size: Int, to url: URL) throws {
        var gray = [UInt8](repeating: 0, count: size * size)
        for i in gray.indices { gray[i] = rgb[i * 3 + channel] }
        try write(make(gray, size, size, channels: 1), to: url)
    }

    private static func write(_ image: CGImage?, to url: URL) throws {
        let data = NSMutableData()
        guard let image, let target = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { throw ImageError.unwritable }
        CGImageDestinationAddImage(target, image, [kCGImageDestinationLossyCompressionQuality: 0.93] as CFDictionary)
        guard CGImageDestinationFinalize(target) else { throw ImageError.unwritable }
        try (data as Data).write(to: url, options: [.atomic, .completeFileProtection])
    }

    static func read(_ url: URL) throws -> CGImage {
        guard let source = CGImageSourceCreateWithData(try Data(contentsOf: url) as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
        else { throw ImageError.unreadable }
        return image
    }

    private static func grayBytes(_ image: CGImage) throws -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: image.width * image.height)
        let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let space = CGColorSpace(name: CGColorSpace.genericGrayGamma2_2),
                  let context = CGContext(data: buffer.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                                          bytesPerRow: image.width, space: space, bitmapInfo: 0) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return true
        }
        guard drawn else { throw ImageError.unreadable }
        return bytes
    }

    /// Paints one skin map over a gray version of the photo.
    static func paint(_ map: SkinMap, mapImage: CGImage, over photo: CGImage) throws -> CGImage {
        let values = try grayBytes(mapImage), gray = try grayBytes(photo)
        guard values.count == gray.count else { throw ImageError.unreadable }
        var out = [UInt8](repeating: 0, count: values.count * 3)
        let strong: SIMD3<Float> = switch map {
        case .redness: SIMD3(235, 40, 50)
        case .spots: SIMD3(150, 75, 10)
        case .lines: SIMD3(20, 120, 240)
        }
        // A table for every pair of map value and gray level keeps 16 million pixels fast.
        var table = [UInt8](repeating: 0, count: 256 * 256 * 3)
        for v in 0..<256 {
            let value = Float(v)
            let amount: Float = switch map {
            case .redness: min(max((value - 140) / 80, 0), 1)
            case .spots: min(max((value - 35) / 110, 0), 1)
            case .lines: min(max((value - 25) / 90, 0), 1)
            }
            for g in 0..<256 {
                let base = SIMD3<Float>(repeating: 40 + Float(g) * 0.8)
                let shade = 0.55 + 0.45 * Float(g) / 255
                let c = value < FaceTexture.lowestSkinValue / 2 ? SIMD3<Float>(repeating: Float(g) * 0.5) : simd_mix(base, strong * shade, SIMD3(repeating: amount * 0.9))
                for k in 0..<3 { table[(v * 256 + g) * 3 + k] = UInt8(min(max(c[k], 0), 255)) }
            }
        }
        for i in values.indices {
            let t = (Int(values[i]) * 256 + Int(gray[i])) * 3
            out[i * 3] = table[t]
            out[i * 3 + 1] = table[t + 1]
            out[i * 3 + 2] = table[t + 2]
        }
        guard let image = image(rgb: out, width: photo.width, height: photo.height) else { throw ImageError.unreadable }
        return image
    }
}

extension CGImage {
    /// The columns in the opposite order.
    func mirrored() -> CGImage? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.translateBy(x: CGFloat(width), y: 0)
        context.scaleBy(x: -1, y: 1)
        context.draw(self, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }
}
