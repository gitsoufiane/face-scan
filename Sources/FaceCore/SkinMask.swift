import Foundation
import simd

/// Which places of the face are bare skin. The camera makes this picture together with one special front photo.
/// Brows, lashes, beard, eyes and hair have low values.
public struct SkinMask: Sendable {
    /// Gray values: 255 is skin.
    private let picture: FacePhoto

    /// `picture` must already be straight and have its place in face space.
    public init(picture: FacePhoto) { self.picture = picture }

    /// 1 is skin and 0 is hair, for each vertex. Places that the photo does not show count as skin, so nothing is hidden without a reason.
    func skin(of mesh: FaceMesh) -> [Float] {
        let seen = picture.visibility(of: mesh)
        let shares: [Float] = mesh.positions.indices.map { i in
            guard seen[i] > 0.2, let place = picture.project(mesh.positions[i]), let value = picture.color(place) else { return 1 }
            let share = min(max((value.x / 255 - 0.86) / 0.10, 0), 1)
            // The mask becomes weaker toward the side of the face, where the photo sees little.
            let trust = min((seen[i] - 0.2) / 0.08, 1)
            return 1 - (1 - share) * trust
        }
        return Self.widened(shares, over: mesh)
    }

    /// Lashes and the edges of brows count as skin in the picture. About 4 mm more around clear hair and eyes leaves them out too.
    private static func widened(_ shares: [Float], over mesh: FaceMesh) -> [Float] {
        var isHair = shares.map { $0 < 0.3 }
        for _ in 0..<3 {
            var wider = isHair
            for t in stride(from: 0, to: mesh.triangles.count, by: 3) {
                let ids = (0..<3).map { Int(mesh.triangles[t + $0]) }
                if ids.contains(where: { isHair[$0] }) { for i in ids { wider[i] = true } }
            }
            isHair = wider
        }
        return zip(shares, isHair).map { $1 ? 0 : $0 }
    }
}

extension Reconstructor {
    /// Measured on iPhone 17: 0.85 mm for a photo in the right place, 1.7 mm with a wrong lens center.
    private static let portraitResidual: Float = 0.0014

    /// Finds the camera of a separate front photo from its depth image. Nil when the shape does not fit.
    func locate(_ frame: DepthFrame, in volume: FusionVolume, noseTip: SIMD3<Float>) -> simd_float4x4? {
        guard let nose = frame.nearestPoint() else { return nil }
        var best: (pose: simd_float4x4, overlap: Float)?
        for pitch in [0, -0.12, 0.12] as [Float] {
            for shift in [0, -0.006, 0.006] as [Float] {
                var guess = simd_float4x4(rotation: simd_quatf(angle: pitch, axis: SIMD3(1, 0, 0)), translation: .zero) * frame.cameraToFace
                guess.columns.3 = SIMD4(0, 0, 0, 1)
                guess.columns.3 = SIMD4(noseTip + SIMD3(0, shift, 0) - guess.rotate(nose), 1)
                var image = HeadTracker.headOnly(frame, guess)
                image.cameraToFace = guess
                guard let fit = align(image, image.normals(), to: volume), fit.residual < Self.portraitResidual, fit.overlap > best?.overlap ?? 0.5 else { continue }
                best = (fit.pose, fit.overlap)
            }
        }
        return best?.pose
    }
}

private extension DepthFrame {
    /// The nose is the nearest part when a person looks straight at the phone. A mean of 5 x 5 pixels removes noise.
    func nearestPoint() -> SIMD3<Float>? {
        guard width >= 18, height >= 18 else { return nil }
        var best: (d: Float, x: Int, y: Int)?
        for y in stride(from: height / 6, to: height * 5 / 6, by: 2) {
            for x in stride(from: width / 6, to: width * 5 / 6, by: 2) {
                var sum: Float = 0
                for dy in -2...2 { for dx in -2...2 { let d = depth[(y + dy) * width + x + dx]; sum += d > 0 ? d : 10 } }
                if sum / 25 < best?.d ?? 2 { best = (sum / 25, x, y) }
            }
        }
        return best.map { unproject(x: $0.x, y: $0.y, depth: $0.d) }
    }
}
