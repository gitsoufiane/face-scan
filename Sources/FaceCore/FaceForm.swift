import Foundation
import simd

/// The four sizes that style guides use to name a face shape, as shares of the width at the cheeks.
public struct FaceForm: Sendable, Equatable {
    /// From the bottom of the chin to the hairline.
    public let length: Float
    public let forehead: Float
    public let jaw: Float
    public let chin: Float
    /// False when hair or its colour hides the hairline. The length is then an estimate from the lower two thirds of the face.
    public let foundHairline: Bool

    public init(length: Float, forehead: Float, jaw: Float, chin: Float, foundHairline: Bool = true) {
        self.length = length
        self.forehead = forehead
        self.jaw = jaw
        self.chin = chin
        self.foundHairline = foundHairline
    }

    /// Nothing farther back than this from the nose tip belongs to the face seen from the front.
    private static let back: Float = -0.08
    private static let foreheadHeight: Float = 0.025, chinHeight: Float = 0.015

    init?(_ mesh: FaceMesh, _ o: FaceOutline) {
        let up = SIMD2(o.forward.y, -o.forward.x), step: Float = 0.004, rows = 65
        var left = [[Float]](repeating: [], count: rows), right = left, light = left
        for (p, c) in zip(mesh.positions, mesh.colors) {
            let q = SIMD2(p.y, p.z), row = Int((simd_dot(q - o.chinBottom, up) / step).rounded(.down))
            guard row >= 0, row < rows, simd_dot(q - o.noseTip, o.forward) > Self.back else { continue }
            if p.x > 0.02 { left[row].append(p.x) } else if p.x < -0.02 { right[row].append(-p.x) }
            if abs(p.x) < 0.012 { light[row].append((c.x + c.y + c.z) / 3) }
        }
        func height(_ p: SIMD2<Float>) -> Float { simd_dot(p - o.chinBottom, up) }
        /// The few outermost points can be loose hair or noise.
        func side(_ v: [Float]) -> Float? { v.count > 20 ? v.sorted()[Int(Float(v.count - 1) * 0.98)] : nil }
        func width(_ h: Float) -> Float? {
            let row = Int((h / step).rounded(.down))
            guard row >= 0, row < rows, let l = side(left[row]), let r = side(right[row]) else { return nil }
            return l + r
        }
        let brow = height(o.brow), cheeks = stride(from: height(o.noseBase), through: height(o.noseBridge), by: step).compactMap(width)
        guard brow > 0.08, let cheek = cheeks.max(), let top = width(brow + Self.foreheadHeight), let low = width(height(o.lowerLip)), let end = width(Self.chinHeight) else { return nil }
        let hairline = Self.hairline(light, brow: brow, step: step)
        foundHairline = hairline != nil
        // Without a hairline: from brow to chin is about two thirds of a face.
        length = (hairline ?? brow * 1.5) / cheek
        forehead = top / cheek
        jaw = low / cheek
        chin = end / cheek
    }

    /// Going up from the brow, the first place where the middle of the forehead stays clearly darker than its skin.
    private static func hairline(_ light: [[Float]], brow: Float, step: Float) -> Float? {
        func row(_ h: Float) -> Int { Int((h / step).rounded(.down)) }
        let skinLow = max(0, row(brow + 0.015)), skinHigh = min(light.count - 1, row(brow + 0.035))
        guard skinLow <= skinHigh else { return nil }
        let skin = light[skinLow...skinHigh].flatMap { $0 }.median
        guard skin > 0.05 else { return nil }
        let searchLow = max(0, row(brow + 0.035)), searchHigh = min(row(brow + 0.095), light.count - 1)
        guard searchLow < searchHigh else { return nil }
        for r in searchLow..<searchHigh where (r...r + 1).allSatisfy({ light[$0].count > 5 && light[$0].median < 0.8 * skin }) {
            return Float(r) * step
        }
        return nil
    }

    // MARK: Name

    public struct Match: Sendable, Equatable {
        public let look: FaceLook
        public let next: FaceLook
        /// False when the face lies between two names.
        public let isClear: Bool
    }

    /// A typical face for each name. The guides give only words, so these numbers are a choice of this app.
    private static let typical: [(look: FaceLook, form: SIMD4<Float>)] = [
        (.round, [1.15, 0.90, 0.90, 0.72]), (.square, [1.22, 0.94, 0.95, 0.82]), (.oval, [1.42, 0.91, 0.87, 0.68]),
        (.heart, [1.38, 0.96, 0.80, 0.55]), (.long, [1.62, 0.92, 0.90, 0.72]), (.diamond, [1.40, 0.82, 0.80, 0.58]),
    ]
    /// How much of each size makes a visible difference.
    private static let scale: SIMD4<Float> = [0.12, 0.05, 0.05, 0.08]

    public var match: Match {
        let own = SIMD4(length, forehead, jaw, chin)
        let ranked = Self.typical.map { (look: $0.look, distance: simd_length((own - $0.form) / Self.scale)) }.sorted { $0.distance < $1.distance }
        return Match(look: ranked[0].look, next: ranked[1].look, isClear: ranked[1].distance - ranked[0].distance > 0.4)
    }
}
