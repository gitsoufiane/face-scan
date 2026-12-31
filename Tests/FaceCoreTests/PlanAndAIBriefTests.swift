import CoreGraphics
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

    @Test func measurementMutabilityAndClinicalReferencesAreConsistent() throws {
        let changeable = MeasurementKind.allCases.filter { $0.mutability == .softTissue }
        #expect(Set(changeable) == [.faceWidth, .jawWidth, .underEyeBalance, .cheekBalance, .jawBalance])
        #expect(MeasurementKind.eyeDistance.mutability == .fixedStructure)
        #expect(MeasurementKind.profileAngle.mutability == .fixedStructure)
        #expect(MeasurementKind.chinShift.mutability == .fixedStructure)

        let profileRef = try #require(MeasurementKind.profileAngle.clinicalReference)
        #expect(profileRef.range == 164...172)
        #expect(URL(string: profileRef.sourceURL)?.scheme == "https")

        let upperRef = try #require(MeasurementKind.upperLip.clinicalReference)
        let lowerRef = try #require(MeasurementKind.lowerLip.clinicalReference)
        #expect(upperRef.range.lowerBound < lowerRef.range.lowerBound)
        #expect(upperRef.sourceURL == "https://pubmed.ncbi.nlm.nih.gov/5238879/")
        #expect(lowerRef.sourceURL == "https://pubmed.ncbi.nlm.nih.gov/5238879/")
    }

    @Test func healthScoreSumsTo100AndRecommendsHighestNextBoost() throws {
        let empty = HealthScore(habits: [], hasCardCheck: false, scansInSession: 1, hasConsistentLightOrFollowUp: false, hasPhotos: false)
        #expect(empty.maxTotal == 100)
        #expect(empty.maxCarePoints == 70)
        #expect(empty.maxAccuracyPoints == 30)
        #expect(empty.total == 0)
        #expect(empty.nextBoost?.contains("SPF") == true)

        let encoded = CareHabit.encode([.spf, .produce])
        #expect(CareHabit.decode(encoded) == [.spf, .produce])

        let partial = HealthScore(habits: [.spf, .produce], hasCardCheck: true, scansInSession: 2, hasConsistentLightOrFollowUp: false, hasPhotos: true)
        #expect(partial.carePoints == 35)
        #expect(partial.accuracyPoints == 20)
        #expect(partial.total == 55)

        let full = HealthScore(habits: Set(CareHabit.allCases), hasCardCheck: true, scansInSession: 3, hasConsistentLightOrFollowUp: true, hasPhotos: true)
        #expect(full.total == 100)
        #expect(full.nextBoost == nil)

        // Verify Whitehead 2012 dietary skin step is present in FacePlan and healthScore flows into AIBrief.
        let plan = FacePlan(estimates: try sampleEstimates(), form: nil)
        #expect(plan.steps(in: .skin).contains { $0.id == "skin-diet" && $0.sourceURL?.contains("22412966") == true })

        let brief = AIBrief(date: .now, scansInSession: 3, estimates: try sampleEstimates(), healthScore: partial.total, activeHabits: [.spf, .produce])
        #expect(brief.healthScore == 55)
        #expect(brief.compactContext().contains("55/100"))
    }

    @Test func scanLightEvaluatesComparesAndSamplesPhotos() throws {
        #expect(ScanLight.evaluate(kelvin: 5500, lumens: 900) == .good)
        #expect(ScanLight.evaluate(kelvin: 5500, lumens: 200) == .dim)
        #expect(ScanLight.evaluate(kelvin: 2700, lumens: 800) == .veryWarm)
        #expect(ScanLight.evaluate(kelvin: 8000, lumens: 800) == .veryCool)

        let prior = ScanLight(kelvin: 5200, lumens: 900)
        #expect(ScanLight.liveMatch(currentKelvin: 5400, currentLumens: 950, previous: prior).isGood)
        #expect(!ScanLight.liveMatch(currentKelvin: 3900, currentLumens: 900, previous: prior).isGood)

        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        let late = try #require(utc.date(from: DateComponents(year: 2026, month: 12, day: 29, hour: 23, minute: 0)))
        let early = try #require(utc.date(from: DateComponents(year: 2026, month: 12, day: 30, hour: 1, minute: 0)))
        #expect(abs(ScanLight.clockHoursApart(late, early, calendar: utc) - 2.0) < 0.01)

        let goodComp = ScanLight.compare(newer: ScanLight(kelvin: 5300, lumens: 920), older: prior, newerDate: early, olderDate: late, calendar: utc)
        #expect(goodComp.match == .good)

        let badComp = ScanLight.compare(newer: ScanLight(kelvin: 3200, lumens: 900), older: prior, newerDate: early, olderDate: late, calendar: utc)
        #expect(badComp.match == .mismatch)

        // Synthetic solid-color photo sampling (warm vs cool)
        func makeSolid(r: UInt8, g: UInt8, b: UInt8) throws -> CGImage {
            let size = 64
            var bytes = [UInt8](repeating: 255, count: size * size * 4)
            for i in stride(from: 0, to: bytes.count, by: 4) {
                bytes[i] = r; bytes[i + 1] = g; bytes[i + 2] = b; bytes[i + 3] = 255
            }
            let ctx = try #require(CGContext(
                data: &bytes, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ))
            return try #require(ctx.makeImage())
        }
        let warmLight = try #require(ScanLight.fromPhoto(try makeSolid(r: 220, g: 160, b: 100)))
        let coolLight = try #require(ScanLight.fromPhoto(try makeSolid(r: 120, g: 160, b: 220)))
        let photoComp = ScanLight.compare(newer: warmLight, older: coolLight, newerDate: early, olderDate: late, calendar: utc)
        #expect(photoComp.match == .mismatch)

        // Missing or mismatched sensor-vs-photo data must never falsely report `.good`.
        let missingComp = ScanLight.compare(newer: nil, older: nil, newerDate: early, olderDate: late, calendar: utc)
        #expect(missingComp.match == .caution)
        let unmergedMixed = ScanLight.compare(newer: ScanLight(kelvin: 5200, lumens: 900), older: coolLight, newerDate: early, olderDate: late, calendar: utc)
        #expect(unmergedMixed.match == .caution)
        let mergedMixed = ScanLight.compare(newer: ScanLight(kelvin: 5200, lumens: 900).merging(warmLight), older: coolLight, newerDate: early, olderDate: late, calendar: utc)
        #expect(mergedMixed.match == .mismatch)

        #expect(ScanLight.evaluate(nil) == nil)
        #expect(ScanLight.evaluate(ScanLight()) == nil)
        #expect(ScanLight.evaluate(ScanLight(photoBrightness: 0.15, photoWarmth: 0.2)) == .dim)
        #expect(ScanLight.evaluate(ScanLight(photoBrightness: 0.55, photoWarmth: 0.2)) == .good)
    }
}
