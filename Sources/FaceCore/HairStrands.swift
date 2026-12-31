import Foundation
import simd

/// Many thin hairs, ready to draw. Every hair has the same number of points.
public struct HairStrands: Sendable {
    public let pointsPerHair: Int
    public private(set) var positions: [SIMD3<Float>] = []
    /// The direction of the surface under the hair, for the light.
    public private(set) var normals: [SIMD3<Float>] = []
    /// The color of the hair itself, as on a screen. `HairLight` tells how much light reaches it.
    public private(set) var colors: [SIMD3<Float>] = []
    /// Half of the width at each point, in metres.
    public private(set) var widths: [Float] = []

    public var count: Int { positions.count / pointsPerHair }
    public var isEmpty: Bool { positions.isEmpty }

    fileprivate init(pointsPerHair: Int, hairs: [Hair]) {
        self.pointsPerHair = pointsPerHair
        // Thin hairs are partly transparent, so the outer ones must be drawn after the inner ones.
        let order = hairs.indices.map { (hairs[$0].layer, $0) }.sorted { $0.0 < $1.0 }.map(\.1), n = pointsPerHair
        func joined<T: Sendable>(_ empty: T, _ part: @Sendable (Hair) -> [T]) -> [T] {
            var all = [T](repeating: empty, count: hairs.count * n)
            all.withUnsafeMutableBufferPointer { buffer in
                nonisolated(unsafe) let out = buffer
                let block = 1024
                DispatchQueue.concurrentPerform(iterations: (order.count + block - 1) / block) { b in
                    for h in b * block..<min((b + 1) * block, order.count) {
                        let values = part(hairs[order[h]])
                        for k in 0..<n { out[h * n + k] = values[k] }
                    }
                }
            }
            return all
        }
        positions = joined(.zero) { $0.points }
        normals = joined(.zero) { $0.normals }
        colors = joined(.zero) { $0.colors }
        widths = joined(0) { $0.widths }
    }

    fileprivate struct Hair: Sendable {
        var points: [SIMD3<Float>] = [], normals: [SIMD3<Float>] = [], colors: [SIMD3<Float>] = [], widths: [Float] = [], layer: Float = 0
    }

    fileprivate static func inParallel<T>(_ count: Int, _ work: (Int) -> T?) -> [T] {
        var out = [T?](repeating: nil, count: count)
        out.withUnsafeMutableBufferPointer { buffer in
            nonisolated(unsafe) let buffer = buffer
            withoutActuallyEscaping(work) { work in
                nonisolated(unsafe) let work = work
                let block = 256
                DispatchQueue.concurrentPerform(iterations: (count + block - 1) / block) { b in
                    for i in b * block..<min((b + 1) * block, count) { buffer[i] = work(i) }
                }
            }
        }
        return out.compactMap { $0 }
    }
}

/// Places on a surface, evenly spread by area.
private struct Roots {
    struct Root { let point: SIMD3<Float>, normal: SIMD3<Float> }
    private(set) var all: [Root] = []

    /// `share` gives the part of the hairs that stay at a place, from 0 to 1.
    init(_ mesh: FaceMesh, count: Int, seed: UInt64, share: (SIMD3<Float>, SIMD3<Float>) -> Float) {
        var random = SplitMix(state: seed), areas: [Float] = [], ids: [Int] = [], total: Float = 0
        for t in stride(from: 0, to: mesh.triangles.count, by: 3) {
            let p = (0..<3).map { mesh.positions[Int(mesh.triangles[t + $0])] }, n = mesh.normals[Int(mesh.triangles[t])]
            let weight = share((p[0] + p[1] + p[2]) / 3, n)
            guard weight > 0 else { continue }
            total += simd_length(simd_cross(p[1] - p[0], p[2] - p[0])) / 2 * weight
            areas.append(total)
            ids.append(t)
        }
        guard total > 0 else { return }
        var k = 0
        // Even steps over the area, so that no place gets too many or too few hairs.
        for i in 0..<count {
            let place = (Float(i) + random.uniform()) / Float(count) * total
            while k < areas.count - 1, areas[k] < place { k += 1 }
            let ids = (0..<3).map { Int(mesh.triangles[ids[k] + $0]) }
            var a = random.uniform(), b = random.uniform()
            if a + b > 1 { (a, b) = (1 - a, 1 - b) }
            let p = mesh.positions, n = mesh.normals
            all.append(Root(point: p[ids[0]] + (p[ids[1]] - p[ids[0]]) * a + (p[ids[2]] - p[ids[0]]) * b,
                            normal: simd_normalize(n[ids[0]] * (1 - a - b) + n[ids[1]] * a + n[ids[2]] * b)))
        }
    }
}

private func mixDirection(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ t: Float) -> SIMD3<Float> {
    let v = a + (b - a) * t, l = simd_length(v)
    return l > 1e-5 ? v / l : a
}

/// A steady random number for a place in a list.
private func chance(_ i: Int, _ salt: UInt64) -> Float {
    var random = SplitMix(state: UInt64(i) &* 0x9E37_79B9 &+ salt &* 0x1000_0001)
    _ = random.uniform()
    return random.uniform()
}

// MARK: Hair on the head

extension HairBase {
    /// How a style lies. Lengths are in metres.
    private struct Groom {
        var top: Float, side: Float, count: Int, points = 7
        /// 0 follows the head, 1 stands up.
        var lift: Float = 0.3
        /// Thickness of the layer of hair over the head.
        var volume: Float = 0.006
        var curl: Float = 0, turns: Float = 0
        /// How much hairs of one lock come together.
        var lock: Float = 0.4, lockSize: Float = 0.008
        var frizz: Float = 0.1
        /// Half of the width. A real hair is about 0.08 mm wide. Here, one drawn hair stands for a little more than one.
        var width: Float = 0.000058
        /// How much thinner a hair is at its end. Cut hair ends thick.
        var taper: Float = 0.7
        var weight: Float = 0
        /// Height above the center where long hair is cut.
        var cut: Float?

        /// The part of the length at a point. Long hair needs short steps where it leaves the head.
        func way(_ k: Int) -> Float { pow(Float(k) / Float(points - 1), weight > 0 ? 1.4 : 1) }
    }

    private func groom(_ style: HairStyle, _ length: Float) -> Groom? {
        let side = style.sideLength ?? length
        return switch style {
        case .own, .shaved: nil
        case .buzz: Groom(top: length, side: length, count: 100_000, points: 4, lift: 0.55, volume: length, lock: 0, frizz: 0.25)
        case .crew: Groom(top: length, side: side, count: 90_000, points: 5, lift: 0.60, volume: length * 0.8, lock: 0.35, lockSize: 0.005, frizz: 0.22)
        case .crop: Groom(top: length, side: side, count: 75_000, points: 7, lift: 0.35, volume: 0.012, lock: 0.65, lockSize: 0.007, frizz: 0.18, width: 0.000074, taper: 0.35)
        case .sidePart: Groom(top: length, side: side, count: 75_000, points: 9, lift: 0.35, volume: 0.016, lock: 0.5, lockSize: 0.008, frizz: 0.07)
        case .quiff: Groom(top: length, side: side, count: 75_000, points: 12, lift: 0.7, volume: 0.028, lock: 0.55, lockSize: 0.008, frizz: 0.08)
        case .slick: Groom(top: length, side: side, count: 75_000, points: 10, lift: 0.12, volume: 0.009, lock: 0.55, lockSize: 0.006, frizz: 0.03)
        case .curly: Groom(top: length, side: side, count: 48_000, points: 15, lift: 0.6, volume: 0.026, curl: 0.0060, turns: 2.8, lock: 0.97, lockSize: 0.0085, frizz: 0.05, width: 0.000068)
        case .afro: Groom(top: length, side: length * 0.85, count: 52_000, points: 13, lift: 1, volume: length, curl: 0.0034, turns: 3.6, lock: 0.94, lockSize: 0.0065, frizz: 0.12, width: 0.000085)
        case .bob: Groom(top: length, side: length, count: 36_000, points: 15, lift: 0.05, volume: 0.016, lock: 0.45, lockSize: 0.010, frizz: 0.03, width: 0.00008, weight: 1, cut: marks.chin - (length - 0.230) * 0.8)
        case .long: Groom(top: length, side: length, count: 32_000, points: 18, lift: 0.05, volume: 0.016, lock: 0.5, lockSize: 0.011, frizz: 0.03, width: 0.00008, weight: 1, cut: marks.chin - (length - 0.230) * 0.8)
        case .waves: Groom(top: length, side: length, count: 30_000, points: 21, lift: 0.08, volume: 0.024, curl: 0.012, turns: 2.6, lock: 0.7, lockSize: 0.016, frizz: 0.06, width: 0.00008, weight: 1, cut: marks.chin - (length - 0.230) * 0.8)
        }
    }

    /// 0 at the sides and the lower back, 1 on the top.
    private func topShare(_ q: SIMD3<Float>) -> Float {
        let ridge = marks.hairline - 0.010
        return simd_smoothstep(ridge - 0.050, ridge + 0.016, q.y)
    }

    /// Where a hair wants to go, in the directions of the head: left, up, forward.
    private func flow(_ style: HairStyle, _ root: SIMD3<Float>, _ d: SIMD3<Float>, _ t: Float) -> SIMD3<Float> {
        let top = topShare(root), side: Float = root.x < 0 ? -1 : 1
        let fallen = SIMD3<Float>(0.1 * side, -1, root.z > 0.02 ? -0.35 : 0)
        switch style {
        case .crop: return simd_mix(SIMD3(0, -1, -0.15), SIMD3(root.x * 3, -0.25, 1), .init(repeating: top))
        case .crew: return simd_mix(fallen, SIMD3(0, 0.2, 0.8), .init(repeating: top))
        case .sidePart:
            // The line is on the left side of the person.
            let part = root.x - 0.034, away: Float = part > 0 ? 1 : -1
            return simd_mix(SIMD3(0.1 * side, -1, -0.55), SIMD3(away, part > 0 ? -0.8 : 0.05, part > 0 ? -0.9 : -0.35), .init(repeating: part > 0 ? min(top, 0.5) : top))
        case .quiff:
            let front = simd_smoothstep(0.02, 0.07, root.z)
            return simd_mix(SIMD3(0.05 * side, -1, -0.4), SIMD3(-root.x * 5, 0.9 * front * (1 - t), -1), .init(repeating: top))
        case .slick: return simd_mix(SIMD3(0, -0.55, -1), SIMD3(-root.x * 1.5, root.z > 0.05 ? 0.4 : -0.1, -1), .init(repeating: top))
        case .bob, .long, .waves:
            // Away from the middle line first, then down behind the cheeks.
            // At the back, it falls straight, so the neck stays covered.
            let out = side * simd_smoothstep(0, 0.03, abs(root.x)), front = simd_smoothstep(-0.07, 0, root.z)
            return simd_mix(SIMD3(out * 0.10 * front, -1, -0.05 - 0.37 * simd_smoothstep(-0.01, 0.03, root.z)), SIMD3(simd_mix(root.x * 4, side, front), simd_mix(-0.8, -0.15, front), simd_mix(-0.7, -0.30, front)), .init(repeating: top * (1 - t)))
        case .curly: return simd_mix(fallen, SIMD3(root.x * 6, 0.3, 0.35), .init(repeating: top))
        case .own, .shaved, .buzz, .afro: return fallen
        }
    }

    /// Long hair passes beside the face, not over the eyes. This matters for a low hairline.
    private func besideFace(_ p: SIMD3<Float>, side: Float) -> SIMD3<Float> {
        let m = marks
        // Below the hairline, it falls back in a curve, to the front of the ears. No hair hangs in the air before the face or over the cheek.
        let low = simd_smoothstep(0, 1, (m.hairline - p.y) / (m.hairline - m.bridge + 0.012)), limit = 0.060 * low
        let front = m.bridgeDepth - simd_mix(0.010, m.ear - 0.022, low)
        guard p.z > front else { return p }
        // Each hair keeps a little of its own place, so they do not all lie on one line.
        return SIMD3(max(p.x * side, limit) * side, p.y, simd_mix(p.z, front - max(0, p.z - front) * 0.15, low))
    }

    /// The line of one hair without curls, in the directions of the head.
    private func line(_ style: HairStyle, _ g: Groom, root: SIMD3<Float>, length: Float, layer: Float) -> [SIMD3<Float>] {
        let steps = g.points - 1, n = simd_normalize(root)
        var p = root, points = [root], along = n
        // Long hair lies flat beside its middle line. In a quiff, only the front stands up.
        let layer = g.weight > 0 ? layer * (0.15 + 0.40 * simd_smoothstep(0, 0.060, abs(root.x)) + 0.45 * (1 - topShare(root))) : style == .quiff ? layer * (0.35 + 0.65 * simd_smoothstep(-0.02, 0.06, root.z)) : layer
        let top = topShare(root), lift = g.weight > 0 ? g.lift : simd_mix(min(g.lift, 0.35), g.lift, style == .afro || style == .buzz ? 1 : top)
        for k in 0..<steps {
            let t = g.way(k), step = length * (g.way(k + 1) - t), d = simd_normalize(p)
            var aim = flow(style, root, d, t)
            // Along the head, and away from it near the root.
            let r = simd_length(p), ground = HairBase.sample(g.weight > 0 ? drape : skin, d), height = r - ground
            let near = 1 - simd_smoothstep(0.02, 0.06, height)
            aim = simd_normalize(aim) - d * max(simd_dot(simd_normalize(aim), d), -1) * near * (style == .quiff ? 0.6 : 1)
            aim = simd_length(aim) > 1e-3 ? simd_normalize(aim) : SIMD3(0, -1, 0)
            // On the sides, hair lies flatter than on the top.
            let volume = g.weight > 0 || style == .afro || style == .buzz ? g.volume : g.volume * (0.25 + 0.75 * topShare(p))
            aim = mixDirection(aim, d, min(lift * (style == .afro ? 1 : 1.25 - 1.0 * t), 1))
            // Combed hair comes back to the head when it stands too far out.
            if style != .afro { aim = simd_normalize(aim - d * simd_smoothstep(0, 0.010, height - volume * layer) * 1.2) }
            if g.weight > 0 { aim = mixDirection(aim, SIMD3(0, -1, 0), simd_smoothstep(0.03, 0.11, t * length) * (1 - near * 0.5)) }
            along = mixDirection(along, aim, k == 0 ? 0.65 : 0.6)
            p += along * step
            if g.weight > 0 { p = besideFace(p, side: root.x < 0 ? -1 : 1) }
            // Hair lies on the head and on the hair under it.
            let e = simd_normalize(p), floor = HairBase.sample(g.weight > 0 ? drape : skin, e) + volume * layer * min(g.way(k + 1) * length / max(volume, 0.004), 1) * 0.9 + 0.0005
            if simd_length(p) < floor { p = e * floor }
            points.append(p)
        }
        return points
    }

    /// Hair in a style. `length` is the length on the top. Empty for the own hair and a shaved head.
    public func hair(_ style: HairStyle, length: Float, color: SIMD3<Float>) -> HairStrands {
        guard let g = groom(style, length) else { return HairStrands(pointsPerHair: 2, hairs: []) }
        let roots = Roots(scalp, count: g.count, seed: 7) { p, _ in
            // The hairline is loose and uneven, not a line.
            let grows = HairBase.sample(growth, simd_normalize(local(p)))
            return grows * (0.25 + 0.75 * simd_smoothstep(0.25, 0.95, grows))
        }.all
        guard !roots.isEmpty else { return HairStrands(pointsPerHair: g.points, hairs: []) }
        func hairLength(_ q: SIMD3<Float>, _ i: Int) -> Float {
            let grows = HairBase.sample(growth, simd_normalize(q))
            // Between short sides and a long top, hairs of both lengths grow beside each other.
            let isBlend = g.weight == 0 && g.top > g.side * 1.5, top = topShare(isBlend ? q + SIMD3(0, (chance(i, 20) - 0.6) * 0.030, 0) : q)
            var l = g.side + (g.top - g.side) * top
            // Short sides become shorter toward the ears and the neck.
            if style.sideLength != nil { l *= simd_mix(0.35 + 0.65 * simd_smoothstep(marks.noseBase, marks.hairline - 0.03, q.y), 1, top) }
            if g.weight == 0 { l *= 0.45 + 0.55 * simd_smoothstep(0.3, 0.95, grows) }
            // Cut in layers: near the sides, ends of different lengths make a soft step.
            return l * (1 - (g.weight > 0 ? 0.08 : (style == .afro ? 0.10 : 0.20) + 0.60 * (1 - top) * (isBlend ? 1 : 0)) * chance(i, 3))
        }

        // A few guide hairs lead the locks.
        let grid = g.lockSize
        struct Key: Hashable { let x, y, z: Int16 }
        func key(_ q: SIMD3<Float>, _ i: Int) -> Key { let c = (q / grid + (SIMD3(chance(i, 16), chance(i, 17), chance(i, 18)) - 0.5) * 0.8).rounded(.down); return Key(x: Int16(c.x), y: Int16(c.y), z: Int16(c.z)) }
        var leaders: [Key: Int] = [:]
        for (i, root) in roots.enumerated() { let k = key(local(root.point), i); if leaders[k] == nil { leaders[k] = i } }
        let order = Array(leaders.values).sorted(), index = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($1, $0) })
        let guides = HairStrands.inParallel(order.count) { k -> [SIMD3<Float>]? in
            let i = order[k], q = local(roots[i].point)
            return line(style, g, root: q, length: hairLength(q, i), layer: 0.35 + 0.65 * chance(i, 4))
        }
        let base = simd_max(color, SIMD3(repeating: 0.02))

        let hairs = HairStrands.inParallel(roots.count) { i -> HairStrands.Hair? in
            let q = local(roots[i].point), layer = chance(i, 5)
            var points = line(style, g, root: q, length: hairLength(q, i), layer: layer)
            let leader = leaders[key(q, i)].flatMap { index[$0] }, seed = leader ?? i
            // Hairs of one lock come closer to their guide toward the end.
            if let leader, g.lock > 0 {
                let guide = guides[leader], shift = q - guide[0], hold = g.lock * (0.75 + 0.25 * chance(i, 6))
                for k in 1..<points.count {
                    let t = g.way(k)
                    points[k] = simd_mix(points[k], guide[k] + shift * (1 - (g.curl > 0 && g.weight == 0 ? 0.88 : 0.6) * t), .init(repeating: hold * simd_smoothstep(0, 0.6, t)))
                }
            }
            let phase = chance(seed, 8) * 2 * .pi, turn: Float = chance(seed, 9) < 0.5 ? -1 : 1, loose = SIMD3(chance(i, 10), chance(i, 11), chance(i, 12)) - 0.5
            var out = HairStrands.Hair()
            let tint = base * (0.86 + 0.28 * chance(i, 13)) * (leader != nil && g.lock > 0 ? 0.80 + 0.45 * chance(seed, 14) : 1), grows = HairBase.sample(growth, simd_normalize(q))
            // At the hairline, hairs are finer. A few loose hairs leave the shape everywhere.
            let fine = 0.55 + 0.45 * simd_smoothstep(0.3, 0.95, grows), stray: Float = chance(i, 19) < 0.03 ? 3.5 : 1
            out.layer = layer
            var last = points[0]
            for k in points.indices {
                let t = g.way(k)
                let a = points[max(k - 1, 0)], b = points[min(k + 1, points.count - 1)], along = simd_length(b - a) > 1e-6 ? simd_normalize(b - a) : simd_normalize(q)
                var p = points[k]
                if g.curl > 0 {
                    let u = simd_normalize(simd_cross(along, abs(along.y) < 0.9 ? SIMD3(0, 1, 0) : SIMD3(1, 0, 0))), v = simd_cross(along, u)
                    let angle = phase + turn * t * g.turns * 2 * .pi, size = g.curl * simd_smoothstep(0, 0.35, t)
                    p += (u * cos(angle) + v * sin(angle)) * size
                }
                p += loose * (g.frizz + (stray > 1 && g.weight == 0 ? 0.10 : 0)) * stray * min(g.top, 0.04) * t * t
                if g.weight > 0, k > 0 { p = besideFace(p, side: q.x < 0 ? -1 : 1) }
                let d = simd_normalize(p), ground = HairBase.sample(g.weight > 0 ? drape : skin, d)
                if simd_length(p) < ground + 0.0004, k > 0 { p = d * (ground + 0.0004) }
                if g.weight > 0, k > 0 { p = besideFace(p, side: q.x < 0 ? -1 : 1) }
                // Long hair ends on one line. The points below it move together there.
                if let cut = g.cut, p.y < cut + (chance(i, 15) - 0.5) * 0.008 { p = k > 0 ? last : p }
                last = p
                out.points.append(world(p))
                out.normals.append(simd_normalize(turned(d * 0.8 + simd_normalize(points[0]) * 0.2)))
                out.colors.append(simd_clamp(tint * (0.92 + 0.16 * t), .zero, .one))
                out.widths.append(g.width * fine * (1 - g.taper * t * t))
            }
            return out
        }
        return HairStrands(pointsPerHair: g.points, hairs: hairs)
    }
}

// MARK: Beard

extension HairBase {
    /// The part of the beard that grows at a place: 0 to 1, and how long it is compared with the longest place.
    private func beard(_ style: BeardStyle, _ q: SIMD3<Float>) -> (density: Float, length: Float) {
        let m = marks, x = abs(q.x), back = m.bridgeDepth - q.z
        guard back < m.ear - 0.004, q.y < m.bridge + 0.004 else { return (0, 0) }
        func soft(_ v: Float, _ edge: Float = 0.003) -> Float { simd_smoothstep(-edge, edge, v) }
        let mouth = (m.upperLip + m.lowerLip) / 2, lipTop = m.upperLip + 0.0045, lipBottom = m.lowerLip - 0.0065, corner = m.halfMouth

        // The lips stay free. The upper edge is almost level, and the lower one is round.
        let across = min(x / (corner + 0.001), 1), bow = (1 - across * across).squareRoot()
        let lips: Float = x < corner + 0.001 && q.y < mouth + (lipTop - mouth) * bow && q.y > mouth - (mouth - lipBottom) * bow ? 0 : 1

        // The upper line goes from the corner of the mouth to the front of the ear.
        let s = simd_smoothstep(corner + 0.004, 0.066, x), s2 = simd_smoothstep(0.045, m.ear - 0.012, back)
        let cheekLine = mouth + 0.004 + 0.018 * s + max(m.bridge - m.noseBase + 0.006, 0) * s2 * s2 * s2
        // The lower line lies under the jaw. It rises toward the ear.
        let neckLine = m.chinBottom - 0.012 + max(0, m.chinBottomDepth - 0.045 - q.z) * 0.50 + max(0, back - m.ear + 0.032) * 0.8
        // At the side of the chin and the front of the ear, the beard is thinner.
        let area = soft(cheekLine - q.y, 0.005) * soft(q.y - neckLine, 0.005) * soft(m.ear - 0.010 - back, 0.004)

        let above = q.y > mouth ? Float(1) : 0
        // From the nose to the lip, a little wider than the mouth, and down beside its corners.
        let sideX = corner + 0.006 + max(0, m.noseBase - q.y) * 0.25
        let moustache = soft(m.noseBase - 0.0015 - max(0, x - 0.008) * 0.32 - q.y, 0.002) * soft(sideX - x) * above
        let strip = soft(sideX + 0.002 - x) * soft(x - corner - 0.001, 0.002) * (1 - above) * soft(q.y - m.chinFold, 0.004)
        let chinWidth = 0.021 + 0.004 * simd_smoothstep(0, m.chinFold - m.chin, m.chinFold - q.y) - max(0, m.chin - 0.006 - q.y) * 0.7
        let chinArea = soft(chinWidth - x) * soft(lipBottom - 0.002 - q.y, 0.002) * soft(q.y - m.chinBottom + 0.012, 0.005) * soft(q.z - m.chinBottomDepth + 0.010, 0.006)
        // Under the middle of the lip, only a small patch grows between the lip and the chin.
        let patch = q.y > m.chinFold - 0.002 ? soft(0.009 - x, 0.003) : 1
        let jaw = soft(neckLine + 0.026 + 0.012 * s2 - q.y, 0.002) * area
        let ring = max(moustache, max(strip, chinArea * (q.y > m.chinFold - 0.002 ? max(patch, soft(x - 0.017)) : 1)))

        let density: Float = switch style {
        case .own: 0
        case .stubble, .short, .full, .long:
            max(moustache, area * (q.y > m.chinFold && x < corner ? max(patch, soft(x - corner * 0.75), 0.45) : 1))
        case .moustache: moustache
        case .goatee: chinArea * patch
        case .circle: ring
        case .vanDyke: max(moustache, chinArea * patch)
        case .strap: jaw * (q.y > m.chinFold ? soft(x - corner - 0.012) : 1)
        }
        // Hair at the chin is the longest, and hair at the lip and near the ears stays short.
        let chinCenter = simd_smoothstep(0, m.noseBase - m.chin, m.noseBase - q.y) * (1 - 0.65 * simd_smoothstep(0.018, 0.060, x))
        let length: Float = switch style {
        case .full: 0.32 + 0.68 * chinCenter
        case .long: 0.10 + 0.90 * chinCenter * chinCenter
        case .goatee, .circle, .vanDyke: q.y > m.chinFold ? 0.45 : 1
        default: 1
        }
        let edges = 0.45 + 0.55 * simd_smoothstep(0, 0.012, cheekLine - q.y)
        return (density * lips, length * (style == .full || style == .long || style == .short ? edges : 1))
    }

    /// A beard in a style. `length` is the longest length, at the chin.
    public func beard(_ style: BeardStyle, length: Float, color: SIMD3<Float>) -> HairStrands {
        guard style != .own else { return HairStrands(pointsPerHair: 2, hairs: []) }
        let isLong = length > 0.012, count = pointsForBeard(length)
        // Real beards have about 30 to 60 hairs on a square centimetre.
        let wide = [.stubble, .short, .full, .long].contains(style)
        let roots = Roots(bald, count: wide ? (isLong ? 30_000 : 24_000) : 8_000, seed: 21) { p, _ in beard(style, local(p)).density }.all
        let base = simd_max(color, SIMD3(repeating: 0.02)), m = marks
        // Skin shines through very short hair.
        let through = 0.45 * (1 - simd_smoothstep(0.002, 0.007, length))
        let hairs = HairStrands.inParallel(roots.count) { i -> HairStrands.Hair? in
            let root = roots[i], q = local(root.point), n = local(root.normal + center), part = beard(style, q)
            let own = length * part.length * (0.70 + 0.30 * chance(i, 31))
            guard part.density > 0.05, own > 0.0003 else { return nil }
            let side: Float = q.x < 0 ? -1 : 1, isLip = q.y > (m.upperLip + m.lowerLip) / 2 && abs(q.x) < m.halfMouth + 0.010 && q.z > m.bridgeDepth - 0.03
            // Hair over the lip grows down and to the side. The rest grows down, and forward at the chin.
            let aim = isLip ? SIMD3<Float>(side * (0.25 + abs(q.x) * 22), -1, 0.1) : SIMD3<Float>(-side * 0.12 * simd_smoothstep(0.02, 0.06, abs(q.x)), -1, 0.25)
            let flat = aim - n * simd_dot(aim, n), along = simd_length(flat) > 1e-3 ? simd_normalize(flat) : SIMD3(0, -1, 0)
            let raise: Float = isLip ? 0.35 : (isLong ? 0.55 : 0.75)
            var direction = simd_normalize(along + n * raise + (SIMD3(chance(i, 32), chance(i, 33), chance(i, 34)) - 0.5) * (isLong ? 0.55 : 0.5))
            let step = min(own, isLip ? 0.012 : own) / Float(count - 1), curl = min(own * 0.09, 0.0022), phase = chance(i, 35) * 2 * .pi, layer = chance(i, 36)
            var p = q, hair = HairStrands.Hair()
            hair.layer = layer
            let tint = simd_mix(base, skinColor, .init(repeating: through)) * (0.84 + 0.32 * chance(i, 37)), normal = turned(n)
            for k in 0..<count {
                let t = Float(k) / Float(count - 1)
                var shown = p
                if isLong {
                    let axis: SIMD3<Float> = abs(direction.z) < 0.9 ? SIMD3(0, 0, 1) : SIMD3(1, 0, 0)
                    let sideAxis = simd_normalize(simd_cross(direction, axis)), otherAxis = simd_cross(direction, sideAxis), angle = phase + t * (5 + own * 90)
                    shown += (sideAxis * cos(angle) + otherAxis * sin(angle)) * curl * simd_smoothstep(0, 0.5, t)
                }
                hair.points.append(world(shown))
                hair.normals.append(normal)
                hair.colors.append(simd_clamp(tint, .zero, .one))
                hair.widths.append(0.000062 * (0.6 + 0.4 * part.density) * (1 - 0.6 * t * t))
                direction = mixDirection(direction, SIMD3(-q.x * (style == .long ? 5 : 2), -1, 0.12), isLong ? 0.22 : 0.10)
                p += direction * step
            }
            return hair
        }
        return HairStrands(pointsPerHair: count, hairs: hairs)
    }

    private func pointsForBeard(_ length: Float) -> Int { length > 0.04 ? 12 : length > 0.012 ? 7 : 3 }
}
