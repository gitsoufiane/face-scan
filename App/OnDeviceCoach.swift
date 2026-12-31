import FaceCore
import Foundation

#if canImport(FoundationModels)
import FoundationModels
#endif

/// Runs Apple's on-device language model (iOS 26+) strictly grounded in the scan brief and verified plan.
/// Zero data leaves the iPhone. Uses permissive content-transformation guardrails on plain-text output
/// so vetted skin/hair/skip care notes do not trigger false-positive refusals.
enum OnDeviceCoach {
    enum Availability: Sendable, Equatable {
        case ready
        case unavailable(String)
    }

    static var availability: Availability {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            switch SystemLanguageModel.default.availability {
            case .available:
                return .ready
            case .unavailable(let reason):
                return .unavailable(reasonText(reason))
            }
        }
        #endif
        return .unavailable("On-device AI needs iOS 26 or newer on an Apple Intelligence iPhone.")
    }

    static func summarize(brief: AIBrief, plan: FacePlan) async throws -> CoachSummary? {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            let model = SystemLanguageModel(useCase: .general, guardrails: .permissiveContentTransformations)
            guard model.isAvailable else { return nil }
            let fallback = CoachPrompt.fallbackSummary(brief: brief, plan: plan)
            let options = GenerationOptions(temperature: 0.25)

            // Attempt 1: full grounded 5-line plain-text summary (keeps .permissiveContentTransformations active).
            do {
                let session = LanguageModelSession(model: model, instructions: CoachPrompt.systemInstructions(brief: brief))
                let response = try await session.respond(
                    to: CoachPrompt.summarizePrompt(brief: brief, plan: plan),
                    options: options
                )
                if let parsed = CoachPrompt.parseSummary(response.content, fallback: fallback) {
                    return parsed
                }
            } catch {
                guard isGuardrailOrRefusal(error) else { throw error }
            }

            // Attempt 2: retry once with extra-neutral framing if the first phrasing triggered a refusal or soft refusal.
            do {
                let retrySession = LanguageModelSession(model: model, instructions: CoachPrompt.minimalInstructions(brief: brief))
                let retryResponse = try await retrySession.respond(
                    to: CoachPrompt.summarizePrompt(brief: brief, plan: plan, minimal: true),
                    options: options
                )
                if let parsed = CoachPrompt.parseSummary(retryResponse.content, fallback: fallback) {
                    return parsed
                }
            } catch {
                guard isGuardrailOrRefusal(error) else { throw error }
            }

            // Deterministic verified fallback so Summarize never dead-ends on a safety false positive.
            return fallback
        }
        #endif
        return nil
    }

    static func ask(_ question: String, brief: AIBrief, plan: FacePlan) async throws -> String? {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            let model = SystemLanguageModel(useCase: .general, guardrails: .permissiveContentTransformations)
            guard model.isAvailable else { return nil }
            let trimmed = question.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            let options = GenerationOptions(temperature: 0.3)

            // Attempt 1: full grounded Q&A under permissive content transformations.
            do {
                let session = LanguageModelSession(model: model, instructions: CoachPrompt.systemInstructions(brief: brief))
                let response = try await session.respond(
                    to: CoachPrompt.askPrompt(question: trimmed, brief: brief, plan: plan),
                    options: options
                )
                let text = response.content.trimmingCharacters(in: .whitespacesAndNewlines)
                if !CoachPrompt.isSoftRefusal(text) {
                    return text
                }
            } catch {
                guard isGuardrailOrRefusal(error) else { throw error }
            }

            // Attempt 2: retry once with scoped, sanitized notes and neutral educational framing.
            let retrySession = LanguageModelSession(model: model, instructions: CoachPrompt.minimalInstructions(brief: brief))
            let retryResponse = try await retrySession.respond(
                to: CoachPrompt.askPrompt(question: trimmed, brief: brief, plan: plan, minimal: true),
                options: options
            )
            let retryText = retryResponse.content.trimmingCharacters(in: .whitespacesAndNewlines)
            if CoachPrompt.isSoftRefusal(retryText) {
                throw SoftRefusalError()
            }
            return retryText
        }
        #endif
        return nil
    }

    static func friendlyError(_ error: Error) -> String {
        if error is SoftRefusalError {
            return "On-device AI could not answer that phrasing. Try rephrasing, or use the verified steps below."
        }
        #if canImport(FoundationModels)
        if #available(iOS 27.0, *), let modelError = error as? LanguageModelError {
            switch modelError {
            case .guardrailViolation, .refusal:
                return "On-device AI could not answer that phrasing. Try rephrasing, or use the verified steps below."
            case .contextSizeExceeded:
                return "Too much scan context for one on-device reply. Try a shorter question."
            case .timeout:
                return "On-device AI took too long to respond. Try again."
            default:
                break
            }
        } else if #available(iOS 26.0, *), let genError = error as? LanguageModelSession.GenerationError {
            switch genError {
            case .guardrailViolation, .refusal:
                return "On-device AI could not answer that phrasing. Try rephrasing, or use the verified steps below."
            case .exceededContextWindowSize:
                return "Too much scan context for one on-device reply. Try a shorter question."
            default:
                break
            }
        }
        #endif
        return "On-device AI could not run right now: \(error.localizedDescription)"
    }

    private struct SoftRefusalError: Error {}

    private static func isGuardrailOrRefusal(_ error: Error) -> Bool {
        #if canImport(FoundationModels)
        if #available(iOS 27.0, *), let modelError = error as? LanguageModelError {
            switch modelError {
            case .guardrailViolation, .refusal:
                return true
            default:
                return false
            }
        } else if #available(iOS 26.0, *), let genError = error as? LanguageModelSession.GenerationError {
            switch genError {
            case .guardrailViolation, .refusal:
                return true
            default:
                return false
            }
        }
        #endif
        return false
    }

    #if canImport(FoundationModels)
    @available(iOS 26.0, *)
    private static func reasonText(_ reason: SystemLanguageModel.Availability.UnavailableReason) -> String {
        switch reason {
        case .deviceNotEligible:
            "This device does not support Apple Intelligence. Use Copy for AI instead."
        case .appleIntelligenceNotEnabled:
            "Turn on Apple Intelligence in Settings to use on-device AI, or use Copy for AI."
        case .modelNotReady:
            "On-device AI model is still preparing on this iPhone. Try again shortly."
        @unknown default:
            "On-device AI is currently unavailable. Use Copy for AI instead."
        }
    }
    #endif
}
