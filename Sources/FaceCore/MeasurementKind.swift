import Foundation

public enum MeasurementGroup: String, CaseIterable, Sendable, Identifiable {
    case face = "Face size", eyes = "Eyes", nose = "Nose", mouth = "Mouth and profile", balance = "Left and right"
    public var id: Self { self }
}

/// The raw values are stored with each scan. Increase `FaceReport.version` when a definition changes.
public enum MeasurementKind: String, CaseIterable, Codable, Sendable, Identifiable {
    case faceHeight, lowerFace, faceWidth, jawWidth
    case eyeDistance, outerEyeDistance, leftEyeWidth, rightEyeWidth, leftEyeTilt, rightEyeTilt
    case noseLength, noseHeight, noseDepth, noseWidth, noseBridgeAngle
    case mouthWidth, upperLip, lowerLip, profileAngle
    case chinShift, underEyeBalance, cheekBalance, jawBalance
    public var id: Self { self }

    public var isAngle: Bool { [.leftEyeTilt, .rightEyeTilt, .noseBridgeAngle, .profileAngle].contains(self) }

    /// Whether lifestyle habits (weight, sleep, salt, swelling) can realistically shift this measurement in adults.
    public enum Mutability: String, Codable, Sendable, Equatable {
        case softTissue = "Can shift with habits"
        case fixedStructure = "Fixed structure"

        public var shortLabel: String {
            switch self {
            case .softTissue: "Changeable"
            case .fixedStructure: "Fixed"
            }
        }
    }

    public var mutability: Mutability {
        switch self {
        case .faceWidth, .jawWidth, .underEyeBalance, .cheekBalance, .jawBalance:
            .softTissue
        default:
            .fixedStructure
        }
    }

    /// Published orthodontic soft-tissue reference average measured between the exact same points.
    /// Provided strictly for clinical context, never as a universal beauty goal.
    public struct ClinicalReference: Sendable, Equatable {
        public let title: String
        public let range: ClosedRange<Float>
        public let note: String
        public let sourceName: String
        public let sourceURL: String
    }

    public var clinicalReference: ClinicalReference? {
        switch self {
        case .profileAngle:
            ClinicalReference(
                title: "Orthodontic profile reference",
                range: 164...172,
                note: "Soft-tissue convexity average (168° ± 4°) in young European-American adults. Reference average only, not a beauty goal.",
                sourceName: "Legan & Burstone, 1980",
                sourceURL: "https://pubmed.ncbi.nlm.nih.gov/6932485/"
            )
        case .upperLip:
            ClinicalReference(
                title: "Ricketts E-line reference",
                range: -0.006 ... -0.002,
                note: "European-American adult average (−4 ± 2 mm behind the nose-to-chin line). Fuller lips are completely normal across many ancestries.",
                sourceName: "Ricketts, 1968",
                sourceURL: "https://pubmed.ncbi.nlm.nih.gov/5238879/"
            )
        case .lowerLip:
            ClinicalReference(
                title: "Ricketts E-line reference",
                range: -0.004 ... 0.0,
                note: "European-American adult average (−2 ± 2 mm behind the nose-to-chin line). Fuller lips are completely normal across many ancestries.",
                sourceName: "Ricketts, 1968",
                sourceURL: "https://pubmed.ncbi.nlm.nih.gov/5238879/"
            )
        default:
            nil
        }
    }

    public var group: MeasurementGroup {
        switch self {
        case .faceHeight, .lowerFace, .faceWidth, .jawWidth: .face
        case .eyeDistance, .outerEyeDistance, .leftEyeWidth, .rightEyeWidth, .leftEyeTilt, .rightEyeTilt: .eyes
        case .noseLength, .noseHeight, .noseDepth, .noseWidth, .noseBridgeAngle: .nose
        case .mouthWidth, .upperLip, .lowerLip, .profileAngle: .mouth
        case .chinShift, .underEyeBalance, .cheekBalance, .jawBalance: .balance
        }
    }

    public var name: String {
        switch self {
        case .faceHeight: "Face height"
        case .lowerFace: "Lower face height"
        case .faceWidth: "Face width at the cheeks"
        case .jawWidth: "Face width at the mouth"
        case .eyeDistance: "Between the eyes"
        case .outerEyeDistance: "Across both eyes"
        case .leftEyeWidth: "Left eye width"
        case .rightEyeWidth: "Right eye width"
        case .leftEyeTilt: "Left eye tilt"
        case .rightEyeTilt: "Right eye tilt"
        case .noseLength: "Nose length"
        case .noseHeight: "Nose height"
        case .noseDepth: "Nose depth"
        case .noseWidth: "Nose width"
        case .noseBridgeAngle: "Nose bridge angle"
        case .mouthWidth: "Mouth width"
        case .upperLip: "Upper lip position"
        case .lowerLip: "Lower lip position"
        case .profileAngle: "Profile angle"
        case .chinShift: "Chin, side shift"
        case .underEyeBalance: "Under the eyes"
        case .cheekBalance: "Cheeks"
        case .jawBalance: "Jaw"
        }
    }

    /// Exactly what is measured.
    public var definition: String {
        switch self {
        case .faceHeight: "From the deepest point between the eyes to the lower edge of the chin."
        case .lowerFace: "From the point where nose and upper lip meet to the lower edge of the chin."
        case .faceWidth: "From side to side, just above the base of the nose and 8 cm behind the nose tip."
        case .jawWidth: "From side to side, at the height of the mouth and 8 cm behind the nose tip."
        case .eyeDistance: "Between the two inner eye corners."
        case .outerEyeDistance: "Between the two outer eye corners."
        case .leftEyeWidth, .rightEyeWidth: "From the inner to the outer corner of the eye."
        case .leftEyeTilt, .rightEyeTilt: "Angle of the line from the inner to the outer eye corner. Above 0° means that the outer corner is higher."
        case .noseLength: "From the deepest point between the eyes to the nose tip."
        case .noseHeight: "From the deepest point between the eyes to the point where nose and upper lip meet."
        case .noseDepth: "From the point where nose and upper lip meet to the nose tip."
        case .noseWidth: "Between the outer sides of the nostrils."
        case .noseBridgeAngle: "Between forehead and nose, seen from the side."
        case .mouthWidth: "Between the two mouth corners, with the mouth closed."
        case .upperLip, .lowerLip: "Distance to a straight line from nose tip to chin, seen from the side. Below 0 means behind the line."
        case .profileAngle: "Between forehead, nose base and chin, seen from the side. 180° is a straight line."
        case .chinShift: "Distance of the chin from the middle line of the upper face. Above 0 is toward your left."
        case .underEyeBalance, .cheekBalance, .jawBalance:
            "Average difference between your left side and the mirrored right side. Above 0 means that your left side is further out."
        }
    }

    /// What the number tells, and what can change it.
    public var meaning: String {
        switch self {
        case .faceHeight: "This is the length of the middle and lower face. In adults it changes little, except with tooth loss or jaw treatment. An open mouth makes it larger."
        case .lowerFace: "Teeth and jaw position decide this height. Close your teeth lightly in each scan, or the number is not comparable."
        case .faceWidth: "Bone and soft tissue give this width. Weight and swelling can change it."
        case .jawWidth: "Bone, chewing muscle and soft tissue give this width. It can change with weight, swelling or a different jaw position."
        case .eyeDistance: "This distance should not change between your scans. A clear change points to a scan problem."
        case .outerEyeDistance: "This distance changes only slowly over many years. A clear change in some weeks points to a scan problem."
        case .leftEyeWidth, .rightEyeWidth: "This is the visible width of the eye opening. In one study it became about 2.5 mm smaller between 35 and 85 years."
        case .leftEyeTilt, .rightEyeTilt: "This shows if the outer corner is higher or lower than the inner corner. Compare the left and the right eye."
        case .noseLength: "This is the length of the nose bridge. The nose becomes a little larger with age, but not in some weeks."
        case .noseHeight: "This is the height of the nose without its depth. Together with the lower face height it describes how the face is divided."
        case .noseDepth: "This shows how far the nose comes forward from the lip."
        case .noseWidth: "A smile or wide nostrils make this larger. Keep a relaxed face."
        case .noseBridgeAngle: "A smaller angle means a deeper step between forehead and nose. A larger angle means a flatter line."
        case .mouthWidth: "The mouth moves more than any other part. A light smile makes this several millimetres larger."
        case .upperLip, .lowerLip: "Nose, lips and chin together decide this number. A longer nose or a stronger chin moves the line forward, so the lips look further back."
        case .profileAngle: "A smaller angle means that the middle of the face is further forward compared with forehead and chin. A larger angle means a straighter profile."
        case .chinShift: "Few faces have the chin exactly in the middle. The position of the jaw during the scan also moves it. In a study with changed 3D pictures, people without training clearly saw a shift from 4 mm."
        case .underEyeBalance: "Swelling, sleep and the shape of the bone can make one side fuller."
        case .cheekBalance: "Bone, soft tissue and swelling can make one cheek fuller."
        case .jawBalance: "Chewing muscle, bone and the position of the jaw can make one side fuller. A turned jaw during the scan also shows here."
        }
    }

    /// Usual difference (standard deviation) between single scans of the same face, in metres or degrees.
    /// Measured with 13 scans of one person in four hours on an iPhone 17.
    public var scanError: Float {
        switch self {
        case .faceHeight: 0.0010
        case .lowerFace: 0.0010
        case .faceWidth: 0.0006
        case .jawWidth: 0.0009
        case .eyeDistance: 0.0005
        case .outerEyeDistance: 0.0011
        case .leftEyeWidth, .rightEyeWidth: 0.0006
        case .leftEyeTilt, .rightEyeTilt: 1.3
        case .noseLength: 0.0007
        case .noseHeight: 0.0006
        case .noseDepth: 0.0007
        case .noseWidth: 0.0007
        case .noseBridgeAngle: 1.7
        case .mouthWidth: 0.0010
        case .upperLip: 0.0009
        case .lowerLip: 0.0005
        case .profileAngle: 1.4
        case .chinShift: 0.0004
        case .underEyeBalance, .cheekBalance: 0.0003
        case .jawBalance: 0.0005
        }
    }

    /// Mean and standard deviation in millimetres of adults from 18 to 40 years: 3D Facial Norms, FaceBase, summary table.
    /// The table gives one row for each year of age. The rows are combined here, weighted by the number of people.
    /// Only sizes that the app measures between the same points are here. The database puts the top of the nose on the bone joint and
    /// the end of the chin under the jaw, so face height, nose height and nose length cannot be compared.
    private var standard: (men: (mean: Float, spread: Float), women: (mean: Float, spread: Float))? {
        switch self {
        case .eyeDistance: ((32.75, 2.92), (31.30, 2.75))
        case .outerEyeDistance: ((88.94, 3.95), (85.52, 3.85))
        case .leftEyeWidth: ((28.66, 1.90), (27.73, 2.01))
        case .rightEyeWidth: ((28.93, 1.87), (27.99, 1.92))
        case .noseDepth: ((21.04, 2.05), (20.17, 1.96))
        case .noseWidth: ((36.13, 2.59), (32.58, 2.30))
        case .mouthWidth: ((50.75, 3.80), (48.01, 3.48))
        default: nil
        }
    }

    /// The share of adults with a smaller value, from 0 to 1. Women and men count equally for `everyone`.
    public func share(below value: Float, among people: ReferencePeople) -> Float? {
        guard let standard else { return nil }
        func share(_ group: (mean: Float, spread: Float)) -> Float { erfc((group.mean - value * 1000) / group.spread / Float(2).squareRoot()) / 2 }
        return switch people {
        case .men: share(standard.men)
        case .women: share(standard.women)
        case .everyone: (share(standard.men) + share(standard.women)) / 2
        }
    }

    /// The value, in metres, that this share of adults does not reach.
    func value(atShare target: Float, among people: ReferencePeople) -> Float? {
        guard let standard else { return nil }
        var low = min(standard.men.mean, standard.women.mean) / 2000, high = max(standard.men.mean, standard.women.mean) / 500
        for _ in 0..<40 {
            let middle = (low + high) / 2
            guard let share = share(below: middle, among: people) else { return nil }
            if share < target { low = middle } else { high = middle }
        }
        return (low + high) / 2
    }

    /// The middle 95 of 100 adults, in metres.
    public func range(for people: ReferencePeople) -> ClosedRange<Float>? {
        guard let low = value(atShare: 0.025, among: people), let high = value(atShare: 0.975, among: people) else { return nil }
        return low...high
    }
}

public enum ReferencePeople: String, CaseIterable, Sendable, Identifiable {
    case everyone = "Everyone", women = "Women", men = "Men"
    public var id: Self { self }
}

/// The average of several scans, with an error that becomes smaller with each scan.
public struct Estimate: Sendable, Equatable {
    public let value: Float
    public let count: Int
    /// Standard error of the average.
    public let standardError: Float

    /// Two or three scans alone cannot show their own error well, so the known scan error counts as 8 earlier degrees of freedom.
    public init?(_ kind: MeasurementKind, _ values: [Float]) {
        guard !values.isEmpty else { return nil }
        let mean = values.reduce(0, +) / Float(values.count)
        let squares = values.reduce(Float(0)) { $0 + ($1 - mean) * ($1 - mean) }
        let known: Float = 8
        let variance = (known * kind.scanError * kind.scanError + squares) / (known + Float(values.count - 1))
        value = mean
        count = values.count
        standardError = (variance / Float(values.count)).squareRoot()
    }

    /// The average of very many scans on this day lies inside this distance in about 95 of 100 cases.
    public var margin: Float { 1.96 * standardError }

    /// True when zero is outside the margin, so there is a left/right difference that scan error does not explain.
    public var isClearlyNotZero: Bool { abs(value) > margin }

    /// The smallest change that is probably not caused by scan error.
    public func smallestRealChange(from other: Estimate) -> Float {
        1.96 * (standardError * standardError + other.standardError * other.standardError).squareRoot()
    }

    /// The limit when all sizes are compared at once. With the limit for one size, most reports of an unchanged face would show a change.
    /// 3.07 standard errors give each of the 23 sizes a chance of 0.05 / 23.
    public func smallestListedChange(from other: Estimate) -> Float { smallestRealChange(from: other) * Self.listLimit / 1.96 }
    static let listLimit: Float = 3.07
}

extension [MeasurementKind: Estimate] {
    /// Sizes that clearly differ from an earlier session. `chosen` is the size of the goal: it was picked before the scan, so the limit for one size is enough.
    public func changes(since old: Self, chosen: MeasurementKind? = nil) -> [(kind: MeasurementKind, change: Float)] {
        MeasurementKind.allCases.compactMap { kind in
            guard let now = self[kind], let old = old[kind] else { return nil }
            let change = now.value - old.value
            return abs(change) > (kind == chosen ? now.smallestRealChange(from: old) : now.smallestListedChange(from: old)) ? (kind, change) : nil
        }
    }
}
