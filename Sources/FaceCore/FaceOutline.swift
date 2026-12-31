import Foundation
import simd

/// The smoothed side outline of the face with its named points. Each point is (height, depth) in metres.
///
/// The points are found relative to the line from nose bridge to chin, so a tilted head does not move them.
public struct FaceOutline: Codable, Sendable, Equatable {
    public let line: [SIMD2<Float>]
    public let brow, noseBridge, noseTip, noseBase, upperLip, lowerLip, chinFold, chin, chinBottom: SIMD2<Float>
    /// Points out of the face, at a right angle to the line from nose bridge to chin.
    public let forward: SIMD2<Float>

    init?(mesh: FaceMesh) {
        guard let rough = FaceProfile(mesh: mesh) else { return nil }
        let line = Self.smoothLine(mesh)
        guard line.count > 100 else { return nil }

        func furthest(_ direction: SIMD2<Float>, _ low: Float, _ high: Float) -> SIMD2<Float>? {
            line.filter { $0.x > low && $0.x < high }.max { simd_dot($0, direction) < simd_dot($1, direction) }
        }
        /// Forward direction at a right angle to a line.
        func outward(_ a: SIMD2<Float>, _ b: SIMD2<Float>) -> SIMD2<Float> {
            let d = simd_normalize(b - a), n = SIMD2(-d.y, d.x)
            return n.y > 0 ? n : -n
        }
        var tip = SIMD2(rough.noseTip.y, rough.noseTip.z), bridge = SIMD2(rough.noseBridge.y, rough.noseBridge.z)
        var chin = SIMD2(rough.chin.y, rough.chin.z)
        var base = tip, upper = tip, lower = tip, fold = tip, out = SIMD2<Float>(0, 1)
        // Each point depends on the others. The positions settle after a few rounds.
        for _ in 0..<8 {
            out = outward(bridge, chin)
            guard let newTip = furthest(out, tip.x - 0.012, tip.x + 0.012),
                  let top = line.first(where: { simd_distance($0, newTip) < 0.075 }),
                  let newBridge = furthest(-outward(top, newTip), newTip.x + 0.02, top.x - 0.004),
                  let newLower = furthest(out, newTip.x - 0.056, newTip.x - 0.037),
                  let roughUpper = furthest(out, newTip.x - 0.034, newTip.x - 0.019),
                  let newBase = furthest(-outward(newTip, roughUpper), roughUpper.x, newTip.x - 0.004),
                  // The nose rises behind the lip, so the lip is measured from the line between nose base and lower lip.
                  // The skin near the nose base is almost straight, so that part is left out.
                  let newUpper = furthest(outward(newBase, newLower), newLower.x + 0.008, newBase.x - 0.008),
                  let newFold = furthest(-outward(newLower, chin), max(chin.x, newLower.x - 0.03) + 0.002, newLower.x - 0.004),
                  let newChin = furthest(out, newFold.x - 0.026, newFold.x - 0.003) else { return nil }
            (tip, bridge, base, upper, lower, fold, chin) = (newTip, newBridge, newBase, newUpper, newLower, newFold, newChin)
        }
        // The lower edge is where the outline turns 45° away from the chin, before it runs back to the neck.
        let down = SIMD2(-out.y, out.x)
        let edge = simd_normalize(down + out)
        var bottom: SIMD2<Float>?
        for i in line.indices where line[i].x < chin.x && i >= 6 && i + 6 < line.count {
            if simd_dot(line[i + 6] - line[i - 6], edge) < 0 {
                bottom = line[i]
                break
            }
        }
        guard let bottom, let brow = furthest(out, bridge.x + 0.012, bridge.x + 0.030) else { return nil }
        self.line = line.filter { $0.x >= bottom.x - 0.004 }
        self.brow = brow
        noseBridge = bridge
        noseTip = tip
        noseBase = base
        upperLip = upper
        lowerLip = lower
        chinFold = fold
        self.chin = chin
        chinBottom = bottom
        forward = out
    }

    /// Weighted average of the surface along the middle, one point per half millimetre from top to bottom.
    private static func smoothLine(_ mesh: FaceMesh) -> [SIMD2<Float>] {
        let bin: Float = 0.002
        var bins: [Int: [SIMD3<Float>]] = [:]
        for (p, n) in zip(mesh.positions, mesh.normals) where abs(p.x) < 0.005 && n.z > -0.6 && p.y > -0.12 && p.y < 0.09 {
            bins[Int((p.y / bin).rounded()), default: []].append(p)
        }
        // Under the nose and chin the outline has two depths at one height. Only the front one belongs to the outline.
        for (key, points) in bins {
            let front = points.map(\.z).max() ?? 0
            bins[key] = points.filter { $0.z > front - 0.004 }
        }
        return stride(from: Float(0.085), to: -0.11, by: -0.0005).compactMap { y in
            let key = Int((y / bin).rounded())
            var sum: Float = 0, weight: Float = 0
            for k in key - 2...key + 2 {
                for p in bins[k] ?? [] {
                    let dy = (p.y - y) / 0.0013, dx = p.x / 0.002
                    let w = exp(-0.5 * (dy * dy + dx * dx))
                    sum += w * p.z
                    weight += w
                }
            }
            return weight > 0.5 ? SIMD2(y, sum / weight) : nil
        }
    }

    /// Distance of a point in front of the straight line from nose tip to chin.
    func distanceFromNoseChinLine(_ p: SIMD2<Float>) -> Float {
        let d = simd_normalize(chin - noseTip), n = SIMD2(-d.y, d.x)
        return simd_dot(p - noseTip, n.y > 0 ? n : -n)
    }

    /// The outline point above or below `corner` at a given straight distance.
    private func point(_ distance: Float, from corner: SIMD2<Float>, up: Bool) -> SIMD2<Float>? {
        line.filter { up ? $0.x > corner.x : $0.x < corner.x }
            .min { abs(simd_distance($0, corner) - distance) < abs(simd_distance($1, corner) - distance) }
    }

    private static func angle(_ a: SIMD2<Float>, _ corner: SIMD2<Float>, _ b: SIMD2<Float>) -> Float {
        acos(min(max(simd_dot(simd_normalize(a - corner), simd_normalize(b - corner)), -1), 1)) * 180 / .pi
    }

    public var values: [MeasurementKind: Float] {
        var result: [MeasurementKind: Float] = [
            .faceHeight: simd_distance(noseBridge, chinBottom),
            .lowerFace: simd_distance(noseBase, chinBottom),
            .noseLength: simd_distance(noseBridge, noseTip),
            .noseHeight: simd_distance(noseBridge, noseBase),
            .noseDepth: simd_distance(noseBase, noseTip),
            .upperLip: distanceFromNoseChinLine(upperLip),
            .lowerLip: distanceFromNoseChinLine(lowerLip),
            .profileAngle: Self.angle(brow, noseBase, chin),
        ]
        if let above = point(0.018, from: noseBridge, up: true), let below = point(0.022, from: noseBridge, up: false) {
            result[.noseBridgeAngle] = Self.angle(above, noseBridge, below)
        }
        return result
    }

    /// Side-to-side distance at a height on the outline, 8 cm behind the nose tip.
    func width(of mesh: FaceMesh, at level: SIMD2<Float>) -> Float? {
        let up = SIMD2(forward.y, -forward.x)
        var left: [Float] = [], right: [Float] = []
        for p in mesh.positions {
            let q = SIMD2(p.y, p.z)
            guard abs(simd_dot(q - level, up)) < 0.004, abs(simd_dot(q - noseTip, forward) + 0.08) < 0.004 else { continue }
            if p.x > 0.03 { left.append(p.x) } else if p.x < -0.03 { right.append(p.x) }
        }
        guard left.count > 5, right.count > 5 else { return nil }
        return left.median - right.median
    }
}

extension [Float] {
    var median: Float {
        guard !isEmpty else { return .nan }
        let s = sorted()
        return count % 2 == 1 ? s[count / 2] : (s[count / 2 - 1] + s[count / 2]) / 2
    }
}
