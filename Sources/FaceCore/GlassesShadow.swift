import Foundation
import simd

extension GlassesFit {
    /// How much light still reaches each point of a face behind a frame, from 0 to 1.
    /// The light comes from many directions, mostly from above and the front, as in a room. This gives soft shadows that are darkest where the frame touches.
    public func light(on mesh: FaceMesh, under model: GlassesModel, lens: GlassesLens) -> [Float] {
        let solid = [model.frame, model.metal, model.tips, model.pads].flatMap(\.positions), glass = model.lenses.positions
        guard !solid.isEmpty else { return Array(repeating: 1, count: mesh.positions.count) }
        let count = 48, main = simd_normalize(up * 0.78 + forward * 0.63), dim = 1 - lens.light
        // Skin that faces away from the light keeps its own shade.
        let near = mesh.positions.indices.filter { simd_dot(mesh.normals[$0], main) > -0.55 }
        let first = simd_normalize(simd_cross(main, SIMD3(1, 0, 0))), second = simd_cross(main, first)
        var blocked = [Float](repeating: 0, count: near.count * count), weights = blocked
        blocked.withUnsafeMutableBufferPointer { a in
            weights.withUnsafeMutableBufferPointer { b in
                nonisolated(unsafe) let out = a, weight = b
                DispatchQueue.concurrentPerform(iterations: count) { k in
                    // Even over the half sphere, with more light near the main direction.
                    let r = ((Float(k) + 0.5) / Float(count)).squareRoot() * 0.55, angle = Float(k) * 2.399963
                    let d = simd_normalize(main * (1 - r * r).squareRoot() + first * (r * cos(angle)) + second * (r * sin(angle)))
                    let map = ShadowMap(direction: d, solid: solid, glass: glass)
                    for (j, i) in near.enumerated() {
                        let facing = simd_dot(mesh.normals[i], d)
                        guard facing > 0 else { continue }
                        weight[j * count + k] = facing
                        out[j * count + k] = facing * map.shade(mesh.positions[i], glass: dim)
                    }
                }
            }
        }
        var result = [Float](repeating: 1, count: mesh.positions.count)
        for (j, i) in near.enumerated() {
            let total = weights[j * count..<(j + 1) * count].reduce(0, +)
            // The part of the light that is reflected by the skin and the room still arrives.
            result[i] = 1 - 0.90 * blocked[j * count..<(j + 1) * count].reduce(0, +) / max(total, 0.25 * Float(count))
        }
        return Self.softened(result, on: mesh, passes: 3)
    }

    /// A limited number of light directions leaves fine stripes. Neighbor points share their light, so the edges become soft.
    private static func softened(_ values: [Float], on mesh: FaceMesh, passes: Int) -> [Float] {
        var values = values
        for _ in 0..<passes {
            var sums = values, counts = [Float](repeating: 1, count: values.count)
            for t in stride(from: 0, to: mesh.triangles.count, by: 3) {
                let a = Int(mesh.triangles[t]), b = Int(mesh.triangles[t + 1]), c = Int(mesh.triangles[t + 2]), all = values[a] + values[b] + values[c]
                // Most of a face has full light and needs no work.
                if all == 3 { continue }
                sums[a] += values[b] + values[c]
                sums[b] += values[a] + values[c]
                sums[c] += values[a] + values[b]
                counts[a] += 2
                counts[b] += 2
                counts[c] += 2
            }
            for i in values.indices where counts[i] > 1 { values[i] = min(1, sums[i] / counts[i]) }
        }
        return values
    }
}

/// What a light sees: for each cell the nearest part of the glasses.
private struct ShadowMap {
    private static let cell: Float = 0.0010
    private let direction: SIMD3<Float>, a: SIMD3<Float>, b: SIMD3<Float>, low: SIMD2<Float>, columns: Int, rows: Int
    private var solid: [Float], glass: [Float]

    init(direction d: SIMD3<Float>, solid points: [SIMD3<Float>], glass lenses: [SIMD3<Float>]) {
        direction = d
        a = simd_normalize(simd_cross(abs(d.x) < 0.9 ? SIMD3(1, 0, 0) : SIMD3(0, 1, 0), d))
        b = simd_cross(d, a)
        let (a, b) = (a, b), flat = points.map { SIMD2(simd_dot($0, a), simd_dot($0, b)) }
        let low = flat.reduce(flat[0], simd_min) - 2 * Self.cell, high = flat.reduce(flat[0], simd_max) + 2 * Self.cell
        self.low = low
        columns = Int((high.x - low.x) / Self.cell) + 1
        rows = Int((high.y - low.y) / Self.cell) + 1
        solid = Array(repeating: -.infinity, count: columns * rows)
        glass = solid
        for (q, p) in zip(flat, points) {
            let i = Int((q.y - low.y) / Self.cell) * columns + Int((q.x - low.x) / Self.cell)
            solid[i] = max(solid[i], simd_dot(p, d))
        }
        for p in lenses {
            let x = Int((simd_dot(p, a) - low.x) / Self.cell), y = Int((simd_dot(p, b) - low.y) / Self.cell)
            // The points of a lens lie up to 2 mm apart.
            for r in y - 1...y + 1 where r >= 0 && r < rows {
                for c in x - 1...x + 1 where c >= 0 && c < columns { glass[r * columns + c] = max(glass[r * columns + c], simd_dot(p, d)) }
            }
        }
    }

    func shade(_ p: SIMD3<Float>, glass dim: Float) -> Float {
        let q = (SIMD2(simd_dot(p, a), simd_dot(p, b)) - low) / Self.cell - 0.5, x = Int(q.x.rounded(.down)), y = Int(q.y.rounded(.down))
        guard x >= 0, y >= 0, x + 1 < columns, y + 1 < rows else { return 0 }
        let f = q - SIMD2(Float(x), Float(y)), depth = simd_dot(p, direction) + 0.0002
        func cell(_ c: Int, _ r: Int) -> Float { let i = r * columns + c; return solid[i] > depth ? 1 : glass[i] > depth ? dim : 0 }
        return (cell(x, y) * (1 - f.x) + cell(x + 1, y) * f.x) * (1 - f.y) + (cell(x, y + 1) * (1 - f.x) + cell(x + 1, y + 1) * f.x) * f.y
    }
}
