import Foundation
import simd
import Testing
@testable import FaceCore

struct CardTests {
    /// A card with round corners in front of a darker background, seen by a camera that measures `scale` times the real distance.
    private func picture(size: SIMD2<Float> = [CardCheck.long, CardCheck.short], tilt: Float = 0.2, scale: Float = 1, noise: Float = 0.001, turned: Float = 0.1)
        -> (corners: [SIMD2<Float>], brightness: [UInt8], frame: DepthFrame) {
        let w = 1440, h = 1080, dw = 640, dh = 480, focal: Float = 1080
        let turn = simd_quatf(angle: tilt, axis: simd_normalize(SIMD3(1, 0.6, 0))) * simd_quatf(angle: turned, axis: [0, 0, 1])
        let middle = SIMD3<Float>(0.01, -0.015, -0.32), normal = turn.act([0, 0, 1]), right = turn.act([1, 0, 0]), up = turn.act([0, 1, 0])
        /// Position on the card and distance along the axis.
        func hit(_ x: Float, _ y: Float) -> (SIMD2<Float>, Float) {
            let ray = SIMD3((x - 719.5) / focal, -(y - 539.5) / focal, -1), k = simd_dot(middle, normal) / simd_dot(ray, normal), p = ray * k - middle
            return (SIMD2(simd_dot(p, right), simd_dot(p, up)), k)
        }
        func isCard(_ p: SIMD2<Float>) -> Bool {
            let r: Float = 0.00318, q = simd_max(abs(p) - size / 2 + r, .zero)
            return simd_length(q) < r
        }
        var random = SplitMix(state: 5)
        var bright = [UInt8](repeating: 70, count: w * h), depth = [Float](repeating: 0, count: dw * dh)
        for y in 0..<h {
            for x in 0..<w {
                var part: Float = 0
                for s in [SIMD2<Float>(-0.25, -0.25), [0.25, -0.25], [-0.25, 0.25], [0.25, 0.25]] where isCard(hit(Float(x) + s.x, Float(y) + s.y).0) { part += 0.25 }
                bright[y * w + x] = UInt8(70 + 110 * part)
            }
        }
        for y in 0..<dh {
            for x in 0..<dw {
                let (p, d) = hit((Float(x) + 0.5) * 2.25 - 0.5, (Float(y) + 0.5) * 2.25 - 0.5)
                depth[y * dw + x] = isCard(p) ? d * scale + noise * random.gaussian() : 0.5
            }
        }
        // The first search returns corners that lie a little inside the round corners.
        let corners = [SIMD2<Float>(-1, 1), [1, 1], [1, -1], [-1, -1]].map { s -> SIMD2<Float> in
            let p = middle + right * s.x * (size.x / 2 - 0.0008) + up * s.y * (size.y / 2 - 0.0008)
            return SIMD2(719.5 - focal * p.x / p.z, 539.5 + focal * p.y / p.z)
        }
        return (corners, bright, DepthFrame(width: dw, height: dh, depth: depth, color: .init(repeating: 0, count: dw * dh * 3), focal: SIMD2(repeating: focal / 2.25),
                                            center: SIMD2((719.5 + 0.5) / 2.25 - 0.5, (539.5 + 0.5) / 2.25 - 0.5), cameraToFace: matrix_identity_float4x4))
    }

    private func sample(_ p: (corners: [SIMD2<Float>], brightness: [UInt8], frame: DepthFrame)) -> CardCheck.Sample? {
        CardCheck.measure(corners: p.corners, brightness: p.brightness, width: 1440, height: 1080, frame: p.frame, lens: nil)
    }

    @Test(arguments: [0, 0.2, 0.4] as [Float]) func cardHasItsRealSize(tilt: Float) throws {
        let found = try #require(sample(picture(tilt: tilt)))
        #expect(abs(found.long - CardCheck.long) < 0.0003 && abs(found.short - CardCheck.short) < 0.0003)
    }

    @Test func aWrongDistanceIsFound() throws {
        let found = try #require(sample(picture(scale: 1.02)))
        #expect(abs(found.error - 0.02) < 0.004)
    }

    @Test func otherThingsAreRefused() {
        #expect(sample(picture(size: [0.085, 0.075])) == nil)
        #expect(sample(picture(tilt: 0.8)) == nil)
        var hidden = picture()
        hidden.frame.depth = hidden.frame.depth.map { _ in 0 }
        #expect(sample(hidden) == nil)
        var dark = picture()
        dark.brightness = dark.brightness.map { _ in 90 }
        #expect(sample(dark) == nil)
    }

    @Test func resultNeedsManyImages() throws {
        let one = CardCheck.Sample(long: 0.0860, short: 0.0542)
        #expect(CardCheck(Array(repeating: one, count: 29)) == nil)
        let check = try #require(CardCheck(Array(repeating: one, count: 29) + [CardCheck.Sample(long: 0.095, short: 0.06)]))
        #expect(abs(check.long - 0.0860) < 1e-6 && abs(check.error - 0.00438) < 0.0002)
    }

    @Test func degenerateCornersAndEmptyDimensionsAreRefused() {
        let valid = picture()
        // Collinear / parallel edges must return nil instead of dividing by zero.
        let parallel: [SIMD2<Float>] = [[100, 100], [500, 100], [900, 100], [300, 100]]
        #expect(CardCheck.measure(corners: parallel, brightness: valid.brightness, width: 1440, height: 1080, frame: valid.frame, lens: nil) == nil)
        #expect(CardCheck.measure(corners: valid.corners, brightness: [], width: 0, height: 0, frame: valid.frame, lens: nil) == nil)
    }
}
