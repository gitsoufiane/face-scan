import FaceCore
import SwiftUI

/// One scanned head, with its own hair and without it.
struct HairStudio: Sendable {
    let base: HairBase
    let head: FaceMesh
    let headSurface: ModelSurface
    let baldSurface: ModelSurface
}

/// Hair and beard styles on the scanned head.
struct HairView: View {
    let scan: ScanInfo
    var initialStyle: HairStyle?
    var initialBeard: BeardStyle?
    @Environment(\.dismiss) private var dismiss
    @Environment(ScanStore.self) private var store
    @AppStorage("hairStyle") private var style = HairStyle.own
    @AppStorage("beardStyle") private var beard = BeardStyle.own
    @AppStorage("hairColor") private var color = HairColor.own
    @AppStorage("planFocuses") private var savedFocuses = ""
    @State private var hairLengths: [HairStyle: Float] = [:]
    @State private var beardLengths: [BeardStyle: Float] = [:]
    @State private var studio: HairStudio?
    @State private var faceForm: FaceForm?
    /// The scan without drawn hair.
    @State private var original: HairLook?
    @State private var look: HairLook?
    /// The style that `look` shows. The head must change together with the hair.
    @State private var shownStyle = HairStyle.own
    @State private var showsOriginal = false
    @State private var isDrawing = false
    @State private var message: String?
    @State private var angle = ViewAngle.leftThreeQuarter
    @State private var angleRequest = 1
    @State private var orbit = Orbit(distance: 0.72, target: [0, 0.01, -0.02])
    @State private var sceneCamera = SceneCamera()
    @State private var picture: Picture?

    private struct Choice: Equatable {
        let style: HairStyle, length: Float, beard: BeardStyle, beardLength: Float, color: HairColor, isReady: Bool
    }

    private struct Picture: Identifiable {
        let url: URL
        let image: UIImage
        var id: URL { url }
    }

    private var hairLength: Float { hairLengths[style] ?? style.usualLength }
    private var beardLength: Float { beardLengths[beard] ?? beard.usualLength }
    private var choice: Choice { Choice(style: style, length: hairLength, beard: beard, beardLength: beardLength, color: color, isReady: studio != nil) }
    private var hasChange: Bool { style != .own || beard != .own }

    var body: some View {
        NavigationStack {
            Group {
                if let studio { content(studio) } else if let message {
                    ContentUnavailableView("Hair cannot be shown", systemImage: "comb", description: Text(message))
                } else { ProgressView("Preparing your head") }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle("Hair and beard")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { AngleMenu(angle: $angle, request: $angleRequest) }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button("Share picture", systemImage: "square.and.arrow.up", action: takePicture).disabled(look == nil)
                    Button("Done") { dismiss() }
                }
            }
        }
        .task { await load() }
        .task(id: choice) { await draw() }
        .sheet(item: $picture) { item in
            VStack(spacing: 20) {
                Image(uiImage: item.image).resizable().scaledToFit().clipShape(.rect(cornerRadius: 22)).accessibilityLabel("Picture of the model with the chosen style")
                Text("This picture shows your face. Share it only with people you trust.").font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                ShareLink(item: item.url, message: Text(barberText)) { Label("Share", systemImage: "square.and.arrow.up").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 8) }
                    .buttonStyle(.borderedProminent)
            }
            .padding(24)
            .presentationDragIndicator(.visible)
        }
    }

    private func content(_ studio: HairStudio) -> some View {
        let isOwn = showsOriginal || shownStyle == .own
        return VStack(spacing: 0) {
            MeshSceneView(mesh: isOwn ? studio.head : studio.base.bald, surface: isOwn ? studio.headSurface : studio.baldSurface, angle: angle,
                          angleRequest: angleRequest, hair: showsOriginal ? original : look ?? original, background: 0.30, orbit: orbit, sceneCamera: sceneCamera)
                .containerRelativeFrame(.vertical) { height, _ in height * 0.48 }
                .overlay(alignment: .topTrailing) {
                    if isDrawing {
                        ProgressView()
                            .controlSize(.small)
                            .padding(8)
                            .background(.ultraThinMaterial, in: Circle())
                            .padding(12)
                    }
                }
                .overlay(alignment: .bottomLeading) {
                    if hasChange {
                        Button("Reset") {
                            style = .own
                            beard = .own
                            color = .own
                        }
                        .buttonStyle(.bordered)
                        .background(.ultraThinMaterial, in: .capsule)
                        .buttonBorderShape(.capsule)
                        .padding(12)
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    Toggle("Original", isOn: $showsOriginal).toggleStyle(.button).buttonStyle(.bordered).background(.ultraThinMaterial, in: .capsule)
                        .buttonBorderShape(.capsule).disabled(!hasChange).padding(12)
                }
            ScrollView {
                VStack(spacing: 16) {
                    Card(title: "Hair") {
                        chips(HairStyle.allCases, chosen: style) { style = $0 }
                        Text(style.about).font(.subheadline).foregroundStyle(.secondary)
                        if let range = style.lengths {
                            slider(style.sideLength == nil ? "Length" : "Length on the top", hairLength, range) { hairLengths[style] = $0 }
                        }
                    }
                    Card(title: "Beard") {
                        chips(BeardStyle.allCases, chosen: beard) { beard = $0 }
                        Text(beard.about).font(.subheadline).foregroundStyle(.secondary)
                        if let range = beard.lengths { slider("Length", beardLength, range) { beardLengths[beard] = $0 } }
                    }
                    Card(title: "Color") {
                        LabeledContent("Color", value: color == .own && studio.base.hairColor == nil ? "Dark brown (yours was not found)" : color.rawValue)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 44), spacing: 6)], spacing: 6) { ForEach(HairColor.allCases) { swatch($0, studio) } }
                    }
                    if hasChange { barber }
                    styleIdeas(studio)
                    limits
                }
                .padding(16)
            }
        }
        .sensoryFeedback(.selection, trigger: style)
        .sensoryFeedback(.selection, trigger: beard)
        .sensoryFeedback(.selection, trigger: color)
        .onChange(of: choice) { showsOriginal = false }
    }

    private func chips<Item: Identifiable & RawRepresentable>(_ items: [Item], chosen: Item, choose: @escaping (Item) -> Void) -> some View where Item.RawValue == String, Item.ID: Sendable {
        ScrollViewReader { reader in
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(items) { item in
                        let isChosen = item.id == chosen.id
                        Button { choose(item) } label: {
                            Text(item.rawValue).font(.subheadline).lineLimit(1).padding(.horizontal, 14).frame(minHeight: 44)
                                .foregroundStyle(isChosen ? Color.accentColor : .primary)
                                .background(Color(.tertiarySystemBackground), in: .capsule)
                                .overlay { Capsule().strokeBorder(isChosen ? Color.accentColor : .clear, lineWidth: 2) }
                        }
                        .buttonStyle(.plain)
                        .id(item.id)
                        .accessibilityAddTraits(isChosen ? .isSelected : [])
                    }
                }
            }
            .scrollIndicators(.hidden)
            .contentMargins(.horizontal, 18, for: .scrollContent)
            .padding(.horizontal, -18)
            .onChange(of: chosen.id, initial: true) { _, new in reader.scrollTo(new, anchor: .center) }
        }
    }

    private func slider(_ name: String, _ value: Float, _ range: ClosedRange<Float>, change: @escaping (Float) -> Void) -> some View {
        VStack(spacing: 4) {
            LabeledContent(name) { Text(Self.text(value)).bold().monospacedDigit() }
            Slider(value: .init(get: { Double(value * 1000) }, set: { change(Float($0) / 1000) }),
                   in: Double(range.lowerBound * 1000)...Double(range.upperBound * 1000), step: range.upperBound > 0.15 ? 10 : 1) { Text(name) }
                .accessibilityValue(Self.text(value))
        }
    }

    private func swatch(_ item: HairColor, _ studio: HairStudio) -> some View {
        let v = value(item, studio)
        return Button { color = item } label: {
            Circle().fill(Color(red: Double(v.x), green: Double(v.y), blue: Double(v.z)))
                .overlay { Circle().strokeBorder(.white.opacity(0.35), lineWidth: 1) }
                .overlay { if item == .own { Image(systemName: "person.fill").font(.caption).foregroundStyle(.white) } }
                .frame(width: 30, height: 30)
                .padding(4)
                .overlay { Circle().strokeBorder(item == color ? Color.accentColor : .clear, lineWidth: 2) }
                .frame(width: 44, height: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.rawValue)
        .accessibilityAddTraits(item == color ? .isSelected : [])
    }

    private func value(_ item: HairColor, _ studio: HairStudio) -> SIMD3<Float> { item.value ?? studio.base.hairColor ?? HairColor.darkBrown.value! }

    // MARK: Barber

    private var barber: some View {
        Card(title: "For your barber") {
            ForEach(barberLines, id: \.self) { Text($0) }
            if style.lengths != nil, hairLength > 0.02 {
                let months = HairFacts.months(for: hairLength)
                Text("From a shaved head, \(Self.text(hairLength)) needs about \(months < 1.5 ? "1 month" : "\(Int(months.rounded())) months") to grow.").font(.footnote).foregroundStyle(.secondary)
            }
            Text("Barbers use some names in different ways. A picture and a length in millimetres are clearer.").font(.footnote).foregroundStyle(.secondary)
        }
    }

    private var barberLines: [String] {
        func guarded(_ length: Float) -> String { Self.text(length) + (HairFacts.clipper(for: length).map { ", clipper guard No. \($0)" } ?? "") }
        var lines: [String] = []
        if style == .shaved { lines.append("Hair: shaved") } else if style != .own {
            lines.append(style.sideLength.map { "Hair: \(style.rawValue). Top \(guarded(hairLength)). Sides \(guarded($0)), shorter toward the ears." } ?? "Hair: \(style.rawValue). Length \(guarded(hairLength)).")
        }
        if beard != .own { lines.append("Beard: \(beard.rawValue). Length \(guarded(beardLength))\([.full, .long].contains(beard) ? " at the chin" : "").") }
        return lines
    }

    private var barberText: String { barberLines.joined(separator: "\n") }

    private var planFocuses: Set<PlanFocus> {
        Set(savedFocuses.split(separator: ",").compactMap { PlanFocus(rawValue: String($0)) })
    }

    private func styleIdeas(_ studio: HairStudio) -> some View {
        let hairSteps = FacePlan(
            estimates: [:],
            form: faceForm,
            hairThickness: studio.base.ownThickness,
            focuses: planFocuses
        ).steps(in: .hair)
        return Card(title: "Ideas for your head") {
            ForEach(hairSteps) { step in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(step.title).font(.subheadline.bold())
                        Spacer()
                        Text(step.evidence.rawValue).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    }
                    Text(step.detail).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    if let pick = step.tryHair {
                        Button("Try \(pick.rawValue)", systemImage: "sparkles") {
                            style = pick
                            if let beardPick = step.tryBeard, beard == .own { beard = beardPick }
                        }
                        .font(.caption.weight(.semibold))
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    } else if let beardPick = step.tryBeard {
                        Button("Try \(beardPick.rawValue)", systemImage: "sparkles") {
                            beard = beardPick
                        }
                        .font(.caption.weight(.semibold))
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
                if step.id != hairSteps.last?.id { Divider() }
            }
        }
    }

    private var limits: some View {
        Card {
            DisclosureGroup("How real is it") {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Your face, ears and neck come from the scan. The hair is drawn. Your real hair can be thinner, curlier or grow in another direction.")
                    Text("The camera sees the top and the back of your head only when you move the phone over your head at the end of a scan. The unseen part is an estimate from your width and the average head of 6,068 adults.")
                    Text("The app removes the hair on your head from the scan before it adds a style. It cannot remove a beard, glasses or long loose hair. For the best result, scan with short or tied hair and a shaved face.")
                    Text("A beard is drawn everywhere in the usual beard area. Real beards often have places with less hair.")
                    Text("Hair on the head grew 0.35 mm a day in men and 0.38 mm in women, in a study of 28 adults. No study was found that tests rules for a hairstyle and a face shape; the ideas above are barber conventions labeled as style tips, not proven rules.")
                    Text("In a study with 8,520 women, facial hair made faces more attractive for a long relationship, but not for a short one. This is an average. It says nothing about you.")
                    Link("Study of hair growth (2001)", destination: URL(string: "https://pubmed.ncbi.nlm.nih.gov/11174131/")!).bold()
                    Link("Study of beards (2016)", destination: URL(string: "https://doi.org/10.1111/jeb.12958")!).bold()
                    Link("Head sizes, ANSUR II (2012)", destination: URL(string: "https://www.openlab.psu.edu/datasets/ansur2/")!).bold()
                }
                .font(.footnote).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 10)
            }
            .font(.headline)
        }
    }

    private static func text(_ length: Float) -> String { length >= 0.1 ? String(format: "%.0f cm", length * 100) : String(format: "%.0f mm", length * 1000) }

    // MARK: Work

    private func load() async {
        guard studio == nil else { return }
        guard scan.hasHead == true else {
            message = "This scan has no ears and hair. Make a new scan and turn your head to both sides at the end."
            return
        }
        do {
            guard let made = try await store.hairStudio(for: scan) else {
                message = "The sides of the head were not found. Make a new scan and turn your head to both sides at the end."
                return
            }
            original = HairNode.look(made.base, on: made.head, HairChoice(style: .own, length: 0, beard: .own, beardLength: 0), color: .one, keepsHairline: true)
            faceForm = try? await store.glassesFit(for: scan)?.form
            if let initialStyle { style = initialStyle }
            if let initialBeard { beard = initialBeard }
            studio = made
        } catch { message = error.localizedDescription }
    }

    private func draw() async {
        guard let studio else { return }
        isDrawing = true
        defer { isDrawing = false }
        let choice = choice, tint = value(color, studio)
        let next = await Task.detached(priority: .userInitiated) {
            HairNode.look(studio.base, on: studio.head, HairChoice(style: choice.style, length: choice.length, beard: choice.beard, beardLength: choice.beardLength),
                          color: tint, keepsHairline: choice.color == .own)
        }.value
        // The slider can have moved on while this hair was made.
        guard !Task.isCancelled else { return }
        look = next
        shownStyle = choice.style
    }

    private func takePicture() {
        guard let image = sceneCamera.picture() else { return }
        let note = NSAttributedString(string: hasChange && !showsOriginal ? "3D scan with drawn hair" : "3D scan", attributes: [.font: UIFont.systemFont(ofSize: image.size.width / 28, weight: .medium), .foregroundColor: UIColor.white.withAlphaComponent(0.8)])
        let marked = UIGraphicsImageRenderer(size: image.size).image { _ in
            image.draw(at: .zero)
            note.draw(at: CGPoint(x: image.size.width / 24, y: image.size.height - note.size().height - image.size.width / 40))
        }
        guard let data = marked.jpegData(compressionQuality: 0.92) else { return }
        do { picture = Picture(url: try store.exportFile("hair-style.jpg", data), image: marked) } catch { store.errorMessage = "The picture could not be made: \(error.localizedDescription)" }
    }
}
