import Foundation
import simd

/// Lens numbers in pixels of one image size.
public struct Lens: Sendable {
    public let focal: SIMD2<Float>
    public let center: SIMD2<Float>
    public let size: SIMD2<Float>

    /// Nil when a value cannot belong to a real camera. ARKit can deliver such values with a 12-megapixel photo.
    public init?(focal: SIMD2<Float>, center: SIMD2<Float>, size: SIMD2<Float>) {
        let isFinite = [focal, center, size].allSatisfy { $0.x.isFinite && $0.y.isFinite }
        guard isFinite, size.min() > 1, focal.min() > size.max() * 0.2, focal.max() < size.max() * 10,
              center.min() > 0, center.x < size.x, center.y < size.y else { return nil }
        self.focal = focal
        self.center = center
        self.size = size
    }

    /// The same lens for another pixel count with the same field of view.
    public func scaled(to newSize: SIMD2<Float>) -> Lens? {
        let scale = newSize / size
        return Lens(focal: focal * scale, center: (center + 0.5) * scale - 0.5, size: newSize)
    }

    /// The same lens for an image with another shape, cut evenly from this one. iOS gives lens numbers for a slightly higher image.
    public func cut(toShapeOf other: SIMD2<Float>) -> Lens? {
        let scale = max(other.x / size.x, other.y / size.y)
        let kept = other / scale
        return Lens(focal: focal, center: center - (size - kept) / 2, size: kept)
    }

    /// The lens axis of a real camera is near the middle of the image. iOS sometimes reports a place far from it for a photo.
    public func withPlausibleCenter() -> Lens? {
        let middle = (size - 1) / 2
        let isPlausible = simd_reduce_max(abs(center - middle) / size.max()) < 0.03
        return isPlausible ? self : Lens(focal: focal, center: middle, size: size)
    }

    /// The pixel area around the points, with even borders. Nil when the points are not in view.
    public func area(around points: [SIMD3<Float>], cameraToFace: simd_float4x4, margin: Float) -> (x: Range<Int>, y: Range<Int>)? {
        let faceToCamera = cameraToFace.inverse
        var low = SIMD2<Float>(repeating: .infinity), high = SIMD2<Float>(repeating: -.infinity)
        var nearest: Float = .infinity
        for point in points {
            let p = faceToCamera.transform(point)
            guard p.z < -0.05 else { continue }
            let uv = SIMD2(center.x - focal.x * p.x / p.z, center.y + focal.y * p.y / p.z)
            low = simd_min(low, uv)
            high = simd_max(high, uv)
            nearest = min(nearest, -p.z)
        }
        guard nearest.isFinite else { return nil }
        let border = margin * focal.x / nearest
        let first = simd_clamp(low - border, .zero, size), last = simd_clamp(high + border, .zero, size)
        guard first.x.isFinite, first.y.isFinite, last.x.isFinite, last.y.isFinite else { return nil }
        let x0 = Int(first.x) & ~1, y0 = Int(first.y) & ~1, x1 = Int(last.x), y1 = Int(last.y)
        return x1 > x0 && y1 > y0 ? (x0..<x1, y0..<y1) : nil
    }
}

/// The camera of a stored photo, without its pixels.
public struct PhotoCamera: Codable, Sendable {
    public let width: Int
    public let height: Int
    let focal: SIMD2<Float>
    let center: SIMD2<Float>
    let axes: [SIMD4<Float>]

    init(width: Int, height: Int, focal: SIMD2<Float>, center: SIMD2<Float>, axes: [SIMD4<Float>]) {
        self.width = width
        self.height = height
        self.focal = focal
        self.center = center
        self.axes = axes
    }

    public init(_ photo: FacePhoto) {
        width = photo.width
        height = photo.height
        focal = photo.focal
        center = photo.center
        let m = photo.cameraToFace
        axes = [m.columns.0, m.columns.1, m.columns.2, m.columns.3]
    }

    /// Where a surface point appears, how directly the camera sees it, and the photo pixels per millimetre there.
    public func view(of point: SIMD3<Float>, normal: SIMD3<Float>) -> (pixel: SIMD2<Float>, facing: Float, pixelsPerMillimetre: Float)? {
        guard axes.count == 4 else { return nil }
        let pose = simd_float4x4(axes[0], axes[1], axes[2], axes[3])
        let p = pose.inverse.transform(point)
        guard p.z < -0.01 else { return nil }
        let pixel = SIMD2(center.x - focal.x * p.x / p.z, center.y + focal.y * p.y / p.z)
        guard pixel.x > 0, pixel.y > 0, pixel.x < Float(width), pixel.y < Float(height) else { return nil }
        let eye = SIMD3(axes[3].x, axes[3].y, axes[3].z)
        return (pixel, simd_dot(normal, simd_normalize(eye - point)), focal.x / -p.z / 1000)
    }
}

/// A color photo with a known camera, in the same convention as `DepthFrame`.
public struct FacePhoto: Sendable {
    public private(set) var width: Int
    public private(set) var height: Int
    /// Three bytes (RGB) per pixel.
    public private(set) var pixels: [UInt8]
    public private(set) var focal: SIMD2<Float>
    public private(set) var center: SIMD2<Float>
    public var cameraToFace: simd_float4x4

    public init(width: Int, height: Int, pixels: [UInt8], focal: SIMD2<Float>, center: SIMD2<Float>, cameraToFace: simd_float4x4) {
        precondition(pixels.count == width * height * 3)
        self.width = width
        self.height = height
        self.pixels = pixels
        self.focal = focal
        self.center = center
        self.cameraToFace = cameraToFace
    }

    public func project(_ facePoint: SIMD3<Float>) -> SIMD2<Float>? {
        projectCamera(cameraToFace.inverse.transform(facePoint))
    }

    func projectCamera(_ p: SIMD3<Float>) -> SIMD2<Float>? {
        guard p.z < -0.01 else { return nil }
        return SIMD2(center.x - focal.x * p.x / p.z, center.y + focal.y * p.y / p.z)
    }

    /// Distance from the camera to the middle of the face.
    var distance: Float { simd_length(SIMD3(cameraToFace.columns.3.x, cameraToFace.columns.3.y, cameraToFace.columns.3.z)) }

    /// Millimetres of skin that one pixel covers when the camera looks straight at it.
    public var millimetresPerPixel: Float { distance / focal.x * 1000 }

    /// Turns the image in steps of 90 degrees until the forehead is at the top, and turns the camera with it.
    public func upright() -> FacePhoto {
        var result = self
        for _ in 0..<4 {
            let up = result.cameraToFace.inverse.rotate(SIMD3(0, 1, 0))
            if up.y >= abs(up.x) { return result }
            result = result.turnedLeft()
        }
        return result
    }

    private func turnedLeft() -> FacePhoto {
        let w = width, h = height
        var out = [UInt8](repeating: 0, count: pixels.count)
        pixels.withUnsafeBufferPointer { source in
            out.withUnsafeMutableBufferPointer { target in
                for y in 0..<w {
                    for x in 0..<h {
                        let from = (x * w + (w - 1 - y)) * 3, to = (y * h + x) * 3
                        target[to] = source[from]
                        target[to + 1] = source[from + 1]
                        target[to + 2] = source[from + 2]
                    }
                }
            }
        }
        let oldFromNew = simd_float4x4(SIMD4(0, -1, 0, 0), SIMD4(1, 0, 0, 0), SIMD4(0, 0, 1, 0), SIMD4(0, 0, 0, 1))
        return FacePhoto(width: h, height: w, pixels: out, focal: SIMD2(focal.y, focal.x),
                         center: SIMD2(center.y, Float(w - 1) - center.x), cameraToFace: cameraToFace * oldFromNew)
    }

    /// Cuts the image to the area around the given face points.
    public func cropped(to points: [SIMD3<Float>], margin: Float = 0.03) -> FacePhoto {
        let faceToCamera = cameraToFace.inverse
        let places = points.compactMap { projectCamera(faceToCamera.transform($0)) }
        guard let first = places.first else { return self }
        var low = first, high = first
        for p in places { low = simd_min(low, p); high = simd_max(high, p) }
        let extra = margin * focal.x / max(distance, 0.1)
        let x0 = max(0, Int(low.x - extra)), y0 = max(0, Int(low.y - extra))
        let x1 = min(width, Int(high.x + extra) + 1), y1 = min(height, Int(high.y + extra) + 1)
        guard x1 - x0 > 32, y1 - y0 > 32 else { return self }
        var out: [UInt8] = []
        out.reserveCapacity((x1 - x0) * (y1 - y0) * 3)
        for y in y0..<y1 { out += pixels[((y * width + x0) * 3)..<((y * width + x1) * 3)] }
        return FacePhoto(width: x1 - x0, height: y1 - y0, pixels: out, focal: focal,
                         center: center - SIMD2(Float(x0), Float(y0)), cameraToFace: cameraToFace)
    }

    /// Averages blocks of pixels. `channel` turns one RGB pixel (0...255) into a value.
    func reduced(by factor: Int, _ channel: (SIMD3<Float>) -> Float) -> FloatImage {
        let w = width / factor, h = height / factor
        var out = [Float](repeating: 0, count: w * h)
        let share = 1 / Float(factor * factor)
        pixels.withUnsafeBufferPointer { p in
            for y in 0..<h {
                for x in 0..<w {
                    var sum = SIMD3<Float>.zero
                    for dy in 0..<factor {
                        var i = ((y * factor + dy) * width + x * factor) * 3
                        for _ in 0..<factor {
                            sum += SIMD3(Float(p[i]), Float(p[i + 1]), Float(p[i + 2]))
                            i += 3
                        }
                    }
                    out[y * w + x] = channel(sum * share)
                }
            }
        }
        return FloatImage(width: w, height: h, data: out)
    }

    /// Position in an image that was made with `reduced(by:)`.
    static func reducedPlace(_ p: SIMD2<Float>, _ factor: Int) -> SIMD2<Float> {
        (p + 0.5) / Float(factor) - 0.5
    }

    /// How much fine detail the middle of the photo has. A blurred photo has a low value.
    public var sharpness: Float {
        let gray = reduced(by: 2) { simd_dot($0, SIMD3(0.299, 0.587, 0.114)) }
        let w = gray.width, h = gray.height
        var sum: Float = 0, count: Float = 0
        for y in stride(from: h / 4, to: h * 3 / 4, by: 2) {
            for x in stride(from: w / 4, to: w * 3 / 4, by: 2) where x > 0 && y > 0 && x < w - 1 && y < h - 1 {
                let i = y * w + x
                let l = 4 * gray.data[i] - gray.data[i - 1] - gray.data[i + 1] - gray.data[i - w] - gray.data[i + w]
                sum += l * l
                count += 1
            }
        }
        return count > 0 ? sum / count : 0
    }

    /// 1 where the photo shows the face at a usable angle, 0 elsewhere.
    func faceMask(_ mesh: FaceMesh, factor: Int) -> FloatImage {
        let eye = SIMD3(cameraToFace.columns.3.x, cameraToFace.columns.3.y, cameraToFace.columns.3.z)
        let w = width / factor, h = height / factor
        let nearest = depthMap(mesh, factor: factor, width: w, height: h) { a, b, c in
            let n = mesh.normals[a] + mesh.normals[b] + mesh.normals[c]
            return simd_dot(simd_normalize(n), simd_normalize(eye - mesh.positions[a])) > 0.3
        }
        return FloatImage(width: w, height: h, data: nearest.map { $0.isFinite ? 1 : 0 })
    }

    /// Distance to the nearest surface for each reduced pixel.
    private func depthMap(_ mesh: FaceMesh, factor: Int, width w: Int, height h: Int, where includes: (Int, Int, Int) -> Bool) -> [Float] {
        let points = reducedPoints(mesh, factor)
        var nearest = [Float](repeating: .infinity, count: w * h)
        for t in stride(from: 0, to: mesh.triangles.count, by: 3) {
            let ia = Int(mesh.triangles[t]), ib = Int(mesh.triangles[t + 1]), ic = Int(mesh.triangles[t + 2])
            guard includes(ia, ib, ic) else { continue }
            let a = points[ia], b = points[ib], c = points[ic]
            let x0 = max(0, Int(min(a.x, b.x, c.x))), x1 = min(w - 1, Int(max(a.x, b.x, c.x)) + 1)
            let y0 = max(0, Int(min(a.y, b.y, c.y))), y1 = min(h - 1, Int(max(a.y, b.y, c.y)) + 1)
            guard x0 <= x1, y0 <= y1 else { continue }
            let area = (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)
            guard abs(area) > 1e-9 else { continue }
            for y in y0...y1 {
                for x in x0...x1 {
                    let px = Float(x) - a.x, py = Float(y) - a.y
                    let u = (px * (c.y - a.y) - py * (c.x - a.x)) / area
                    let v = ((b.x - a.x) * py - (b.y - a.y) * px) / area
                    guard u >= -0.01, v >= -0.01, u + v <= 1.01 else { continue }
                    let d = a.z + (b.z - a.z) * u + (c.z - a.z) * v
                    if d < nearest[y * w + x] { nearest[y * w + x] = d }
                }
            }
        }
        return nearest
    }

    /// Reduced pixel position and distance of each vertex. Points behind the camera land far outside.
    private func reducedPoints(_ mesh: FaceMesh, _ factor: Int) -> [SIMD3<Float>] {
        let faceToCamera = cameraToFace.inverse
        return mesh.positions.map { p in
            let c = faceToCamera.transform(p)
            guard let uv = projectCamera(c) else { return SIMD3(-1e6, -1e6, 1e6) }
            let q = Self.reducedPlace(uv, factor)
            return SIMD3(q.x, q.y, -c.z)
        }
    }

    /// Which vertices this photo sees, and how directly: 0 is hidden, 1 is straight on.
    /// `awayFromOutlines` refuses places near an outline. Hair has no exact outline, so the photo may show the room there.
    func visibility(of mesh: FaceMesh, awayFromOutlines: Bool = false) -> [Float] {
        let factor = max(1, Int((0.9 / millimetresPerPixel).rounded()))
        let w = width / factor, h = height / factor
        let points = reducedPoints(mesh, factor)
        let nearest = depthMap(mesh, factor: factor, width: w, height: h) { _, _, _ in true }
        let eye = SIMD3(cameraToFace.columns.3.x, cameraToFace.columns.3.y, cameraToFace.columns.3.z)
        return mesh.positions.indices.map { i in
            let p = points[i]
            let x = Int(p.x.rounded()), y = Int(p.y.rounded())
            guard x >= 1, y >= 1, x < w - 2, y < h - 2 else { return 0 }
            let facing = simd_dot(mesh.normals[i], simd_normalize(eye - mesh.positions[i]))
            guard facing > 0.2, p.z < nearest[y * w + x] + 0.003 + 0.002 / facing else { return 0 }
            if awayFromOutlines {
                let r = max(2, Int(5 / (millimetresPerPixel * Float(factor))))
                for (dx, dy) in [(-r, 0), (r, 0), (0, -r), (0, r), (-r, -r), (r, r), (-r, r), (r, -r)] {
                    let u = x + dx, v = y + dy
                    guard u >= 0, v >= 0, u < w, v < h, nearest[v * w + u] < p.z + 0.02 else { return 0 }
                }
            }
            return facing
        }
    }
}
