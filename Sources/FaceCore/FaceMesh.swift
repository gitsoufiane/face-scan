import Foundation
import simd

/// Triangle mesh in face space: +x is the person's own left, +y is up, +z points out of the face. Metres.
public struct FaceMesh: Sendable {
    public private(set) var positions: [SIMD3<Float>]
    public private(set) var normals: [SIMD3<Float>]
    public private(set) var colors: [SIMD3<Float>]
    public private(set) var triangles: [UInt32]

    public init(positions: [SIMD3<Float>], colors: [SIMD3<Float>], triangles: [UInt32]) {
        precondition(positions.count == colors.count && triangles.count % 3 == 0)
        self.positions = positions
        self.colors = colors
        self.triangles = triangles
        normals = []
        recomputeNormals()
    }

    /// For drawn things, where the exact direction of the surface is known.
    init(positions: [SIMD3<Float>], normals: [SIMD3<Float>], colors: [SIMD3<Float>], triangles: [UInt32]) {
        precondition(positions.count == colors.count && positions.count == normals.count && triangles.count % 3 == 0)
        self.positions = positions
        self.normals = normals
        self.colors = colors
        self.triangles = triangles
    }

    private mutating func recomputeNormals() {
        var sums = [SIMD3<Float>](repeating: .zero, count: positions.count)
        for t in stride(from: 0, to: triangles.count, by: 3) {
            let a = Int(triangles[t]), b = Int(triangles[t + 1]), c = Int(triangles[t + 2])
            let n = simd_cross(positions[b] - positions[a], positions[c] - positions[a])
            sums[a] += n
            sums[b] += n
            sums[c] += n
        }
        normals = sums.map { simd_length($0) > 0 ? simd_normalize($0) : SIMD3(0, 0, 1) }
    }

    /// Keeps the vertices that pass the test, and the triangles between them.
    func keeping(_ matches: (Int) -> Bool) -> FaceMesh {
        var remap = [UInt32?](repeating: nil, count: positions.count)
        var newPositions: [SIMD3<Float>] = [], newColors: [SIMD3<Float>] = []
        for i in positions.indices where matches(i) {
            remap[i] = UInt32(newPositions.count)
            newPositions.append(positions[i])
            newColors.append(colors[i])
        }
        var newTriangles: [UInt32] = []
        for t in stride(from: 0, to: triangles.count, by: 3) {
            guard let a = remap[Int(triangles[t])], let b = remap[Int(triangles[t + 1])],
                  let c = remap[Int(triangles[t + 2])] else { continue }
            newTriangles += [a, b, c]
        }
        return FaceMesh(positions: newPositions, colors: newColors, triangles: newTriangles)
    }

    func largestPiece() -> FaceMesh {
        var parent = Array(0..<positions.count)
        func root(_ i: Int) -> Int {
            var i = i
            while parent[i] != i {
                parent[i] = parent[parent[i]]
                i = parent[i]
            }
            return i
        }
        for t in stride(from: 0, to: triangles.count, by: 3) {
            let a = root(Int(triangles[t]))
            parent[root(Int(triangles[t + 1]))] = a
            parent[root(Int(triangles[t + 2]))] = a
        }
        var sizes: [Int: Int] = [:]
        for t in stride(from: 0, to: triangles.count, by: 3) { sizes[root(Int(triangles[t])), default: 0] += 1 }
        guard let keep = sizes.max(by: { $0.value < $1.value })?.key else {
            return FaceMesh(positions: [], colors: [], triangles: [])
        }
        return keeping { root($0) == keep }
    }

    /// Taubin smoothing: removes voxel-size ripples without shrinking the face.
    func smoothed(passes: Int) -> FaceMesh {
        var copy = self
        for _ in 0..<passes {
            for factor: Float in [0.5, -0.53] {
                var sums = [SIMD3<Float>](repeating: .zero, count: copy.positions.count)
                var counts = [Float](repeating: 0, count: copy.positions.count)
                for t in stride(from: 0, to: triangles.count, by: 3) {
                    for (a, b) in [(0, 1), (1, 2), (2, 0)] {
                        let i = Int(triangles[t + a]), j = Int(triangles[t + b])
                        sums[i] += copy.positions[j]
                        sums[j] += copy.positions[i]
                        counts[i] += 1
                        counts[j] += 1
                    }
                }
                for i in sums.indices where counts[i] > 0 {
                    copy.positions[i] += (sums[i] / counts[i] - copy.positions[i]) * factor
                }
            }
        }
        copy.recomputeNormals()
        return copy
    }

    public func transformed(by m: simd_float4x4) -> FaceMesh {
        var copy = self
        copy.positions = positions.map(m.transform)
        copy.normals = normals.map(m.rotate)
        return copy
    }

    /// Moves each vertex by its own offset.
    func moved(by offsets: [SIMD3<Float>]) -> FaceMesh {
        precondition(offsets.count == positions.count)
        var copy = self
        for i in offsets.indices { copy.positions[i] += offsets[i] }
        copy.recomputeNormals()
        return copy
    }

    /// Swaps the person's left and right.
    public func mirrored() -> FaceMesh {
        var copy = self
        let flip = SIMD3<Float>(-1, 1, 1)
        copy.positions = positions.map { $0 * flip }
        copy.normals = normals.map { $0 * flip }
        for t in stride(from: 0, to: triangles.count, by: 3) { copy.triangles.swapAt(t + 1, t + 2) }
        return copy
    }

    private static let magic: UInt32 = 0x4643_5331

    public func encoded() -> Data {
        var data = Data()
        func append<T>(_ values: [T]) { values.withUnsafeBytes { data.append(contentsOf: $0) } }
        append([Self.magic, UInt32(positions.count), UInt32(triangles.count)])
        append((positions + colors).flatMap { [$0.x, $0.y, $0.z] })
        append(triangles)
        return data
    }

    /// Returns nil when the file is damaged or has an unknown format.
    public init?(encoded data: Data) {
        guard data.count >= 12 else { return nil }
        func read<T>(_ type: T.Type, at offset: Int, count: Int) -> [T] {
            data.withUnsafeBytes { raw in
                (0..<count).map { raw.loadUnaligned(fromByteOffset: offset + $0 * MemoryLayout<T>.stride, as: T.self) }
            }
        }
        let header = read(UInt32.self, at: 0, count: 3)
        let vertices = Int(header[1]), indices = Int(header[2])
        guard header[0] == Self.magic, indices % 3 == 0, data.count == 12 + vertices * 24 + indices * 4 else { return nil }
        let floats = read(Float.self, at: 12, count: vertices * 6)
        let points = (0..<vertices * 2).map { SIMD3(floats[$0 * 3], floats[$0 * 3 + 1], floats[$0 * 3 + 2]) }
        let triangles = read(UInt32.self, at: 12 + vertices * 24, count: indices)
        guard floats.allSatisfy(\.isFinite), triangles.allSatisfy({ $0 < vertices }) else { return nil }
        self.init(positions: Array(points[..<vertices]), colors: Array(points[vertices...]), triangles: triangles)
    }

    /// Wavefront OBJ in millimetres, with vertex colors that Blender and MeshLab read.
    /// With a texture layout, the file also refers to `materialFile` for the photo texture.
    public func obj(layout: TextureLayout? = nil, materialFile: String = "") -> String {
        var out = "# Face scan, units: millimetres\n"
        if layout != nil { out += "mtllib \(materialFile)\n" }
        out.reserveCapacity(positions.count * 110)
        for (p, c) in zip(positions, colors) {
            let q = p * 1000
            out += "v \(q.x) \(q.y) \(q.z) \(c.x) \(c.y) \(c.z)\n"
        }
        for n in normals { out += "vn \(n.x) \(n.y) \(n.z)\n" }
        if let layout {
            for uv in layout.coordinates { out += "vt \(uv.x) \(1 - uv.y)\n" }
            out += "usemtl skin\n"
            for t in stride(from: 0, to: triangles.count, by: 3) {
                let a = triangles[t] + 1, b = triangles[t + 1] + 1, c = triangles[t + 2] + 1
                out += "f \(a)/\(t + 1)/\(a) \(b)/\(t + 2)/\(b) \(c)/\(t + 3)/\(c)\n"
            }
            return out
        }
        for t in stride(from: 0, to: triangles.count, by: 3) {
            let a = triangles[t] + 1, b = triangles[t + 1] + 1, c = triangles[t + 2] + 1
            out += "f \(a)//\(a) \(b)//\(b) \(c)//\(c)\n"
        }
        return out
    }
}
