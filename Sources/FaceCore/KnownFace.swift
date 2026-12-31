import Foundation
import simd

/// A face surface made from a known side outline, so that every distance is known exactly.
public enum KnownFace {
    /// Height and depth of bridge, tip, nose base, upper lip, mouth, lower lip, fold, chin, lower edge, neck, in millimetres.
    static let corners: [SIMD2<Float>] = [[90, 42], [55, 52], [40, 50], [30, 44], [-2, 66], [-13, 49], [-27, 52], [-33, 47], [-39, 50], [-54, 42], [-65, 45], [-78, 38], [-90, 0], [-110, -20]]

    static func depth(_ y: Float) -> Float {
        let c = corners
        guard let i = (1..<c.count).first(where: { y >= c[$0].x }) else { return c.last!.y }
        let t = (c[i - 1].x - y) / (c[i - 1].x - c[i].x)
        // Level at each corner, so each corner stays a highest or deepest place.
        let s = t * t * (3 - 2 * t)
        return c[i - 1].y + (c[i].y - c[i - 1].y) * s
    }

    public static func mesh(noise: Float = 0, seed: UInt64 = 5, chinShift: Float = 0) -> FaceMesh {
        var random = SplitMix(state: seed)
        var positions: [SIMD3<Float>] = [], triangles: [UInt32] = []
        let columns = 121, rows = 201
        for r in 0..<rows {
            let y = 90 - Float(r)
            for c in 0..<columns {
                // Even steps along the curve of the cheek give enough points on the steep sides.
                let a = (Float(c) / Float(columns - 1) - 0.5) * .pi * 0.98
                let x = 70 * sin(a)
                let shift = y < -45 ? chinShift : 0
                let middle = exp(-pow((x - shift) / 14, 2))
                let round = 36 - 90 * (1 - cos(a))
                let z = round + (depth(y) - 36) * middle + noise * random.gaussian()
                positions.append(SIMD3(x, y, z) / 1000)
                if r > 0, c > 0 {
                    let i = UInt32(r * columns + c), w = UInt32(columns)
                    triangles += [i - w - 1, i - 1, i, i - w - 1, i, i - w]
                }
            }
        }
        return FaceMesh(positions: positions, colors: Array(repeating: .one, count: positions.count), triangles: triangles)
    }

    /// The deepest place behind the straight line from the brow to the nose tip.
    static var bridge: SIMD2<Float> {
        let curve = stride(from: Float(75), to: -2, by: -0.05).map { SIMD2($0, depth($0)) }
        let top = curve.first { simd_distance($0, corners[4]) < 75 }!
        let line = simd_normalize(corners[4] - top)
        return curve.filter { $0.x > 18 && $0.x < top.x - 4 }.max { a, b in
            func behind(_ p: SIMD2<Float>) -> Float { let q = p - top; return line.x * q.y - line.y * q.x }
            return behind(a) < behind(b)
        }!
    }

    static func distance(_ a: SIMD2<Float>, _ b: SIMD2<Float>) -> Float { simd_distance(a, b) / 1000 }
}

extension Reconstruction {
    /// A finished model without depth images, for tests of the screens.
    public init(mesh: FaceMesh) {
        self.init(mesh: mesh, head: nil, usedFrames: 0, rejectedFrames: 0, frameResidual: 0, missingAreas: [], portraitPose: nil, poses: [], sidePoses: [])
    }
}
