import Foundation
import simd

/// Measures a bank card with the depth camera. All bank cards have the same size, so the result shows the constant error of the camera.
public struct CardCheck: Codable, Sendable, Equatable {
    /// ISO/IEC 7810, size ID-1, in metres.
    public static let long: Float = 0.08560, short: Float = 0.05398
    public static let neededImages = 30

    public struct Sample: Sendable, Equatable {
        public let long: Float
        public let short: Float
        var error: Float { (long / CardCheck.long + short / CardCheck.short) / 2 - 1 }
    }

    public let date: Date
    public let long: Float
    public let short: Float
    /// Share of the size: 0.01 means that the camera measures 1 percent too large.
    public let error: Float
    /// Standard deviation of the single images.
    public let spread: Float

    public init?(_ samples: [Sample], date: Date = .now) {
        guard samples.count >= Self.neededImages else { return nil }
        self.date = date
        long = samples.map(\.long).median
        short = samples.map(\.short).median
        let errors = samples.map(\.error), middle = errors.median
        error = middle
        spread = (errors.reduce(0) { $0 + ($1 - middle) * ($1 - middle) } / Float(errors.count - 1)).squareRoot()
    }

    /// The size of a card in one image. `corners` are rough, in pixels of the brightness image, in order around the card.
    /// Nil when the shape is not a flat, well visible card.
    public static func measure(corners: [SIMD2<Float>], brightness: [UInt8], width: Int, height: Int, frame: DepthFrame, lens: LensDistortion?) -> Sample? {
        guard corners.count == 4, width > 0, height > 0, brightness.count == width * height, frame.width > 0, frame.height > 0 else { return nil }
        let image = FloatImage(width: width, height: height, data: brightness.map(Float.init))
        guard let exact = sharpCorners(corners, image) else { return nil }
        let scale = SIMD2(Float(width) / Float(frame.width), Float(height) / Float(frame.height))
        /// Direction of a depth pixel, without the bend of the lens.
        func direction(_ pixel: SIMD2<Float>) -> SIMD2<Float> {
            let seen = pixel - frame.center
            var straight = seen
            if let lens { for _ in 0..<5 { straight += seen - lens.bent(straight, focal: frame.focal.x) } }
            return straight / frame.focal
        }
        let places = exact.map { ($0 + 0.5) / scale - 0.5 }
        guard let plane = plane(inside: places, frame, direction) else { return nil }
        let points = places.compactMap { pixel -> SIMD3<Float>? in
            let d = direction(pixel), near = simd_dot(plane, SIMD3(d, 1))
            return near > 1 ? SIMD3(d.x, -d.y, -1) / near : nil
        }
        guard points.count == 4 else { return nil }
        let sides = (0..<4).map { points[($0 + 1) % 4] - points[$0] }, lengths = sides.map { simd_length($0) }
        for i in 0..<2 where abs(lengths[i] / lengths[i + 2] - 1) > 0.03 { return nil }
        for i in 0..<4 where abs(simd_dot(simd_normalize(sides[i]), simd_normalize(sides[(i + 1) % 4]))) > 0.05 { return nil }
        let a = (lengths[0] + lengths[2]) / 2, b = (lengths[1] + lengths[3]) / 2, large = max(a, b), small = min(a, b)
        guard abs(large / small / (long / short) - 1) < 0.04, abs(large / long - 1) < 0.15 else { return nil }
        // From the side, a small error of the plane becomes a large error of the size.
        guard abs(simd_normalize(simd_cross(sides[0], sides[1])).z) > 0.85 else { return nil }
        return Sample(long: large, short: small)
    }

    /// The corners of a card are round. So each side is found from its straight middle part, and the corners are where the sides would meet.
    private static func sharpCorners(_ c: [SIMD2<Float>], _ image: FloatImage) -> [SIMD2<Float>]? {
        var lines: [(point: SIMD2<Float>, way: SIMD2<Float>)] = []
        for i in 0..<4 {
            let from = c[i], side = c[(i + 1) % 4] - from, length = simd_length(side)
            guard length > 60 else { return nil }
            let way = side / length, across = SIMD2(-way.y, way.x)
            var found: [SIMD2<Float>] = []
            for t in stride(from: Float(0.15), through: 0.85, by: 0.02) {
                let values = stride(from: Float(-9), through: 9, by: 0.5).map { image.sample(from + way * (t * length) + across * $0) ?? .nan }
                let steps = (2..<values.count - 2).map { abs(values[$0 + 2] - values[$0 - 2]) }
                guard steps.allSatisfy(\.isFinite), let k = steps.indices.max(by: { steps[$0] < steps[$1] }), steps[k] > 12, k > 0, k < steps.count - 1 else { continue }
                let bend = steps[k - 1] - 2 * steps[k] + steps[k + 1]
                let part = bend < 0 ? (steps[k - 1] - steps[k + 1]) / (2 * bend) : 0
                found.append(SIMD2(t * length, -8 + 0.5 * (Float(k) + part)))
            }
            // A finger can hide a part of the side.
            guard found.count >= 18 else { return nil }
            var start = found.map(\.y).median, slope: Float = 0
            for _ in 0..<15 {
                var w: Float = 0, x: Float = 0, y: Float = 0, xx: Float = 0, xy: Float = 0
                for p in found {
                    let k = huberWeight(p.y - start - slope * p.x, 0.5)
                    (w, x, y, xx, xy) = (w + k, x + k * p.x, y + k * p.y, xx + k * p.x * p.x, xy + k * p.x * p.y)
                }
                let bottom = w * xx - x * x
                guard abs(bottom) > 0.001 else { return nil }
                slope = (w * xy - x * y) / bottom
                start = (y - slope * x) / w
            }
            guard found.map({ abs($0.y - start - slope * $0.x) }).median < 0.8 else { return nil }
            lines.append((from + across * start, simd_normalize(way + across * slope)))
        }
        var result: [SIMD2<Float>] = []
        result.reserveCapacity(4)
        for index in 0..<4 {
            let prev = lines[(index + 3) % 4], curr = lines[index], gap = curr.point - prev.point
            let turn = prev.way.x * curr.way.y - prev.way.y * curr.way.x
            guard abs(turn) > 0.1 else { return nil }
            result.append(prev.point + prev.way * ((gap.x * curr.way.y - gap.y * curr.way.x) / turn))
        }
        return result
    }

    /// For a flat surface, 1/distance changes evenly over the image.
    private static func plane(inside corners: [SIMD2<Float>], _ frame: DepthFrame, _ direction: (SIMD2<Float>) -> SIMD2<Float>) -> SIMD3<Float>? {
        let middle = corners.reduce(.zero, +) / 4, small = corners.map { middle + ($0 - middle) * 0.8 }
        guard let left = small.map(\.x).min(), let right = small.map(\.x).max(), let top = small.map(\.y).min(), let bottom = small.map(\.y).max(),
              left >= 0, top >= 0, right < Float(frame.width), bottom < Float(frame.height) else { return nil }
        var points: [(place: SIMD3<Float>, near: Float)] = [], all = 0
        for y in Int(top)...Int(bottom) {
            for x in Int(left)...Int(right) {
                let p = SIMD2(Float(x), Float(y))
                let turns = (0..<4).map { i -> Float in
                    let e = small[(i + 1) % 4] - small[i], q = p - small[i]
                    return e.x * q.y - e.y * q.x
                }
                guard turns.allSatisfy({ $0 > 0 }) || turns.allSatisfy({ $0 < 0 }) else { continue }
                all += 1
                let d = frame.depth[y * frame.width + x]
                if d > 0 { points.append((SIMD3(direction(p), 1), 1 / d)) }
            }
        }
        guard points.count > 300, points.count > all * 7 / 10 else { return nil }
        var plane = SIMD3<Float>(0, 0, points.map(\.near).median)
        for _ in 0..<10 {
            var m = simd_float3x3(0), v = SIMD3<Float>.zero
            for p in points {
                let w = huberWeight(p.near - simd_dot(plane, p.place), 0.01)
                m = m + simd_float3x3(p.place * p.place.x * w, p.place * p.place.y * w, p.place * w)
                v += p.place * p.near * w
            }
            guard abs(m.determinant) > 1e-6 else { return nil }
            plane = m.inverse * v
        }
        // One percent of the distance is 3 mm at 30 cm: more is not a flat card.
        guard points.map({ abs($0.near / simd_dot(plane, $0.place) - 1) }).median < 0.01 else { return nil }
        return plane
    }
}
