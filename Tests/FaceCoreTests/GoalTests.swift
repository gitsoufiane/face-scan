import Foundation
import Testing
@testable import FaceCore

struct GoalTests {
    private func jaw(_ mm: Float, scans: Int = 3) -> Estimate { Estimate(.jawWidth, Array(repeating: mm / 1000, count: scans))! }

    @Test func onlyChangesAboveTheScanErrorCount() {
        #expect(GoalResult(.jawWidth, start: jaw(126), later: []) == .waiting)
        #expect(GoalResult(.jawWidth, start: jaw(126), later: [jaw(125.5)]) == .same)
        guard case .once(let change) = GoalResult(.jawWidth, start: jaw(126), later: [jaw(123)]) else { Issue.record("expected once"); return }
        #expect(abs(change + 0.003) < 1e-5)
    }

    @Test func aResultNeedsTwoSessionsThatAgree() {
        guard case .confirmed(let change) = GoalResult(.jawWidth, start: jaw(126), later: [jaw(123.5), jaw(123)]) else { Issue.record("expected confirmed"); return }
        #expect(abs(change + 0.003) < 1e-5)
        // Opposite directions, a quiet session in between, and a change that went away.
        guard case .once = GoalResult(.jawWidth, start: jaw(126), later: [jaw(129), jaw(123)]) else { Issue.record("expected once"); return }
        guard case .once = GoalResult(.jawWidth, start: jaw(126), later: [jaw(123), jaw(126), jaw(123)]) else { Issue.record("expected once"); return }
        #expect(GoalResult(.jawWidth, start: jaw(126), later: [jaw(123), jaw(126)]) == .same)
    }

    @Test func sidesCompareTheSizeOfTheDifference() {
        func chin(_ mm: Float) -> Estimate { Estimate(.chinShift, [mm / 1000, mm / 1000, mm / 1000])! }
        #expect(GoalResult(.chinShift, start: chin(-3), later: [chin(3)]) == .same)
        guard case .once(let change) = GoalResult(.chinShift, start: chin(-3), later: [chin(-1)]) else { Issue.record("expected once"); return }
        #expect(abs(change + 0.002) < 1e-5)
    }

    @Test func datesOfTheSameDayDoNotCount() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Europe/Paris"))
        let start = try #require(calendar.date(from: DateComponents(year: 2027, month: 3, day: 10, hour: 17, minute: 2)))
        let plan = GoalPlan(goal: .slimmer, kind: .jawWidth, start: start, startScans: [], action: nil)
        let sameDay = start.addingTimeInterval(3 * 3600), later = start.addingTimeInterval(20 * 86400), again = later.addingTimeInterval(3600 * 2)
        #expect(plan.counted([again, sameDay, later]) == [later])
        // Four weeks later at the same time of day, also when the clocks change.
        #expect(plan.nextScan(after: [sameDay], calendar: calendar) == calendar.date(from: DateComponents(year: 2027, month: 4, day: 7, hour: 17, minute: 2)))
        #expect(plan.nextScan(after: [later], calendar: calendar) == calendar.date(from: DateComponents(year: 2027, month: 4, day: 27, hour: 17, minute: 2)))
    }

    @Test func weightRangeNeedsAnAdultAndBothNumbers() {
        let adult = PersonFacts(birthYear: 1988, height: 180)
        #expect(adult.weightRange(59, in: 2026) == .low)
        #expect(adult.weightRange(75, in: 2026) == .healthy)
        #expect(adult.weightRange(82, in: 2026) == .high)
        #expect(adult.weightRange(nil, in: 2026) == nil && PersonFacts(birthYear: 1988).weightRange(75, in: 2026) == nil)
        #expect(PersonFacts(birthYear: 2012, height: 170).weightRange(75, in: 2026) == nil)
        #expect(PersonFacts(height: 170).weightRange(75, in: 2026) == nil)
    }

    @Test func planSurvivesSaving() throws {
        let plan = GoalPlan(goal: .evenSides, kind: .cheekBalance, start: Date(timeIntervalSince1970: 1_800_000_000), startScans: [UUID()], action: "Text", hasReminder: true)
        #expect(try JSONDecoder().decode(GoalPlan.self, from: JSONEncoder().encode(plan)) == plan)
        #expect(FaceGoal.allCases.filter { $0.kinds.isEmpty } == [.lessRedness, .fewerSpots])
    }
}
