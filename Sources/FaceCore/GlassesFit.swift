import Foundation
import simd

/// The numbers printed on a frame, in millimetres, for example 50-18-145.
public struct GlassesFrame: Codable, Sendable, Equatable {
    public var lens: Int
    public var bridge: Int
    public var arm: Int
    /// Width of the whole front with hinges. Many shops give it, but it is not printed on the frame.
    public var width: Int?

    public static let lenses = 40...60, bridges = 14...24, arms = 120...155, widths = 110...165

    public init(lens: Int, bridge: Int, arm: Int, width: Int? = nil) {
        self.lens = lens
        self.bridge = bridge
        self.arm = arm
        self.width = width
    }
}

/// Sizes of the face that decide which glasses fit. All in metres.
public struct GlassesFit: Sendable, Equatable {
    /// Side to side at the height of the nose bridge, where the arms pass.
    public let templeWidth: Float
    /// Between the middles of the two eye openings. Close to the distance of the pupils when a person looks far away.
    public let eyeCenters: Float?
    /// Width of the nose where a frame rests.
    public let noseAtBridge: Float?
    /// From the front of the frame to the front edge of the ears, straight back.
    public let ear: Float?
    /// Height of the top of the ears over the nose bridge, where an arm lies.
    let earTop: Float?

    /// Nil when a part of the face is missing in the scan.
    public let form: FaceForm?

    /// For the drawing: the nose bridge, and the directions of the face.
    let seat: SIMD3<Float>
    let forward: SIMD3<Float>
    let up: SIMD3<Float>
    /// The lowest point of the chin. Below it, a scan has torn parts of the neck.
    public let chin: SIMD3<Float>
    let skin: SkinDepth
    let sides: HeadSides

    /// The nose carries the frame a little below its deepest point.
    static let restHeight: Float = 0.008
    static let restDepth: Float = 0.008
    /// Part of an arm that lies behind the bend at the ear.
    static let tail: ClosedRange<Float> = 0.030...0.045
    /// Largest accepted distance between an eye and the middle of its lens. A practical limit of this app, not a medical one.
    static let offCenter: Float = 0.004
    static let widthTolerance: Float = 0.004

    public init?(face: FaceMesh, head: FaceMesh?, report: FaceReport) {
        let o = report.outline
        guard let width = o.width(of: face, at: o.noseBridge) else { return nil }
        templeWidth = width
        if let inner = report.values[.eyeDistance], let outer = report.values[.outerEyeDistance] { eyeCenters = (inner + outer) / 2 } else { eyeCenters = nil }
        let nose = Self.noseSides(face, o)
        noseAtBridge = nose.map { $0.left - $0.right }
        let place = head.flatMap { Self.earPlace($0, o) }
        ear = place?.depth
        earTop = place?.top
        // A frame follows the middle of the nose, which is not always the middle of the face.
        seat = SIMD3(nose.map { ($0.left + $0.right) / 2 } ?? 0, o.noseBridge.x, o.noseBridge.y)
        forward = SIMD3(0, o.forward.x, o.forward.y)
        up = SIMD3(0, o.forward.y, -o.forward.x)
        chin = SIMD3(0, o.chinBottom.x, o.chin.y)
        skin = SkinDepth(face, seat: seat, up: up, forward: forward)
        sides = HeadSides(head ?? face, seat: seat, up: up, forward: forward)
        // The head model reaches higher, so it shows the hairline better.
        form = head.flatMap { FaceForm($0, o) } ?? FaceForm(face, o)
    }

    private static func noseSides(_ mesh: FaceMesh, _ o: FaceOutline) -> (left: Float, right: Float)? {
        let up = SIMD2(o.forward.y, -o.forward.x)
        guard let ridge = o.line.filter({ $0.x < o.noseBridge.x }).min(by: {
            abs(simd_dot($0 - o.noseBridge, up) + restHeight) < abs(simd_dot($1 - o.noseBridge, up) + restHeight)
        }) else { return nil }
        var left: [Float] = [], right: [Float] = []
        for p in mesh.positions where abs(p.x) < 0.022 {
            let q = SIMD2(p.y, p.z) - ridge
            guard abs(simd_dot(q, up)) < 0.002, abs(simd_dot(q, o.forward) + restDepth) < 0.0015 else { continue }
            if p.x > 0 { left.append(p.x) } else { right.append(p.x) }
        }
        guard left.count > 3, right.count > 3 else { return nil }
        return (left.median, right.median)
    }

    /// Finds the front of the ear at its top, where an arm lies. An ear stands out from the straight line between the side of the head
    /// in front of it and behind it. Hair can hide this place, so both sides must agree. Otherwise there is no result.
    private static func earPlace(_ head: FaceMesh, _ o: FaceOutline) -> (depth: Float, top: Float)? {
        let up = SIMD2(o.forward.y, -o.forward.x), step: Float = 0.002, first: Float = 0.050, bins = 55, top: Float = 0.016, bands = 10, band: Float = 0.004
        func find(_ side: Float) -> (depth: Float, top: Float)? {
            var widths = [[Float]](repeating: [], count: bins * bands)
            for p in head.positions where p.x * side > 0.04 {
                let q = SIMD2(p.y, p.z) - o.noseBridge
                let bin = Int(((-simd_dot(q, o.forward) - first) / step).rounded(.down)), row = Int(((top - simd_dot(q, up)) / band).rounded(.down))
                if bin >= 0, bin < bins, row >= 0, row < bands { widths[row * bins + bin].append(p.x * side) }
            }
            // From above the ear downward. The first row with a clear ear is its top.
            for row in 0..<bands {
                let line = (0..<bins).map { widths[row * bins + $0].count > 1 ? widths[row * bins + $0].max()! : Float.nan }
                func middle(_ range: Range<Int>) -> Float { range.map { line[$0] }.filter { !$0.isNaN }.median }
                let front = middle(10..<18), back = middle(42..<50)
                guard !front.isNaN, !back.isNaN else { continue }
                let excess = line.indices.map { line[$0] - (front + (back - front) * Float($0 - 14) / 32) }
                for i in 14..<40 where (i..<i + 4).allSatisfy({ excess[$0] > 0.004 }) { return (first + Float(i) * step, top - Float(row) * band) }
            }
            return nil
        }
        guard let left = find(1), let right = find(-1), abs(left.depth - right.depth) < 0.015 else { return nil }
        return ((left.depth + right.depth) / 2, (left.top + right.top) / 2)
    }

    // MARK: Advice

    /// Width of the whole front that matches the face.
    public var frameWidths: ClosedRange<Int> { Self.millimetres(templeWidth - Self.widthTolerance, templeWidth + Self.widthTolerance) }

    /// Lens widths that keep each eye near the middle of its lens, for a given bridge.
    public func lenses(bridge: Int) -> ClosedRange<Int>? {
        guard let eyeCenters else { return nil }
        let low = max(eyeCenters - Float(bridge) / 1000, 0.040), high = min(eyeCenters + 2 * Self.offCenter - Float(bridge) / 1000, 0.060)
        return low <= high ? Self.millimetres(low, high) : nil
    }

    public var arms: ClosedRange<Int>? { ear.map { Self.millimetres($0 + Self.tail.lowerBound, $0 + Self.tail.upperBound) } }

    private static func millimetres(_ low: Float, _ high: Float) -> ClosedRange<Int> {
        let a = Int((low * 1000).rounded()), b = Int((high * 1000).rounded())
        return a...max(a, b)
    }

    public enum Part: String, CaseIterable, Sendable { case width = "Frame width", lens = "Lenses", arm = "Arms" }
    public enum Verdict: Sendable, Equatable { case fits, small, large }

    public struct Check: Sendable, Equatable, Identifiable {
        public let part: Part
        public let verdict: Verdict
        /// Millimetres outside the matching range. Zero when it fits.
        public let difference: Int
        public var id: Part { part }
    }

    /// Only parts that were measured, and that the frame gives, are checked.
    public func check(_ frame: GlassesFrame) -> [Check] {
        func compare(_ part: Part, _ value: Int, _ range: ClosedRange<Int>) -> Check {
            value < range.lowerBound ? Check(part: part, verdict: .small, difference: range.lowerBound - value)
                : value > range.upperBound ? Check(part: part, verdict: .large, difference: value - range.upperBound) : Check(part: part, verdict: .fits, difference: 0)
        }
        var result: [Check] = []
        if let width = frame.width { result.append(compare(.width, width, frameWidths)) }
        if let lenses = lenses(bridge: frame.bridge) { result.append(compare(.lens, frame.lens, lenses)) }
        if let arms { result.append(compare(.arm, frame.arm, arms)) }
        return result
    }
}
