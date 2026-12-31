import SwiftUI

enum GuideTopic: String, CaseIterable, Identifiable, Hashable {
    case faceShape, shape, symmetry, curves, redness, spots, lines, hair, changes, exercises
    var id: Self { self }
}

extension SurfaceMode {
    var guide: GuideTopic {
        switch self {
        case .photo, .head, .shape: .shape
        case .symmetry: .symmetry
        case .relief: .curves
        case .redness: .redness
        case .spots: .spots
        case .lines: .lines
        }
    }
}

struct Advice: Identifiable {
    enum Evidence: String {
        case tested = "Tested in a trial", noEffect = "Tested: no effect on shape", studied = "Seen in a study", doctors = "Advice from specialists", practical = "Practical tip", unproven = "Not proven"

        var symbol: String {
            switch self {
            case .tested: "checkmark.seal.fill"
            case .noEffect: "xmark.circle"
            case .studied: "chart.bar"
            case .doctors: "stethoscope"
            case .practical: "lightbulb"
            case .unproven: "questionmark.circle"
            }
        }
    }

    let text: String
    let evidence: Evidence
    var id: String { text }
}

struct GuideContent {
    let title: String
    let symbol: String
    let short: String
    let see: String
    let uses: [String]
    let steps: [String]
    let limits: String
    let advice: [Advice]
    let doctor: String?
    let sources: [(name: String, url: String)]
    /// The view of the scan that shows this topic.
    let mode: SurfaceMode?
}

extension GuideTopic {
    var content: GuideContent {
        switch self {
        case .faceShape:
            GuideContent(
                title: "Face shape", symbol: "oval.portrait", short: "Length, width, and how to use them",
                see: "The report compares your face height, and the width at your mouth, with the width at your cheeks. A higher first number means a longer face. A lower second number means that the face becomes narrower toward the chin.",
                uses: ["Follow how weight changes the width of your face.", "Tell a hairdresser or optician what you have, without guessing.",
                       "Understand why a style looks different on you than on another person."],
                steps: ["Open the face report and choose Sizes.", "Look at the two percentages under Face size.", "For glasses, open Glasses fit on the first screen."],
                limits: "Names such as oval or round have no fixed limits. Glasses fit shows the closest name, for style guides only, and you can change it. Researchers have fixed limits for wide and long faces, but they measure between points on the bone that the camera cannot see.",
                advice: [Advice(text: "Choose glasses by fit first: the bridge must sit on the nose without pressure, and the frame should be about as wide as your face.", evidence: .practical),
                         Advice(text: "There is no proven 'Golden Ratio' (1.618) or 1–10 beauty formula. Studies show perceived health responds most to controllable factors: even skin tone, daily sun protection, colorful fruits and vegetables (carotenoids), and healthy weight.", evidence: .studied),
                         Advice(text: "Sellers often advise contrast: angular frames for a round face, round frames for an angular face. This is a style rule, and no study was found that tests it. Guides also disagree with each other. See what each one says in Glasses fit.", evidence: .unproven)],
                doctor: nil,
                sources: [("How researchers name face shapes", "https://pmc.ncbi.nlm.nih.gov/articles/PMC6582008"),
                          ("Facial ratios & averageness (Pallett, 2010)", "https://pubmed.ncbi.nlm.nih.gov/19896961/"),
                          ("Fruit & veg skin tone (Whitehead, 2012)", "https://pubmed.ncbi.nlm.nih.gov/22412966/"),
                          ("Frame size and fit", "https://www.allaboutvision.com/eyewear/eyeglasses/fit/right-frames-size/")],
                mode: nil)
        case .shape:
            GuideContent(
                title: "Shape", symbol: "light.max", short: "The pure form of your face, without skin colour",
                see: "Gray plaster without colour. Your eye sees only the form. When the light comes from the side, small bumps and hollows throw shadows.",
                uses: ["See your nose, cheeks and jaw from sides that a mirror cannot show.", "Learn how light changes a face, for photos and video calls.",
                       "Show the form to a doctor, dentist or artist.", "Export the model for 3D printing or drawing."],
                steps: ["Turn the model with one finger.", "Move the light slider slowly from left to right.", "Use the ruler to measure between two points."],
                limits: "The sensor smooths very small forms. Fine wrinkles and pores are not in the shape. Use Fine lines and Close-up for them.",
                advice: [Advice(text: "For photos, light from the front makes forms softer. Light from the side makes them stronger.", evidence: .practical),
                         Advice(text: "Tongue posture (\"mewing\") to change the jaw: the American Association of Orthodontists says that no current research shows a benefit for the jawline.", evidence: .unproven),
                         Advice(text: "Face exercises: in one small study, 27 women started and 16 finished. They had slightly fuller cheeks after 20 weeks. This is too small to be sure.", evidence: .unproven)],
                doctor: "A new lump, or a swelling that does not go away, needs a doctor.",
                sources: [("Orthodontists about mewing", "https://aaoinfo.org/whats-trending/is-mewing-bad-for-you"), ("Study of face exercises", "https://pmc.ncbi.nlm.nih.gov/articles/PMC5885810/")],
                mode: .shape)
        case .symmetry:
            GuideContent(
                title: "Symmetry", symbol: "arrow.left.and.right", short: "Where your left and right side differ",
                see: "The app mirrors your face and lays it on the original. Orange places are further out than the same place on the other side. Blue places are further in. White places are equal.",
                uses: ["Understand why photos and the mirror look different to you.", "Follow swelling on one side, for example after dental work.",
                       "Give a dentist or orthodontist a clear picture of a chin or jaw shift.", "Choose your side for photos."],
                steps: ["Make three scans within one hour, with a relaxed face and teeth lightly together.", "Switch on \"Only differences seen in 3 scans\".", "Open the report to read the millimetres."],
                limits: "Every face has differences. Jaw position and expression change the result. Symmetry also says less than many people think: in the larger studies its effect on attractiveness was nearly zero, and in 4,732 teenagers it was not linked to earlier illness.",
                advice: [Advice(text: "If your jaw is tired or hurts, or you grind your teeth, ask a dentist. A strong chewing muscle can make the jaw wider.", evidence: .doctors),
                         Advice(text: "Chewing on the other side: studies disagree. A study of 106 pairs of twins found a larger chin on the side that they chew less on. A larger Finnish study with 748 people found none.", evidence: .unproven),
                         Advice(text: "Sleeping on the back: in 147 pairs of twins, sleeping face down was linked to more nose and mouth asymmetry. This does not prove the cause.", evidence: .unproven)],
                doctor: "If one side of the face suddenly hangs down, call the emergency number at once. It can be a stroke. One-sided swelling, pain or numbness needs a doctor soon.",
                sources: [("Teeth grinding, NHS", "https://www.nhs.uk/symptoms/teeth-grinding/"), ("Facial droop: what to do", "https://www.healthdirect.gov.au/symptoms/facial-droop"), ("Chewing side, 748 people", "https://pmc.ncbi.nlm.nih.gov/articles/PMC11423695/"),
                          ("Chewing side in twins", "https://medicaljournalssweden.se/actaodontologica/article/view/36214"), ("Sleep position in twins", "https://doi.org/10.1097/prs.0000000000000554"), ("Large chewing muscle, review", "https://pmc.ncbi.nlm.nih.gov/articles/PMC11860558/"), ("Symmetry and attractiveness", "https://doi.org/10.3109/03014460.2010.544676"), ("Symmetry and health", "https://doi.org/10.1098/rspb.2014.1639")],
                mode: .symmetry)
        case .curves:
            GuideContent(
                title: "Curves", symbol: "point.topleft.down.to.point.bottomright.curvepath", short: "Ridges and folds, made visible",
                see: "Each place is compared with the surface around it, in a circle of 8 mm. Orange is a ridge, such as the nose bridge or the lip edge. Blue is a fold or hollow, such as the line from nose to mouth.",
                uses: ["Find the folds and edges that give your face its character.", "Learn where shadows fall, for make-up, shaving a beard line, or drawing.",
                       "Compare the depth of a fold with a scan some months later."],
                steps: ["Look at the folds beside the nose and below the lower lip.", "Compare the left fold with the right fold.", "Use Changes to compare two scans, not only the colours."],
                limits: "The colour shows strong or weak, not good or bad. A smile makes folds deeper, so keep a relaxed face. Lines thinner than about one millimetre are not visible here.",
                advice: [Advice(text: "Folds from nose to mouth are normal. In studies, they became deeper with age, and cheeks became thinner after large weight loss.", evidence: .studied),
                         Advice(text: "Sun protection and not smoking slow the ageing of the skin. See Fine lines.", evidence: .doctors)],
                doctor: nil,
                sources: [("Face ageing, 171 men", "https://doi.org/10.1007/s00414-014-1114-x"), ("Face after large weight loss, review", "https://pmc.ncbi.nlm.nih.gov/articles/PMC11427949/"), ("Reduce early skin ageing", "https://www.aad.org/public/everyday-care/skin-care-secrets/anti-aging/reduce-premature-aging-skin")],
                mode: .relief)
        case .redness:
            GuideContent(
                title: "Redness", symbol: "drop", short: "Places that are redder than your usual skin",
                see: "Red places have more red than your own typical skin. It is a comparison with yourself, not with other people. Lips are normally red.",
                uses: ["Find patterns, for example only the cheeks, or only around the nose.", "Test what makes your skin red: heat, spicy food, shaving or a new cream.",
                       "Show a skin doctor how it looked on other days."],
                steps: ["Scan in the same light, best at a window without sun.", "Wait 30 minutes after sport, a hot shower or shaving.", "Add a note to the scan, for example \"new cream\", and compare after two weeks."],
                limits: "Coloured light and make-up change the colour. On dark skin, redness is harder to see and this map can miss it. The map cannot name a cause.",
                advice: [Advice(text: "Wash gently, without scrubbing. Stop products that sting or burn.", evidence: .doctors),
                         Advice(text: "Use a sunscreen with SPF 30 or more, and with zinc oxide or titanium dioxide.", evidence: .doctors),
                         Advice(text: "Write down what you ate and did before a red day. Common triggers are sun, heat, stress, alcohol and spicy food.", evidence: .doctors)],
                doctor: "See a skin doctor if redness stays longer than two weeks. Go soon if it gets worse, hurts or has blisters. A red or painful eye, blurred vision, or pain from light is urgent.",
                sources: [("Facial redness, skin doctors", "https://www.aad.org/public/everyday-care/skin-care-secrets/face/facial-redness"), ("Triggers, skin doctors", "https://www.aad.org/public/diseases/rosacea/triggers/find"), ("Rosacea and eyes, NHS", "https://www.nhs.uk/conditions/rosacea/"), ("Skin care for rosacea", "https://www.aad.org/news/7-rosacea-skin-care-tips")],
                mode: .redness)
        case .spots:
            GuideContent(
                title: "Dark spots", symbol: "circle.dotted", short: "Small places darker than the skin around them",
                see: "Brown marks show small places that are darker than the skin on all sides. Freckles, moles, and marks after a pimple appear. New scans leave out most hair, brows and eyes. In older scans, these also show.",
                uses: ["See if marks after pimples become lighter.", "Check if sun protection prevents new spots.", "Remember where a mole is, so that you can watch it with your own eyes."],
                steps: ["Open Close-up and tap the spot to see the original photo.", "The skin under a beard is not shown. Shave first if you want to see it.", "Compare after three months. Spots change slowly."],
                limits: "The app cannot tell a harmless spot from skin cancer. Never use this map to decide that a spot is safe.",
                advice: [Advice(text: "Sunscreen every day, SPF 30 or more. It prevents new spots and can help old ones fade. For darker skin, a tinted one with iron oxide also blocks visible light.", evidence: .doctors),
                         Advice(text: "A mark a few shades darker than your skin usually fades in 6 to 12 months. Do not pick pimples.", evidence: .doctors),
                         Advice(text: "Creams with a retinoid or vitamin C can fade spots. Never use bleach on the skin.", evidence: .doctors)],
                doctor: "Show a spot to a skin doctor if its halves differ, its border is uneven, it has several colours, it is larger than 6 mm, or it is new, changes, itches or bleeds. A dangerous spot can also be smaller than 6 mm.",
                sources: [("Warning signs of melanoma", "https://www.aad.org/public/diseases/skin-cancer/abcdes-melanoma"), ("Picking pimples", "https://www.aad.org/public/diseases/acne/skin-care/tips"), ("Fade dark spots", "https://www.aad.org/public/everyday-care/skin-care-secrets/routine/fade-dark-spots")],
                mode: .spots)
        case .lines:
            GuideContent(
                title: "Fine lines", symbol: "lines.measurement.horizontal", short: "Thin dark lines in the skin",
                see: "Blue marks show thin dark lines in the photo: wrinkles, creases, and in older scans also hair. More blue does not always mean more wrinkles.",
                uses: ["See which lines come from expression, for example between the brows.", "Follow the effect of sun protection or a cream over months.", "Learn how dry skin and side light make lines look stronger."],
                steps: ["Use soft light from the front in each scan.", "Keep the forehead and eyes relaxed.", "Compare after three to six months, not after days."],
                limits: "Light decides much of this map. Two scans in different light cannot be compared.",
                advice: [Advice(text: "Sunscreen every day: in a trial with 903 adults, daily users had 24% less skin ageing after 4.5 years.", evidence: .tested),
                         Advice(text: "Do not smoke. Smoking makes skin age much faster.", evidence: .doctors),
                         Advice(text: "Retinol cream can help. Start every second day, because it can irritate. Do not use it on very red skin. Ask a doctor first if you are pregnant.", evidence: .doctors),
                         Advice(text: "Use moisturizer every day, and sunglasses against squinting.", evidence: .doctors)],
                doctor: nil,
                sources: [("Sunscreen trial", "https://doi.org/10.7326/0003-4819-158-11-201306040-00002"),
                          ("Retinol, skin doctors", "https://www.aad.org/public/everyday-care/skin-care-secrets/anti-aging/retinoid-retinol"),
                          ("Reduce early skin ageing", "https://www.aad.org/public/everyday-care/skin-care-secrets/anti-aging/reduce-premature-aging-skin")],
                mode: .lines)
        case .hair:
            GuideContent(
                title: "Hair and scalp", symbol: "comb", short: "Care, hair loss treatments, and style limits",
                see: "On scans with sides, the app estimates top hair thickness and lets you preview cuts, beard lengths, and clipper guards on your 3D head.",
                uses: ["Preview lengths in millimetres before a haircut.", "Track overall hair care and discuss thinning early with a dermatologist."],
                steps: ["Scan with sides turned so the app has your full head.", "Open Hair and beard to test styles and copy clipper guard notes.", "Open Your plan to toggle Hair thinning or Beard grooming tips."],
                limits: "3D hair is drawn over your head shape and cannot match curl pattern or exact density. No clinical study was found that proves face-shape haircut rules.",
                advice: [Advice(text: "Wash the scalp gently, condition the ends, and avoid high heat or tight hairstyles that pull on follicles.", evidence: .doctors),
                         Advice(text: "For pattern hair loss, minoxidil (and finasteride for men only) are the main proven treatments. Starting early gives better results.", evidence: .tested),
                         Advice(text: "Head hair grew about 0.35 mm/day in men and 0.38 mm/day in women in a 28-adult study (~1 cm per month).", evidence: .studied),
                         Advice(text: "In a study of 8,520 women, facial hair was rated more attractive on average for long-term partners, not short-term ones. Averages say nothing about one person.", evidence: .studied),
                         Advice(text: "Face-shape haircut rules (such as height on top for a round face) are barber conventions, not proven scientific rules.", evidence: .unproven)],
                doctor: "See a dermatologist for sudden shedding, patchy hair loss, scalp pain, sores, or scaling.",
                sources: [("Healthy hair tips, AAD", "https://www.aad.org/public/everyday-care/hair-scalp-care/hair/healthy-hair-tips"),
                          ("Hair loss treatments, NHS", "https://www.nhs.uk/symptoms/hair-loss/"),
                          ("Study of hair growth (2001)", "https://pubmed.ncbi.nlm.nih.gov/11174131/"),
                          ("Study of beards (2016)", "https://doi.org/10.1111/jeb.12958")],
                mode: nil)
        case .changes:
            GuideContent(
                title: "Changes over time", symbol: "clock.arrow.circlepath", short: "How to find out if something really changed",
                see: "Two scans are laid on each other. Colours and cubic centimetres show where the face became fuller or thinner.",
                uses: ["Follow weight change, or swelling after dental work.", "Test one new habit or product at a time.", "Keep a record for a doctor."],
                steps: ["Make three scans in one session as your start.", "Scan again after four to eight weeks, at the same time of day and in the same light.", "Trust only changes that the report marks as larger than the scan error."],
                limits: "Daily scans show mostly noise and can make you worry. Skin can hold a little more water in the morning, so always scan at the same time.",
                advice: [Advice(text: "Weight change can make a face fuller or thinner. In a study, others noticed it from about 3.5 kg in women and 4 kg in men of average height.", evidence: .studied),
                         Advice(text: "If you think about a feature for a long time every day, or it stops you from meeting people, put the app away and talk to a doctor. This is a known condition, and treatment helps.", evidence: .doctors)],
                doctor: "Fast swelling of the face, or swelling with trouble breathing, is an emergency.",
                sources: [("When others notice weight change (Re & Rule, 2016)", "https://doi.org/10.1177/1948550615599829"), ("Skin in the morning and afternoon", "https://doi.org/10.1007/s00403-004-0500-5"), ("Face swelling: when to get help", "https://my.clevelandclinic.org/health/symptoms/facial-swelling"), ("Worry about looks, NHS", "https://www.nhs.uk/mental-health/conditions/body-dysmorphia/"), ("When worry about a face is too much", "https://health.clevelandclinic.org/facial-dysmorphia")],
                mode: nil)
        case .exercises:
            GuideContent(
                title: "Face exercises", symbol: "figure.cooldown", short: "What studies found for face, eyes and mouth",
                see: "No exercise for the face, eyes or mouth is proven to make a face more defined. Some small studies found changes, but they cannot show that the exercise was the cause.",
                uses: ["Decide if an exercise is worth your time.", "Test one method on your own face, with scans before and after."],
                steps: ["Make three scans in one session as your start.", "Choose one method and do it for 8 weeks. In the roller study, people did it for 10 minutes, five times a week.",
                        "Make three scans again, at the same time of day.", "Trust only a change that you see on two days. Stop if your jaw or skin hurts."],
                limits: "Most people in these studies were women, so the results can differ for men. A change in your scans does not prove that the exercise caused it.",
                advice: [Advice(text: "Chewing gum for the jaw: in a trial with 58 adults, six months of training gave a stronger bite, but no thicker chewing muscle and no other jaw shape.", evidence: .noEffect),
                         Advice(text: "Face exercises: in a study with 18 people, only the upper lip looked younger after 7 weeks. A review of 12 studies says that there is not enough evidence.", evidence: .unproven),
                         Advice(text: "Face roller or gua sha: some distances on the skin became 2 to 3 mm shorter in 34 women after 8 weeks. Nobody in the study went without massage, so the cause is not clear.", evidence: .unproven),
                         Advice(text: "Exercise device held in the mouth: muscles became larger and the lower face a little smaller in 50 women after 8 weeks. There was no group without the device.", evidence: .unproven),
                         Advice(text: "Eyes: blinking exercises opened the eyes wider and helped against dryness in a 3-day trial with 100 people. It tested dry eyes, not the shape of the eyes.", evidence: .tested),
                         Advice(text: "Mouth: lip training made the lips of 66 women stronger in 7 days. The study did not measure the shape.", evidence: .studied),
                         Advice(text: "Electrical muscle stimulation: a cheek muscle became 18.6% thicker in a 12-week trial with 108 women. This is a device, not an exercise. The better look was the opinion of the users.", evidence: .tested),
                         Advice(text: "Tongue posture (\"mewing\"): no trial was found that shows a change of an adult jaw.", evidence: .unproven)],
                doctor: "Ask a dentist if your jaw hurts, clicks or locks. In a small study, 5 of 8 people who chewed gum for more than 3 hours at a time had pain in the jaw joint or muscles.",
                sources: [("Chewing gum and jaw shape, trial", "https://doi.org/10.1111/joor.13830"), ("Four face exercises, 18 people", "https://doi.org/10.1159/000354083"), ("Review of 12 studies (2025)", "https://doi.org/10.1093/asjof/ojaf144"),
                          ("Face roller and gua sha", "https://doi.org/10.1111/jocd.70236"), ("Exercise device for the mouth", "https://doi.org/10.1093/asj/sjx238"), ("Blinking exercises, trial", "https://doi.org/10.1016/j.jtos.2025.02.003"),
                          ("Lip training", "https://doi.org/10.1111/joor.12430"), ("Electrical stimulation, trial", "https://doi.org/10.1111/jocd.12007"), ("Chewing gum and jaw pain", "https://pubmed.ncbi.nlm.nih.gov/25369399/"),
                          ("Orthodontists about mewing", "https://aaoinfo.org/whats-trending/is-mewing-bad-for-you")],
                mode: nil)
        }
    }
}

struct GuideRow: View {
    let topic: GuideTopic

    var body: some View {
        let content = topic.content
        HStack(spacing: 14) {
            Image(systemName: content.symbol).font(.title3).foregroundStyle(.tint).frame(width: 32).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(content.title).font(.headline).foregroundStyle(Color.primary)
                Text(content.short).font(.subheadline).foregroundStyle(Color.secondary).multilineTextAlignment(.leading)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 4)
        .contentShape(.rect)
    }
}

struct GuideListView: View {
    /// The newest scan, to open a topic directly in it.
    let scan: ScanInfo?
    let onOpen: (ScanInfo, SurfaceMode) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("Form") { rows([.faceShape, .shape, .symmetry, .curves]) }
                Section("Skin and hair") { rows([.redness, .spots, .lines, .hair]) }
                Section("Over time") { rows([.changes, .exercises]) }
            }
            .navigationTitle("Learn")
            .toolbar { Button("Done") { dismiss() } }
            .navigationDestination(for: GuideTopic.self) { topic in
                GuideTopicView(topic: topic, onOpen: openAction(topic))
            }
        }
    }

    private func rows(_ topics: [GuideTopic]) -> some View {
        ForEach(topics) { topic in NavigationLink(value: topic) { GuideRow(topic: topic) } }
    }

    private func openAction(_ topic: GuideTopic) -> (() -> Void)? {
        guard let scan, let mode = topic.content.mode, mode.isAvailable(in: scan) else { return nil }
        return { onOpen(scan, mode) }
    }
}

struct GuideTopicView: View {
    let topic: GuideTopic
    var onOpen: (() -> Void)?

    var body: some View {
        let content = topic.content
        ScrollView {
            VStack(spacing: 16) {
                Card(title: topic == .exercises ? "In short" : "What you see") {
                    Text(content.see)
                    if topic == .symmetry { HeatLegend(low: "Further in", high: "Further out") }
                    if topic == .curves { HeatLegend(low: "Fold", high: "Ridge") }
                    if let onOpen { Button("Show it on my newest scan", systemImage: "rotate.3d", action: onOpen).buttonStyle(.borderedProminent) }
                }
                Card(title: "What you can use it for") { ForEach(content.uses, id: \.self) { line("checkmark", $0) } }
                Card(title: "How to do it") {
                    ForEach(Array(content.steps.enumerated()), id: \.offset) { i, step in line("\(i + 1).circle.fill", step) }
                }
                Card(title: "What it cannot tell") { Text(content.limits) }
                Card(title: topic == .exercises ? "What studies found" : "What helps") {
                    ForEach(content.advice) { item in
                        VStack(alignment: .leading, spacing: 4) {
                            Label(item.evidence.rawValue, systemImage: item.evidence.symbol)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(evidenceColor(item.evidence))
                            Text(item.text).font(.subheadline).fixedSize(horizontal: false, vertical: true)
                        }
                        .accessibilityElement(children: .combine)
                        if item.id != content.advice.last?.id { Divider() }
                    }
                }
                if let doctor = content.doctor {
                    Card(title: "When to get help") { line("cross.case", doctor) }
                }
                Card(title: "Sources") {
                    ForEach(content.sources, id: \.url) { source in
                        if let url = URL(string: source.url) { Link(source.name, destination: url).foregroundStyle(.tint) }
                    }
                    Text("General information. It does not replace a doctor.").font(.footnote).foregroundStyle(.secondary)
                }
            }
            .padding(16)
        }
        .navigationTitle(content.title)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func evidenceColor(_ evidence: Advice.Evidence) -> Color {
        switch evidence {
        case .tested: .green
        case .doctors: .accentColor
        case .studied, .practical: .secondary
        case .unproven, .noEffect: .orange
        }
    }

    private func line(_ symbol: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: symbol).foregroundStyle(.tint).frame(width: 24).accessibilityHidden(true)
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
    }
}
