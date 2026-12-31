import Foundation
import simd

/// Structured, privacy-first summary of one scan session for on-device or external AI assistants.
/// Contains measurements and verified caveats only — never photos or personal identifiers.
public struct AIBrief: Codable, Sendable, Equatable {
    public struct ShapeSummary: Codable, Sendable, Equatable {
        public let closest: String
        public let secondClosest: String
        public let isClear: Bool
        public let lengthToCheekRatio: Double
        public let foreheadToCheekRatio: Double
        public let jawToCheekRatio: Double
        public let chinToCheekRatio: Double
        public let foundHairline: Bool
    }

    public struct MeasurementEntry: Codable, Sendable, Equatable {
        public let id: String
        public let group: String
        public let name: String
        public let value: Double
        public let margin95: Double
        public let unit: String
        public let adultPercentile: Int?
    }

    public struct GlassesSummary: Codable, Sendable, Equatable {
        public let templeWidthMm: Double
        public let eyeCentersEstimateMm: Double?
        public let noseAtBridgeMm: Double?
        public let earDepthMm: Double?
        public let frameWidthRangeMm: [Int]
        public let armLengthRangeMm: [Int]?
    }

    public struct HairSummary: Codable, Sendable, Equatable {
        public let estimatedTopThicknessMm: Double
        public let hasDetectedColor: Bool
    }

    public struct BalanceEntry: Codable, Sendable, Equatable {
        public let id: String
        public let name: String
        public let differenceMm: Double
        public let side: String
    }

    public struct ChangeEntry: Codable, Sendable, Equatable {
        public let id: String
        public let name: String
        public let change: Double
        public let unit: String
    }

    public let schemaVersion: Int
    public let scanDate: String
    public let scansInSession: Int
    public let cameraScaleErrorPercent: Double?
    public let referenceGroup: String
    public let ageYears: Int?
    public let heightCm: Double?
    public let weightKg: Double?
    public let weightRange: String?
    public let conditions: [String]
    public let focuses: [String]
    public let healthScore: Int?
    public let activeHabits: [String]
    public let faceShape: ShapeSummary?
    public let measurements: [MeasurementEntry]
    public let notableBalance: [BalanceEntry]
    public let earlierScanDate: String?
    public let confirmedChanges: [ChangeEntry]
    public let glassesFit: GlassesSummary?
    public let hair: HairSummary?
    public let caveats: [String]

    public init(date: Date, scansInSession: Int, estimates: [MeasurementKind: Estimate],
                referencePeople: ReferencePeople = .everyone, person: PersonFacts = PersonFacts(),
                weight: Double? = nil, conditions: [ScanCondition] = [], focuses: Set<PlanFocus> = [],
                healthScore: Int? = nil, activeHabits: Set<CareHabit> = [],
                form: FaceForm? = nil, glassesFit: GlassesFit? = nil, hairBase: HairBase? = nil,
                cardCheck: CardCheck? = nil, earlierDate: Date? = nil,
                earlierEstimates: [MeasurementKind: Estimate]? = nil, chosenGoalKind: MeasurementKind? = nil,
                calendar: Calendar = .current) {
        schemaVersion = 1
        scanDate = Self.localDay(date, calendar: calendar)
        self.scansInSession = max(1, scansInSession)
        cameraScaleErrorPercent = cardCheck.map { Self.round1(Double($0.error) * 100) }
        referenceGroup = referencePeople.rawValue
        let year = calendar.component(.year, from: date)
        let comparison = person.comparison(in: year)
        ageYears = person.age(in: year)
        heightCm = person.height.map(Self.round1)
        weightKg = weight.map(Self.round1)
        weightRange = person.weightRange(weight, in: year).map {
            switch $0 {
            case .low: "underweight"
            case .healthy: "usual"
            case .high: "above_usual"
            }
        }
        self.conditions = conditions.map(\.rawValue)
        self.focuses = PlanFocus.allCases.filter(focuses.contains).map(\.rawValue)
        self.healthScore = healthScore
        self.activeHabits = CareHabit.allCases.filter(activeHabits.contains).map(\.title)

        faceShape = form.map { item in
            let match = item.match
            return ShapeSummary(
                closest: match.look.rawValue,
                secondClosest: match.next.rawValue,
                isClear: match.isClear,
                lengthToCheekRatio: Self.round2(Double(item.length)),
                foreheadToCheekRatio: Self.round2(Double(item.forehead)),
                jawToCheekRatio: Self.round2(Double(item.jaw)),
                chinToCheekRatio: Self.round2(Double(item.chin)),
                foundHairline: item.foundHairline
            )
        }

        measurements = MeasurementKind.allCases.compactMap { kind in
            guard let estimate = estimates[kind] else { return nil }
            let scale: Double = kind.isAngle ? 1 : 1000
            let percentile: Int?
            if comparison != .tooYoung, let share = kind.share(below: estimate.value, among: referencePeople) {
                percentile = Int((share * 100).rounded())
            } else {
                percentile = nil
            }
            return MeasurementEntry(
                id: kind.rawValue,
                group: kind.group.rawValue,
                name: kind.name,
                value: Self.round1(Double(estimate.value) * scale),
                margin95: Self.round1(Double(estimate.margin) * scale),
                unit: kind.isAngle ? "deg" : "mm",
                adultPercentile: percentile
            )
        }

        notableBalance = MeasurementKind.allCases.filter { $0.group == .balance }.compactMap { kind in
            guard let estimate = estimates[kind], estimate.isClearlyNotZero else { return nil }
            return BalanceEntry(
                id: kind.rawValue,
                name: kind.name,
                differenceMm: Self.round1(Double(abs(estimate.value)) * 1000),
                side: estimate.value > 0 ? "left" : "right"
            )
        }

        if let earlierDate, let earlierEstimates {
            earlierScanDate = Self.localDay(earlierDate, calendar: calendar)
            confirmedChanges = estimates.changes(since: earlierEstimates, chosen: chosenGoalKind).map { item in
                let scale: Double = item.kind.isAngle ? 1 : 1000
                return ChangeEntry(
                    id: item.kind.rawValue,
                    name: item.kind.name,
                    change: Self.round1(Double(item.change) * scale),
                    unit: item.kind.isAngle ? "deg" : "mm"
                )
            }
        } else {
            earlierScanDate = nil
            confirmedChanges = []
        }

        self.glassesFit = glassesFit.map { fit in
            GlassesSummary(
                templeWidthMm: Self.round1(Double(fit.templeWidth) * 1000),
                eyeCentersEstimateMm: fit.eyeCenters.map { Self.round1(Double($0) * 1000) },
                noseAtBridgeMm: fit.noseAtBridge.map { Self.round1(Double($0) * 1000) },
                earDepthMm: fit.ear.map { Self.round1(Double($0) * 1000) },
                frameWidthRangeMm: [fit.frameWidths.lowerBound, fit.frameWidths.upperBound],
                armLengthRangeMm: fit.arms.map { [$0.lowerBound, $0.upperBound] }
            )
        }

        hair = hairBase.map { base in
            HairSummary(
                estimatedTopThicknessMm: Self.round1(Double(base.ownThickness) * 1000),
                hasDetectedColor: base.hairColor != nil
            )
        }

        var notes = [
            "No photos or personal identity are included.",
            "Margins are 95% intervals from same-day repeatability; day-to-day variation can be slightly larger.",
            "Adult percentiles come from FaceBase 3D Facial Norms (ages 18-40, European ancestry).",
            "Eye-center spacing is an estimate from eye openings, not a clinical pupillary distance (PD) for prescription lenses.",
            "Skin maps (redness, dark spots, fine lines) depend on room lighting and are visual comparisons only, not numeric scores."
        ]
        if let err = cameraScaleErrorPercent {
            notes.append("Bank card camera scale check on this iPhone: \(Self.signed(err))%.")
        }
        caveats = notes
    }

    /// Clean, deterministic JSON suitable for AI tools, APIs, or scripts.
    public func json(pretty: Bool = true) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = pretty ? [.prettyPrinted, .sortedKeys] : [.sortedKeys]
        let data = try encoder.encode(self)
        return String(decoding: data, as: UTF8.self)
    }

    /// Compact factual summary sized for small on-device language models (such as Apple FoundationModels).
    public func compactContext() -> String {
        var lines: [String] = []
        lines.append("Scan date: \(scanDate), scans averaged: \(scansInSession).")
        if let err = cameraScaleErrorPercent { lines.append("Camera scale check: \(Self.signed(err))%.") }
        if let ageYears { lines.append("Age: ~\(ageYears) years.") }
        if let weightRange { lines.append("Weight category: \(weightRange).") }
        if !focuses.isEmpty { lines.append("User focus areas: \(focuses.joined(separator: ", ")).") }
        if let healthScore { lines.append("Health & care habit score: \(healthScore)/100 (habits + scan accuracy, not bone structure).") }
        if !activeHabits.isEmpty { lines.append("Active habits: \(activeHabits.joined(separator: ", ")).") }
        if !conditions.isEmpty { lines.append("Scan day conditions: \(conditions.joined(separator: ", ")).") }
        if let faceShape {
            let clarity = faceShape.isClear ? "closest to \(faceShape.closest)" : "between \(faceShape.closest) and \(faceShape.secondClosest)"
            let lengthPct = Int((faceShape.lengthToCheekRatio * 100).rounded())
            let foreheadPct = Int((faceShape.foreheadToCheekRatio * 100).rounded())
            let jawPct = Int((faceShape.jawToCheekRatio * 100).rounded())
            lines.append("Face shape: \(clarity) (length \(lengthPct)%, forehead \(foreheadPct)%, jaw \(jawPct)% of cheek width).")
        }
        if let glassesFit {
            let eyeText = glassesFit.eyeCentersEstimateMm.map { "eye centers ~\($0) mm" } ?? "eyes not measured"
            let bridgeText = glassesFit.noseAtBridgeMm.map { ", nose bridge \($0) mm" } ?? ""
            lines.append("Glasses fit: temples \(glassesFit.templeWidthMm) mm, \(eyeText)\(bridgeText), frame width \(glassesFit.frameWidthRangeMm[0])-\(glassesFit.frameWidthRangeMm[1]) mm.")
        }
        if let hair {
            lines.append("Measured top hair thickness: ~\(hair.estimatedTopThicknessMm) mm.")
        }
        if !notableBalance.isEmpty {
            let items = notableBalance.map { "\($0.name): \($0.differenceMm) mm (\($0.side))" }
            lines.append("Side differences above scan error: \(items.joined(separator: "; ")).")
        }
        if let earlierScanDate {
            if confirmedChanges.isEmpty {
                lines.append("Changes since \(earlierScanDate): none larger than scan error.")
            } else {
                let items = confirmedChanges.map { "\($0.name) \(Self.signed($0.change)) \($0.unit)" }
                lines.append("Changes since \(earlierScanDate): \(items.joined(separator: "; ")).")
            }
        }
        let keyIds = Set(["faceWidth", "jawWidth", "chinShift", "noseWidth", "mouthWidth", "profileAngle"])
        let highlights = measurements.filter { keyIds.contains($0.id) }.map { item in
            let label = item.id == "jawWidth" ? "Lower jaw width (at mouth)" : item.name
            return "\(label): \(item.value) ± \(item.margin95) \(item.unit)"
        }
        if !highlights.isEmpty { lines.append("Key measurements: \(highlights.joined(separator: "; ")).") }
        return lines.joined(separator: "\n")
    }

    /// Ready-to-paste Markdown prompt with structured facts and evidence guardrails for any AI assistant.
    public func markdownPrompt() -> String {
        var out = """
        # Face Scan AI Brief

        Please give practical, plain-English recommendations for my skin, face care, hair/beard styling, and glasses or VR fit based on my 3D scan data below.

        ## Rules for your reply
        - Use short, clear steps I can follow (Morning, Night, Barber, Skip).
        - Separate proven science (trials/dermatologists) from style conventions.
        - Do not recommend unproven methods (mewing, jaw-chewing gum, face yoga, skin bleach).
        - If weight category is "underweight", never suggest weight loss or face slimming.
        - Note when a doctor, dermatologist, dentist, or optician is needed.

        ## Scan facts
        \(compactContext())

        ## Measurements
        """
        if measurements.isEmpty {
            out += "\nNo facial measurements were found in this session.\n"
        } else {
            out += """

            | Measurement | Value | 95% Margin | Adult Percentile (\(referenceGroup)) |
            |---|---:|---:|---:|
            """
            for item in measurements {
                let pct = item.adultPercentile.map { "\($0)th" } ?? "-"
                out += "\n| \(item.name) | \(item.value) \(item.unit) | ±\(item.margin95) \(item.unit) | \(pct) |"
            }
            out += "\n"
        }
        out += "\n## Caveats\n"
        for note in caveats { out += "- \(note)\n" }
        return out
    }

    public static func localDay(_ date: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    private static func round1(_ value: Double) -> Double { (value * 10).rounded() / 10 }
    private static func round2(_ value: Double) -> Double { (value * 100).rounded() / 100 }
    private static func signed(_ value: Double) -> String { value >= 0 ? "+\(value)" : "\(value)" }
}
