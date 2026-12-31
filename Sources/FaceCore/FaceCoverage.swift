import Foundation
import simd

public enum FaceArea: String, CaseIterable, Sendable {
    case front = "front of the face"
    case leftCheek = "left cheek", rightCheek = "right cheek"
    case leftJaw = "left jaw", rightJaw = "right jaw"
    case underChin = "under the chin"

    /// Azimuth and elevation ranges in degrees, seen from the middle of the head. Positive azimuth is the person's left.
    var directions: (azimuth: ClosedRange<Int>, elevation: ClosedRange<Int>) {
        switch self {
        case .front: (-45...45, -40...35)
        case .leftCheek: (45...80, -15...20)
        case .rightCheek: (-80 ... -45, -15...20)
        case .leftJaw: (40...78, -36 ... -15)
        case .rightJaw: (-78 ... -40, -36 ... -15)
        case .underChin: (-32...32, -58 ... -46)
        }
    }

    fileprivate var cells: [DirectionCell] {
        stride(from: directions.azimuth.lowerBound, through: directions.azimuth.upperBound, by: DirectionCell.degrees).flatMap { a in
            stride(from: directions.elevation.lowerBound, through: directions.elevation.upperBound, by: DirectionCell.degrees).map { e in
                DirectionCell(azimuth: Float(a), elevation: Float(e))
            }
        }
    }
}

/// A small group of directions, seen from the middle of the head.
public struct DirectionCell: Hashable, Sendable {
    static let degrees = 4
    private let azimuth: Int
    private let elevation: Int

    init(azimuth: Float, elevation: Float) {
        self.azimuth = Int((azimuth / Float(Self.degrees)).rounded())
        self.elevation = Int((elevation / Float(Self.degrees)).rounded())
    }

    init(_ p: SIMD3<Float>) {
        let d = p - SIMD3(0, -0.02, -0.03)
        self.init(azimuth: atan2(d.x, d.z) * 180 / .pi, elevation: atan2(d.y, simd_length(SIMD2(d.x, d.z))) * 180 / .pi)
    }
}

/// Collects during a scan which parts of the face the sensor has measured well enough.
public struct LiveCoverage: Sendable {
    /// The final model needs less, but it loses some skin where the chin moved between images.
    /// In a real scan, this reserve separated complete from incomplete models at every stage.
    private static let neededWeight = Reconstructor().minimumWeight + 1
    public static let neededShare: Float = 0.8
    private var weights: [DirectionCell: Float] = [:]

    public init() {}

    public mutating func add(_ cells: [DirectionCell: Float]) { weights.merge(cells, uniquingKeysWith: +) }

    /// Measured share of an area, from 0 to 1.
    public func share(_ area: FaceArea) -> Float {
        let cells = area.cells
        return Float(cells.count { weights[$0, default: 0] >= Self.neededWeight }) / Float(cells.count)
    }

    public func isMeasured(_ area: FaceArea) -> Bool { share(area) >= Self.neededShare }

    public mutating func clear(_ area: FaceArea) { for cell in area.cells { weights[cell] = nil } }
}

extension DepthFrame {
    /// The directions that this frame measures. A surface seen from the side counts less, as in the final model.
    public func measuredDirections() -> [DirectionCell: Float] {
        let normals = normals()
        var best: [DirectionCell: Float] = [:]
        for y in stride(from: 0, to: height, by: 2) {
            for x in stride(from: 0, to: width, by: 2) {
                let i = y * width + x
                guard depth[i] > 0, normals[i] != .zero else { continue }
                let p = unproject(x: x, y: y, depth: depth[i])
                let facing = -simd_dot(normals[i], simd_normalize(p))
                let q = cameraToFace.transform(p)
                // The same limits as the final model: visible enough, and not the neck, a shoulder or the wall.
                guard facing > 0.3, q.y > -0.12, q.z > -0.06, simd_length(q) < 0.16 else { continue }
                best[DirectionCell(q), default: 0] = max(best[DirectionCell(q), default: 0], facing * facing)
            }
        }
        return best
    }
}

extension FaceMesh {
    /// Measured share of each area, from 0 to 1.
    public func coverage() -> [FaceArea: Float] {
        let filled = Set(positions.map(DirectionCell.init))
        return Dictionary(uniqueKeysWithValues: FaceArea.allCases.map { area in
            let cells = area.cells
            return (area, Float(cells.count(where: filled.contains)) / Float(cells.count))
        })
    }

    /// Measured share of the top of the head, seen from above, from 0 to 1.
    public func topShare() -> Float { share(x: -5...5, -12...0) { $0.y > 0.07 ? $0.z : nil } }

    /// Measured share of the back of the head, seen from behind, from 0 to 1.
    public func backShare() -> Float { share(x: -5...5, 0...9) { $0.z < -0.07 ? $0.y : nil } }

    /// Share of squares of one centimetre that contain a point. `place` gives the second coordinate, or nil for a point that does not count.
    private func share(x columns: ClosedRange<Int>, _ rows: ClosedRange<Int>, place: (SIMD3<Float>) -> Float?) -> Float {
        let filled = Set(positions.compactMap { p in place(p).map { SIMD2(Int((p.x * 100).rounded()), Int(($0 * 100).rounded())) } })
        let wanted = columns.flatMap { x in rows.map { SIMD2(x, $0) } }
        return Float(wanted.count(where: filled.contains)) / Float(wanted.count)
    }

    public func missingAreas() -> [FaceArea] {
        let measured = coverage()
        return FaceArea.allCases.filter { measured[$0, default: 0] < 0.8 }
    }
}
