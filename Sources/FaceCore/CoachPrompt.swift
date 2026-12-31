import Foundation

/// Short structured plan summary shown at the top of the Plan screen.
public struct CoachSummary: Sendable, Equatable {
    public let takeaway: String
    public let morning: String
    public let night: String
    public let hairTip: String
    public let skipOne: String
    public let usedFallback: Bool

    public init(takeaway: String, morning: String, night: String, hairTip: String, skipOne: String, usedFallback: Bool = false) {
        self.takeaway = takeaway
        self.morning = morning
        self.night = night
        self.hairTip = hairTip
        self.skipOne = skipOne
        self.usedFallback = usedFallback
    }
}

/// Pure-Swift prompt formatting, safety-friendly wording, response parsing, and verified fallback
/// for Apple's on-device FoundationModels session.
public enum CoachPrompt {
    /// Positive, clear instructions that avoid confusing small on-device models into refusing "what to skip" questions.
    public static func systemInstructions(brief: AIBrief) -> String {
        var lines = [
            "You are a calm, helpful on-device guide inside a 3D face scan app.",
            "Your job is to summarize and explain the app's verified measurements and daily care notes in simple, plain English with short sentences.",
            "Use only the provided scan facts and care notes. Do not invent measurements, studies, or clinical diagnoses.",
            "When summarizing or answering what to skip, calmly explain why trends in the skip notes (such as jaw-chewing gum, mewing, face yoga, harsh lightening products, or daily scans) lack proof.",
            "Label haircut, beard, and glasses shape ideas as style tips rather than scientific rules.",
            "Note that eye-center spacing is an estimate from eye openings, not an optician measurement for prescription lenses."
        ]
        if brief.weightRange == "underweight" {
            lines.append("The user's weight is below the usual range for their height, so focus strictly on gentle skin and hair care and never suggest slimming or weight reduction.")
        }
        return lines.joined(separator: "\n")
    }

    /// Extra-neutral instructions used only if a user's custom phrasing triggers a safety retry.
    public static func minimalInstructions(brief: AIBrief) -> String {
        var text = "You summarize safe, general skin, hair, and eyewear fit notes from a 3D scan app in 3 short plain-English bullet points. Stick strictly to the notes provided and do not give medical diagnoses."
        if brief.weightRange == "underweight" {
            text += " Focus only on gentle skin and hair care."
        }
        return text
    }

    /// Replaces raw safety-classifier trigger words (like "bleach" or "pain") with calm, accurate equivalents
    /// strictly inside prompts sent to the on-device language model. User-facing FacePlan cards keep their full text.
    public static func sanitizeForModel(_ text: String) -> String {
        let replacements: [(String, String)] = [
            ("Bleach damages skin.", "Harsh lightening products can irritate and damage skin."),
            ("Bleach damages skin", "Harsh lightening products can irritate and damage skin"),
            ("skin bleach", "harsh skin-lightening products"),
            ("bleach", "harsh lightening products"),
            ("do not smoke", "avoid tobacco smoke"),
            ("jaw pain", "jaw discomfort")
        ]
        var result = text
        for (target, replacement) in replacements {
            result = result.replacingOccurrences(of: target, with: replacement, options: .caseInsensitive)
        }
        return result
    }

    public static func stepNotes(_ plan: FacePlan, areas: Set<PlanArea>? = nil) -> String {
        let filtered = areas.map { allowed in plan.steps.filter { allowed.contains($0.area) } } ?? plan.steps
        return filtered.map { step in
            let tag = step.schedule.map { "\(step.area.rawValue) - \($0)" } ?? "\(step.area.rawValue) - \(step.evidence.rawValue)"
            return "[\(tag)] \(sanitizeForModel(step.title)): \(sanitizeForModel(step.detail))"
        }.joined(separator: "\n")
    }

    /// Plain-text 5-line prompt so Apple's `.permissiveContentTransformations` guardrail mode remains active
    /// (FoundationModels falls back to strict default guardrails when using `@Generable`).
    public static func summarizePrompt(brief: AIBrief, plan: FacePlan, minimal: Bool = false) -> String {
        let intro = minimal
            ? "Summarize the care notes below into exactly 5 short plain-English lines using these exact labels:"
            : """
              Summarize the scan facts and verified care notes below into exactly 5 very short plain-English lines.
              Tailor Morning, Night, and Hair to the user's face shape and selected focus areas.
              Use these exact 5 labels, one short sentence per line (under 18 words each):
              """
        return """
        \(intro)
        Takeaway: <1 short sentence on face shape and main focus>
        Morning: <1 short morning skin step>
        Night: <1 short night skin step>
        Hair: <1 short haircut or beard style tip, calling it a style tip>
        Skip: <1 short unproven trend from the Skip notes to avoid>

        SCAN FACTS:
        \(sanitizeForModel(brief.compactContext()))

        VERIFIED CARE NOTES:
        \(stepNotes(plan))
        """
    }

    public static func askPrompt(question: String, brief: AIBrief, plan: FacePlan, minimal: Bool = false) -> String {
        let cleanQuestion = minimal ? sanitizeForModel(question) : question
        if minimal {
            let areas = relevantAreas(for: cleanQuestion)
            return """
            Give a calm, brief educational reply in 3 short bullet points using only the scan facts and verified notes below.

            SCAN FACTS:
            \(sanitizeForModel(brief.compactContext()))

            VERIFIED NOTES:
            \(stepNotes(plan, areas: areas))

            QUESTION:
            \(cleanQuestion)
            """
        }
        return """
        Answer the user's question directly in 3 short bullet points using simple plain English.
        Use the user's actual measurements, face shape, and selected focus areas—explain what the numbers mean instead of just repeating labels.
        Match every number to its exact label in SCAN FACTS; never swap cheek width with lower-face or mouth width.
        For glasses or VR fit, include frame width range, temple width, nose bridge, and the eye-center spacing number (noting eye-center spacing is an estimate from eye openings; see an optician for prescription lenses).
        For haircut or beard questions, mention the user's face shape and top hair thickness, and call it a style tip.
        For "what to skip" questions, list the unproven trends from the Skip notes and why studies do not support them.
        Use only the scan facts and verified care notes below.

        SCAN FACTS:
        \(sanitizeForModel(brief.compactContext()))

        VERIFIED CARE NOTES:
        \(stepNotes(plan))

        USER QUESTION:
        \(cleanQuestion)
        """
    }

    /// Parses the 5-line labeled response from the on-device model. Returns nil if the model refused or produced fewer than 3 valid lines.
    public static func parseSummary(_ raw: String, fallback: CoachSummary) -> CoachSummary? {
        if isSoftRefusal(raw) { return nil }
        var fields: [String: String] = [:]
        for line in raw.components(separatedBy: .newlines) {
            var cleaned = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if cleaned.isEmpty { continue }
            // Strip leading list markers (-, •, *, 1.)
            while let first = cleaned.first, first == "-" || first == "•" || first == "*" {
                cleaned.removeFirst()
                cleaned = cleaned.trimmingCharacters(in: .whitespaces)
            }
            if let dot = cleaned.firstIndex(of: "."), cleaned[..<dot].allSatisfy(\.isNumber), cleaned.distance(from: cleaned.startIndex, to: dot) <= 2 {
                cleaned = String(cleaned[cleaned.index(after: dot)...]).trimmingCharacters(in: .whitespaces)
            }
            // Strip inline bold markers so "**Takeaway:** foo" parses cleanly
            cleaned = cleaned.replacingOccurrences(of: "**", with: "")
            guard let colon = cleaned.firstIndex(of: ":") else { continue }
            let rawKey = cleaned[..<colon].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let value = cleaned[cleaned.index(after: colon)...]
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
            guard !value.isEmpty, !isSoftRefusal(value) else { continue }

            if rawKey.contains("takeaway") || rawKey == "summary" || rawKey == "overview" {
                fields["takeaway"] = value
            } else if rawKey.contains("morning") || rawKey == "am" {
                fields["morning"] = value
            } else if rawKey.contains("night") || rawKey.contains("evening") || rawKey == "pm" {
                fields["night"] = value
            } else if rawKey.contains("hair") || rawKey.contains("beard") || rawKey.contains("style") {
                fields["hair"] = value
            } else if rawKey.contains("skip") || rawKey.contains("avoid") {
                fields["skip"] = value
            }
        }
        guard fields.count >= 3 else { return nil }
        return CoachSummary(
            takeaway: fields["takeaway"] ?? fallback.takeaway,
            morning: fields["morning"] ?? fallback.morning,
            night: fields["night"] ?? fallback.night,
            hairTip: fields["hair"] ?? fallback.hairTip,
            skipOne: fields["skip"] ?? fallback.skipOne,
            usedFallback: false
        )
    }

    /// Detects built-in refusal replies that `.permissiveContentTransformations` can emit as plain text instead of throwing.
    public static func isSoftRefusal(_ text: String) -> Bool {
        let lower = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lower.isEmpty { return true }
        let markers = [
            "i'm sorry, i can't",
            "i'm sorry, i cannot",
            "i cannot assist with",
            "i can't assist with",
            "i can't answer questions about",
            "i cannot answer questions about",
            "i can't help with that",
            "i cannot help with that",
            "as an ai language model"
        ]
        return markers.contains { lower.contains($0) }
    }

    /// Deterministic verified summary built directly from FacePlan if the on-device model cannot answer.
    public static func fallbackSummary(brief: AIBrief, plan: FacePlan) -> CoachSummary {
        let skin = plan.steps(in: .skin)
        let morningStep = skin.first { $0.schedule == "Morning" } ?? skin.first
        let nightStep = skin.first { $0.schedule == "Night" } ?? skin.last
        let hairStep = plan.steps(in: .hair).first { $0.id == "hair-framing" } ?? plan.steps(in: .hair).first

        let morningText: String
        if brief.focuses.contains(PlanFocus.darkSpots.rawValue) {
            morningText = "Gentle wash, moisturizer, and tinted SPF 30+ with iron oxide daily."
        } else {
            morningText = morningStep.map { "\($0.title) every morning." } ?? "Gentle wash, moisturizer, and broad-spectrum SPF 30+ daily."
        }

        let nightText = nightStep.map { "\($0.title)." } ?? "Gentle cleanser and moisturizer at night."
        let hairText: String
        if let hairStep {
            let beardAddon = brief.focuses.contains(PlanFocus.beard.rawValue) ? " Keep beard cheek and neck lines clean." : ""
            hairText = "Style tip: \(hairStep.title.lowercased()).\(beardAddon)"
        } else {
            hairText = "Style tip: preview lengths on your 3D head before a haircut."
        }

        return CoachSummary(
            takeaway: plan.headline,
            morning: morningText,
            night: nightText,
            hairTip: hairText,
            skipOne: "Skip jaw-chewing gum, mewing, face yoga, harsh lightening creams, and daily scans.",
            usedFallback: true
        )
    }

    private static func relevantAreas(for question: String) -> Set<PlanArea> {
        let q = question.lowercased()
        var areas: Set<PlanArea> = []
        if q.contains("skin") || q.contains("spot") || q.contains("red") || q.contains("spf") || q.contains("sun") || q.contains("retinol") || q.contains("line") || q.contains("bleach") || q.contains("lightening") {
            areas.insert(.skin)
        }
        if q.contains("hair") || q.contains("cut") || q.contains("barber") || q.contains("beard") || q.contains("thin") || q.contains("scalp") {
            areas.insert(.hair)
        }
        if q.contains("skip") || q.contains("avoid") || q.contains("gum") || q.contains("mew") || q.contains("yoga") || q.contains("myth") || q.contains("fad") {
            areas.insert(.skip)
        }
        if q.contains("face") || q.contains("jaw") || q.contains("chin") || q.contains("puff") || q.contains("swell") || q.contains("weight") || q.contains("scan") {
            areas.insert(.face)
        }
        return areas.isEmpty ? Set(PlanArea.allCases) : areas
    }
}
