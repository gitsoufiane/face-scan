import Foundation
import simd

/// A truncated signed distance field: every voxel stores its averaged distance to the skin.
/// Averaging many frames here is what removes the noise of a single depth image.
final class FusionVolume {
    let origin: SIMD3<Float>
    let voxel: Float
    let nx: Int, ny: Int, nz: Int
    let truncation: Float
    let distance: UnsafeMutablePointer<Float>
    let weight: UnsafeMutablePointer<Float>
    /// RGB plus its own accumulated weight in `w`.
    let color: UnsafeMutablePointer<SIMD4<Float>>
    private var count: Int { nx * ny * nz }

    init(min lower: SIMD3<Float>, max upper: SIMD3<Float>, voxel: Float, truncation: Float) {
        origin = lower
        self.voxel = voxel
        self.truncation = truncation
        let size = (upper - lower) / voxel
        nx = Int(size.x.rounded(.up)) + 1
        ny = Int(size.y.rounded(.up)) + 1
        nz = Int(size.z.rounded(.up)) + 1
        distance = .allocate(capacity: nx * ny * nz)
        weight = .allocate(capacity: nx * ny * nz)
        color = .allocate(capacity: nx * ny * nz)
        distance.initialize(repeating: 1, count: count)
        weight.initialize(repeating: 0, count: count)
        color.initialize(repeating: .zero, count: count)
    }

    deinit {
        distance.deallocate()
        weight.deallocate()
        color.deallocate()
    }

    func reset() {
        distance.update(repeating: 1, count: count)
        weight.update(repeating: 0, count: count)
        color.update(repeating: .zero, count: count)
    }

    func index(_ x: Int, _ y: Int, _ z: Int) -> Int { (z * ny + y) * nx + x }

    func position(_ x: Int, _ y: Int, _ z: Int) -> SIMD3<Float> {
        origin + voxel * SIMD3(Float(x), Float(y), Float(z))
    }

    /// `influence` gives each height a factor from 0 to 1 for this frame.
    func integrate(_ frame: DepthFrame, normals: [SIMD3<Float>], influence: (Float) -> Float = { _ in 1 }) {
        let rowInfluence = (0..<ny).map { influence(origin.y + voxel * Float($0)) }
        let faceToCamera = frame.cameraToFace.inverse
        let stepX = faceToCamera.rotate(SIMD3(voxel, 0, 0))
        let w = frame.width, h = frame.height
        frame.depth.withUnsafeBufferPointer { depth in
            normals.withUnsafeBufferPointer { normals in
                frame.color.withUnsafeBufferPointer { rgb in
                    nonisolated(unsafe) let depth = depth, normals = normals, rgb = rgb
                    DispatchQueue.concurrentPerform(iterations: nz) { z in
                        for y in 0..<ny where rowInfluence[y] > 0 {
                            var p = faceToCamera.transform(position(0, y, z))
                            var i = index(0, y, z)
                            for _ in 0..<nx {
                                defer { p += stepX; i += 1 }
                                guard p.z < -0.05 else { continue }
                                let u = frame.center.x - frame.focal.x * p.x / p.z
                                let v = frame.center.y + frame.focal.y * p.y / p.z
                                guard u >= 0, v >= 0, u < Float(w - 1), v < Float(h - 1) else { continue }
                                let pixel = Int(v + 0.5) * w + Int(u + 0.5)
                                let d = depth[pixel]
                                let n = normals[pixel]
                                guard d > 0, n != .zero else { continue }
                                let facing = -simd_dot(n, simd_normalize(p))
                                guard facing > 0.3 else { continue }
                                let sdf = (d + p.z) * facing
                                guard sdf > -truncation else { continue }
                                let sample = min(1, sdf / truncation)
                                let sampleWeight = facing * facing * rowInfluence[y]
                                let old = weight[i]
                                distance[i] = (distance[i] * old + sample * sampleWeight) / (old + sampleWeight)
                                weight[i] = old + sampleWeight
                                if abs(sdf) < 2 * voxel {
                                    let c = SIMD3(Float(rgb[pixel * 3]), Float(rgb[pixel * 3 + 1]), Float(rgb[pixel * 3 + 2]))
                                    let cw = sampleWeight * sampleWeight
                                    let previous = color[i]
                                    let total = previous.w + cw
                                    let mean = (SIMD3(previous.x, previous.y, previous.z) * previous.w + c * cw) / total
                                    color[i] = SIMD4(mean, total)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    /// Distance in metres and its gradient, or nil outside the measured band.
    func sample(_ p: SIMD3<Float>) -> (distance: Float, normal: SIMD3<Float>)? {
        let g = (p - origin) / voxel
        guard g.x >= 0, g.y >= 0, g.z >= 0 else { return nil }
        let x = Int(g.x), y = Int(g.y), z = Int(g.z)
        guard x < nx - 1, y < ny - 1, z < nz - 1 else { return nil }
        let i = index(x, y, z), dy = nx, dz = nx * ny
        let ids = (i, i + 1, i + dy, i + dy + 1, i + dz, i + dz + 1, i + dz + dy, i + dz + dy + 1)
        guard weight[ids.0] > 0, weight[ids.1] > 0, weight[ids.2] > 0, weight[ids.3] > 0,
              weight[ids.4] > 0, weight[ids.5] > 0, weight[ids.6] > 0, weight[ids.7] > 0 else { return nil }
        let v0 = distance[ids.0], v1 = distance[ids.1], v2 = distance[ids.2], v3 = distance[ids.3]
        let v4 = distance[ids.4], v5 = distance[ids.5], v6 = distance[ids.6], v7 = distance[ids.7]
        let f = g - SIMD3(Float(x), Float(y), Float(z))
        let e = SIMD3<Float>(repeating: 1) - f
        let x00 = v0 * e.x + v1 * f.x, x10 = v2 * e.x + v3 * f.x
        let x01 = v4 * e.x + v5 * f.x, x11 = v6 * e.x + v7 * f.x
        let y0 = x00 * e.y + x10 * f.y, y1 = x01 * e.y + x11 * f.y
        let value = y0 * e.z + y1 * f.z
        guard abs(value) < 0.98 else { return nil }
        let gradX = ((v1 - v0) * e.y + (v3 - v2) * f.y) * e.z + ((v5 - v4) * e.y + (v7 - v6) * f.y) * f.z
        let gradient = SIMD3(gradX, (x10 - x00) * e.z + (x11 - x01) * f.z, y1 - y0)
        let length = simd_length(gradient)
        guard length > 1e-5 else { return nil }
        return (value * truncation, gradient / length)
    }

    /// Surface nets: one vertex for each cell that the skin crosses, one quad for each crossed edge.
    func extractMesh(minimumWeight: Float) -> FaceMesh {
        guard nx >= 2, ny >= 2, nz >= 2 else { return FaceMesh(positions: [], colors: [], triangles: []) }
        var vertexOfCell = [Int32](repeating: -1, count: count)
        var positions: [SIMD3<Float>] = []
        var colors: [SIMD3<Float>] = []
        var corners = [Int](repeating: 0, count: 8)
        for c in 0..<8 { corners[c] = (c & 1) + ((c >> 1) & 1) * nx + ((c >> 2) & 1) * nx * ny }
        let edges = (0..<8).flatMap { a in [1, 2, 4].compactMap { a & $0 == 0 ? (a, a | $0) : nil } }

        for z in 0..<(nz - 1) {
            for y in 0..<(ny - 1) {
                for x in 0..<(nx - 1) {
                    let base = index(x, y, z)
                    var inside = 0
                    var measured = true
                    for c in 0..<8 {
                        let i = base + corners[c]
                        if weight[i] < minimumWeight { measured = false; break }
                        if distance[i] < 0 { inside += 1 }
                    }
                    guard measured, inside > 0, inside < 8 else { continue }
                    var sum = SIMD3<Float>.zero
                    var crossings: Float = 0
                    for (a, b) in edges {
                        let da = distance[base + corners[a]], db = distance[base + corners[b]]
                        guard (da < 0) != (db < 0) else { continue }
                        let t = da / (da - db)
                        let pa = SIMD3(Float(a & 1), Float((a >> 1) & 1), Float((a >> 2) & 1))
                        let pb = SIMD3(Float(b & 1), Float((b >> 1) & 1), Float((b >> 2) & 1))
                        sum += pa + (pb - pa) * t
                        crossings += 1
                    }
                    var tint = SIMD4<Float>.zero
                    for c in 0..<8 {
                        let v = color[base + corners[c]]
                        tint += SIMD4(v.x * v.w, v.y * v.w, v.z * v.w, v.w)
                    }
                    vertexOfCell[base] = Int32(positions.count)
                    positions.append(position(x, y, z) + voxel * sum / crossings)
                    colors.append(tint.w > 0 ? SIMD3(tint.x, tint.y, tint.z) / (tint.w * 255) : SIMD3(repeating: 0.6))
                }
            }
        }

        var triangles: [UInt32] = []
        let axes = [(1, nx, nx * ny), (nx, nx * ny, 1), (nx * ny, 1, nx)]
        for z in 1..<(nz - 1) {
            for y in 1..<(ny - 1) {
                for x in 1..<(nx - 1) {
                    let i = index(x, y, z)
                    guard weight[i] > 0 else { continue }
                    for (along, u, v) in axes {
                        let startInside = distance[i] < 0
                        guard weight[i + along] > 0, startInside != (distance[i + along] < 0) else { continue }
                        let a = vertexOfCell[i - u - v], b = vertexOfCell[i - v]
                        let c = vertexOfCell[i], d = vertexOfCell[i - u]
                        guard a >= 0, b >= 0, c >= 0, d >= 0 else { continue }
                        let quad = startInside ? [a, b, c, a, c, d] : [a, c, b, a, d, c]
                        triangles.append(contentsOf: quad.map { UInt32($0) })
                    }
                }
            }
        }
        return FaceMesh(positions: positions, colors: colors, triangles: triangles)
    }
}
