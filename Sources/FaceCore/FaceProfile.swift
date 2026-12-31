import Foundation
import simd

/// The side outline of the face along the middle line, with its main points.
public struct FaceProfile: Sendable {
    /// From the forehead down to below the chin, one point per millimetre of height.
    public let line: [SIMD3<Float>]
    public let noseBridge: SIMD3<Float>
    public let noseTip: SIMD3<Float>
    /// Most forward point of the chin.
    public let chin: SIMD3<Float>
    public let chinBottom: SIMD3<Float>

    public init?(mesh: FaceMesh) {
        let step: Float = 0.001
        var bins: [Int: SIMD3<Float>] = [:]
        for (p, n) in zip(mesh.positions, mesh.normals) where abs(p.x) < 0.004 && n.z > -0.3 {
            let bin = Int((p.y / step).rounded())
            if p.z > bins[bin]?.z ?? -.infinity { bins[bin] = SIMD3(0, p.y, p.z) }
        }
        let points = bins.keys.sorted(by: >).map { bins[$0]! }
        guard let tip = points.filter({ abs($0.y) < 0.05 }).max(by: { $0.z < $1.z }) else { return nil }
        // Walk up from the nose and stop where the brow comes forward again.
        // The deepest point of the whole range can be the forehead, which slopes back.
        let upward = points.reversed().filter { $0.y > tip.y + 0.02 && $0.y < tip.y + 0.065 }
        guard var bridge = upward.first else { return nil }
        for p in upward {
            if p.z > bridge.z + 0.0007 { break }
            if p.z < bridge.z { bridge = p }
        }

        // The chin starts below the lips and ends where the outline drops back toward the neck.
        let lower = points.filter { $0.y < tip.y - 0.045 && $0.y > tip.y - 0.12 }
        guard let first = lower.first else { return nil }
        var front = first, bottom = first
        for p in lower {
            if p.z < front.z - 0.014 || bottom.y - p.y > 0.006 { break }
            if p.z > front.z { front = p }
            bottom = p
        }
        // Above this range the most forward point is the lower lip, not the chin.
        front = lower.filter { $0.y >= bottom.y && $0.y < bottom.y + 0.025 }.max { $0.z < $1.z } ?? bottom
        line = points.filter { $0.y >= bottom.y }
        noseTip = tip
        noseBridge = bridge
        chin = front
        chinBottom = bottom
    }

    /// True below a line that runs from under the chin up and back to the ear lobes.
    func isNeck(_ p: SIMD3<Float>) -> Bool {
        // With a lifted chin, the skin behind the chin lies up to 2 cm lower than the chin itself.
        p.y < chinBottom.y - 0.030 + max(0, chinBottom.z - 0.020 - p.z)
    }
}
