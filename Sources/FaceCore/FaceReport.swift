import CoreGraphics
import Foundation
import simd

public struct FaceReport: Codable, Sendable {
    /// Stored reports with another version are measured again.
    public static let version = 4

    public let outline: FaceOutline
    /// Metres, or degrees for angles. A measurement is absent when its points were not found.
    public let values: [MeasurementKind: Float]
    /// Eye corners, mouth corners and nose sides in the front photo, as a share of its width and height. Empty without a photo.
    public let photoPoints: [SIMD2<Float>]
    public let photoIndex: Int?
    /// Set when eyes, nose width and mouth could not be found. The other values are still valid.
    public let landmarkProblem: String?
    /// False when the detector itself failed. The same scan can give a full report later.
    public let isFinal: Bool

    public init(outline: FaceOutline, values: [MeasurementKind: Float], photoPoints: [SIMD2<Float>] = [], photoIndex: Int? = nil, landmarkProblem: String? = nil, isFinal: Bool = true) {
        self.outline = outline
        self.values = values
        self.photoPoints = photoPoints
        self.photoIndex = photoIndex
        self.landmarkProblem = landmarkProblem
        self.isFinal = isFinal
    }
}

/// The photo that looks most directly at the face.
public struct FrontPhoto: Sendable {
    let image: CGImage
    let camera: PhotoCamera
    let index: Int

    public init(image: CGImage, camera: PhotoCamera, index: Int) {
        self.image = image
        self.camera = camera
        self.index = index
    }

    private static func facing(_ camera: PhotoCamera) -> Float { camera.view(of: SIMD3(0, 0.02, 0), normal: SIMD3(0, 0, 1))?.facing ?? -1 }

    public static func index(in cameras: [PhotoCamera]) -> Int? { cameras.indices.max { facing(cameras[$0]) < facing(cameras[$1]) } }

    /// Up to four more photos from less than 35° to the side, the most direct one first.
    public static func others(in cameras: [PhotoCamera]) -> [Int] {
        let front = index(in: cameras)
        return cameras.indices.filter { $0 != front && facing(cameras[$0]) > 0.82 }.sorted { facing(cameras[$0]) > facing(cameras[$1]) }.prefix(4).map { $0 }
    }
}

extension FaceMesh {
    /// Measures the outline and widths on the surface, and finds eyes, nose and mouth in the sharp photo.
    /// The colours of the surface alone are not sharp enough for these points: they were up to 7° and 2 mm off.
    ///
    /// `others` make the mouth and the inner eye corners steadier: in 11 scans of one face, the difference between scans fell from
    /// 1.7 to 0.8 mm for the mouth and from 0.7 to 0.4 mm between the eyes. The other sizes did not improve, so they use the front photo only.
    public func report(photo: FrontPhoto? = nil, others: [() throws -> FrontPhoto] = []) -> FaceReport? {
        guard let outline = FaceOutline(mesh: self) else { return nil }
        var values = outline.values
        values[.faceWidth] = outline.width(of: self, at: outline.noseBase + SIMD2(0.012, 0))
        values[.jawWidth] = outline.width(of: self, at: (outline.upperLip + outline.lowerLip) / 2)
        values[.chinShift] = chinShift(outline)
        for (kind, value) in balance() { values[kind] = value }

        do {
            guard let photo else {
                return FaceReport(outline: outline, values: values, landmarkProblem: "This scan has no photos. Eyes, nose width and mouth width need a photo.")
            }
            guard let (points, pixels) = try facePoints(photo) else {
                return FaceReport(outline: outline, values: values, landmarkProblem: "Eyes and mouth were not found in the front photo.")
            }
            func tilt(_ inner: SIMD3<Float>, _ outer: SIMD3<Float>) -> Float { atan2(outer.y - inner.y, abs(outer.x - inner.x)) * 180 / .pi }
            values[.rightEyeWidth] = simd_distance(points[0], points[1])
            values[.leftEyeWidth] = simd_distance(points[2], points[3])
            values[.rightEyeTilt] = tilt(points[1], points[0])
            values[.leftEyeTilt] = tilt(points[2], points[3])
            values[.outerEyeDistance] = simd_distance(points[0], points[3])
            values[.noseWidth] = simd_distance(points[6], points[7])
            var all = [points]
            for other in others { if let more = try facePoints(other()) { all.append(more.surface) } }
            func middle(_ k: Int) -> SIMD3<Float> { SIMD3(all.map { $0[k].x }.median, all.map { $0[k].y }.median, all.map { $0[k].z }.median) }
            values[.eyeDistance] = simd_distance(middle(1), middle(2))
            values[.mouthWidth] = simd_distance(middle(4), middle(5))
            return FaceReport(outline: outline, values: values, photoPoints: pixels, photoIndex: photo.index)
        } catch {
            return FaceReport(outline: outline, values: values, landmarkProblem: "Eyes and mouth could not be detected: \(error.localizedDescription)", isFinal: false)
        }
    }

    /// The eight points on the surface, ordered from the person's right to left inside each pair, and the same points in the photo.
    private func facePoints(_ photo: FrontPhoto) throws -> (surface: [SIMD3<Float>], pixels: [SIMD2<Float>])? {
        guard let found = try FacePoints.find(in: photo.image) else { return nil }
        let lookup = SurfaceLookup(mesh: self, camera: photo.camera)
        let surface = found.pixels.compactMap { lookup.point(at: $0, maximumPixels: Float(photo.image.width) * 0.01) }
        let pixels = found.pixels.map { $0 / SIMD2(Float(photo.image.width), Float(photo.image.height)) }
        guard surface.count == 8 else { return nil }
        // Some photos are mirrored. The surface knows which side is left.
        guard surface[0].x > surface[3].x else { return (surface, pixels) }
        let order = [3, 2, 1, 0, 5, 4, 7, 6]
        return (order.map { surface[$0] }, order.map { pixels[$0] })
    }

    /// Average distance between the left side and the mirrored right side in three areas.
    private func balance() -> [MeasurementKind: Float] {
        guard let profile = FaceProfile(mesh: self) else { return [:] }
        let difference = asymmetry()
        var sums: [MeasurementKind: (sum: Float, count: Float, all: Float)] = [:]
        for i in positions.indices where normals[i].z > 0.1 {
            let kind: MeasurementKind
            switch profile.region(of: positions[i]) {
            case .leftUnderEye: kind = .underEyeBalance
            case .leftCheek: kind = .cheekBalance
            case .leftJaw: kind = .jawBalance
            default: continue
            }
            var entry = sums[kind] ?? (0, 0, 0)
            entry.all += 1
            if !difference.values[i].isNaN {
                entry.sum += difference.values[i]
                entry.count += 1
            }
            sums[kind] = entry
        }
        return sums.compactMapValues { $0.count > max(50, $0.all * 0.7) ? $0.sum / $0.count : nil }
    }

    /// Mirrors the face on the middle plane of the upper face, then slides the mirrored chin sideways until it fits.
    /// The chin is half of that distance away from the middle.
    /// Only the front of the chin counts, because the sides next to it hide a shift of the chin alone.
    private func chinShift(_ outline: FaceOutline) -> Float? {
        let upper = outline.noseTip.x - 0.012
        let flipped = mirrored()
        let moved = flipped.transformed(by: alignment(of: flipped, above: upper))
        let chin = positions.indices.filter {
            let p = positions[$0]
            return abs(p.y - outline.chin.x - 0.005) < 0.014 && abs(p.x) < 0.016 && normals[$0].z > 0.1
        }
        guard chin.count > 100 else { return nil }
        let grid = VertexGrid(points: moved.positions, cell: 0.008)
        var slide: Float = 0
        for _ in 0..<25 {
            var top: Float = 0, bottom: Float = 0
            for i in chin {
                let p = positions[i] - SIMD3(slide, 0, 0)
                guard let j = grid.nearest(p, where: { simd_dot(moved.normals[$0], normals[i]) > 0.6 }) else { continue }
                let n = moved.normals[j]
                let r = simd_dot(p - moved.positions[j], n)
                let w = huberWeight(r, 0.001)
                top += w * n.x * r
                bottom += w * n.x * n.x
            }
            guard bottom > 1 else { return nil }
            slide += top / bottom
            if abs(top / bottom) < 0.00001 { break }
        }
        return slide / 2
    }
}
