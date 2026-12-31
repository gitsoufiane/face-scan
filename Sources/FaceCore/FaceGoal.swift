import Foundation

/// Something that a person wants to follow for some weeks.
public enum FaceGoal: String, Codable, CaseIterable, Sendable, Identifiable {
    case slimmer, evenSides, lessRedness, fewerSpots
    public var id: Self { self }

    /// Sizes that show this goal, the most useful one first. Empty for skin: in 11 scans of one person on one day, the red share of the cheeks
    /// went from 8 to 45 percent. A number would mostly show the scan, not the skin.
    public var kinds: [MeasurementKind] {
        switch self {
        case .slimmer: [.jawWidth, .faceWidth]
        case .evenSides: [.jawBalance, .cheekBalance, .underEyeBalance, .chinShift]
        case .lessRedness, .fewerSpots: []
        }
    }

    /// Weeks until the next scan is useful.
    public var weeks: Int {
        switch self {
        case .slimmer, .evenSides: 4
        case .lessRedness: 2
        case .fewerSpots: 12
        }
    }
}

public struct GoalPlan: Codable, Sendable, Equatable {
    public let goal: FaceGoal
    /// The size that decides the result. Nil for skin.
    public let kind: MeasurementKind?
    /// Date and scans of the session at the start.
    public let start: Date
    public let startScans: [UUID]
    /// The one thing that the person tries.
    public let action: String?
    public var hasReminder: Bool

    public init(goal: FaceGoal, kind: MeasurementKind?, start: Date, startScans: [UUID], action: String?, hasReminder: Bool = false) {
        self.goal = goal
        self.kind = kind
        self.start = start
        self.startScans = startScans
        self.action = action
        self.hasReminder = hasReminder
    }

    /// Two sessions of one day show the same face.
    public static let shortestGap: TimeInterval = 20 * 3600

    /// The dates that count: each at least a day after the one before.
    public func counted(_ dates: [Date]) -> [Date] {
        var last = start
        return dates.sorted().filter {
            guard $0.timeIntervalSince(last) >= Self.shortestGap else { return false }
            last = $0
            return true
        }
    }

    /// At the time of day of the start, so that the skin holds a similar amount of water.
    public func nextScan(after dates: [Date], calendar: Calendar = .current) -> Date {
        let last = counted(dates).last ?? start, time = calendar.dateComponents([.hour, .minute], from: start)
        let day = calendar.date(byAdding: .day, value: goal.weeks * 7, to: last) ?? last
        return calendar.date(bySettingHour: time.hour ?? 12, minute: time.minute ?? 0, second: 0, of: day) ?? day
    }
}

public enum GoalResult: Sendable, Equatable {
    /// No later session yet.
    case waiting
    /// The difference is not larger than the scan error.
    case same
    /// Metres. Larger than the scan error in the last session only.
    case once(Float)
    /// The last two sessions agree.
    case confirmed(Float)

    /// `later` from old to new. For left and right, only the size of the difference counts, not its side.
    public init(_ kind: MeasurementKind, start: Estimate, later: [Estimate]) {
        func change(_ e: Estimate) -> Float? {
            let c = kind.group == .balance ? abs(e.value) - abs(start.value) : e.value - start.value
            return abs(c) > e.smallestRealChange(from: start) ? c : nil
        }
        guard let last = later.last else {
            self = .waiting
            return
        }
        guard let now = change(last) else {
            self = .same
            return
        }
        if later.count > 1, let before = change(later[later.count - 2]), (before > 0) == (now > 0) { self = .confirmed(now) } else { self = .once(now) }
    }
}

extension PersonFacts {
    public enum WeightRange: Sendable, Equatable { case low, healthy, high }

    /// The usual limits of the body mass index for adults: 18.5 and 25. Nil when height, weight or age is missing, and for a person under 18.
    public func weightRange(_ weight: Double?, in year: Int) -> WeightRange? {
        guard let weight, let height, Self.heights.contains(height), Self.weights.contains(weight), let age = age(in: year), age >= 18 else { return nil }
        let index = weight / (height / 100 * height / 100)
        return index < 18.5 ? .low : index < 25 ? .healthy : .high
    }
}
