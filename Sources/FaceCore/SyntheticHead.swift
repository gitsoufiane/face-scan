import Foundation
import simd

/// An artificial head with a known shape. Tests use it to measure the true reconstruction error.
public struct SyntheticHead: Sendable {
    /// Height of an extra bump on the person's left cheek, in metres.
    public var leftCheekBump: Float

    public init(leftCheekBump: Float = 0) { self.leftCheekBump = leftCheekBump }

    public func distance(_ p: SIMD3<Float>) -> Float {
        func ellipsoid(_ c: SIMD3<Float>, _ r: SIMD3<Float>) -> Float {
            let q = p - c
            let k0 = simd_length(q / r), k1 = simd_length(q / (r * r))
            return k1 > 0 ? k0 * (k0 - 1) / k1 : -r.min()
        }
        func blend(_ a: Float, _ b: Float, _ k: Float) -> Float {
            let h = max(k - abs(a - b), 0) / k
            return min(a, b) - h * h * k / 4
        }
        var d = ellipsoid(SIMD3(0, 0.01, -0.03), SIMD3(0.072, 0.105, 0.09))
        d = blend(d, ellipsoid(SIMD3(0, -0.01, 0.062), SIMD3(0.014, 0.026, 0.02)), 0.02)
        d = blend(d, ellipsoid(SIMD3(0, -0.075, 0.025), SIMD3(0.024, 0.018, 0.02)), 0.02)
        for side: Float in [-1, 1] {
            d = -blend(-d, ellipsoid(SIMD3(side * 0.031, 0.025, 0.062), SIMD3(0.016, 0.011, 0.014)), 0.012)
        }
        if leftCheekBump > 0 {
            let q = p - SIMD3(0.038, -0.025, 0.035)
            d -= leftCheekBump * exp(-simd_length_squared(q) / (2 * 0.012 * 0.012))
        }
        return d
    }

    public func trueDistance(_ p: SIMD3<Float>) -> Float {
        let h: Float = 0.0005
        let g = SIMD3(distance(p + SIMD3(h, 0, 0)) - distance(p - SIMD3(h, 0, 0)),
                      distance(p + SIMD3(0, h, 0)) - distance(p - SIMD3(0, h, 0)),
                      distance(p + SIMD3(0, 0, h)) - distance(p - SIMD3(0, 0, h))) / (2 * h)
        return distance(p) / max(simd_length(g), 0.1)
    }

    /// Renders depth frames around the head with random depth noise and tracking error.
    public func frames(noise: Float, poseShift: Float, poseAngle: Float, seed: UInt64 = 7,
                       extraViews: [(yaw: Float, pitch: Float)] = []) -> [DepthFrame] {
        var views: [(Float, Float)] = []
        for yaw in stride(from: -50, through: 50, by: 10) { views.append((Float(yaw), 0)) }
        for pitch in [-25, -15, 15, 25] { for yaw in [-20, 0, 20] { views.append((Float(yaw), Float(pitch))) } }
        views += extraViews.map { ($0.yaw, $0.pitch) }
        var random = SplitMix(state: seed)
        return views.map { yaw, pitch in
            let q = simd_quatf(angle: yaw * .pi / 180, axis: SIMD3(0, 1, 0))
                * simd_quatf(angle: -pitch * .pi / 180, axis: SIMD3(1, 0, 0))
            let pose = simd_float4x4(rotation: q, translation: q.act(SIMD3(0, 0, 0.33)))
            var frame = render(pose, noise: noise, random: &random)
            if yaw != 0 || pitch != 0 {
                let axis = simd_normalize(SIMD3(random.gaussian(), random.gaussian(), random.gaussian()))
                let shift = simd_normalize(SIMD3(random.gaussian(), random.gaussian(), random.gaussian())) * poseShift
                frame.cameraToFace = simd_float4x4(rotation: simd_quatf(angle: poseAngle, axis: axis), translation: shift) * pose
            }
            return frame
        }
    }

    /// Skin color with small marks: freckles about 2 mm wide and a red patch on the left cheek.
    public func skinColor(_ p: SIMD3<Float>) -> SIMD3<Float> {
        let q = p * 1000
        let freckle = sin(q.x * 1.9 + sin(q.y * 0.7)) * sin(q.y * 2.1 + sin(q.z * 0.9)) * sin(q.z * 1.7 + 1)
        var color = SIMD3<Float>(205, 160, 138) * (1 - 0.35 * max(0, freckle - 0.35))
        for side: Float in [-1, 1] where p.z > 0 {
            if abs(q.y - 44 - abs(q.x) * 0.05) < 4, abs(q.x - side * 32) < 18 { color *= 0.45 }
        }
        if p.z > 0, simd_length(SIMD2(q.x / 24, (q.y + 50) / 7)) < 1 { color *= SIMD3(0.85, 0.6, 0.62) }
        if simd_distance(p, SIMD3(0.040, -0.025, 0.035)) < 0.014 { color *= SIMD3(1.05, 0.82, 0.84) }
        return color
    }

    /// Photos of the marked skin under a fixed room light, with tracking error on every photo except the first.
    public func photos(poseShift: Float, poseAngle: Float, seed: UInt64 = 11) -> (photos: [FacePhoto], truth: [simd_float4x4]) {
        var random = SplitMix(state: seed)
        var photos: [FacePhoto] = [], truth: [simd_float4x4] = []
        for (yaw, pitch) in [(0, 0), (20, 0), (-20, 0), (42, 0), (-42, 0), (0, 22), (0, -22)] as [(Float, Float)] {
            let q = simd_quatf(angle: yaw * .pi / 180, axis: SIMD3(0, 1, 0)) * simd_quatf(angle: -pitch * .pi / 180, axis: SIMD3(1, 0, 0))
            let pose = simd_float4x4(rotation: q, translation: q.act(SIMD3(0, 0, 0.33)))
            let w = 900, h = 1100
            let focal = SIMD2<Float>(1300, 1300), center = SIMD2<Float>(450, 550)
            var pixels = [UInt8](repeating: 0, count: w * h * 3)
            let eye = pose.transform(.zero)
            pixels.withUnsafeMutableBufferPointer { out in
                nonisolated(unsafe) let out = out
                DispatchQueue.concurrentPerform(iterations: h) { y in
                    for x in 0..<w {
                        let ray = SIMD3((Float(x) - center.x) / focal.x, -(Float(y) - center.y) / focal.y, -1)
                        let direction = simd_normalize(pose.rotate(ray))
                        var t: Float = 0.18
                        for _ in 0..<60 where t < 0.6 {
                            let d = distance(eye + direction * t)
                            if d < 0.00004 { break }
                            t += d * 0.8
                        }
                        let p = eye + direction * t
                        guard t < 0.6, distance(p) < 0.0005 else { continue }
                        let e: Float = 0.0005
                        let n = simd_normalize(SIMD3(distance(p + SIMD3(e, 0, 0)) - distance(p - SIMD3(e, 0, 0)),
                                                     distance(p + SIMD3(0, e, 0)) - distance(p - SIMD3(0, e, 0)),
                                                     distance(p + SIMD3(0, 0, e)) - distance(p - SIMD3(0, 0, e))))
                        // The head turns under a fixed light, so shading changes between photos.
                        let light = simd_normalize(pose.rotate(SIMD3(0.4, 0.6, 1)))
                        let c = simd_clamp(skinColor(p) * (0.55 + 0.45 * max(0, simd_dot(n, light))), .zero, SIMD3(repeating: 255))
                        for k in 0..<3 { out[(y * w + x) * 3 + k] = UInt8(c[k]) }
                    }
                }
            }
            var guess = pose
            if !photos.isEmpty {
                let axis = simd_normalize(SIMD3(random.gaussian(), random.gaussian(), random.gaussian()))
                let shift = simd_normalize(SIMD3(random.gaussian(), random.gaussian(), random.gaussian())) * poseShift
                guess = simd_float4x4(rotation: simd_quatf(angle: poseAngle, axis: axis), translation: shift) * pose
            }
            photos.append(FacePhoto(width: w, height: h, pixels: pixels, focal: focal, center: center, cameraToFace: guess))
            truth.append(pose)
        }
        return (photos, truth)
    }

    private func render(_ pose: simd_float4x4, noise: Float, random: inout SplitMix) -> DepthFrame {
        let w = 320, h = 240
        var depth = [Float](repeating: 0, count: w * h)
        var color = [UInt8](repeating: 0, count: w * h * 3)
        let template = DepthFrame(width: w, height: h, depth: depth, color: color,
                                  focal: SIMD2(290, 290), center: SIMD2(160, 120), cameraToFace: pose)
        let eye = pose.transform(.zero)
        for y in 0..<h {
            for x in 0..<w {
                let ray = template.unproject(x: x, y: y, depth: 1)
                let direction = simd_normalize(pose.rotate(ray))
                var t: Float = 0.15
                for _ in 0..<60 where t < 0.6 {
                    let d = distance(eye + direction * t)
                    if d < 0.00005 { break }
                    t += d * 0.8
                }
                let p = eye + direction * t
                guard t < 0.6, distance(p) < 0.0005 else { continue }
                let i = y * w + x
                depth[i] = t / simd_length(ray) + random.gaussian() * noise
                let lip = abs(p.y + 0.05) < 0.007 && abs(p.x) < 0.024 && p.z > 0
                let rgb: [UInt8] = lip ? [190, 100, 95] : [214, 170, 145]
                for c in 0..<3 { color[i * 3 + c] = rgb[c] }
            }
        }
        return DepthFrame(width: w, height: h, depth: depth, color: color,
                          focal: template.focal, center: template.center, cameraToFace: pose)
    }
}

struct SplitMix {
    var state: UInt64

    mutating func uniform() -> Float {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return Float((z ^ (z >> 31)) >> 40) / Float(1 << 24)
    }

    mutating func gaussian() -> Float {
        (-2 * log(max(uniform(), 1e-7))).squareRoot() * cos(2 * .pi * uniform())
    }
}
