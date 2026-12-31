import Foundation
import simd

public enum HairStyle: String, CaseIterable, Codable, Sendable, Identifiable {
    case own = "My hair", shaved = "Shaved", buzz = "Buzz cut", crew = "Crew cut", crop = "French crop", sidePart = "Side part", quiff = "Quiff"
    case slick = "Slicked back", curly = "Curly top", afro = "Afro", bob = "Bob", long = "Long straight", waves = "Long waves"
    public var id: Self { self }

    /// Lengths on the top that make sense for the style, and the usual one, in metres.
    public var lengths: ClosedRange<Float>? {
        switch self {
        case .own, .shaved: nil
        case .buzz: 0.003...0.013
        case .crew: 0.013...0.035
        case .crop: 0.025...0.055
        case .sidePart: 0.050...0.100
        case .quiff: 0.050...0.100
        case .slick: 0.080...0.150
        case .curly: 0.040...0.110
        case .afro: 0.030...0.120
        case .bob: 0.180...0.280
        case .long: 0.300...0.500
        case .waves: 0.300...0.500
        }
    }

    public var usualLength: Float {
        switch self {
        case .own: 0
        case .shaved: 0.0008
        case .buzz: 0.006
        case .crew: 0.022
        case .crop: 0.040
        case .sidePart: 0.075
        case .quiff: 0.075
        case .slick: 0.110
        case .curly: 0.075
        case .afro: 0.045
        case .bob: 0.230
        case .long: 0.380
        case .waves: 0.400
        }
    }

    /// Length just above the ears. Nil when all hair has the same length.
    public var sideLength: Float? {
        switch self {
        case .crew: 0.006
        case .crop, .curly: 0.004
        case .sidePart: 0.013
        case .quiff: 0.006
        case .slick: 0.010
        default: nil
        }
    }

    public var about: String {
        switch self {
        case .own: "Your hair from the scan."
        case .shaved: "No hair. The shape of the head under your hair is an estimate."
        case .buzz: "One short length everywhere, cut with a clipper."
        case .crew: "Short sides, and a little longer on the top."
        case .crop: "Short sides. The top is combed forward to a short fringe."
        case .sidePart: "A line on one side. The top is combed away from it."
        case .quiff: "Short sides. The front is brushed up and back."
        case .slick: "Longer top, combed straight back."
        case .curly: "Short sides and loose curls on the top."
        case .afro: "Tight curls that stand out evenly in all directions."
        case .bob: "One straight line between the jaw and the neck, parted in the middle."
        case .long: "Straight hair to the shoulders or longer, parted in the middle."
        case .waves: "Long hair with soft waves, parted in the middle."
        }
    }
}

public enum BeardStyle: String, CaseIterable, Codable, Sendable, Identifiable {
    case own = "As it is", stubble = "Stubble", short = "Short beard", full = "Full beard", long = "Long beard", moustache = "Moustache"
    case goatee = "Goatee", circle = "Circle beard", vanDyke = "Van Dyke", strap = "Chin strap"
    public var id: Self { self }

    public var lengths: ClosedRange<Float>? {
        switch self {
        case .own: nil
        case .stubble: 0.001...0.005
        case .short: 0.005...0.015
        case .full: 0.015...0.050
        case .long: 0.050...0.150
        case .moustache: 0.004...0.015
        case .goatee, .circle, .vanDyke: 0.004...0.040
        case .strap: 0.003...0.010
        }
    }

    public var usualLength: Float {
        switch self {
        case .own: 0
        case .stubble: 0.003
        case .short: 0.009
        case .full: 0.028
        case .long: 0.090
        case .moustache: 0.007
        case .goatee, .vanDyke: 0.016
        case .circle: 0.010
        case .strap: 0.006
        }
    }

    public var about: String {
        switch self {
        case .own: "Your face from the scan."
        case .stubble: "Very short hair in the whole beard area."
        case .short: "Even and short, with clean lines at the cheeks and the neck."
        case .full: "The whole beard area, longer at the chin."
        case .long: "The whole beard area, much longer at the chin."
        case .moustache: "Only above the upper lip."
        case .goatee: "Only at the chin. No hair on the cheeks or above the lip."
        case .circle: "A moustache that joins a short beard around the mouth."
        case .vanDyke: "A moustache and a chin beard that do not touch."
        case .strap: "A narrow line along the jaw, from ear to ear."
        }
    }
}

public enum HairColor: String, CaseIterable, Codable, Sendable, Identifiable {
    case own = "My color", black = "Black", darkBrown = "Dark brown", brown = "Brown", lightBrown = "Light brown", auburn = "Auburn", red = "Red"
    case darkBlond = "Dark blond", blond = "Blond", gray = "Gray", white = "White"
    public var id: Self { self }

    /// As on a screen. Nil for the color of the person, which comes from the scan.
    public var value: SIMD3<Float>? {
        switch self {
        case .own: nil
        case .black: [0.10, 0.09, 0.09]
        case .darkBrown: [0.22, 0.15, 0.11]
        case .brown: [0.34, 0.23, 0.16]
        case .lightBrown: [0.43, 0.32, 0.23]
        case .auburn: [0.38, 0.20, 0.13]
        case .red: [0.48, 0.27, 0.16]
        case .darkBlond: [0.54, 0.41, 0.27]
        case .blond: [0.66, 0.55, 0.39]
        case .gray: [0.52, 0.52, 0.53]
        case .white: [0.76, 0.76, 0.75]
        }
    }
}

/// Facts for a visit to a barber.
public enum HairFacts {
    /// Growth of hair on the head in 28 healthy adults, in metres per day: 0.35 mm in men and 0.38 mm in women (D'Amico, 2001).
    public static let growth: Float = 0.00035

    /// Common clipper guards: number and length in millimetres.
    public static let guards: [(number: Int, length: Int)] = [(1, 3), (2, 6), (3, 10), (4, 13), (5, 16), (6, 19), (7, 22), (8, 25)]

    /// The nearest guard, only when it cuts almost this length.
    public static func clipper(for length: Float) -> Int? {
        let mm = length * 1000
        guard let best = guards.min(by: { abs(Float($0.length) - mm) < abs(Float($1.length) - mm) }), abs(Float(best.length) - mm) <= 1 else { return nil }
        return best.number
    }

    /// Months to grow this length from shaved skin.
    public static func months(for length: Float) -> Float { length / growth / 30.4 }
}
