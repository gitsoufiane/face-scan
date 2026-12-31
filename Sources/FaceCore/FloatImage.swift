import Foundation
import simd

/// A single-channel image with the few filters that alignment and skin maps need.
struct FloatImage: Sendable {
    let width: Int
    let height: Int
    var data: [Float]

    init(width: Int, height: Int, data: [Float]) {
        precondition(data.count == width * height)
        self.width = width
        self.height = height
        self.data = data
    }

    /// Bilinear value, or nil outside the image.
    func sample(_ p: SIMD2<Float>) -> Float? {
        guard p.x >= 0, p.y >= 0, p.x < Float(width - 1), p.y < Float(height - 1) else { return nil }
        let x = Int(p.x), y = Int(p.y), i = y * width + x
        let fx = p.x - Float(x), fy = p.y - Float(y)
        return data.withUnsafeBufferPointer { d in
            (d[i] * (1 - fx) + d[i + 1] * fx) * (1 - fy) + (d[i + width] * (1 - fx) + d[i + width + 1] * fx) * fy
        }
    }

    /// Close to a Gaussian blur: three running averages in each direction.
    func blurred(sigma: Float) -> FloatImage {
        // Three averages of radius r have a spread of sqrt(r * r + r).
        let radius = Int((((1 + 4 * sigma * sigma).squareRoot() - 1) / 2).rounded())
        guard radius > 0 else { return self }
        var image = self
        for _ in 0..<3 { image = image.rowAverage(radius) }
        image = image.transposed()
        for _ in 0..<3 { image = image.rowAverage(radius) }
        return image.transposed()
    }

    private func rowAverage(_ r: Int) -> FloatImage {
        var out = self
        let w = width
        data.withUnsafeBufferPointer { source in
            out.data.withUnsafeMutableBufferPointer { target in
                nonisolated(unsafe) let source = source, target = target
                DispatchQueue.concurrentPerform(iterations: height) { y in
                    let row = y * w
                    var sum: Float = 0, count: Float = 0
                    for x in 0..<min(r, w) { sum += source[row + x]; count += 1 }
                    for x in 0..<w {
                        if x + r < w { sum += source[row + x + r]; count += 1 }
                        if x - r - 1 >= 0 { sum -= source[row + x - r - 1]; count -= 1 }
                        target[row + x] = sum / count
                    }
                }
            }
        }
        return out
    }

    private func transposed() -> FloatImage {
        var out = FloatImage(width: height, height: width, data: data)
        data.withUnsafeBufferPointer { source in
            out.data.withUnsafeMutableBufferPointer { target in
                for y in 0..<height { for x in 0..<width { target[x * height + y] = source[y * width + x] } }
            }
        }
        return out
    }
}
