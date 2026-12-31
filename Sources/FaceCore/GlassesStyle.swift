import Foundation
import simd

/// The common frame shapes, with the names that shops use.
public enum GlassesShape: String, CaseIterable, Sendable, Identifiable {
    case rectangle = "Rectangle", square = "Square", wayfarer = "Wayfarer", browline = "Browline", geometric = "Geometric"
    case round = "Round", panto = "Panto", oval = "Oval", catEye = "Cat-eye", aviator = "Aviator"
    public var id: Self { self }

    public var about: String {
        switch self {
        case .rectangle: "Wider than high, with straight sides."
        case .square: "Almost as high as wide, with straight sides."
        case .wayfarer: "Wide at the top, narrower at the bottom, with raised outer corners."
        case .browline: "Heavy at the top, thin at the bottom, like an eyebrow."
        case .geometric: "Straight edges with clear corners. This one has six."
        case .round: "A circle."
        case .panto: "Almost round, with a flatter top."
        case .oval: "Rounded, and wider than high."
        case .catEye: "The outer corners sweep up."
        case .aviator: "A teardrop, larger at the bottom, with a second bar above the nose."
        }
    }

    /// Lens height for a lens width of 1. A typical look: the height is not printed on a frame.
    public var height: Float {
        switch self {
        case .rectangle: 0.62
        case .square: 0.84
        case .wayfarer: 0.78
        case .browline: 0.74
        case .geometric: 0.88
        case .round: 1
        case .panto: 0.90
        case .oval: 0.66
        case .catEye: 0.74
        case .aviator: 0.86
        }
    }

    /// The edge of one lens with a width of 1 around its middle. The nose is at -x. Points have equal distances.
    public func outline(points count: Int = 96) -> [SIMD2<Float>] {
        var raw: [SIMD2<Float>]
        if self == .geometric {
            raw = [[1, 0], [0.52, 1], [-0.52, 1], [-1, 0], [-0.52, -1], [0.52, -1]]
        } else {
            // A small exponent gives a box, 1 gives an ellipse.
            let (exponent, noseCut, taper, lift): (Float, Float, Float, Float) = switch self {
            case .rectangle: (0.40, 0.10, 0.02, 0)
            case .square: (0.42, 0.14, 0.04, 0)
            case .wayfarer: (0.52, 0.20, 0.20, 0.22)
            case .browline: (0.55, 0.22, 0.08, 0.04)
            case .panto: (0.78, 0.12, 0.17, 0)
            case .catEye: (0.68, 0.18, 0.16, 0.42)
            case .aviator: (0.74, 0.46, 0, 0)
            case .round, .oval, .geometric: (1, 0, 0, 0)
            }
            raw = (0..<360).map { i in
                let a = Float(i) / 360 * 2 * .pi
                func soft(_ v: Float) -> Float { (v < 0 ? -1 : 1) * pow(abs(v), exponent) }
                var x = soft(cos(a)), y = soft(sin(a))
                let low = max(0, -y), outer = max(0, x)
                // Starts softly, so that the side of the lens has no corner.
                let bend = low * low * (2 - low)
                x = x * (1 - taper * bend) + noseCut * bend * max(0, -x)
                // The top line rises steadily from the nose to the outer corner.
                y += lift * pow((x + 1) / 2, 1.4) * max(0, y)
                if self == .catEye { x += 0.20 * outer * max(0, y) * max(0, y) }
                if self == .aviator { y -= 0.16 * x * low; y -= 0.10 * outer * max(0, y) }
                return SIMD2(x, y)
            }
        }
        let low = raw.reduce(raw[0]) { simd_min($0, $1) }, high = raw.reduce(raw[0]) { simd_max($0, $1) }
        raw = raw.map { ($0 - (low + high) / 2) / (high - low) * SIMD2(1, height) }
        var line = Self.evenly(raw + [raw[0]], count: count + 1)
        line.removeLast()
        // Rounds hard corners a little, as a cutter does.
        let reach = 0.013 * Float(count)
        for _ in 0..<(self == .geometric ? 2 : self == .round ? 0 : Int(2 * reach * reach)) {
            line = line.indices.map { (line[($0 + count - 1) % count] + 2 * line[$0] + line[($0 + 1) % count]) / 4 }
        }
        let a = line.map(\.x).min()!, b = line.map(\.x).max()!
        return line.map { SIMD2(($0.x - (a + b) / 2) / (b - a), $0.y) }
    }

    static func evenly(_ line: [SIMD2<Float>], count: Int) -> [SIMD2<Float>] {
        var length: [Float] = [0]
        for (a, b) in zip(line, line.dropFirst()) { length.append(length.last! + simd_distance(a, b)) }
        var k = 0
        return (0..<count).map { i in
            let goal = length.last! * Float(i) / Float(count - 1)
            while k < line.count - 2, length[k + 1] < goal { k += 1 }
            let part = length[k + 1] - length[k]
            return part > 0 ? line[k] + (line[k + 1] - line[k]) * min(1, (goal - length[k]) / part) : line[k]
        }
    }
}

public enum GlassesRim: String, CaseIterable, Sendable, Identifiable {
    case thick = "Thick", thin = "Thin", half = "Half", none = "Rimless"
    public var id: Self { self }
}

public enum GlassesColor: String, CaseIterable, Sendable, Identifiable {
    case black = "Black", tortoise = "Tortoise", brown = "Brown", clear = "Clear", gold = "Gold", silver = "Silver", blue = "Blue", red = "Dark red", green = "Green"
    public var id: Self { self }

    /// Red, green and blue as on a screen, from 0 to 1.
    public var value: SIMD3<Float> {
        switch self {
        case .black: [0.035, 0.035, 0.04]
        case .tortoise: [0.46, 0.25, 0.10]
        case .brown: [0.34, 0.20, 0.13]
        case .clear: [0.90, 0.92, 0.94]
        case .gold: [0.86, 0.70, 0.45]
        case .silver: [0.74, 0.76, 0.79]
        case .blue: [0.12, 0.22, 0.46]
        case .red: [0.45, 0.09, 0.14]
        case .green: [0.13, 0.32, 0.23]
        }
    }

    public var isMetal: Bool { self == .gold || self == .silver }

    /// Tortoise has dark clouds in warm amber. All other colours are even.
    public func value(at p: SIMD3<Float>) -> SIMD3<Float> {
        guard self == .tortoise else { return value }
        // Turned, so that no edge of the pattern follows the frame.
        let q = simd_quatf(angle: 0.9, axis: simd_normalize(SIMD3(1, 2, 0.6))).act(p * 1000 / 6)
        // The clouds are bent by a second pattern, so that they look poured and not printed.
        let bent = q + 1.3 * SIMD3(Self.cloud(q * 0.7 + 11), Self.cloud(q * 0.7 + 37), Self.cloud(q * 0.7 + 71))
        let dark = simd_smoothstep(-0.55, 0.30, Self.cloud(bent) + 0.30 * Self.cloud(bent * 2.3 + 5))
        let amber = simd_mix(SIMD3<Float>(0.44, 0.27, 0.12), SIMD3(0.27, 0.15, 0.07), SIMD3(repeating: 0.5 + 0.5 * Self.cloud(q * 1.9 + 91)))
        return simd_mix(amber, SIMD3(0.10, 0.055, 0.035), SIMD3(repeating: dark))
    }

    /// Smooth random values from -1 to 1.
    private static func cloud(_ p: SIMD3<Float>) -> Float {
        let base = p.rounded(.down), f = p - base, t = f * f * (3 - 2 * f)
        func corner(_ x: Float, _ y: Float, _ z: Float) -> Float {
            let q = SIMD3<Int32>(base + SIMD3(x, y, z))
            var h = UInt32(bitPattern: q.x &* 374_761_393 &+ q.y &* 668_265_263 &+ q.z &* 1_274_126_177)
            h = (h ^ (h >> 13)) &* 1_103_515_245
            return Float((h ^ (h >> 16)) & 0xffff) / 32767.5 - 1
        }
        func mix(_ a: Float, _ b: Float, _ t: Float) -> Float { a + (b - a) * t }
        func layer(_ z: Float) -> Float { mix(mix(corner(0, 0, z), corner(1, 0, z), t.x), mix(corner(0, 1, z), corner(1, 1, z), t.x), t.y) }
        return mix(layer(0), layer(1), t.z)
    }
}

public enum GlassesLens: String, CaseIterable, Sendable, Identifiable {
    case clear = "Clear", gray = "Gray", brown = "Brown", green = "Green"
    public var id: Self { self }

    /// Part of the light that passes. Dark sunglasses for sunny days let 8 to 18 percent through.
    public var light: Float { self == .clear ? 0.97 : 0.17 }

    /// Color of the glass itself, as linear light.
    public var tint: SIMD3<Float> {
        switch self {
        case .clear: [0, 0, 0]
        case .gray: [0.010, 0.011, 0.013]
        case .brown: [0.030, 0.014, 0.006]
        case .green: [0.008, 0.017, 0.010]
        }
    }
}

/// How a guide for buyers describes a face. These names have no fixed limits.
public enum FaceLook: String, CaseIterable, Sendable, Identifiable {
    case round = "Round", oval = "Oval", square = "Square", heart = "Heart", long = "Long", diamond = "Diamond"
    public var id: Self { self }

    public var about: String {
        switch self {
        case .round: "About as long as wide, with full cheeks and a soft jaw."
        case .oval: "A little longer than wide, with a forehead wider than the chin."
        case .square: "Forehead and jaw almost equally wide, with a strong jaw angle."
        case .heart: "Wide forehead and a narrow chin."
        case .long: "Clearly longer than wide."
        case .diamond: "Widest at the cheekbones, narrow at the forehead and the jaw."
        }
    }
}

/// What a published guide says. Only statements that were read on its page.
public struct GlassesGuide: Sendable, Identifiable {
    public let name: String
    public let page: String
    public let picks: [FaceLook: Set<GlassesShape>]
    public let warnings: [FaceLook: Set<GlassesShape>]
    public var id: String { name }

    public static let all = [
        GlassesGuide(name: "All About Vision", page: "https://www.allaboutvision.com/eyewear/eyeglasses/fit/round-face-shape/",
                     picks: [.round: [.rectangle, .square, .geometric, .catEye], .square: [.round, .oval]],
                     warnings: [.round: [.round], .square: [.square, .rectangle]]),
        GlassesGuide(name: "1-800 Contacts", page: "https://www.1800contacts.com/eyesociety/what-are-the-best-frames-for-my-face-shape",
                     picks: [.round: [.rectangle, .browline, .geometric, .wayfarer], .oval: [.square, .rectangle, .aviator, .catEye, .round],
                             .square: [.round, .oval, .catEye, .browline, .aviator], .heart: [.oval, .aviator, .catEye, .round],
                             .diamond: [.catEye, .oval, .round, .browline, .aviator]],
                     warnings: [.round: [.round], .square: [.square], .heart: [.square], .diamond: [.rectangle, .square]]),
        GlassesGuide(name: "FramesDirect", page: "https://www.framesdirect.com/knowledge-center/face-shape-guide",
                     picks: [.round: [.wayfarer, .rectangle, .square], .square: [.round, .catEye, .oval], .oval: [.catEye, .square, .round, .rectangle],
                             .heart: [.square, .catEye, .browline], .long: [.square, .rectangle], .diamond: [.rectangle, .catEye, .browline]],
                     warnings: [.round: [.round], .square: [.square]]),
        GlassesGuide(name: "Pearle Vision", page: "https://www.pearlevision.com/pv-us/glasses-frames-lenses/frame-styles",
                     picks: [.oval: [.aviator, .browline, .catEye, .geometric, .square], .square: [.aviator, .browline, .oval, .round],
                             .heart: [.aviator, .catEye], .round: [.browline, .geometric, .rectangle, .square]],
                     warnings: [:]),
    ]

    public struct Opinion: Sendable, Equatable, Identifiable {
        public let shape: GlassesShape
        public let picks: Int
        public let warnings: Int
        public var id: GlassesShape { shape }
    }

    /// Guides that say something about this face.
    public static func count(for look: FaceLook) -> Int { all.count { $0.picks[look] != nil } }

    /// All shapes that a guide names for this face. Most named first, most warned against last.
    public static func opinions(for look: FaceLook) -> [Opinion] {
        GlassesShape.allCases.map { shape in
            Opinion(shape: shape, picks: all.count { $0.picks[look]?.contains(shape) == true }, warnings: all.count { $0.warnings[look]?.contains(shape) == true })
        }
        .filter { $0.picks + $0.warnings > 0 }
        .enumerated()
        .sorted { a, b in
            let x = a.element.picks - a.element.warnings, y = b.element.picks - b.element.warnings
            return x == y ? a.offset < b.offset : x > y
        }
        .map(\.element)
    }
}
