import Foundation
import simd

/// Changes parts of a face model by a chosen number of millimetres, to see the effect on the whole shape.
/// It moves the surface smoothly around a place. It knows nothing about bone or tissue, so it cannot predict a treatment.
public struct FaceSculpt: Sendable {
    public enum Control: String, CaseIterable, Sendable, Identifiable {
        case chinForward = "Chin forward", chinSide = "Chin sideways", noseBridge = "Nose bridge", noseTip = "Nose tip"
        case noseWidth = "Nose width", cheeks = "Cheeks", jawWidth = "Jaw width"
        public var id: Self { self }

        /// Largest change in both directions, in metres.
        public var limit: Float {
            switch self {
            case .chinForward: 0.008
            case .chinSide, .cheeks: 0.005
            case .noseBridge: 0.004
            case .noseTip, .noseWidth: 0.006
            case .jawWidth: 0.010
            }
        }

        /// What the lowest and the highest value mean.
        public var ends: (low: String, high: String) {
            switch self {
            case .chinForward, .noseTip: ("Back", "Forward")
            case .chinSide: ("Your right", "Your left")
            case .noseBridge: ("Lower", "Higher")
            case .noseWidth, .jawWidth: ("Narrower", "Wider")
            case .cheeks: ("Thinner", "Fuller")
            }
        }
    }

    public struct Result: Sendable {
        public let mesh: FaceMesh
        /// Nil when the changed face has no clear outline any more.
        public let outline: FaceOutline?
    }

    public let original: FaceMesh
    public let outline: FaceOutline
    /// Movement of each vertex, in metres for each metre of change.
    private let fields: [Control: [SIMD3<Float>]]

    /// Nil when nose, lips and chin were not found.
    public init?(_ mesh: FaceMesh) {
        guard let outline = FaceOutline(mesh: mesh) else { return nil }
        original = mesh
        self.outline = outline
        fields = Dictionary(uniqueKeysWithValues: Control.allCases.map { ($0, Self.field($0, mesh, outline)) })
    }

    public func applying(_ changes: [Control: Float]) -> Result {
        let active = changes.filter { $0.value != 0 }
        guard !active.isEmpty else { return Result(mesh: original, outline: outline) }
        var offsets = [SIMD3<Float>](repeating: .zero, count: original.positions.count)
        for (control, amount) in active {
            guard let field = fields[control] else { continue }
            let amount = min(max(amount, -control.limit), control.limit)
            for i in offsets.indices { offsets[i] += field[i] * amount }
        }
        let mesh = original.moved(by: offsets)
        return Result(mesh: mesh, outline: FaceOutline(mesh: mesh))
    }

    private static func field(_ control: Control, _ mesh: FaceMesh, _ o: FaceOutline) -> [SIMD3<Float>] {
        let up = SIMD2(o.forward.y, -o.forward.x), forward = SIMD3(0, o.forward.x, o.forward.y)
        func bell(_ distance: Float, _ width: Float) -> Float { exp(-0.5 * (distance / width) * (distance / width)) }
        /// 0 at `a`, 1 at `b`.
        func step(_ v: Float, _ a: Float, _ b: Float) -> Float {
            let t = min(max((v - a) / (b - a), 0), 1)
            return t * t * (3 - 2 * t)
        }
        /// Height and depth of a point relative to a place on the outline.
        func place(_ p: SIMD3<Float>, _ corner: SIMD2<Float>) -> (height: Float, depth: Float) {
            let q = SIMD2(p.y, p.z) - corner
            return (simd_dot(q, up), simd_dot(q, o.forward))
        }
        let mouth = (o.upperLip + o.lowerLip) / 2
        return zip(mesh.positions, mesh.normals).map { p, normal in
            let side = SIMD3<Float>(p.x < 0 ? -1 : 1, 0, 0), x = abs(p.x)
            switch control {
            case .chinForward, .chinSide:
                let q = place(p, o.chin)
                // The neck behind the chin stays still.
                let weight = bell(x, 0.017) * bell(q.height, 0.011) * step(q.depth, -0.045, -0.015)
                return (control == .chinForward ? forward : SIMD3(1, 0, 0)) * weight
            case .noseBridge:
                let q = place(p, o.noseBridge + (o.noseTip - o.noseBridge) * 0.45)
                return forward * bell(x, 0.007) * bell(q.height, 0.009)
            case .noseTip:
                let q = place(p, o.noseTip)
                return forward * bell(x, 0.010) * bell(q.height, 0.009) * step(q.depth, -0.024, -0.008)
            case .noseWidth:
                let q = place(p, (o.noseTip + o.noseBase) / 2)
                // Half of the change on each side, strongest at the sides of the nostrils.
                let t = x / 0.016
                return side * 0.5 * t * exp(0.5 - 0.5 * t * t) * bell(q.height, 0.009)
            case .cheeks:
                let q = place(p, o.noseBase)
                return normal * bell(x - 0.043, 0.014) * bell(q.height, 0.017)
            case .jawWidth:
                let q = place(p, mouth)
                return side * 0.5 * step(x, 0.025, 0.055) * bell(q.height + 0.008, 0.020)
            }
        }
    }
}
