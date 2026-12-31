import Foundation

/// The one thing to do now for a goal. It is about scanning, waiting or getting help, never about how a face should look.
public enum NextStep: Sendable, Equatable {
    case seeDoctor
    /// The session is still open and needs this many more scans.
    case finishSession(Int)
    /// The last session was at another time of day than the start.
    case sameTime
    case scanNow
    case wait(Date)
    /// A change was seen once.
    case confirm
    /// A change was seen on two days.
    case decide

    /// `lastFollowUp` is the date of the last session after the start. `missingScans` is zero when the session is complete or over.
    /// `result` is nil for goals without a number.
    public init(_ plan: GoalPlan, result: GoalResult?, lastFollowUp: Date?, missingScans: Int, weight: PersonFacts.WeightRange?, next: Date, now: Date = .now, calendar: Calendar = .current) {
        if plan.goal == .slimmer, weight == .low { self = .seeDoctor } else if result != nil, missingScans > 0 {
            self = .finishSession(missingScans)
        } else if let lastFollowUp, !plan.isSameTime(lastFollowUp, calendar: calendar) { self = .sameTime } else {
            switch result {
            case .once: self = .confirm
            case .confirmed: self = .decide
            case .waiting, .same, nil: self = next <= now ? .scanNow : .wait(next)
            }
        }
    }
}

extension GoalPlan {
    /// True when `date` is the start session or the latest follow-up session counted by this goal.
    /// Stray sessions taken within `shortestGap` of an earlier counted session do not belong to the goal.
    public func tracksSession(at date: Date, among followUpDates: [Date]) -> Bool {
        if date == start { return true }
        return counted(followUpDates).last == date
    }

    /// Up to three hours from the time of day of the start. The limit is a choice of this app: a study found thicker skin in the morning
    /// than in the afternoon, but no study was found that gives a limit in hours.
    public func isSameTime(_ date: Date, calendar: Calendar = .current) -> Bool {
        func minutes(_ date: Date) -> Int { calendar.component(.hour, from: date) * 60 + calendar.component(.minute, from: date) }
        let gap = abs(minutes(date) - minutes(start))
        return min(gap, 24 * 60 - gap) <= 180
    }
}
