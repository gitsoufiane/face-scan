import CoreGraphics
import Foundation
import simd
import Vision

/// Eye, nose and mouth points in one picture, in pixels from the upper left corner.
struct FacePoints: Sendable {
    /// Outer and inner corner of the eye at the left of the picture, inner and outer corner of the other eye,
    /// mouth corners, sides of the nose. Each pair goes from left to right.
    let pixels: [SIMD2<Float>]

    /// One detection moves by about a millimetre when the picture changes slightly.
    /// The middle value of many turned, mirrored and resized copies is much steadier.
    static func find(in image: CGImage) throws -> FacePoints? {
        let scale = min(1, 1600 / CGFloat(max(image.width, image.height)))
        let size = CGSize(width: (CGFloat(image.width) * scale).rounded(), height: (CGFloat(image.height) * scale).rounded())
        var found: [[SIMD2<Float>]] = []
        for isMirrored in [false, true] {
            for degrees in [-8.0, -4, 0, 4, 8] {
                for zoom in [0.8, 1.0] {
                    guard let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { continue }
                    let change = CGAffineTransform(translationX: size.width / 2, y: size.height / 2)
                        .rotated(by: degrees * .pi / 180)
                        .scaledBy(x: isMirrored ? -zoom : zoom, y: zoom)
                        .translatedBy(x: -size.width / 2, y: -size.height / 2)
                    context.interpolationQuality = .high
                    context.concatenate(change)
                    context.draw(image, in: CGRect(origin: .zero, size: size))
                    guard let copy = context.makeImage() else { continue }
                    let request = VNDetectFaceLandmarksRequest()
                    request.constellation = .constellation76Points
                    try VNImageRequestHandler(cgImage: copy, orientation: .up).perform([request])
                    guard let face = request.results?.max(by: { $0.boundingBox.width < $1.boundingBox.width })?.landmarks else { continue }
                    let back = change.inverted()
                    func rawPoints(_ region: VNFaceLandmarkRegion2D?) -> [SIMD2<Float>] {
                        (region?.pointsInImage(imageSize: size) ?? []).map {
                            let point = $0.applying(back)
                            return SIMD2(Float(point.x / scale), Float(CGFloat(image.height) - point.y / scale))
                        }
                    }
                    func points(_ region: VNFaceLandmarkRegion2D?) -> [SIMD2<Float>] {
                        rawPoints(region).sorted { $0.x < $1.x }
                    }
                    let eyes = [points(face.leftEye), points(face.rightEye)].filter { $0.count > 2 }.sorted { $0[0].x < $1[0].x }
                    let mouth = points(face.outerLips)
                    guard eyes.count == 2, mouth.count > 4, let nose = Self.nostrilCorners(from: rawPoints(face.nose)) else { continue }
                    found.append([eyes[0].first!, eyes[0].last!, eyes[1].first!, eyes[1].last!, mouth.first!, mouth.last!, nose.left, nose.right])
                }
            }
        }
        guard found.count >= 5 else { return nil }
        return FacePoints(pixels: (0..<8).map { k in SIMD2(found.map { $0[k].x }.median, found.map { $0[k].y }.median) })
    }

    /// In Vision's 76-point nose outline, indices 1 and 7 lie high on the nose sidewalls,
    /// while indices 2 and 6 are the outer nostril corners. Picking by x alone can grab a sidewall.
    static func nostrilCorners(from nose: [SIMD2<Float>]) -> (left: SIMD2<Float>, right: SIMD2<Float>)? {
        guard nose.count > 2 else { return nil }
        let pair: [SIMD2<Float>]
        if nose.count == 8 {
            pair = [nose[2], nose[6]].sorted { $0.x < $1.x }
        } else {
            let sorted = nose.sorted { $0.x < $1.x }
            pair = [sorted.first!, sorted.last!]
        }
        return (pair[0], pair[1])
    }
}

/// Finds the surface point that a photo shows at a pixel.
struct SurfaceLookup {
    private var seen: [(pixel: SIMD2<Float>, point: SIMD3<Float>)] = []

    init(mesh: FaceMesh, camera: PhotoCamera) {
        for (p, n) in zip(mesh.positions, mesh.normals) where p.z > -0.05 {
            if let view = camera.view(of: p, normal: n), view.facing > 0.1 { seen.append((view.pixel, p)) }
        }
    }

    /// Average of the three nearest vertices; nil when the surface has a hole there.
    func point(at pixel: SIMD2<Float>, maximumPixels: Float) -> SIMD3<Float>? {
        var best: [(distance: Float, point: SIMD3<Float>)] = []
        for s in seen {
            let d = simd_distance(s.pixel, pixel)
            guard best.count < 3 || d < best[2].distance else { continue }
            best.append((d, s.point))
            best.sort { $0.distance < $1.distance }
            if best.count > 3 { best.removeLast() }
        }
        guard best.count == 3, best[0].distance < maximumPixels else { return nil }
        var sum = SIMD3<Float>.zero, weight: Float = 0
        for b in best {
            let w = 1 / (b.distance + 0.5)
            sum += b.point * w
            weight += w
        }
        return sum / weight
    }
}
