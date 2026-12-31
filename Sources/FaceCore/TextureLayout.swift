import Foundation
import simd

/// Places the surface in one square image as a few large connected pieces.
/// Each piece is seen from one direction, so skin that is connected on the face stays connected in the image.
public struct TextureLayout: Sendable {
    public let size: Int
    /// Texture coordinates (0...1, origin at the top left) for each triangle corner, in triangle order.
    public let coordinates: [SIMD2<Float>]

    /// Empty pixels around each piece. They allow smaller copies of the image without mixing pieces.
    private static let border: Float = 10

    public init(mesh: FaceMesh, size: Int = 4096) {
        self.size = size
        let pieces = Self.pieces(mesh)
        // The largest scale at which all pieces fit.
        var low: Float = 0.1, high: Float = 100
        for _ in 0..<24 {
            let middle = (low + high) / 2
            if Self.pack(pieces, scale: middle, size: Float(size)) != nil { low = middle } else { high = middle }
        }
        let origins = Self.pack(pieces, scale: low, size: Float(size)) ?? []
        var out = [SIMD2<Float>](repeating: .zero, count: mesh.triangles.count)
        for (piece, origin) in zip(pieces, origins) {
            for (i, t) in piece.triangles.enumerated() {
                for c in 0..<3 { out[t * 3 + c] = (origin + (piece.corners[i * 3 + c] - piece.low) * low) / Float(size) }
            }
        }
        coordinates = out
    }

    init(size: Int, coordinates: [SIMD2<Float>]) {
        self.size = size
        self.coordinates = coordinates
    }

    public init?(encoded: Data, size: Int) {
        guard encoded.count % 24 == 0, size > 0 else { return nil }
        self.size = size
        var values = [SIMD2<Float>](repeating: .zero, count: encoded.count / 8)
        _ = values.withUnsafeMutableBytes { encoded.copyBytes(to: $0) }
        guard values.allSatisfy({ $0.x >= 0 && $0.y >= 0 && $0.x <= 1 && $0.y <= 1 }) else { return nil }
        coordinates = values
    }

    public func encoded() -> Data { coordinates.withUnsafeBytes { Data($0) } }

    /// Pixel positions of the three corners of a triangle, where whole numbers are pixel centers.
    func corners(_ triangle: Int) -> (SIMD2<Float>, SIMD2<Float>, SIMD2<Float>) {
        let s = Float(size)
        return (coordinates[triangle * 3] * s - 0.5, coordinates[triangle * 3 + 1] * s - 0.5, coordinates[triangle * 3 + 2] * s - 0.5)
    }

    /// The triangle that covers each pixel, or -1.
    func owners() -> [Int32] {
        var owner = [Int32](repeating: -1, count: size * size)
        for t in 0..<(coordinates.count / 3) {
            Self.pixels(corners(t), margin: 0.001) { x, y in
                if x >= 0, y >= 0, x < size, y < size { owner[y * size + x] = Int32(t) }
            }
        }
        return owner
    }

    /// Visits the pixel centers in a triangle. A negative margin leaves out centers that lie on the edges.
    private static func pixels(_ c: (SIMD2<Float>, SIMD2<Float>, SIMD2<Float>), margin: Float, _ visit: (Int, Int) -> Void) {
        let e1 = c.1 - c.0, e2 = c.2 - c.0
        let area = e1.x * e2.y - e1.y * e2.x
        guard abs(area) > 1e-9 else { return }
        let low = simd_min(simd_min(c.0, c.1), c.2), high = simd_max(simd_max(c.0, c.1), c.2)
        let x0 = Int(low.x.rounded(.up)), x1 = Int(high.x.rounded(.down)), y0 = Int(low.y.rounded(.up)), y1 = Int(high.y.rounded(.down))
        guard x0 <= x1, y0 <= y1 else { return }
        for y in y0...y1 {
            for x in x0...x1 {
                let d = SIMD2(Float(x), Float(y)) - c.0
                let u = (d.x * e2.y - d.y * e2.x) / area, v = (e1.x * d.y - e1.y * d.x) / area
                if u >= -margin, v >= -margin, u + v <= 1 + margin { visit(x, y) }
            }
        }
    }

    private struct Piece {
        var triangles: [Int] = []
        /// Millimetres, three for each triangle.
        var corners: [SIMD2<Float>] = []
        var low = SIMD2<Float>(repeating: .infinity)
        var high = SIMD2<Float>(repeating: -.infinity)
    }

    private static func pieces(_ mesh: FaceMesh) -> [Piece] {
        let count = mesh.triangles.count / 3
        let neighbours = triangleNeighbours(mesh)
        let normals = (0..<count).map { t -> SIMD3<Float> in
            let a = mesh.positions[Int(mesh.triangles[t * 3])], b = mesh.positions[Int(mesh.triangles[t * 3 + 1])]
            let n = simd_cross(b - a, mesh.positions[Int(mesh.triangles[t * 3 + 2])] - a)
            let length = simd_length(n)
            return length > 0 ? n / length : SIMD3(0, 0, 1)
        }
        // Averaged directions give pieces with smooth borders.
        var smooth = normals
        for _ in 0..<12 {
            let old = smooth
            for t in 0..<count {
                var sum = old[t]
                for k in 0..<3 where neighbours[t * 3 + k] >= 0 { sum += old[Int(neighbours[t * 3 + k])] }
                smooth[t] = sum
            }
            for t in 0..<count { smooth[t] /= max(simd_length(smooth[t]), 1e-6) }
        }
        let axes = [SIMD3<Float>(0, 0, 1), SIMD3(1, 0, 0.2), SIMD3(-1, 0, 0.2), SIMD3(0, 1, 0.2), SIMD3(0, -1, 0.2), SIMD3(0, 0, -1)].map(simd_normalize)
        func score(_ n: SIMD3<Float>, _ axis: Int) -> Float { simd_dot(n, axes[axis]) + (axis == 0 ? 0.25 : 0) }
        let direction = (0..<count).map { t -> Int in
            let best = axes.indices.max { score(smooth[t], $0) < score(smooth[t], $1) }!
            return simd_dot(normals[t], axes[best]) > 0.2 ? best : axes.indices.max { simd_dot(normals[t], axes[$0]) < simd_dot(normals[t], axes[$1]) }!
        }

        var isPlaced = [Bool](repeating: false, count: count)
        var result: [Piece] = []
        for seed in 0..<count where !isPlaced[seed] {
            let axis = axes[direction[seed]]
            let up: SIMD3<Float> = abs(axis.y) > 0.8 ? SIMD3(0, 0, 1) : SIMD3(0, 1, 0)
            let right = simd_normalize(simd_cross(up, axis)), down = -simd_cross(axis, right)
            var piece = Piece(), taken = Set<SIMD2<Int32>>(), queue = [seed], next = 0
            while next < queue.count {
                let t = queue[next]
                next += 1
                guard !isPlaced[t] else { continue }
                let c = (0..<3).map { k -> SIMD2<Float> in
                    let p = mesh.positions[Int(mesh.triangles[t * 3 + k])] * 1000
                    return SIMD2(simd_dot(p, right), simd_dot(p, down))
                }
                // A fold can hide skin behind other skin. Such a triangle starts its own piece.
                var cells: [SIMD2<Int32>] = [], isFree = true
                pixels((c[0] * 4, c[1] * 4, c[2] * 4), margin: -0.02) { x, y in
                    let cell = SIMD2(Int32(x), Int32(y))
                    if taken.contains(cell) { isFree = false }
                    cells.append(cell)
                }
                guard isFree || piece.triangles.isEmpty else { continue }
                taken.formUnion(cells)
                isPlaced[t] = true
                piece.triangles.append(t)
                for p in c {
                    piece.corners.append(p)
                    piece.low = simd_min(piece.low, p)
                    piece.high = simd_max(piece.high, p)
                }
                for k in 0..<3 {
                    let n = Int(neighbours[t * 3 + k])
                    if n >= 0, !isPlaced[n], direction[n] == direction[seed] { queue.append(n) }
                }
            }
            result.append(piece)
        }
        return result.sorted { $0.high.y - $0.low.y > $1.high.y - $1.low.y }
    }

    /// For each triangle edge, the triangle on the other side, or -1.
    private static func triangleNeighbours(_ mesh: FaceMesh) -> [Int32] {
        var open: [SIMD2<UInt32>: Int] = [:]
        open.reserveCapacity(mesh.triangles.count)
        var result = [Int32](repeating: -1, count: mesh.triangles.count)
        for i in mesh.triangles.indices {
            let a = mesh.triangles[i], b = mesh.triangles[i - i % 3 + (i + 1) % 3]
            let edge = SIMD2(min(a, b), max(a, b))
            if let other = open.removeValue(forKey: edge) {
                result[i] = Int32(other / 3)
                result[other] = Int32(i / 3)
            } else { open[edge] = i }
        }
        return result
    }

    /// Fills rows from the top, tallest pieces first. Nil when the pieces do not fit.
    private static func pack(_ pieces: [Piece], scale: Float, size: Float) -> [SIMD2<Float>]? {
        var place = SIMD2<Float>(border, border), rowHeight: Float = 0
        var origins: [SIMD2<Float>] = []
        for piece in pieces {
            let extent = (piece.high - piece.low) * scale + border * 2
            guard extent.x <= size else { return nil }
            if place.x + extent.x > size {
                place = SIMD2(border, place.y + rowHeight)
                rowHeight = 0
            }
            guard place.y + extent.y <= size else { return nil }
            origins.append(place)
            place.x += extent.x
            rowHeight = max(rowHeight, extent.y)
        }
        return origins
    }
}

/// Continues the colors of the pieces into the empty pixels around them.
func fillingEmptyPixels(_ image: [UInt8], isFilled: [Bool], size: Int) -> [UInt8] {
    guard size > 1, isFilled.contains(false) else { return image }
    let half = size / 2
    var small = [UInt8](repeating: 0, count: half * half * 3)
    var smallFilled = [Bool](repeating: false, count: half * half)
    for y in 0..<half {
        for x in 0..<half {
            var sum = SIMD3<Int>.zero, count = 0
            for (dx, dy) in [(0, 0), (1, 0), (0, 1), (1, 1)] {
                let i = (y * 2 + dy) * size + x * 2 + dx
                guard isFilled[i] else { continue }
                sum = sum &+ SIMD3(Int(image[i * 3]), Int(image[i * 3 + 1]), Int(image[i * 3 + 2]))
                count += 1
            }
            guard count > 0 else { continue }
            smallFilled[y * half + x] = true
            for k in 0..<3 { small[(y * half + x) * 3 + k] = UInt8(sum[k] / count) }
        }
    }
    let coarse = fillingEmptyPixels(small, isFilled: smallFilled, size: half)
    var out = image
    for y in 0..<size {
        for x in 0..<size where !isFilled[y * size + x] {
            let from = min(y / 2, half - 1) * half + min(x / 2, half - 1)
            for k in 0..<3 { out[(y * size + x) * 3 + k] = coarse[from * 3 + k] }
        }
    }
    return out
}
