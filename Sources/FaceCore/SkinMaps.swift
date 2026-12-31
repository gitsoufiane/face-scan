import Foundation
import simd

/// Redness, dark spots and fine lines, calculated from one photo.
/// The values are relative to the same person's own skin. They are not medical scores.
struct SkinMaps {
    static let factor = 2
    /// 1...255 for each map. Redness is centered at 128, which is the person's typical skin.
    private let redness: FloatImage
    private let spots: FloatImage
    private let lines: FloatImage

    init(photo: FacePhoto, mesh: FaceMesh, weights: [Float]) {
        func linear(_ v: Float) -> Float { pow(max(v, 1) / 255, 2.2) }
        let scale = photo.millimetresPerPixel * Float(Self.factor)
        func pixels(_ mm: Float) -> Float { mm / scale }

        // The ratio of red to green does not change with brightness, so shadows have little effect.
        var red = photo.reduced(by: Self.factor) { log(linear($0.x) / linear($0.y)) }.blurred(sigma: pixels(0.5))
        let faceToCamera = photo.cameraToFace.inverse
        var typical: [Float] = []
        for v in stride(from: 0, to: mesh.positions.count, by: 9) where weights[v] > 0.3 {
            if let uv = photo.projectCamera(faceToCamera.transform(mesh.positions[v])),
               let value = red.sample(FacePhoto.reducedPlace(uv, Self.factor)) { typical.append(value) }
        }
        typical.sort()
        let middle = typical.isEmpty ? 0 : typical[typical.count / 2]
        for i in red.data.indices { red.data[i] = min(max(128 + (red.data[i] - middle) * 220, 1), 255) }
        redness = red

        let brightness = photo.reduced(by: Self.factor) { log(linear($0.x)) * 0.4 + log(linear($0.y)) * 0.6 }
        spots = Self.spots(brightness.blurred(sigma: pixels(0.35)), radii: [pixels(2), pixels(4.5)].map { max(2, Int($0.rounded())) })

        lines = Self.lines(brightness.blurred(sigma: max(pixels(0.3), 1)), step: max(1, Int(pixels(0.3).rounded())))
    }

    /// A spot is darker than the skin on all sides of it. At the border of a lip or a shadow, one side is equally dark.
    private static func spots(_ image: FloatImage, radii: [Int]) -> FloatImage {
        let w = image.width, h = image.height
        var out = FloatImage(width: w, height: h, data: .init(repeating: 1, count: w * h))
        image.data.withUnsafeBufferPointer { source in
            out.data.withUnsafeMutableBufferPointer { target in
                nonisolated(unsafe) let source = source, target = target
                for r in radii where w > 2 * r && h > 2 * r {
                    let q = Int((Float(r) * 0.7071).rounded())
                    let ring = [r, -r, r * w, -r * w, q * w + q, q * w - q, -q * w + q, -q * w - q]
                    DispatchQueue.concurrentPerform(iterations: h - 2 * r) { row in
                        for x in r..<(w - r) {
                            let i = (row + r) * w + x
                            // The three darkest neighbours. Two of them may be other spots.
                            var a = Float.infinity, b = Float.infinity, c = Float.infinity
                            for step in ring {
                                let v = source[i + step]
                                if v < a { c = b; b = a; a = v } else if v < b { c = b; b = v } else if v < c { c = v }
                            }
                            target[i] = max(target[i], min((c - source[i]) * 500, 255))
                        }
                    }
                }
            }
        }
        return out
    }

    /// A line is dark across one direction and even along the other. A round spot is dark in both.
    private static func lines(_ image: FloatImage, step s: Int) -> FloatImage {
        var out = FloatImage(width: image.width, height: image.height, data: .init(repeating: 1, count: image.data.count))
        let w = image.width, h = image.height
        guard w > 2 * s, h > 2 * s else { return out }
        image.data.withUnsafeBufferPointer { d in
            out.data.withUnsafeMutableBufferPointer { target in
                nonisolated(unsafe) let d = d, target = target
                DispatchQueue.concurrentPerform(iterations: h - 2 * s) { row in
                    for x in s..<(w - s) {
                        let i = (row + s) * w + x
                        let xx = d[i + s] + d[i - s] - 2 * d[i], yy = d[i + s * w] + d[i - s * w] - 2 * d[i]
                        let xy = (d[i + s * w + s] + d[i - s * w - s] - d[i + s * w - s] - d[i - s * w + s]) / 4
                        let mean = (xx + yy) / 2, spread = ((xx - yy) * (xx - yy) / 4 + xy * xy).squareRoot()
                        let across = mean + spread, along = abs(mean - spread)
                        target[i] = min(max((across - 1.5 * along) * 1800, 1), 255)
                    }
                }
            }
        }
        return out
    }

    func sample(_ p: SIMD2<Float>) -> SIMD3<Float> {
        let q = FacePhoto.reducedPlace(p, Self.factor)
        return SIMD3(redness.sample(q) ?? 128, spots.sample(q) ?? 1, lines.sample(q) ?? 1)
    }
}
