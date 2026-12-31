import FaceCore
import Foundation

/// Texts of a goal. The advice for skin comes from the Learn topics, so that both say the same.
extension FaceGoal {
    var title: String {
        switch self {
        case .slimmer: "Slimmer face"
        case .evenSides: "Left and right more equal"
        case .lessRedness: "Less redness"
        case .fewerSpots: "Lighter dark spots"
        }
    }

    var symbol: String {
        switch self {
        case .slimmer: "arrow.right.and.line.vertical.and.arrow.left"
        case .evenSides: "arrow.left.and.right"
        case .lessRedness: "drop"
        case .fewerSpots: "circle.dotted"
        }
    }

    var short: String {
        switch self {
        case .slimmer: "Measured: face width in millimetres"
        case .evenSides: "Measured: difference between the sides"
        case .lessRedness, .fewerSpots: "By eye: photos side by side"
        }
    }

    var topic: GuideTopic {
        switch self {
        case .slimmer: .changes
        case .evenSides: .symmetry
        case .lessRedness: .redness
        case .fewerSpots: .spots
        }
    }

    private static let weightLoss = Advice(text: "Lose extra weight slowly, about 0.5 to 1 kg each week.", evidence: .doctors)

    /// Things to try. Weight loss is offered only when height and weight show extra weight.
    func actions(_ range: PersonFacts.WeightRange?) -> [Advice] {
        switch self {
        case .slimmer:
            (range == .high ? [Self.weightLoss] : []) + [
                Advice(text: "Less alcohol and salt, and regular sleep. This can reduce swelling.", evidence: .doctors),
                Advice(text: "Ask a dentist about teeth grinding or a tight jaw. A strong chewing muscle can make the lower face wider.", evidence: .doctors),
            ]
        case .evenSides:
            [Advice(text: "Ask a dentist or orthodontist if your jaw hurts, clicks, or your teeth do not meet well.", evidence: .doctors)]
        case .lessRedness, .fewerSpots: topic.content.advice
        }
    }

    /// What to know before starting.
    var facts: [Advice] {
        switch self {
        case .slimmer:
            [Advice(text: "Do not expect a large number. In 23 people with large weight loss, most measured distances in the face changed by only 1 to 3 mm.", evidence: .studied),
             Advice(text: "In a study, other people noticed a weight change in a face from about 3.5 kg in women and 4 kg in men of average height.", evidence: .studied),
             Advice(text: "Face exercises and \"mewing\" are not proven to make a face slimmer.", evidence: .unproven)]
        case .evenSides:
            [Advice(text: "Every face has differences. In larger studies, symmetry had almost no effect on attractiveness.", evidence: .studied),
             Advice(text: "Chewing on the other side, or sleeping on the back, is not proven to make a face more equal.", evidence: .unproven)]
        case .lessRedness:
            [Advice(text: "The app gives no number here. In 11 scans of one person on one day, the red share of the cheeks went from 8% to 45%.", evidence: .practical)]
        case .fewerSpots:
            [Advice(text: "The app gives no number here, because the result differs too much between scans of one day. Marks after a pimple often need 6 to 12 months to fade.", evidence: .practical)]
        }
    }

    var sources: [(name: String, url: String)] {
        switch self {
        case .slimmer:
            [("When others notice weight change (Re & Rule, 2016)", "https://doi.org/10.1177/1948550615599829"),
             ("Tips to lose weight, NHS", "https://www.nhs.uk/live-well/healthy-weight/managing-your-weight/tips-to-help-you-lose-weight/"),
             ("Limits for extra weight, WHO", "https://www.who.int/news-room/fact-sheets/detail/obesity-and-overweight"),
             ("Usual weight range, MedlinePlus", "https://medlineplus.gov/ency/article/007196.htm"),
             ("Weight limits by background, NHS", "https://www.nhs.uk/conditions/overweight-and-obesity/"),
             ("Face after large weight loss", "https://doi.org/10.1016/j.jcms.2020.05.010"),
             ("Large chewing muscle, review", "https://pmc.ncbi.nlm.nih.gov/articles/PMC11860558/"),
             ("Facial swelling, Cleveland Clinic", "https://my.clevelandclinic.org/health/symptoms/facial-swelling"),
             ("Teeth grinding, NHS", "https://www.nhs.uk/symptoms/teeth-grinding/"),
             ("Study of face exercises", "https://pmc.ncbi.nlm.nih.gov/articles/PMC5885810/")]
        case .evenSides, .lessRedness, .fewerSpots: topic.content.sources
        }
    }
}

extension NextStep {
    /// What to do, why, and what the advice is based on. `plan` is nil before a goal is chosen.
    func text(_ plan: GoalPlan?, next: Date) -> (title: String, reason: String, evidence: Advice.Evidence) {
        let day = next.formatted(.dateTime.weekday(.wide).day().month(.wide)), scans = plan?.kind == nil ? "a scan" : "three scans"
        return switch self {
        case .seeDoctor:
            ("Pause this goal and talk to a doctor", "Your weight is below the usual range for your height. A slimmer face is not a good goal now.", .doctors)
        case .finishSession(let count):
            ("Make \(count) more \(count == 1 ? "scan" : "scans") now", "The average of three scans has an error about 40% smaller than one scan.", .practical)
        case .sameTime:
            ("Scan again at about \((plan?.start ?? next).formatted(date: .omitted, time: .shortened))",
             "The last session was at another time of day than the start. In a study, skin was thicker in the morning than in the afternoon.", .studied)
        case .scanNow: ("Make \(scans) now", "Your next scan is due. Use the same place and light as at the start.", .practical)
        case .wait: ("Keep going. Scan again on \(day)", "Earlier scans mostly show noise. Then make \(scans).", .practical)
        case .confirm: ("Scan again on another day", "One session can be chance. Make three scans within one hour, tomorrow or later.", .practical)
        case .decide: ("Decide: keep this goal or end it", "The change was seen on two days. To keep following it, scan again on \(day).", .practical)
        }
    }
}
