import Foundation
import simd

/// Accumulates point-to-plane equations and solves for a small rigid motion.
struct RigidSolver {
    private var a = [Double](repeating: 0, count: 36)
    private var b = [Double](repeating: 0, count: 6)

    /// `residual` is the signed distance of `point` from the target surface along `normal`.
    mutating func add(point: SIMD3<Float>, normal: SIMD3<Float>, residual: Float, weight: Float) {
        let c = simd_cross(point, normal)
        let j = [Double(c.x), Double(c.y), Double(c.z), Double(normal.x), Double(normal.y), Double(normal.z)]
        let w = Double(weight), r = Double(residual)
        for row in 0..<6 {
            for col in 0...row { a[row * 6 + col] += w * j[row] * j[col] }
            b[row] -= w * j[row] * r
        }
    }

    mutating func add(_ other: RigidSolver) {
        for i in a.indices { a[i] += other.a[i] }
        for i in b.indices { b[i] += other.b[i] }
    }

    /// Returns nil when the geometry does not constrain all six degrees of freedom.
    func solve() -> simd_float4x4? {
        var l = a
        for i in 0..<6 { l[i * 6 + i] += 1e-9 }
        for i in 0..<6 {
            for j in 0...i {
                var sum = l[i * 6 + j]
                for k in 0..<j { sum -= l[i * 6 + k] * l[j * 6 + k] }
                if i == j {
                    guard sum > 1e-12 else { return nil }
                    l[i * 6 + i] = sum.squareRoot()
                } else {
                    l[i * 6 + j] = sum / l[j * 6 + j]
                }
            }
        }
        var x = b
        for i in 0..<6 {
            for k in 0..<i { x[i] -= l[i * 6 + k] * x[k] }
            x[i] /= l[i * 6 + i]
        }
        for i in stride(from: 5, through: 0, by: -1) {
            for k in (i + 1)..<6 { x[i] -= l[k * 6 + i] * x[k] }
            x[i] /= l[i * 6 + i]
        }
        guard x.allSatisfy(\.isFinite) else { return nil }
        let w = SIMD3<Float>(Float(x[0]), Float(x[1]), Float(x[2]))
        let t = SIMD3<Float>(Float(x[3]), Float(x[4]), Float(x[5]))
        let angle = simd_length(w)
        let q = angle > 1e-9 ? simd_quatf(angle: angle, axis: w / angle) : simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
        return simd_float4x4(rotation: q, translation: t)
    }
}

func huberWeight(_ residual: Float, _ limit: Float) -> Float {
    let r = abs(residual)
    return r <= limit ? 1 : limit / r
}

/// Falls quickly to zero for distances above `scale`, so changed areas lose their influence.
func agreementWeight(_ residual: Float, _ scale: Float) -> Float {
    let q = residual / scale
    let d = 1 + q * q
    return 1 / (d * d)
}
