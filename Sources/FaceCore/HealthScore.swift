import Foundation

/// Daily evidence-backed care habits that a person actually controls (never fixed bone genetics).
public enum CareHabit: String, CaseIterable, Codable, Sendable, Identifiable {
    case spf = "spf"
    case produce = "produce"
    case moisturize = "moisturize"
    case sleepLowSalt = "sleepLowSalt"
    case noSmokeOrFads = "noSmokeOrFads"
    case hairCare = "hairCare"

    public var id: Self { self }

    public var title: String {
        switch self {
        case .spf: "Daily SPF 30+ sunscreen"
        case .produce: "Colorful fruits & vegetables"
        case .moisturize: "Gentle wash & moisturizer"
        case .sleepLowSalt: "Steady sleep & less salt"
        case .noSmokeOrFads: "Smoke-free & skip harsh fads"
        case .hairCare: "Gentle scalp & hair care"
        }
    }

    public var detail: String {
        switch self {
        case .spf: "Cut visible skin aging by 24% over 4.5 years (Hughes, 2013)."
        case .produce: "Extra colorful produce warmed healthy skin tone in 6 weeks (Whitehead, 2012)."
        case .moisturize: "Short, fragrance-free barrier care outperforms harsh layering (AAD)."
        case .sleepLowSalt: "Helps reduce morning facial fluid shifts and puffiness (Cleveland Clinic)."
        case .noSmokeOrFads: "Avoid tobacco smoke, skin bleach, jaw gum, and mewing (AAD, Jung 2024)."
        case .hairCare: "Wash scalp gently, keep heat low, and avoid tight pulling (AAD)."
        }
    }

    public var points: Int {
        switch self {
        case .spf: 20
        case .produce: 15
        case .moisturize: 10
        case .sleepLowSalt: 10
        case .noSmokeOrFads: 10
        case .hairCare: 5
        }
    }

    public static func decode(_ raw: String) -> Set<CareHabit> {
        Set(raw.split(separator: ",").compactMap { CareHabit(rawValue: String($0)) })
    }

    public static func encode(_ habits: Set<CareHabit>) -> String {
        allCases.filter(habits.contains).map(\.rawValue).joined(separator: ",")
    }
}

/// 100% improvable score based on proven daily care habits (70 pts) and scan measurement accuracy (30 pts).
/// Zero points come from fixed bone structure or genetics.
public struct HealthScore: Sendable, Equatable {
    public struct AccuracyItem: Sendable, Equatable, Identifiable {
        public let id: String
        public let title: String
        public let detail: String
        public let earned: Int
        public let possible: Int
        public var isComplete: Bool { earned >= possible }
    }

    public let carePoints: Int
    public let maxCarePoints: Int
    public let accuracyPoints: Int
    public let maxAccuracyPoints: Int
    public let accuracyItems: [AccuracyItem]
    public let nextBoost: String?

    public var total: Int { carePoints + accuracyPoints }
    public var maxTotal: Int { maxCarePoints + maxAccuracyPoints }

    public var summaryLabel: String {
        switch total {
        case 85...: "Strong routine & tracking"
        case 60..<85: "Good foundation"
        case 35..<60: "Getting started"
        default: "Room to build easy wins"
        }
    }

    public init(habits: Set<CareHabit>, hasCardCheck: Bool, scansInSession: Int,
                hasConsistentLightOrFollowUp: Bool, hasPhotos: Bool) {
        maxCarePoints = CareHabit.allCases.reduce(0) { $0 + $1.points }
        carePoints = CareHabit.allCases.filter(habits.contains).reduce(0) { $0 + $1.points }

        let cardEarned = hasCardCheck ? 10 : 0
        let scanEarned = scansInSession >= 3 ? 10 : (scansInSession == 2 ? 5 : 0)
        let lightEarned = hasConsistentLightOrFollowUp ? 10 : (hasPhotos ? 5 : 0)

        let items = [
            AccuracyItem(
                id: "card",
                title: "Bank card scale check",
                detail: hasCardCheck ? "Camera scale checked on this iPhone." : "Open This iPhone to check camera scale (+10 pts).",
                earned: cardEarned,
                possible: 10
            ),
            AccuracyItem(
                id: "scans",
                title: "3-scan session average",
                detail: scansInSession >= 3 ? "Averaged \(scansInSession) scans (cuts error ~40%)." : "Take 3 scans in one hour to cut scan error (+\(10 - scanEarned) pts).",
                earned: scanEarned,
                possible: 10
            ),
            AccuracyItem(
                id: "light",
                title: "Consistent light & follow-up",
                detail: hasConsistentLightOrFollowUp ? "Consistent lighting or follow-up check logged." : "Scan in steady daylight and compare after 4–8 weeks (+\(10 - lightEarned) pts).",
                earned: lightEarned,
                possible: 10
            )
        ]

        accuracyItems = items
        maxAccuracyPoints = items.reduce(0) { $0 + $1.possible }
        accuracyPoints = items.reduce(0) { $0 + $1.earned }

        // Recommend the single highest-value remaining action.
        let missingHabit = CareHabit.allCases.filter { !habits.contains($0) }.max { $0.points < $1.points }
        let missingAccuracy = items.filter { !$0.isComplete }.max { ($0.possible - $0.earned) < ($1.possible - $1.earned) }

        let habitGain = missingHabit?.points ?? 0
        let accGain = missingAccuracy.map { $0.possible - $0.earned } ?? 0
        if habitGain == 0 && accGain == 0 {
            nextBoost = nil
        } else if habitGain >= accGain, let habit = missingHabit {
            nextBoost = "Next boost (+\(habit.points)): \(habit.title)"
        } else if let acc = missingAccuracy {
            nextBoost = "Next boost (+\(accGain)): \(acc.title)"
        } else {
            nextBoost = nil
        }
    }
}
