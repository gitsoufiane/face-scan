import Foundation
import simd

/// The lens bends straight lines a little. Depth images and photos are both bent, so both must be straightened
/// before a pixel can be used as a direction.
public struct LensDistortion: Codable, Sendable, Equatable {
    /// How far a point moves outward, as a share of its distance from the middle. The values have even steps from the middle to the farthest corner.
    private let table: [Float]
    /// Distance of the farthest corner from the distortion center, divided by the focal length. Does not depend on the pixel count.
    private let reach: Float
    /// Offset of the lens distortion center from the principal point, divided by the focal length.
    private let centerOffset: SIMD2<Float>

    /// Nil when the values cannot belong to a real lens.
    public init?(table: [Float], reach: Float, centerOffset: SIMD2<Float> = .zero) {
        guard table.count > 1, table.allSatisfy({ $0.isFinite && abs($0) < 0.2 }), reach.isFinite, reach > 0.1, reach < 10,
              centerOffset.x.isFinite, centerOffset.y.isFinite, abs(centerOffset.x) < 0.5, abs(centerOffset.y) < 0.5 else { return nil }
        self.table = table
        self.reach = reach
        self.centerOffset = centerOffset
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        table = try container.decode([Float].self, forKey: .table)
        reach = try container.decode(Float.self, forKey: .reach)
        centerOffset = try container.decodeIfPresent(SIMD2<Float>.self, forKey: .centerOffset) ?? .zero
    }

    /// Fits an image whose rows were flipped vertically (`mirrored()`).
    public func mirroredVertically() -> LensDistortion {
        LensDistortion(table: table, reach: reach, centerOffset: SIMD2(centerOffset.x, -centerOffset.y)) ?? self
    }

    /// Where the camera really shows a point of the straight image. `offset` is in pixels from the principal point.
    func bent(_ offset: SIMD2<Float>, focal: Float) -> SIMD2<Float> {
        let shift = centerOffset * focal
        let fromCenter = offset - shift
        let place = min(simd_length(fromCenter) / focal / reach, 1) * Float(table.count - 1)
        let i = min(Int(place), table.count - 2), part = place - Float(i)
        return shift + fromCenter * (1 + table[i] * (1 - part) + table[i + 1] * part)
    }
}

extension DepthFrame {
    /// The image that a lens without distortion would give.
    public func rectified(by lens: LensDistortion) -> DepthFrame {
        var newDepth = [Float](repeating: 0, count: depth.count), newColor = [UInt8](repeating: 0, count: color.count)
        for y in 0..<height {
            for x in 0..<width {
                let p = center + lens.bent(SIMD2(Float(x), Float(y)) - center, focal: focal.x)
                let nx = Int(p.x.rounded()), ny = Int(p.y.rounded())
                guard nx >= 0, ny >= 0, nx < width, ny < height, depth[ny * width + nx] > 0 else { continue }
                let i = y * width + x, near = ny * width + nx
                newDepth[i] = smoothDepth(p) ?? depth[near]
                for c in 0..<3 { newColor[i * 3 + c] = color[near * 3 + c] }
            }
        }
        return DepthFrame(width: width, height: height, depth: newDepth, color: newColor, focal: focal, center: center,
                          cameraToFace: cameraToFace, trackedPose: trackedPose)
    }

    /// Nil at an outline, where a mean of two surfaces would be a point in the air.
    private func smoothDepth(_ p: SIMD2<Float>) -> Float? {
        guard p.x >= 0, p.y >= 0 else { return nil }
        let x = Int(p.x), y = Int(p.y), i = y * width + x
        guard x < width - 1, y < height - 1 else { return nil }
        let d = SIMD4(depth[i], depth[i + 1], depth[i + width], depth[i + width + 1])
        guard d.min() > 0, d.max() - d.min() < 0.008 else { return nil }
        let fx = p.x - Float(x), fy = p.y - Float(y)
        return (d.x * (1 - fx) + d.y * fx) * (1 - fy) + (d.z * (1 - fx) + d.w * fx) * fy
    }
}

extension FacePhoto {
    /// The photo that a lens without distortion would give. A cubic curve between the pixels keeps the fine detail.
    public func rectified(by lens: LensDistortion) -> FacePhoto {
        let w = width, h = height, center = center, focal = focal.x
        var out = [UInt8](repeating: 0, count: pixels.count)
        pixels.withUnsafeBufferPointer { source in
            out.withUnsafeMutableBufferPointer { target in
                nonisolated(unsafe) let source = source, target = target
                DispatchQueue.concurrentPerform(iterations: h) { y in
                    for x in 0..<w {
                        let p = simd_clamp(center + lens.bent(SIMD2(Float(x), Float(y)) - center, focal: focal), .zero, SIMD2(Float(w - 1), Float(h - 1)))
                        let x0 = Int(p.x), y0 = Int(p.y)
                        let across = Self.cubic(p.x - Float(x0)), down = Self.cubic(p.y - Float(y0))
                        var sum = SIMD3<Float>.zero
                        for j in 0..<4 {
                            let row = min(max(y0 + j - 1, 0), h - 1) * w
                            var line = SIMD3<Float>.zero
                            for i in 0..<4 {
                                let k = (row + min(max(x0 + i - 1, 0), w - 1)) * 3
                                line += SIMD3(Float(source[k]), Float(source[k + 1]), Float(source[k + 2])) * across[i]
                            }
                            sum += line * down[j]
                        }
                        let rgb = simd_clamp(sum + 0.5, .zero, SIMD3(repeating: 255)), k = (y * w + x) * 3
                        target[k] = UInt8(rgb.x)
                        target[k + 1] = UInt8(rgb.y)
                        target[k + 2] = UInt8(rgb.z)
                    }
                }
            }
        }
        return FacePhoto(width: w, height: h, pixels: out, focal: self.focal, center: center, cameraToFace: cameraToFace)
    }

    /// Catmull-Rom weights of the four pixels around a place.
    private static func cubic(_ t: Float) -> SIMD4<Float> {
        let a = t * t, b = a * t
        return SIMD4(-t + 2 * a - b, 2 - 5 * a + 3 * b, t + 4 * a - 3 * b, b - a) / 2
    }
}
