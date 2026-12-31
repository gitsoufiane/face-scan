import simd

/// Follows a head while it turns away from the phone. Face tracking gives the start; after that the measured shape itself
/// shows where the head is, so the face can be out of view.
public final class HeadTracker {
    static let lower = SIMD3<Float>(-0.13, -0.17, -0.24), upper = SIMD3<Float>(0.13, 0.19, 0.10)
    private static let middle = SIMD3<Float>(0, 0.03, -0.07)

    private let volume = FusionVolume(min: lower, max: upper, voxel: 0.002, truncation: 0.010)
    private let matcher: Reconstructor
    private var last: (cameraToWorld: simd_float4x4, cameraToHead: simd_float4x4)?

    /// Where the phone is, seen from the middle of the head, in degrees. Positive is the person's own left, and up.
    public static func angles(_ cameraToFace: simd_float4x4) -> (yaw: Float, pitch: Float) {
        let p = cameraToFace.columns.3, z = p.z + 0.07
        return (atan2(p.x, z) * 180 / .pi, atan2(p.y - 0.02, simd_length(SIMD2(p.x, z))) * 180 / .pi)
    }

    public init() {
        var matcher = Reconstructor()
        matcher.lower = Self.lower
        matcher.upper = Self.upper
        self.matcher = matcher
    }

    /// Returns the camera position in face space, or nil when the image does not fit the shape measured so far.
    public func follow(_ frame: DepthFrame, cameraToWorld: simd_float4x4, cameraToFace: simd_float4x4?) -> simd_float4x4? {
        guard let last else {
            guard let cameraToFace else { return nil }
            return accept(Self.headOnly(frame, cameraToFace), cameraToWorld)
        }
        let guesses = [last.cameraToHead * last.cameraToWorld.inverse * cameraToWorld] + (cameraToFace.map { [$0] } ?? [])
        for guess in guesses {
            var image = Self.headOnly(frame, guess)
            let normals = image.normals()
            guard let fit = matcher.align(image, normals, to: volume), fit.residual < 0.003, fit.overlap > 0.45 else { continue }
            image.cameraToFace = fit.pose
            return accept(image, cameraToWorld, normals)
        }
        return nil
    }

    private func accept(_ image: DepthFrame, _ cameraToWorld: simd_float4x4, _ normals: [SIMD3<Float>]? = nil) -> simd_float4x4 {
        volume.integrate(image, normals: normals ?? image.normals())
        last = (cameraToWorld, image.cameraToFace)
        return image.cameraToFace
    }

    /// Removes the room, the shoulders and the hand, because they do not move with the head.
    static func headOnly(_ frame: DepthFrame, _ cameraToFace: simd_float4x4) -> DepthFrame {
        var image = frame
        image.cameraToFace = cameraToFace
        for y in 0..<frame.height {
            for x in 0..<frame.width where frame.depth[y * frame.width + x] > 0 {
                let i = y * frame.width + x
                let p = cameraToFace.transform(frame.unproject(x: x, y: y, depth: frame.depth[i]))
                if p.y < -0.09 || simd_distance(p, middle) > 0.17 { image.depth[i] = 0 }
            }
        }
        return image
    }

    public func mesh() -> FaceMesh { volume.extractMesh(minimumWeight: 1).largestPiece() }
}
