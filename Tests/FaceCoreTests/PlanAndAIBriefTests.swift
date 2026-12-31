import Foundation
import Testing
@testable import FaceCore

struct PlanAndAIBriefTests {
    private func sampleEstimates() throws -> [MeasurementKind: Estimate] {
        [
            .faceWidth: try #require(Estimate(.faceWidth, [0.132, 0.132, 0.132])),
            .jawWidth: try #require(Estimate(.jawWidth, [0.118, 0.118, 0.118])),
            .eyeDistance: try #require(Estimate(.eyeDistance, [0.0316, 0.0316, 0.0316])),
            .outerEyeDistance: try #require(Estimate(.outerEyeDistance, [0.0843, 0.0843, 0.0843])),
            .noseWidth: try #require(Estimate(.noseWidth, [0.032, 0.032, 0.032])),
            .chinShift: try #require(Estimate(.chinShift, [-0.0028, -0.0028, -0.0028]))
        ]
    }

    @Test func underweightPlanNeverSuggestsWeightLossAndWarnsUser() throws {
        let person = PersonFacts(birthYear: 1995, height: 180)
        let plan = FacePlan(estimates: try sampleEstimates(), form: nil, person: person, weight: 55, year: 2026)
        #expect(!plan.steps.contains { $0.id == "face-weight" })
        #expect(plan.watchOut.lowercased().contains("doctor"))
        #expect(plan.headline.lowercased().contains("not"))
    }

    @Test func highWeightAdultGetsSteadyWeightStepAndMinorDoesNot() throws {
        let adult = PersonFacts(birthYear: 1990, height: 180)
        let adultPlan = FacePlan(estimates: try sampleEstimates(), form: nil, person: adult, weight: 90, year: 2026)
        #expect(adultPlan.steps(in: .face).contains { $0.id == "face-weight" })

        let minor = PersonFacts(birthYear: 2012, height: 170)
        let minorPlan = FacePlan(estimates: try sampleEstimates(), form: nil, person: minor, weight: 85, year: 2026)
        #expect(!minorPlan.steps(in: .face).contains { $0.id == "face-weight" })
    }

    @Test func everyStepHasValidSourceAndFocusesActivateTargetedAdvice() throws {
        let form = FaceForm(length: 1.15, forehead: 0.90, jaw: 0.90, chin: 0.72)
        let allFocuses = Set(PlanFocus.allCases)
        let plan = FacePlan(estimates: try sampleEstimates(), form: form, hairThickness: 0.006,
                            person: PersonFacts(birthYear: 1990, height: 175), weight: 75, year: 2026, focuses: allFocuses)
        for area in PlanArea.allCases {
            #expect(!plan.steps(in: area).isEmpty, "Missing steps for \(area)")
        }
        for step in plan.steps {
            #expect(!step.title.isEmpty && !step.detail.isEmpty)
            if step.evidence == .style {
                #expect(step.sourceURL == nil && step.sourceName == nil, "Style convention \(step.id) should not attach an unrelated clinical citation")
            } else {
                let raw = try #require(step.sourceURL, "Missing sourceURL on \(step.id)")
                #expect(URL(string: raw)?.scheme == "https", "Invalid URL: \(raw)")
                #expect(!(step.sourceName ?? "").isEmpty, "Missing sourceName on \(step.id)")
            }
        }
        #expect(plan.steps(in: .skin).contains { $0.id == "skin-redness" })
        #expect(plan.steps(in: .skin).contains { $0.id == "skin-spots" })
        #expect(plan.steps(in: .skin).contains { $0.id == "skin-lines" })
        #expect(plan.steps(in: .hair).contains { $0.id == "hair-thinning" })
        #expect(plan.steps(in: .hair).contains { $0.id == "hair-beard" && $0.tryBeard == .short })
        #expect(plan.steps(in: .hair).contains { $0.id == "hair-framing" && $0.tryHair == .quiff && $0.evidence == .style })
        #expect(plan.steps(in: .skip).count == 3)
    }

    @Test func chinShiftAboveFourMillimetresAddsDentalCheck() throws {
        var estimates = try sampleEstimates()
        estimates[.chinShift] = Estimate(.chinShift, [0.006, 0.006, 0.006])
        let plan = FacePlan(estimates: estimates, form: nil)
        #expect(plan.steps(in: .face).contains { $0.id == "face-jaw" })
    }

    @Test func aiBriefProducesValidJsonAndGuardedMarkdown() throws {
        let estimates = try sampleEstimates()
        let form = FaceForm(length: 1.40, forehead: 0.92, jaw: 0.86, chin: 0.66)
        let card = CardCheck(Array(repeating: CardCheck.Sample(long: 0.0858, short: 0.0541), count: 30))
        let brief = AIBrief(
            date: Date(timeIntervalSince1970: 1_767_114_000),
            scansInSession: 3,
            estimates: estimates,
            referencePeople: .men,
            person: PersonFacts(birthYear: 1990, height: 178),
            weight: 76,
            conditions: [.beard],
            focuses: [.redness, .hairThinning],
            form: form,
            cardCheck: card
        )
        let encoded = try brief.json()
        let decoded = try JSONDecoder().decode(AIBrief.self, from: Data(encoded.utf8))
        #expect(decoded == brief)
        #expect(decoded.schemaVersion == 1)
        #expect(decoded.faceShape?.closest == "Oval")
        #expect(decoded.measurements.contains { $0.id == "eyeDistance" && $0.adultPercentile != nil })
        #expect(decoded.cameraScaleErrorPercent != nil)

        let markdown = brief.markdownPrompt()
        #expect(markdown.contains("# Face Scan AI Brief"))
        #expect(markdown.contains("Do not recommend unproven methods"))
        #expect(markdown.contains("Face width at the cheeks"))
        #expect(markdown.contains("No photos or personal identity"))

        let compact = brief.compactContext()
        #expect(compact.count < 1200)
        #expect(compact.contains("Oval"))
        #expect(compact.contains("Redness"))
        #expect(brief.notableBalance.contains { $0.id == "chinShift" && $0.side == "right" })
    }

    @Test func aiBriefUsesLocalCalendarDateNotUTC() throws {
        // 2026-12-30 18:05 MST (-07:00) is 2026-12-31 01:05 UTC.
        var mst = Calendar(identifier: .gregorian)
        mst.timeZone = try #require(TimeZone(secondsFromGMT: -7 * 3600))
        let components = DateComponents(year: 2026, month: 12, day: 30, hour: 18, minute: 5)
        let evening = try #require(mst.date(from: components))
        let brief = AIBrief(date: evening, scansInSession: 1, estimates: [:], calendar: mst)
        #expect(brief.scanDate == "2026-12-30")
        #expect(brief.markdownPrompt().contains("No facial measurements were found in this session."))
        #expect(!brief.markdownPrompt().contains("| Measurement | Value |"))
    }

    @Test func aiBriefIncludesConfirmedChangesAndHidesMinorPercentiles() throws {
        var earlier = try sampleEstimates()
        var later = earlier
        // Increase faceWidth by 6 mm (well above multiple-comparison threshold) and leave noseWidth noise tiny.
        later[.faceWidth] = Estimate(.faceWidth, [0.138, 0.138, 0.138])
        earlier[.noseWidth] = Estimate(.noseWidth, [0.032, 0.032, 0.032])
        later[.noseWidth] = Estimate(.noseWidth, [0.0322, 0.0322, 0.0322])

        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        let oldDate = try #require(utc.date(from: DateComponents(year: 2026, month: 11, day: 1, hour: 10)))
        let newDate = try #require(utc.date(from: DateComponents(year: 2026, month: 12, day: 30, hour: 10)))

        let brief = AIBrief(
            date: newDate,
            scansInSession: 3,
            estimates: later,
            person: PersonFacts(birthYear: 2012, height: 170),
            earlierDate: oldDate,
            earlierEstimates: earlier,
            calendar: utc
        )
        #expect(brief.earlierScanDate == "2026-11-01")
        #expect(brief.confirmedChanges.contains { $0.id == "faceWidth" && $0.change == 6.0 })
        #expect(!brief.confirmedChanges.contains { $0.id == "noseWidth" })
        #expect(brief.measurements.allSatisfy { $0.adultPercentile == nil })
        #expect(brief.compactContext().contains("Changes since 2026-11-01"))
        #expect(brief.compactContext().contains("+6.0 mm"))
    }

    @Test func coachPromptSanitizesTriggerWordsAndScopesUnderweightRule() throws {
        let estimates = try sampleEstimates()
        let usualBrief = AIBrief(date: .now, scansInSession: 1, estimates: estimates,
                                 person: PersonFacts(birthYear: 1990, height: 178), weight: 76, focuses: [.darkSpots])
        let usualPlan = FacePlan(estimates: estimates, form: nil,
                                 person: PersonFacts(birthYear: 1990, height: 178), weight: 76, focuses: [.darkSpots])
        let usualRules = CoachPrompt.systemInstructions(brief: usualBrief)
        #expect(!usualRules.lowercased().contains("bleach"))
        #expect(!usualRules.lowercased().contains("underweight"))

        let notes = CoachPrompt.stepNotes(usualPlan)
        #expect(!notes.lowercased().contains("bleach"))
        #expect(!notes.lowercased().contains("jaw pain"))
        #expect(notes.contains("harsh skin-lightening products"))

        let lowBrief = AIBrief(date: .now, scansInSession: 1, estimates: estimates,
                               person: PersonFacts(birthYear: 1995, height: 180), weight: 55)
        let lowRules = CoachPrompt.systemInstructions(brief: lowBrief)
        #expect(lowRules.lowercased().contains("never suggest slimming"))
    }

    @Test func coachSummaryParserHandlesMarkdownBulletsAndRejectsSoftRefusals() throws {
        let estimates = try sampleEstimates()
        let brief = AIBrief(date: .now, scansInSession: 1, estimates: estimates, focuses: [.darkSpots, .beard])
        let plan = FacePlan(estimates: estimates, form: nil, focuses: [.darkSpots, .beard])
        let fallback = CoachPrompt.fallbackSummary(brief: brief, plan: plan)
        #expect(fallback.usedFallback)
        #expect(fallback.morning.lowercased().contains("tinted spf"))
        #expect(fallback.hairTip.lowercased().contains("beard"))

        let raw = """
        - **Takeaway:** Oval-leaning balance with dark spots and beard focus.
        - **Morning:** Gentle wash, moisturizer, and tinted SPF 30+ daily.
        - **Night:** Use retinoid or vitamin C and avoid picking spots.
        - **Hair:** Style tip: balanced lengths and clean beard neck line.
        - **Skip:** Skip jaw-chewing gum, mewing, and harsh lightening creams.
        """
        let parsed = try #require(CoachPrompt.parseSummary(raw, fallback: fallback))
        #expect(!parsed.usedFallback)
        #expect(parsed.takeaway == "Oval-leaning balance with dark spots and beard focus.")
        #expect(parsed.skipOne.contains("jaw-chewing gum"))

        let refused = "I'm sorry, I can't answer questions about skipping unproven methods."
        #expect(CoachPrompt.isSoftRefusal(refused))
        #expect(CoachPrompt.parseSummary(refused, fallback: fallback) == nil)
    }
}
