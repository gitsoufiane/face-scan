import Foundation
import simd

/// The front of a plastic frame. It is cut from one plate, so the rims, the bridge and the corners are one piece with round edges.
/// All sizes in metres. The middle of the nose is at x = 0.
struct GlassesPlate {
    static let cell: Float = 0.0003
    private(set) var positions: [SIMD3<Float>] = []
    private(set) var normals: [SIMD3<Float>] = []
    private(set) var triangles: [UInt32] = []

    /// `distance` is negative inside the plate. `extra` makes the back thicker. Only x >= 0 is asked, because both sides are equal.
    init(width: Float, low: Float, high: Float, halfDepth: Float, bevel: Float, extra: (SIMD2<Float>) -> Float = { _ in 0 }, distance: @escaping @Sendable (SIMD2<Float>) -> Float) {
        let cell = Self.cell, columns = Int((width / cell).rounded(.up)) + 2, rows = Int(((high - low) / cell).rounded(.up)) + 2
        var field = [Float](repeating: 0, count: columns * rows)
        field.withUnsafeMutableBufferPointer { buffer in
            nonisolated(unsafe) let out = buffer
            DispatchQueue.concurrentPerform(iterations: rows) { r in
                for c in 0..<columns { out[r * columns + c] = distance(SIMD2(Float(c) * cell, low + Float(r) * cell)) }
            }
        }
        func slope(_ c: Int, _ r: Int) -> SIMD2<Float> {
            // The other side is a mirror, so the point before the first column is the same as the one after it.
            let left = field[r * columns + abs(c - 1)], right = field[r * columns + min(c + 1, columns - 1)]
            let under = field[max(r - 1, 0) * columns + c], over = field[min(r + 1, rows - 1) * columns + c]
            return SIMD2(right - left, over - under)
        }
        func unit(_ v: SIMD2<Float>) -> SIMD2<Float> { simd_length(v) > 1e-9 ? simd_normalize(v) : .zero }

        var front: [SIMD3<Float>] = [], directions: [SIMD3<Float>] = []
        func add(_ p: SIMD2<Float>, depth: Float, out: SIMD2<Float>) -> Int32 {
            let t = max(0, 1 - depth / bevel), z = (max(0, 1 - t * t)).squareRoot()
            front.append(SIMD3(p.x, p.y, halfDepth - bevel + bevel * z))
            directions.append(simd_normalize(SIMD3(out.x * t, out.y * t, z)))
            return Int32(front.count - 1)
        }
        var nodes = [Int32](repeating: -1, count: columns * rows)
        func point(_ i: Int) -> SIMD2<Float> { SIMD2(Float(i % columns) * cell, low + Float(i / columns) * cell) }
        func node(_ i: Int) -> UInt32 {
            if nodes[i] < 0 { nodes[i] = add(point(i), depth: -field[i], out: unit(slope(i % columns, i / columns))) }
            return UInt32(nodes[i])
        }
        // The round edge is cut into even steps that follow the outline. Steps that follow the grid give a jagged line of light.
        let steps = 6, levels = (0...steps).map { bevel * (1 - cos(Float($0) / Float(steps) * .pi / 2)) }
        var cuts = [Int32](repeating: -1, count: columns * rows * 3 * levels.count)
        func cut(_ a: Int, _ b: Int, _ level: Int) -> UInt32 {
            let first = min(a, b), last = max(a, b), kind = last - first == 1 ? 0 : last - first == columns ? 1 : 2
            let key = (first * 3 + kind) * levels.count + level
            if cuts[key] >= 0 { return UInt32(cuts[key]) }
            let da = -field[first], db = -field[last], t = SIMD2(repeating: (levels[level] - da) / (db - da))
            let new = add(simd_mix(point(first), point(last), t), depth: levels[level],
                          out: unit(simd_mix(slope(first % columns, first / columns), slope(last % columns, last / columns), t)))
            cuts[key] = new
            return UInt32(new)
        }
        var faces: [UInt32] = [], edges: [(UInt32, UInt32)] = []
        func split(_ corners: [Int]) {
            let depths = corners.map { -field[$0] }, deepest = depths.max()!, highest = depths.min()!
            if deepest < 0 { return }
            if highest >= bevel {
                faces += corners.map(node)
                return
            }
            for band in 0...steps where deepest >= levels[band] && (band == steps || highest < levels[band + 1]) {
                var shape: [UInt32] = [], exit: Int?
                for k in 0..<3 {
                    let a = corners[k], b = corners[(k + 1) % 3], from = depths[k], to = depths[(k + 1) % 3]
                    if from >= levels[band], band == steps || from < levels[band + 1] { shape.append(node(a)) }
                    var crossed = (band...min(band + 1, steps)).filter { (from < levels[$0]) != (to < levels[$0]) }
                    if from > to { crossed.reverse() }
                    for level in crossed {
                        if level == 0, from > to { exit = shape.count }
                        shape.append(cut(a, b, level))
                    }
                }
                guard shape.count > 2 else { continue }
                for k in 1..<shape.count - 1 { faces += [shape[0], shape[k], shape[k + 1]] }
                if let exit { edges.append((shape[exit], shape[(exit + 1) % shape.count])) }
            }
        }
        for r in 0..<rows - 1 {
            for c in 0..<columns - 1 {
                let i = r * columns + c
                split([i, i + 1, i + columns + 1])
                split([i, i + columns + 1, i + columns])
            }
        }
        // The back is the same as the front, and a wall joins both.
        let n = UInt32(front.count)
        var half = faces
        for t in stride(from: 0, to: faces.count, by: 3) { half += [faces[t] + n, faces[t + 2] + n, faces[t + 1] + n] }
        for (a, b) in edges { half += [a, a + n, b + n, a, b + n, b] }
        let flip = SIMD3<Float>(1, 1, -1), mirror = SIMD3<Float>(-1, 1, 1)
        var rear: [SIMD3<Float>] = [], rearNormals: [SIMD3<Float>] = []
        for (p, normal) in zip(front, directions) {
            let q = SIMD2(p.x, p.y), e: Float = 0.0002, more = extra(q)
            let grow = SIMD2(extra(q + SIMD2(e, 0)) - extra(q - SIMD2(e, 0)), extra(q + SIMD2(0, e)) - extra(q - SIMD2(0, e))) / (2 * e)
            rear.append(p * flip - SIMD3(0, 0, more))
            rearNormals.append(simd_normalize(SIMD3(normal.x - normal.z * grow.x, normal.y - normal.z * grow.y, -normal.z)))
        }
        let all = front + rear, allNormals = directions + rearNormals
        positions = all + all.map { $0 * mirror }
        normals = allNormals + allNormals.map { $0 * mirror }
        triangles = half
        for t in stride(from: 0, to: half.count, by: 3) { triangles += [half[t] + 2 * n, half[t + 2] + 2 * n, half[t + 1] + 2 * n] }
    }

    /// Joins two shapes with a round corner between them.
    static func join(_ a: Float, _ b: Float, _ round: Float) -> Float {
        let h = max(round - abs(a - b), 0) / round
        return min(a, b) - h * h * round / 4
    }

    static func box(_ p: SIMD2<Float>, half: SIMD2<Float>, round: Float) -> Float {
        let q = simd_abs(p) - half + round
        return simd_length(simd_max(q, .zero)) + min(max(q.x, q.y), 0) - round
    }

    /// Distance to a closed line, negative inside.
    static func distance(_ p: SIMD2<Float>, to line: [SIMD2<Float>]) -> Float {
        var best = Float.infinity, isInside = false, b = line[line.count - 1]
        for a in line {
            let e = b - a, w = p - a, near = w - e * min(max(simd_dot(w, e) / simd_length_squared(e), 0), 1)
            best = min(best, simd_length_squared(near))
            if (a.y > p.y) != (b.y > p.y), p.x < (b.x - a.x) * (p.y - a.y) / (b.y - a.y) + a.x { isInside.toggle() }
            b = a
        }
        return best.squareRoot() * (isInside ? -1 : 1)
    }
}
