import Foundation
import simd

/// One depth image in the ARKit camera convention: x right, y up, camera looks along -z, metres.
public struct DepthFrame: Sendable {
    public let width: Int
    public let height: Int
    /// Distance along the optical axis. Zero means "no measurement".
    public var depth: [Float]
    /// Three bytes (RGB) per depth pixel.
    public let color: [UInt8]
    public let focal: SIMD2<Float>
    public let center: SIMD2<Float>
    public var cameraToFace: simd_float4x4
    /// The camera position from face tracking, before any correction.
    public let trackedPose: simd_float4x4

    public init(width: Int, height: Int, depth: [Float], color: [UInt8],
                focal: SIMD2<Float>, center: SIMD2<Float>, cameraToFace: simd_float4x4,
                trackedPose: simd_float4x4? = nil) {
        precondition(depth.count == width * height && color.count == width * height * 3)
        self.width = width
        self.height = height
        self.depth = depth
        self.color = color
        self.focal = focal
        self.center = center
        self.cameraToFace = cameraToFace
        self.trackedPose = trackedPose ?? cameraToFace
    }

    public func unproject(x: Int, y: Int, depth d: Float) -> SIMD3<Float> {
        SIMD3((Float(x) - center.x) / focal.x * d, -(Float(y) - center.y) / focal.y * d, -d)
    }

    public func project(_ p: SIMD3<Float>) -> SIMD2<Float>? {
        guard p.z < -0.01 else { return nil }
        return SIMD2(center.x - focal.x * p.x / p.z, center.y + focal.y * p.y / p.z)
    }

    /// Keeps only the area around the face. The margin includes hair, ears and neck.
    public func cropped(to points: [SIMD3<Float>], margin: Float = 0.11) -> DepthFrame {
        let faceToCamera = cameraToFace.inverse
        let places = points.compactMap { project(faceToCamera.transform($0)) }
        guard var low = places.first else { return self }
        var high = low
        for p in places { low = simd_min(low, p); high = simd_max(high, p) }
        let extra = margin * focal.x / max(simd_length(SIMD3(cameraToFace.columns.3.x, cameraToFace.columns.3.y, cameraToFace.columns.3.z)), 0.1)
        guard extra.isFinite, low.x.isFinite, low.y.isFinite, high.x.isFinite, high.y.isFinite else { return self }
        let x0 = max(0, Int(low.x - extra)), y0 = max(0, Int(low.y - extra))
        let x1 = min(width, Int(high.x + extra) + 1), y1 = min(height, Int(high.y + extra) + 1)
        guard x1 - x0 > 32, y1 - y0 > 32 else { return self }
        var newDepth: [Float] = [], newColor: [UInt8] = []
        newDepth.reserveCapacity((x1 - x0) * (y1 - y0))
        newColor.reserveCapacity((x1 - x0) * (y1 - y0) * 3)
        for y in y0..<y1 {
            newDepth += depth[(y * width + x0)..<(y * width + x1)]
            newColor += color[((y * width + x0) * 3)..<((y * width + x1) * 3)]
        }
        return DepthFrame(width: x1 - x0, height: y1 - y0, depth: newDepth, color: newColor, focal: focal,
                          center: center - SIMD2(Float(x0), Float(y0)), cameraToFace: cameraToFace, trackedPose: trackedPose)
    }

    /// Compares measured depth with a tracked face mesh, using only the parts that face the camera.
    /// `offset` is the constant depth difference; `spread` shows how badly the shapes disagree without it.
    public func depthAgreement(with face: FaceMesh) -> (offset: Float, spread: Float)? {
        let faceToCamera = cameraToFace.inverse
        var differences: [Float] = []
        var visible = 0
        for (point, normal) in zip(face.positions, face.normals) {
            let p = faceToCamera.transform(point)
            guard -simd_dot(faceToCamera.rotate(normal), simd_normalize(p)) > 0.5 else { continue }
            visible += 1
            guard let uv = project(p) else { continue }
            let x = Int(uv.x.rounded()), y = Int(uv.y.rounded())
            guard x >= 0, y >= 0, x < width, y < height else { continue }
            let d = depth[y * width + x]
            if d > 0 { differences.append(d + p.z) }
        }
        guard differences.count > 50, differences.count > visible / 2 else { return nil }
        differences.sort()
        let offset = differences[differences.count / 2]
        let spread = differences.map { abs($0 - offset) }.sorted()[differences.count / 2]
        return (offset, spread)
    }

    /// Moves the camera along its axis until the measured surface lies on the tracked face.
    /// One step is not enough: a new camera distance also changes which pixel each point lands on.
    /// Returns the total movement and the remaining shape difference, or nil when the face is not measurable.
    public mutating func alignDepth(with face: FaceMesh) -> (offset: Float, spread: Float)? {
        var copy = self
        var total: Float = 0
        for _ in 0..<8 {
            guard let agreement = copy.depthAgreement(with: face) else { return nil }
            copy.moveCamera(back: agreement.offset)
            total += agreement.offset
            if abs(agreement.offset) < 0.0001 {
                self = copy
                return (total, agreement.spread)
            }
        }
        guard let final = copy.depthAgreement(with: face) else { return nil }
        self = copy
        return (total, final.spread)
    }

    mutating func moveCamera(back distance: Float) {
        var shift = matrix_identity_float4x4
        shift.columns.3.z = distance
        cameraToFace = cameraToFace * shift
    }

    /// Camera-space normals. Pixels on depth edges get a zero normal, which excludes them from fusion.
    func normals() -> [SIMD3<Float>] {
        let step = 2
        let maxJump: Float = 0.012
        var result = [SIMD3<Float>](repeating: .zero, count: width * height)
        guard width > 2 * step, height > 2 * step else { return result }
        result.withUnsafeMutableBufferPointer { out in
            depth.withUnsafeBufferPointer { d in
                for y in step..<(height - step) {
                    for x in step..<(width - step) {
                        let i = y * width + x
                        let c = d[i]
                        let l = d[i - step], r = d[i + step], u = d[i - step * width], b = d[i + step * width]
                        guard c > 0, l > 0, r > 0, u > 0, b > 0,
                              abs(l - c) < maxJump, abs(r - c) < maxJump,
                              abs(u - c) < maxJump, abs(b - c) < maxJump else { continue }
                        let dx = unproject(x: x + step, y: y, depth: r) - unproject(x: x - step, y: y, depth: l)
                        let dy = unproject(x: x, y: y - step, depth: u) - unproject(x: x, y: y + step, depth: b)
                        out[i] = simd_normalize(simd_cross(dx, dy))
                    }
                }
            }
        }
        return result
    }
}

extension simd_float4x4 {
    public func transform(_ p: SIMD3<Float>) -> SIMD3<Float> {
        let r = self * SIMD4(p, 1)
        return SIMD3(r.x, r.y, r.z)
    }

    public func rotate(_ v: SIMD3<Float>) -> SIMD3<Float> {
        let r = self * SIMD4(v, 0)
        return SIMD3(r.x, r.y, r.z)
    }

    public init(rotation: simd_quatf, translation: SIMD3<Float>) {
        self.init(rotation)
        columns.3 = SIMD4(translation, 1)
    }
}

extension DepthFrame {
    /// Raw values for a later check on the Mac.
    public func encoded() -> Data {
        var data = Data()
        withUnsafeBytes(of: SIMD2<Int32>(Int32(width), Int32(height))) { data.append(contentsOf: $0) }
        withUnsafeBytes(of: (focal, center)) { data.append(contentsOf: $0) }
        withUnsafeBytes(of: (cameraToFace, trackedPose)) { data.append(contentsOf: $0) }
        depth.withUnsafeBytes { data.append(contentsOf: $0) }
        data.append(contentsOf: color)
        return data
    }

    public init?(encoded: Data) {
        let header = 8 + 16 + 128
        guard encoded.count > header else { return nil }
        let bytes = [UInt8](encoded)
        func read<T>(_ type: T.Type, at offset: Int) -> T { bytes.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: T.self) } }
        let size = read(SIMD2<Int32>.self, at: 0), w = Int(size.x), h = Int(size.y)
        guard w > 0, h > 0, w < 5000, h < 5000, bytes.count == header + w * h * 7 else { return nil }
        let lens = read((SIMD2<Float>, SIMD2<Float>).self, at: 8), poses = read((simd_float4x4, simd_float4x4).self, at: 24)
        var depth = [Float](repeating: 0, count: w * h)
        depth.withUnsafeMutableBytes { $0.copyBytes(from: bytes[header..<(header + w * h * 4)]) }
        self.init(width: w, height: h, depth: depth, color: Array(bytes[(header + w * h * 4)...]), focal: lens.0, center: lens.1,
                  cameraToFace: poses.0, trackedPose: poses.1)
    }
}
