import Foundation

/// Optional areas a person wants practical advice on.
public enum PlanFocus: String, CaseIterable, Codable, Sendable, Identifiable {
    case redness = "Redness"
    case darkSpots = "Dark spots"
    case fineLines = "Fine lines"
    case puffiness = "Puffiness"
    case hairThinning = "Hair thinning"
    case beard = "Beard grooming"
    public var id: Self { self }
}

public enum PlanArea: String, CaseIterable, Codable, Sendable, Identifiable {
    case skin = "Skin"
    case face = "Face"
    case hair = "Hair"
    case skip = "Skip"
    public var id: Self { self }
}

public enum EvidenceLevel: String, Codable, Sendable, Equatable {
    case proven = "Proven in trials"
    case specialist = "Doctor advice"
    case style = "Style tip"
    case unproven = "Not proven"
}

public struct PlanStep: Sendable, Equatable, Identifiable {
    public let id: String
    public let area: PlanArea
    public let title: String
    public let detail: String
    public let schedule: String?
    public let evidence: EvidenceLevel
    public let sourceName: String?
    public let sourceURL: String?
    public let tryHair: HairStyle?
    public let tryBeard: BeardStyle?

    public init(id: String, area: PlanArea, title: String, detail: String, schedule: String? = nil,
                evidence: EvidenceLevel, sourceName: String? = nil, sourceURL: String? = nil,
                tryHair: HairStyle? = nil, tryBeard: BeardStyle? = nil) {
        self.id = id
        self.area = area
        self.title = title
        self.detail = detail
        self.schedule = schedule
        self.evidence = evidence
        self.sourceName = sourceName
        self.sourceURL = sourceURL
        self.tryHair = tryHair
        self.tryBeard = tryBeard
    }
}

/// Deterministic, evidence-checked plan for skin, face, hair, and what to skip.
/// Also serves as the grounded base and offline fallback for on-device AI summaries.
public struct FacePlan: Sendable, Equatable {
    public let headline: String
    public let steps: [PlanStep]
    public let watchOut: String

    public func steps(in area: PlanArea) -> [PlanStep] {
        steps.filter { $0.area == area }
    }

    public init(estimates: [MeasurementKind: Estimate], form: FaceForm?, hairThickness: Float? = nil,
                person: PersonFacts = PersonFacts(), weight: Double? = nil,
                year: Int = Calendar.current.component(.year, from: .now),
                focuses: Set<PlanFocus> = []) {
        let weightRange = person.weightRange(weight, in: year)
        let isUnderage = person.comparison(in: year) == .tooYoung
        var built: [PlanStep] = []

        built += Self.skinSteps(focuses: focuses)
        built += Self.faceSteps(estimates: estimates, person: person, weightRange: weightRange,
                                isUnderage: isUnderage, focuses: focuses)
        built += Self.hairSteps(form: form, hairThickness: hairThickness, focuses: focuses)
        built += Self.skipSteps()

        steps = built
        if weightRange == .low {
            headline = "Focus on gentle skin and hair care. Do not try to slim your face."
            watchOut = "Your weight is below the usual range for your height. Talk to a doctor before making any weight change."
        } else if let look = form?.match.look {
            headline = "Simple daily habits for skin and face, plus \(look.rawValue.lowercased())-face styling ideas."
            watchOut = "General information, not medical advice. See a doctor for pain, sudden swelling, or changing moles."
        } else {
            headline = "Simple daily habits backed by studies, with unproven trends filtered out."
            watchOut = "General information, not medical advice. See a doctor for pain, sudden swelling, or changing moles."
        }
    }

    private static func skinSteps(focuses: Set<PlanFocus>) -> [PlanStep] {
        let tintedNote = focuses.contains(.darkSpots) ? " For darker skin, tinted SPF with iron oxide blocks visible light too." : ""
        var list = [
            PlanStep(
                id: "skin-spf", area: .skin, title: "Gentle wash, moisturizer, SPF 30+",
                detail: "Daily broad-spectrum sunscreen cut visible skin aging by 24% over 4.5 years in a 903-adult trial.\(tintedNote)",
                schedule: "Morning", evidence: .proven,
                sourceName: "Sunscreen trial (Hughes, 2013)",
                sourceURL: "https://doi.org/10.7326/0003-4819-158-11-201306040-00002"
            )
        ]
        if focuses.contains(.redness) {
            list.append(PlanStep(
                id: "skin-redness", area: .skin, title: "Calm triggers and skip scrubs",
                detail: "Use fragrance-free wash and mineral sunscreen (zinc oxide or titanium dioxide). Note heat, alcohol, or spicy food.",
                schedule: "Daily", evidence: .specialist,
                sourceName: "Facial redness, AAD",
                sourceURL: "https://www.aad.org/public/everyday-care/skin-care-secrets/face/facial-redness"
            ))
        }
        if focuses.contains(.darkSpots) {
            list.append(PlanStep(
                id: "skin-spots", area: .skin, title: "Retinoid or vitamin C, no picking",
                detail: "Post-acne marks fade slowly (6 to 12 months). Never pick pimples or use skin bleach.",
                schedule: "Night", evidence: .specialist,
                sourceName: "Fade dark spots, AAD",
                sourceURL: "https://www.aad.org/public/everyday-care/skin-care-secrets/routine/fade-dark-spots"
            ))
        }
        if focuses.contains(.fineLines) {
            list.append(PlanStep(
                id: "skin-lines", area: .skin, title: "Start retinol every second night",
                detail: "Apply a pea-sized amount with moisturizer. Skip on irritated skin and ask a doctor if pregnant.",
                schedule: "Night", evidence: .specialist,
                sourceName: "Retinol guide, AAD",
                sourceURL: "https://www.aad.org/public/everyday-care/skin-care-secrets/anti-aging/retinoid-retinol"
            ))
        }
        if list.count == 1 {
            list.append(PlanStep(
                id: "skin-basics", area: .skin, title: "Moisturize at night and do not smoke",
                detail: "A short routine (cleanser, moisturizer, sunscreen) works better than layering many irritating products.",
                schedule: "Night", evidence: .specialist,
                sourceName: "Skin care secrets, AAD",
                sourceURL: "https://www.aad.org/public/everyday-care/skin-care-secrets/routine/healthier-looking-skin"
            ))
        }
        list.append(PlanStep(
            id: "skin-diet", area: .skin, title: "Eat colorful fruits & vegetables daily",
            detail: "Adding about 3 extra portions of colorful produce daily (carotenoids) visibly warmed skin tone toward a healthier look in 6 weeks (35-adult St Andrews study).",
            schedule: "Daily", evidence: .proven,
            sourceName: "Fruit & veg skin tone (Whitehead, 2012)",
            sourceURL: "https://pubmed.ncbi.nlm.nih.gov/22412966/"
        ))
        return list
    }

    private static func faceSteps(estimates: [MeasurementKind: Estimate], person: PersonFacts,
                                  weightRange: PersonFacts.WeightRange?, isUnderage: Bool,
                                  focuses: Set<PlanFocus>) -> [PlanStep] {
        var list: [PlanStep] = []
        if !isUnderage, weightRange == .high {
            let notice = person.noticeableWeightChange.map {
                " At your height, others start to notice a change around \(Int($0.rounded())) kg."
            } ?? ""
            list.append(PlanStep(
                id: "face-weight", area: .face, title: "Steady weight loss (0.5 to 1 kg/week)",
                detail: "Gradual weight loss is the main proven lifestyle way to reduce facial fullness.\(notice)",
                schedule: "Weekly", evidence: .specialist,
                sourceName: "Healthy weight loss, NHS",
                sourceURL: "https://www.nhs.uk/live-well/healthy-weight/managing-your-weight/tips-to-help-you-lose-weight/"
            ))
        }
        if focuses.contains(.puffiness) || weightRange != .high {
            list.append(PlanStep(
                id: "face-swelling", area: .face, title: "Steady sleep, less salt and alcohol",
                detail: "Facial skin holds more fluid in the morning and after salty meals or alcohol. Scan at the same time of day.",
                schedule: "Daily", evidence: .specialist,
                sourceName: "Facial swelling, Cleveland Clinic",
                sourceURL: "https://my.clevelandclinic.org/health/symptoms/facial-swelling"
            ))
        }
        if let chin = estimates[.chinShift], abs(chin.value) - chin.margin > 0.004 {
            list.append(PlanStep(
                id: "face-jaw", area: .face, title: "Ask a dentist if your jaw clicks or aches",
                detail: "Your chin shift is above 4 mm. Check bite or teeth grinding only if you have discomfort or want a clinical view.",
                schedule: "Optional", evidence: .specialist,
                sourceName: "Chin asymmetry perception (Dong, 2020)",
                sourceURL: "https://pubmed.ncbi.nlm.nih.gov/32304663/"
            ))
        } else {
            list.append(PlanStep(
                id: "face-track", area: .face, title: "Compare every 4 to 8 weeks, 3 scans",
                detail: "Three scans in one hour cut scan error by about 40%. Scan at the same time of day (skin is thicker in the morning) and confirm changes on a second day.",
                schedule: "Monthly", evidence: .specialist,
                sourceName: "Diurnal skin thickness (Tsukahara, 2004)",
                sourceURL: "https://doi.org/10.1007/s00403-004-0500-5"
            ))
        }
        return list
    }

    private static func hairSteps(form: FaceForm?, hairThickness: Float?, focuses: Set<PlanFocus>) -> [PlanStep] {
        var list = [
            PlanStep(
                id: "hair-care", area: .hair, title: "Gentle scalp wash, low heat, no tight pull",
                detail: "Wash the scalp gently, condition the ends, and avoid high heat or tight styles that stress follicles.",
                schedule: "Weekly", evidence: .specialist,
                sourceName: "Healthy hair tips, AAD",
                sourceURL: "https://www.aad.org/public/everyday-care/hair-scalp-care/hair/healthy-hair-tips"
            )
        ]
        if focuses.contains(.hairThinning) {
            list.append(PlanStep(
                id: "hair-thinning", area: .hair, title: "Ask a dermatologist early for thinning",
                detail: "Minoxidil (and finasteride for men only) are the main proven treatments for pattern hair loss. Early care works best.",
                schedule: "Medical", evidence: .proven,
                sourceName: "Hair loss treatments, NHS",
                sourceURL: "https://www.nhs.uk/symptoms/hair-loss/"
            ))
        }
        let framing = Self.hairFraming(for: form?.match.look, hairThickness: hairThickness)
        list.append(framing)
        if focuses.contains(.beard) {
            list.append(PlanStep(
                id: "hair-beard", area: .hair, title: "Clean cheek and neck lines",
                detail: "Barber convention: keep the neck line just above the Adam's apple and trim evenly. Preview stubble or short beard in 3D first.",
                schedule: "Barber", evidence: .style,
                tryBeard: .short
            ))
        }
        return list
    }

    private static func hairFraming(for look: FaceLook?, hairThickness: Float?) -> PlanStep {
        let thicknessNote: String
        if let hairThickness, hairThickness > 0 {
            let millimetres = Int((hairThickness * 1000).rounded())
            thicknessNote = " Your scan shows about \(millimetres) mm of hair on top."
        } else {
            thicknessNote = ""
        }
        struct Framing { let title: String, detail: String, hair: HairStyle, beard: BeardStyle }
        let choice: Framing = switch look {
        case .round:
            Framing(title: "Add top height, keep sides short",
                    detail: "Barber convention for round faces: tighter sides and height on top add contrast. Not a scientific rule.\(thicknessNote)",
                    hair: .quiff, beard: .short)
        case .square:
            Framing(title: "Soft texture on top, neat sides",
                    detail: "Barber convention for square jaws: a textured crop or crew cut balances strong angles. Not a scientific rule.\(thicknessNote)",
                    hair: .crop, beard: .stubble)
        case .long:
            Framing(title: "Moderate top, keep slight side volume",
                    detail: "Barber convention for longer faces: avoid very high tops or skin-tight sides. Not a scientific rule.\(thicknessNote)",
                    hair: .sidePart, beard: .stubble)
        case .heart:
            Framing(title: "Texture at forehead, optional short beard",
                    detail: "Barber convention for heart shapes: medium texture softens a wider forehead and balances a narrow chin.\(thicknessNote)",
                    hair: .crop, beard: .short)
        case .diamond:
            Framing(title: "Keep temple fullness, avoid high fades",
                    detail: "Barber convention for diamond shapes: side volume near the temples balances wider cheekbones.\(thicknessNote)",
                    hair: .sidePart, beard: .stubble)
        case .oval, nil:
            Framing(title: "Most balanced lengths work well",
                    detail: "Preview lengths in millimetres and clipper guards on your 3D head before visiting a barber.\(thicknessNote)",
                    hair: .crew, beard: .stubble)
        }
        return PlanStep(
            id: "hair-framing", area: .hair, title: choice.title, detail: choice.detail, schedule: "Barber",
            evidence: .style, tryHair: choice.hair, tryBeard: choice.beard
        )
    }

    private static func skipSteps() -> [PlanStep] {
        [
            PlanStep(
                id: "skip-gum", area: .skip, title: "Skip jaw-chewing gum",
                detail: "A 6-month randomized trial (58 adults) found a stronger bite but no thicker jaw muscle or new jaw shape. Heavy chewing can also cause jaw pain.",
                evidence: .unproven, sourceName: "Gum chewing trial (Jung, 2024)",
                sourceURL: "https://doi.org/10.1111/joor.13830"
            ),
            PlanStep(
                id: "skip-mewing", area: .skip, title: "Skip mewing and face yoga",
                detail: "A 2025 review of 12 studies and the American Association of Orthodontists found no proof of adult face reshaping.",
                evidence: .unproven, sourceName: "2025 exercise review (Seraj, 2025)",
                sourceURL: "https://doi.org/10.1093/asjof/ojaf144"
            ),
            PlanStep(
                id: "skip-daily", area: .skip, title: "Skip skin bleach and daily scans",
                detail: "Bleach damages skin. Daily scans mostly reflect morning fluid shifts and camera noise, not real change.",
                evidence: .unproven, sourceName: "Fade dark spots, AAD",
                sourceURL: "https://www.aad.org/public/everyday-care/skin-care-secrets/routine/fade-dark-spots"
            )
        ]
    }
}
