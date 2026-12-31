import Foundation
import simd

/// How much light of a room reaches each place in and near drawn hair. Hair keeps light away from the hair and the skin under it.
public struct HairLight: Sendable {
    private static let cell: Float = 0.005
    private static let steps: [(cells: Float, length: Float)] = [(0.8, 0.8), (1.6, 0.9), (2.6, 1.1), (3.8, 1.4), (5.4, 1.8), (7.5, 2.5)]
    private let low: SIMD3<Float>, size: SIMD3<Int>
    private var open: [Float] = []

    public init(_ all: [HairStrands], up: SIMD3<Float>, forward: SIMD3<Float>) {
        let all = all.filter { !$0.isEmpty }, cell = Self.cell
        guard let first = all.first?.positions.first, first.x.isFinite, first.y.isFinite, first.z.isFinite else { (low, size) = (.zero, .zero); return }
        var lowBound = first, highBound = first
        for hairs in all {
            for point in hairs.positions where point.x.isFinite && point.y.isFinite && point.z.isFinite {
                lowBound = simd_min(lowBound, point)
                highBound = simd_max(highBound, point)
            }
        }
        lowBound -= 3 * cell
        highBound += 3 * cell
        let n = SIMD3<Int>(((highBound - lowBound) / cell).rounded(.up)) &+ 1, origin = lowBound
        (low, size) = (lowBound, n)

        // The shadow of all hairs in a cell, for each metre of the way through it.
        var density = [Float](repeating: 0, count: n.x * n.y * n.z)
        for hairs in all {
            let m = hairs.pointsPerHair, skip = max(1, hairs.positions.count / 120_000)
            for h in stride(from: 0, to: hairs.count, by: skip) {
                for k in h * m..<(h + 1) * m - 1 {
                    let point = hairs.positions[k], step = hairs.positions[k + 1] - point
                    guard point.x.isFinite, point.y.isFinite, point.z.isFinite, step.x.isFinite, step.y.isFinite, step.z.isFinite else { continue }
                    let length = simd_length(step), parts = max(1, Int(length / cell + 0.5))
                    let area = length / Float(parts) * 2 * hairs.widths[k] * Float(skip) * 0.8 / (cell * cell * cell)
                    for part in 0..<parts {
                        let grid = SIMD3<Int>((point + step * ((Float(part) + 0.5) / Float(parts)) - origin) / cell)
                        guard grid.x >= 0, grid.y >= 0, grid.z >= 0, grid.x < n.x, grid.y < n.y, grid.z < n.z else { continue }
                        density[(grid.z * n.y + grid.y) * n.x + grid.x] += area
                    }
                }
            }
        }

        let left = simd_cross(up, forward)
        let ways: [(SIMD3<Float>, Float)] = [(0, 1, 0), (0, 0.8, 0.6), (0.7, 0.6, 0.3), (-0.7, 0.6, 0.3), (0, 0.7, -0.7), (0, 0.15, 1), (0.95, 0.1, 0.2), (-0.95, 0.1, 0.2), (0, 0.1, -1)]
            .map { v in (simd_normalize(left * v.0 + up * v.1 + forward * v.2), 0.35 + 0.65 * max(v.1, 0)) }
        let total = ways.reduce(Float(0)) { $0 + $1.1 }, field = density
        var result = [Float](repeating: 1, count: density.count)
        result.withUnsafeMutableBufferPointer { buffer in
            nonisolated(unsafe) let out = buffer
            field.withUnsafeBufferPointer { field in
                nonisolated(unsafe) let field = field
                DispatchQueue.concurrentPerform(iterations: n.z) { z in
                    for y in 0..<n.y {
                        for x in 0..<n.x {
                            var sum: Float = 0
                            for (d, weight) in ways {
                                var depth: Float = 0
                                for s in Self.steps {
                                    let q = SIMD3<Float>(Float(x), Float(y), Float(z)) + d * s.cells + 0.5, i = SIMD3<Int>(q)
                                    guard q.x >= 0, q.y >= 0, q.z >= 0, i.x < n.x, i.y < n.y, i.z < n.z else { break }
                                    depth += field[(i.z * n.y + i.y) * n.x + i.x] * s.length
                                }
                                sum += weight * exp(-depth * cell)
                            }
                            out[(z * n.y + y) * n.x + x] = sum / total
                        }
                    }
                }
            }
        }
        open = result
    }

    /// 1 is open air, 0 is complete darkness.
    public func at(_ p: SIMD3<Float>) -> Float {
        guard !open.isEmpty else { return 1 }
        let q = (p - low) / Self.cell - 0.5, i = SIMD3<Int>(q.rounded(.down))
        guard i.x >= 0, i.y >= 0, i.z >= 0, i.x + 1 < size.x, i.y + 1 < size.y, i.z + 1 < size.z else { return 1 }
        let f = q - q.rounded(.down)
        func v(_ x: Int, _ y: Int, _ z: Int) -> Float { open[((i.z + z) * size.y + i.y + y) * size.x + i.x + x] }
        func row(_ y: Int, _ z: Int) -> Float { simd_mix(v(0, y, z), v(1, y, z), f.x) }
        return simd_mix(simd_mix(row(0, 0), row(1, 0), f.y), simd_mix(row(0, 1), row(1, 1), f.y), f.z)
    }

    public func at(_ places: [SIMD3<Float>]) -> [Float] {
        var values = [Float](repeating: 1, count: places.count)
        guard !open.isEmpty else { return values }
        values.withUnsafeMutableBufferPointer { buffer in
            nonisolated(unsafe) let out = buffer
            let part = 8192
            DispatchQueue.concurrentPerform(iterations: (places.count + part - 1) / part) { k in
                for i in k * part..<min((k + 1) * part, places.count) { out[i] = at(places[i]) }
            }
        }
        return values
    }
}
