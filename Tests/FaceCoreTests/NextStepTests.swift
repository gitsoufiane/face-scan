import Foundation
import Testing
@testable import FaceCore

struct NextStepTests {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar
    }()
    private func date(_ day: Int, _ hour: Int = 9) -> Date { calendar.date(from: DateComponents(year: 2027, month: 1, day: day, hour: hour))! }

    private func step(_ result: GoalResult?, goal: FaceGoal = .slimmer, last: Date? = nil, missing: Int = 0, weight: PersonFacts.WeightRange? = .healthy) -> NextStep {
        let plan = GoalPlan(goal: goal, kind: goal.kinds.first, start: date(1), startScans: [], action: nil)
        return NextStep(plan, result: result, lastFollowUp: last, missingScans: missing, weight: weight, next: date(29), now: date(20), calendar: calendar)
    }

    @Test func safetyAndScanQualityComeBeforeTheResult() {
        #expect(step(.confirmed(-0.003), last: date(20), missing: 2, weight: .low) == .seeDoctor)
        #expect(step(.confirmed(-0.003), last: date(20), missing: 2) == .finishSession(2))
        #expect(step(.confirmed(-0.003), last: date(20, 18)) == .sameTime)
        #expect(step(.same, goal: .evenSides, last: date(20), weight: .low) == .wait(date(29)))
    }

    @Test func theResultDecidesTheRest() {
        #expect(step(.waiting) == .wait(date(29)))
        #expect(step(.same, last: date(20)) == .wait(date(29)))
        #expect(step(.once(-0.003), last: date(20)) == .confirm)
        #expect(step(.confirmed(-0.003), last: date(20)) == .decide)
        // Skin is compared by eye, so one scan is enough.
        #expect(step(nil, goal: .lessRedness, missing: 2) == .wait(date(29)))
        let plan = GoalPlan(goal: .slimmer, kind: .jawWidth, start: date(1), startScans: [], action: nil)
        #expect(NextStep(plan, result: .same, lastFollowUp: nil, missingScans: 0, weight: nil, next: date(29), now: date(29), calendar: calendar) == .scanNow)
    }

    @Test func timeOfDayWorksAcrossMidnight() {
        let plan = GoalPlan(goal: .slimmer, kind: .jawWidth, start: date(1, 23), startScans: [], action: nil)
        #expect(plan.isSameTime(date(5, 1), calendar: calendar) && plan.isSameTime(date(5, 20), calendar: calendar))
        #expect(!plan.isSameTime(date(5, 3), calendar: calendar) && !plan.isSameTime(date(5, 11), calendar: calendar))
    }

    @Test func straySessionWithinShortestGapIsNotTrackedByGoal() {
        let start = date(1, 9)
        let stray = date(1, 14) // 5 hours after start (< 20h shortestGap)
        let followUp = date(10, 9)
        let strayAfterFollowUp = date(10, 14)
        let plan = GoalPlan(goal: .slimmer, kind: .jawWidth, start: start, startScans: [], action: nil)
        #expect(plan.tracksSession(at: start, among: []))
        #expect(!plan.tracksSession(at: stray, among: [stray]))
        #expect(plan.tracksSession(at: followUp, among: [stray, followUp]))
        #expect(!plan.tracksSession(at: strayAfterFollowUp, among: [stray, followUp, strayAfterFollowUp]))
    }
}
