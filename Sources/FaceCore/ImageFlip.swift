import simd

/// How a photo must be turned over to match the video of the same camera.
public struct ImageFlip: Hashable, Sendable {
    public let horizontal: Bool
    public let vertical: Bool

    public init(horizontal: Bool, vertical: Bool) {
        self.horizontal = horizontal
        self.vertical = vertical
    }
}

/// A very small gray copy of a camera image, to compare two images of the same moment.
public struct Thumbnail: Sendable {
    public static let width = 96, height = 72
    private let values: [Float]

    /// `brightness` receives a place from 0 to 1 in each direction.
    public init(brightness: (SIMD2<Float>) -> Float) {
        var v: [Float] = []
        v.reserveCapacity(Self.width * Self.height)
        for y in 0..<Self.height {
            for x in 0..<Self.width {
                v.append(brightness(SIMD2((Float(x) + 0.5) / Float(Self.width), (Float(y) + 0.5) / Float(Self.height))))
            }
        }
        let mean = v.reduce(0, +) / Float(v.count)
        let spread = max((v.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Float(v.count)).squareRoot(), 1e-6)
        values = v.map { ($0 - mean) / spread }
    }

    /// The flip of this image that fits `video` best, with a similarity from -1 to 1.
    public func flip(matching video: Thumbnail) -> (flip: ImageFlip, similarity: Float) {
        let options = [false, true].flatMap { h in [false, true].map { ImageFlip(horizontal: h, vertical: $0) } }
        return options.map { option in
            var sum: Float = 0
            for y in 0..<Self.height {
                for x in 0..<Self.width {
                    let sx = option.horizontal ? Self.width - 1 - x : x, sy = option.vertical ? Self.height - 1 - y : y
                    sum += values[sy * Self.width + sx] * video.values[y * Self.width + x]
                }
            }
            return (option, sum / Float(values.count))
        }.max { $0.1 < $1.1 }!
    }
}
