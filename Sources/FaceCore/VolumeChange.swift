import Foundation
import simd

public enum FaceRegion: String, CaseIterable, Sendable, Identifiable {
    case forehead = "Forehead"
    case leftUnderEye = "Under left eye", rightUnderEye = "Under right eye"
    case leftCheek = "Left cheek", rightCheek = "Right cheek"
    case nose = "Nose", lips = "Lips", chin = "Chin"
    case leftJaw = "Left jaw", rightJaw = "Right jaw"
    public var id: Self { self }

    /// How much this area differs between scans of the same face on the same day, in metres.
    /// The jaw and lips are never held in exactly the same place twice.
    var repeatability: Float {
        switch self {
        case .chin: 0.0016
        case .leftJaw, .rightJaw: 0.0018
        case .lips: 0.0007
        default: 0.00015
        }
    }
}

public struct RegionChange: Sendable, Identifiable {
    public let region: FaceRegion
    /// Cubic centimetres. Positive means more volume than in the other scan.
    public let volume: Float
    /// Smallest change that is larger than the usual difference between two scans of the same face.
    public let threshold: Float
    public var id: FaceRegion { region }
    public var isReal: Bool { abs(volume) > threshold }
}

extension FaceProfile {
    func region(of p: SIMD3<Float>) -> FaceRegion? {
        let eye = noseBridge.y - 0.008, mouth = noseTip.y - 0.035
        let left = p.x > 0, side = abs(p.x)
        guard p.z > -0.02 else { return nil }
        if p.y > eye + 0.018 { return .forehead }
        if side < 0.018, p.y > noseTip.y - 0.014, p.y <= eye { return .nose }
        if p.y > eye - 0.022, p.y < eye - 0.006, side < 0.046 { return left ? .leftUnderEye : .rightUnderEye }
        if side < 0.028, abs(p.y - mouth) < 0.013 { return .lips }
        if p.y > mouth, p.y <= eye - 0.006 { return left ? .leftCheek : .rightCheek }
        if p.y <= mouth { return side < 0.028 ? .chin : left ? .leftJaw : .rightJaw }
        return nil
    }
}

extension FaceMesh {
    /// Volume between this surface and an earlier one, for each face region.
    public func volumeChange(_ difference: SurfaceDifference) -> [RegionChange] {
        guard let profile = FaceProfile(mesh: self), difference.values.count == positions.count else { return [] }
        var volume: [FaceRegion: Float] = [:], measured: [FaceRegion: Float] = [:], total: [FaceRegion: Float] = [:]
        for t in stride(from: 0, to: triangles.count, by: 3) {
            let ids = [Int(triangles[t]), Int(triangles[t + 1]), Int(triangles[t + 2])]
            let p = ids.map { positions[$0] }
            guard let region = profile.region(of: (p[0] + p[1] + p[2]) / 3) else { continue }
            let area = simd_length(simd_cross(p[1] - p[0], p[2] - p[0])) / 2
            total[region, default: 0] += area
            let height = ids.reduce(Float(0)) { $0 + difference.values[$1] } / 3
            guard !height.isNaN else { continue }
            volume[region, default: 0] += area * height
            measured[region, default: 0] += area
        }
        return FaceRegion.allCases.compactMap { region in
            guard let area = measured[region], let all = total[region], area > all * 0.7 else { return nil }
            return RegionChange(region: region, volume: volume[region, default: 0] * 1e6, threshold: area * region.repeatability * 1e6)
        }
    }
}
