import Foundation
import simd

/// On iPhone 17, ARKit works with a mirrored video, so its face model has left and right exchanged. These functions exchange them back.
private enum Mirror {
    static let face = simd_float4x4(diagonal: SIMD4(-1, 1, 1, 1))
    /// The same images with the rows in the opposite order.
    static let rows = simd_float4x4(diagonal: SIMD4(1, -1, 1, 1))
    /// The same images with the columns in the opposite order.
    static let columns = simd_float4x4(diagonal: SIMD4(-1, 1, 1, 1))

    static func rows<T>(_ values: [T], _ row: Int) -> [T] {
        var out: [T] = []
        out.reserveCapacity(values.count)
        for start in stride(from: values.count - row, through: 0, by: -row) { out += values[start..<(start + row)] }
        return out
    }
}

extension DepthFrame {
    public func mirrored() -> DepthFrame {
        DepthFrame(width: width, height: height, depth: Mirror.rows(depth, width), color: Mirror.rows(color, width * 3), focal: focal,
                   center: SIMD2(center.x, Float(height - 1) - center.y), cameraToFace: Mirror.face * cameraToFace * Mirror.rows,
                   trackedPose: Mirror.face * trackedPose * Mirror.rows)
    }
}

extension FacePhoto {
    public func mirrored() -> FacePhoto {
        FacePhoto(width: width, height: height, pixels: Mirror.rows(pixels, width * 3), focal: focal,
                  center: SIMD2(center.x, Float(height - 1) - center.y), cameraToFace: Mirror.face * cameraToFace * Mirror.rows)
    }
}

extension PhotoCamera {
    /// For a stored photo whose columns are put in the opposite order.
    public func mirrored() -> PhotoCamera {
        guard axes.count == 4 else { return self }
        let m = Mirror.face * simd_float4x4(axes[0], axes[1], axes[2], axes[3]) * Mirror.columns
        return PhotoCamera(width: width, height: height, focal: focal, center: SIMD2(Float(width - 1) - center.x, center.y),
                           axes: [m.columns.0, m.columns.1, m.columns.2, m.columns.3])
    }
}

extension TextureLayout {
    /// Fits `FaceMesh.mirrored()`, which exchanges two corners of each triangle.
    public func mirrored() -> TextureLayout {
        var places = coordinates
        for t in stride(from: 0, to: places.count, by: 3) { places.swapAt(t + 1, t + 2) }
        return TextureLayout(size: size, coordinates: places)
    }
}
