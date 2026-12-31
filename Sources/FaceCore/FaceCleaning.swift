import Foundation
import simd

extension FaceMesh {
    /// Removes neck, shoulders and hair, closes small holes and reduces sensor noise.
    public func cleanedFace() -> FaceMesh {
        guard let profile = FaceProfile(mesh: self) else { return denoised().fillingHoles(maximumPerimeter: 0.03) }
        let withoutNeck = keeping { !profile.isNeck(positions[$0]) }.largestPiece()
        return withoutNeck.removingHair(above: profile.noseBridge.y + 0.03)
            .largestPiece()
            .fillingHoles(maximumPerimeter: 0.03)
            .denoised()
    }

    /// Bilateral smoothing: evens out bumps smaller than about 0.3 mm and keeps folds and edges.
    func denoised(passes: Int = 3, radius: Float = 0.004, heightLimit: Float = 0.0003) -> FaceMesh {
        var points = positions
        var directions = normals
        let near = radius * 0.5
        for _ in 0..<passes {
            let grid = VertexGrid(points: points, cell: radius)
            let old = points
            for i in old.indices {
                var sum: Float = 0, total: Float = 0
                grid.forEachNear(old[i]) { j, d in
                    guard simd_dot(directions[i], directions[j]) > 0.5 else { return }
                    let height = simd_dot(directions[i], old[j] - old[i])
                    let w = exp(-d * d / (2 * near * near) - height * height / (2 * heightLimit * heightLimit))
                    sum += w * height
                    total += w
                }
                if total > 0 { points[i] = old[i] + directions[i] * (sum / total) }
            }
            directions = FaceMesh(positions: points, colors: colors, triangles: triangles).normals
        }
        return FaceMesh(positions: points, colors: colors, triangles: triangles)
    }

    /// Hair scatters the sensor light, so its surface is much rougher than skin.
    private func removingHair(above height: Float) -> FaceMesh {
        let grid = VertexGrid(points: positions, cell: 0.005)
        let upper = positions.indices.filter { positions[$0].y > height }
        var roughness = [Float](repeating: 0, count: positions.count)
        for i in upper {
            var sum = SIMD3<Float>.zero, count: Float = 0
            grid.forEachNear(positions[i]) { j, _ in
                sum += normals[j]
                count += 1
            }
            roughness[i] = 1 - simd_length(sum) / max(count, 1)
        }
        var average = roughness
        for i in upper {
            var sum: Float = 0, count: Float = 0
            grid.forEachNear(positions[i]) { j, _ in
                sum += roughness[j]
                count += 1
            }
            average[i] = sum / max(count, 1)
        }
        return keeping { average[$0] < 0.04 }
    }

    /// Removes corners where two borders touch and flaps that share an edge with the skin.
    /// A hole that has them has no clear outline.
    func untanglingBorders(passes: Int = 4) -> FaceMesh {
        var mesh = self
        for _ in 0..<passes {
            /// How many triangles run along an edge in each direction. Two neighbours with the same front side run in opposite directions.
            var uses: [SIMD2<UInt32>: SIMD2<Int>] = [:]
            for i in mesh.triangles.indices {
                let a = mesh.triangles[i], b = mesh.triangles[i - i % 3 + (i + 1) % 3]
                uses[SIMD2(min(a, b), max(a, b)), default: .zero] &+= a < b ? SIMD2(1, 0) : SIMD2(0, 1)
            }
            var borders = [Int](repeating: 0, count: mesh.positions.count)
            for (edge, count) in uses where count != SIMD2(1, 1) {
                // An edge of three triangles, or of two that face opposite sides, belongs to a flap.
                let weight = count.x + count.y == 1 ? 1 : 3
                borders[Int(edge.x)] += weight
                borders[Int(edge.y)] += weight
            }
            guard borders.contains(where: { $0 > 2 }) else { break }
            mesh = mesh.keeping { borders[$0] <= 2 }
        }
        return mesh
    }

    /// Closes holes with a short edge. `maximumSize` also closes small holes with a long, jagged edge.
    func fillingHoles(maximumPerimeter: Float, maximumSize: Float = 0) -> FaceMesh {
        var halfEdges = Set<UInt64>()
        func key(_ a: UInt32, _ b: UInt32) -> UInt64 { UInt64(a) << 32 | UInt64(b) }
        for t in stride(from: 0, to: triangles.count, by: 3) {
            for (a, b) in [(0, 1), (1, 2), (2, 0)] { halfEdges.insert(key(triangles[t + a], triangles[t + b])) }
        }
        var next: [UInt32: UInt32] = [:]
        var ambiguous = Set<UInt32>()
        for e in halfEdges {
            let a = UInt32(e >> 32), b = UInt32(e & 0xFFFF_FFFF)
            // The hole runs against the direction of its neighbouring triangle.
            if !halfEdges.contains(key(b, a)), next.updateValue(a, forKey: b) != nil { ambiguous.insert(b) }
        }
        var newPositions = positions, newColors = colors, newTriangles = triangles
        var visited = Set<UInt32>()
        for start in next.keys.sorted() where !visited.contains(start) {
            var loop: [UInt32] = []
            var v = start
            while visited.insert(v).inserted {
                loop.append(v)
                guard !ambiguous.contains(v), let n = next[v] else { break }
                v = n
            }
            guard v == start, loop.count >= 3, !loop.contains(where: ambiguous.contains) else { continue }
            let ring = loop.map { positions[Int($0)] }
            let perimeter = ring.indices.reduce(Float(0)) { $0 + simd_distance(ring[$1], ring[($1 + 1) % ring.count]) }
            let size = simd_distance(ring.reduce(ring[0]) { simd_min($0, $1) }, ring.reduce(ring[0]) { simd_max($0, $1) })
            guard perimeter <= maximumPerimeter || size <= maximumSize else { continue }
            let center = UInt32(newPositions.count)
            newPositions.append(ring.reduce(.zero, +) / Float(ring.count))
            newColors.append(loop.map { colors[Int($0)] }.reduce(.zero, +) / Float(loop.count))
            for i in loop.indices { newTriangles += [loop[i], loop[(i + 1) % loop.count], center] }
        }
        return FaceMesh(positions: newPositions, colors: newColors, triangles: newTriangles)
    }
}
