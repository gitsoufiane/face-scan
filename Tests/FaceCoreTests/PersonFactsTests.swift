import Foundation
import Testing
@testable import FaceCore

struct PersonFactsTests {
    @Test func ageDecidesIfTheComparisonFits() {
        #expect(PersonFacts().comparison(in: 2026) == .fits)
        #expect(PersonFacts(birthYear: 2009).comparison(in: 2026) == .tooYoung)
        #expect(PersonFacts(birthYear: 2008).comparison(in: 2026) == .fits)
        #expect(PersonFacts(birthYear: 1986).comparison(in: 2026) == .fits)
        #expect(PersonFacts(birthYear: 1985).comparison(in: 2026) == .olderThanDatabase)
    }

    @Test func noticeableWeightFollowsTheHeight() throws {
        // The study names about 3.5 kg for women and 4 kg for men of average height.
        #expect(abs(try #require(PersonFacts(height: 163).noticeableWeightChange) - 3.53) < 0.01)
        #expect(abs(try #require(PersonFacts(height: 175).noticeableWeightChange) - 4.07) < 0.01)
        #expect(PersonFacts().noticeableWeightChange == nil)
        #expect(PersonFacts(height: 17).noticeableWeightChange == nil)
    }

    @Test func missingFactsAreStoredAsMissing() throws {
        let copy = try JSONDecoder().decode(PersonFacts.self, from: JSONEncoder().encode(PersonFacts(height: 180)))
        #expect(copy == PersonFacts(height: 180) && copy.birthYear == nil)
    }
}
