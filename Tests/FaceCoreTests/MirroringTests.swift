import Foundation
import simd
import Testing
@testable import FaceCore

@Suite struct MirroringTests {
    private static let turn = simd_float4x4(rotation: simd_quatf(angle: 0.4, axis: simd_normalize(SIMD3(0.3, 1, 0.8))), translation: SIMD3(0.05, 0.02, 0.35))
    private static let flip = SIMD3<Float>(-1, 1, 1)

    @Test func depthPointsMoveToTheOtherSide() {
        let w = 40, h = 30
        let frame = DepthFrame(width: w, height: h, depth: (0..<(w * h)).map { 0.3 + Float($0) * 0.0001 }, color: (0..<(w * h * 3)).map { UInt8($0 % 251) },
                               focal: SIMD2(30, 30), center: SIMD2(18, 11), cameraToFace: Self.turn)
        let other = frame.mirrored()
        #expect(abs(simd_determinant(other.cameraToFace) - 1) < 1e-5)
        for (x, y) in [(0, 0), (39, 0), (7, 29), (20, 13)] {
            let a = frame.cameraToFace.transform(frame.unproject(x: x, y: y, depth: frame.depth[y * w + x]))
            let b = other.cameraToFace.transform(other.unproject(x: x, y: h - 1 - y, depth: other.depth[(h - 1 - y) * w + x]))
            #expect(simd_distance(a * Self.flip, b) < 1e-5)
            #expect(frame.color[(y * w + x) * 3 + 1] == other.color[((h - 1 - y) * w + x) * 3 + 1])
        }
        #expect(other.mirrored().depth == frame.depth)
        #expect(simd_distance(other.mirrored().trackedPose.columns.3, frame.trackedPose.columns.3) < 1e-6)
    }

    @Test func photosShowTheSamePlaceOnTheOtherSide() throws {
        let w = 60, h = 50
        let photo = FacePhoto(width: w, height: h, pixels: (0..<(w * h * 3)).map { UInt8($0 % 253) }, focal: SIMD2(70, 70), center: SIMD2(28, 22), cameraToFace: Self.turn)
        let point = Self.turn.transform(SIMD3(0.03, 0.02, -0.3))
        let a = try #require(photo.project(point)), b = try #require(photo.mirrored().project(point * Self.flip))
        #expect(abs(a.x - b.x) < 0.01 && abs(Float(h - 1) - a.y - b.y) < 0.01)

        let camera = PhotoCamera(photo), normal = simd_normalize(SIMD3<Float>(0.2, 0.1, 1))
        let c = try #require(camera.view(of: point, normal: normal)), d = try #require(camera.mirrored().view(of: point * Self.flip, normal: normal * Self.flip))
        #expect(abs(Float(w - 1) - c.pixel.x - d.pixel.x) < 0.01 && abs(c.pixel.y - d.pixel.y) < 0.01)
        #expect(abs(c.facing - d.facing) < 1e-4)
    }

    @Test func textureStaysOnTheSameSkin() throws {
        let mesh = try Reconstructor().reconstruct(SyntheticHead().frames(noise: 0, poseShift: 0, poseAngle: 0)).mesh
        let layout = TextureLayout(mesh: mesh, size: 512)
        let other = mesh.mirrored(), turned = layout.mirrored()
        for i in mesh.triangles.indices {
            let t = i / 3 * 3, j = [t, t + 2, t + 1][i - t]
            guard mesh.triangles[i] == other.triangles[j], layout.coordinates[i] == turned.coordinates[j] else {
                Issue.record("corner \(i) has another place in the picture")
                return
            }
        }
    }

    /// The error of the first versions: a cheek that is further out on one side was reported on the other side.
    @Test func mirroredVideoGivesTheRealSide() throws {
        let frames = SyntheticHead(leftCheekBump: 0.004).frames(noise: 0.0005, poseShift: 0.001, poseAngle: 0.01)
        func cheek(_ frames: [DepthFrame]) throws -> Float {
            let mesh = try Reconstructor().reconstruct(frames).mesh
            func depth(_ side: Float) -> Float {
                let near = mesh.positions.filter { simd_distance(SIMD2($0.x * side, $0.y), SIMD2(0.035, -0.02)) < 0.012 }
                return near.reduce(0) { $0 + $1.z } / Float(max(near.count, 1))
            }
            return (depth(1) - depth(-1)) * 1000
        }
        let real = try cheek(frames), seenByVideo = try cheek(frames.map { $0.mirrored() })
        print("left cheek further out, mm: real", real, "mirrored", seenByVideo)
        #expect(real > 0.5)
        #expect(seenByVideo < -0.5)
    }
}
