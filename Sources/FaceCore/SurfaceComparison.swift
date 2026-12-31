import Foundation
import simd

/// Finds nearby vertices quickly with a uniform grid.
struct VertexGrid {
    private let cell: Float
    private var buckets: [SIMD3<Int32>: [Int32]] = [:]
    private let points: [SIMD3<Float>]

    init(points: [SIMD3<Float>], cell: Float) {
        self.points = points
        self.cell = cell
        for (i, p) in points.enumerated() { buckets[key(p), default: []].append(Int32(i)) }
    }

    private func key(_ p: SIMD3<Float>) -> SIMD3<Int32> {
        SIMD3<Int32>((p / cell).rounded(.down))
    }

    /// Visits every vertex within one cell size of `p`.
    func forEachNear(_ p: SIMD3<Float>, _ body: (Int, Float) -> Void) {
        let k = key(p)
        for z: Int32 in -1...1 {
            for y: Int32 in -1...1 {
                for x: Int32 in -1...1 {
                    guard let bucket = buckets[k &+ SIMD3(x, y, z)] else { continue }
                    for i in bucket {
                        let d = simd_distance(points[Int(i)], p)
                        if d <= cell { body(Int(i), d) }
                    }
                }
            }
        }
    }

    func nearest(_ p: SIMD3<Float>, where matches: (Int) -> Bool) -> Int? {
        var best: Int?
        var bestDistance = Float.infinity
        forEachNear(p) { i, d in
            if d < bestDistance, matches(i) {
                best = i
                bestDistance = d
            }
        }
        return best
    }
}

public struct SurfaceDifference: Sendable {
    /// Signed metres for each vertex; positive means this surface is further out. NaN means no match.
    public let values: [Float]
    public let median: Float
    public let percentile90: Float
    public let coverage: Float

    /// The summary uses only the front of the face, because ears and edges are measured less well.
    init(values: [Float], mesh: FaceMesh) {
        self.values = values
        let front = values.indices.filter { mesh.normals[$0].z > 0.1 && mesh.positions[$0].z > -0.03 }
        let sizes = front.map { values[$0] }.filter { !$0.isNaN }.map(abs).sorted()
        median = sizes.isEmpty ? .nan : sizes[sizes.count / 2]
        percentile90 = sizes.isEmpty ? .nan : sizes[Int(Float(sizes.count - 1) * 0.9)]
        coverage = front.isEmpty ? 0 : Float(sizes.count) / Float(front.count)
    }
}

extension FaceMesh {
    /// Compares each side of the face with the mirrored other side.
    public func asymmetry() -> SurfaceDifference {
        difference(from: mirrored())
    }

    /// The rigid motion that moves `other` onto this mesh.
    func alignment(of other: FaceMesh, above lowest: Float = -0.08) -> simd_float4x4 {
        let grid = VertexGrid(points: positions, cell: 0.010)
        let candidates = other.positions.indices.filter {
            other.normals[$0].z > 0.2 && other.positions[$0].y > lowest && other.positions[$0].z > -0.03
        }
        let step = max(1, candidates.count / 4000)
        var pose = matrix_identity_float4x4
        for iteration in 0..<60 {
            // First find the overall position. Then trust only areas that already fit, so that a real change stays visible.
            let isFine = iteration >= 25
            var solver = RigidSolver()
            var hits = 0
            for c in stride(from: 0, to: candidates.count, by: step) {
                let i = candidates[c]
                let p = pose.transform(other.positions[i]), n = pose.rotate(other.normals[i])
                guard let j = grid.nearest(p, where: { simd_dot(normals[$0], n) > 0.7 }) else { continue }
                let r = simd_dot(p - positions[j], normals[j])
                solver.add(point: p, normal: normals[j], residual: r, weight: isFine ? agreementWeight(r, 0.0003) : huberWeight(r, 0.001))
                hits += 1
            }
            guard hits > 100, let update = solver.solve() else { break }
            pose = update * pose
            if isFine, simd_length(update.columns.3 - SIMD4(0, 0, 0, 1)) < 0.000002 { break }
        }
        return pose
    }

    /// This mesh, moved so that it lies on `other`.
    public func aligned(to other: FaceMesh) -> FaceMesh { transformed(by: other.alignment(of: self)) }

    /// For each vertex, the matching vertex of an aligned mesh, or nil at holes and borders.
    private func matches(in moved: FaceMesh) -> [Int?] {
        let target = VertexGrid(points: moved.positions, cell: 0.010)
        return positions.indices.map { i in
            guard let j = target.nearest(positions[i], where: { simd_dot(moved.normals[$0], normals[i]) > 0.5 }) else { return nil }
            let offset = positions[i] - moved.positions[j]
            let along = simd_dot(offset, moved.normals[j])
            // A large sideways offset means that the nearest vertex is only the border of a hole.
            return simd_length(offset - along * moved.normals[j]) < 0.003 ? j : nil
        }
    }

    /// Aligns `other` to this mesh once, returning both the aligned mesh and the signed distance between the two surfaces.
    public func comparison(with other: FaceMesh) -> (aligned: FaceMesh, difference: SurfaceDifference) {
        let moved = other.transformed(by: alignment(of: other))
        let values = zip(positions, matches(in: moved)).map { point, match -> Float in
            match.map { simd_dot(point - moved.positions[$0], moved.normals[$0]) } ?? .nan
        }
        return (moved, SurfaceDifference(values: values, mesh: self))
    }

    /// Aligns `other` to this mesh, then measures the distance between the two surfaces.
    public func difference(from other: FaceMesh) -> SurfaceDifference {
        comparison(with: other).difference
    }

    /// Keeps a left/right difference only where every scan shows it in the same direction.
    /// The result is the smallest size seen, so it never claims more than the scans agree on.
    public func confirmedAsymmetry(with others: [FaceMesh]) -> SurfaceDifference {
        var values = asymmetry().values
        for other in others {
            let otherValues = other.asymmetry().values
            let matched = matches(in: other.transformed(by: alignment(of: other)))
            for i in values.indices where !values[i].isNaN {
                guard let j = matched[i], !otherValues[j].isNaN else { values[i] = .nan; continue }
                let v = otherValues[j]
                values[i] = values[i] * v <= 0 ? 0 : (abs(v) < abs(values[i]) ? v : values[i])
            }
        }
        return SurfaceDifference(values: values, mesh: self)
    }

    /// Local relief for each vertex in metres: positive on ridges, negative in folds and hollows.
    public func relief(radius: Float = 0.008) -> [Float] {
        let grid = VertexGrid(points: positions, cell: radius)
        return positions.indices.map { i in
            var sum: Float = 0, count: Float = 0
            grid.forEachNear(positions[i]) { j, _ in
                sum += simd_dot(normals[i], positions[i] - positions[j])
                count += 1
            }
            return sum / max(count, 1)
        }
    }
}
