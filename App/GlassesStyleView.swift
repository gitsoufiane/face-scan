import FaceCore
import SwiftUI

/// Both lenses of a style, drawn from the same outline as the 3D frame.
struct GlassesIcon: Shape {
    let shape: GlassesShape

    func path(in rect: CGRect) -> Path {
        let gap: CGFloat = 0.36, scale = min(rect.width / (2 + gap), rect.height), line = shape.outline(points: 48)
        var path = Path()
        func point(_ p: SIMD2<Float>, _ side: CGFloat) -> CGPoint {
            CGPoint(x: rect.midX + side * (CGFloat(p.x) + 0.5 + gap / 2) * scale, y: rect.midY - CGFloat(p.y) * scale)
        }
        for side: CGFloat in [-1, 1] {
            path.addLines(line.map { point($0, side) })
            path.closeSubpath()
        }
        let y = shape.height * 0.2, inner = line.filter { $0.x < 0 }.min { abs($0.y - y) < abs($1.y - y) } ?? line[0]
        path.move(to: point(inner, -1))
        path.addQuadCurve(to: point(inner, 1), control: CGPoint(x: rect.midX, y: rect.midY - CGFloat(y + 0.12) * scale))
        return path
    }
}

struct GlassesStyleCard: View {
    @Binding var shape: GlassesShape
    @Binding var rim: GlassesRim
    @Binding var color: GlassesColor
    @Binding var glass: GlassesLens

    var body: some View {
        Card(title: "Style") {
            ScrollViewReader { reader in
                ScrollView(.horizontal) {
                    HStack(spacing: 10) { ForEach(GlassesShape.allCases) { button($0) } }
                }
                .scrollIndicators(.hidden)
                .contentMargins(.horizontal, 18, for: .scrollContent)
                .padding(.horizontal, -18)
                .onChange(of: shape, initial: true) { _, new in reader.scrollTo(new, anchor: .center) }
            }
            Text(shape.about).font(.subheadline).foregroundStyle(.secondary)
            Picker("Rim", selection: $rim) { ForEach(GlassesRim.allCases) { Text($0.rawValue).tag($0) } }
                .pickerStyle(.segmented)
            VStack(alignment: .leading, spacing: 8) {
                LabeledContent("Color", value: color.rawValue)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 44), spacing: 6)], spacing: 6) { ForEach(GlassesColor.allCases) { swatch($0) } }
            }
            VStack(alignment: .leading, spacing: 8) {
                Text("Lenses")
                Picker("Lenses", selection: $glass) { ForEach(GlassesLens.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented)
                if glass != .clear { Text("Sunglasses that let 17% of the light through. Dark sunglasses (category 3) let 8 to 18% through.").font(.footnote).foregroundStyle(.secondary) }
            }
        }
        .sensoryFeedback(.selection, trigger: shape)
        .sensoryFeedback(.selection, trigger: color)
    }

    private func button(_ item: GlassesShape) -> some View {
        let isChosen = item == shape
        return Button { shape = item } label: {
            VStack(spacing: 6) {
                GlassesIcon(shape: item).stroke(style: StrokeStyle(lineWidth: 2, lineJoin: .round)).frame(width: 70, height: 32)
                Text(item.rawValue).font(.footnote).lineLimit(1)
            }
            .padding(.horizontal, 10).padding(.vertical, 10)
            .foregroundStyle(isChosen ? Color.accentColor : .primary)
            .background(Color(.tertiarySystemBackground), in: .rect(cornerRadius: 14))
            .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(isChosen ? Color.accentColor : .clear, lineWidth: 2) }
        }
        .buttonStyle(.plain)
        .id(item)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }

    private func swatch(_ item: GlassesColor) -> some View {
        func paint(_ v: SIMD3<Float>) -> Color { Color(red: Double(v.x), green: Double(v.y), blue: Double(v.z)) }
        let base = paint(item.value), end = item == .tortoise ? Color(red: 0.10, green: 0.05, blue: 0.03) : base
        return Button { color = item } label: {
            Circle().fill(LinearGradient(colors: [base, end], startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay { Circle().strokeBorder(.white.opacity(0.35), lineWidth: 1) }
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
}

/// What published guides say for the face shape from the scan, or for another one that the person chooses.
struct GlassesRulesCard: View {
    /// The name of a chosen shape. Empty means automatic.
    @Binding var look: String
    @Binding var shape: GlassesShape
    let form: FaceForm?

    private var chosen: FaceLook? { FaceLook(rawValue: look) ?? form?.match.look }

    var body: some View {
        Card(title: "What style guides say") {
            LabeledContent("My face looks") {
                Picker("My face looks", selection: $look) {
                    Text(form.map { "\($0.match.look.rawValue) (automatic)" } ?? "Choose").tag("")
                    ForEach(FaceLook.allCases) { Text($0.rawValue).tag($0.rawValue) }
                }
                .fixedSize()
            }
            if let form { measured(form) }
            if let chosen {
                Text("\(chosen.rawValue): \(chosen.about)").font(.subheadline).foregroundStyle(.secondary)
                let count = GlassesGuide.count(for: chosen)
                ForEach(GlassesGuide.opinions(for: chosen)) { row($0, of: count) }
            } else {
                Text("This scan does not show enough of the forehead, cheeks or jaw. Choose the shape that looks most like your face.").font(.subheadline).foregroundStyle(.secondary)
            }
            DisclosureGroup("Are these rules true?") {
                VStack(alignment: .leading, spacing: 10) {
                    Text("The face shape names have no fixed limits. The guides describe them only in words, so the app compares your scan with one typical face for each name. Those typical faces were chosen for this app and not tested in a study.")
                    Text("The rules are style advice from shops and an eye care site. The main idea is contrast: straight frames for a soft face, curved frames for an angular face. No study was found that tests it, and the guides disagree in places.")
                    Text("For colors, guides advise to match your skin, hair or clothes. No study was found for this either.")
                    Text("One study with four experiments did test rims. Rimless glasses made faces look more trustworthy and not less attractive. They also made faces less distinctive.")
                    ForEach(GlassesGuide.all) { guide in Link(guide.name, destination: URL(string: guide.page)!).bold() }
                    Link("Study of rims (2011)", destination: URL(string: "https://doi.org/10.1024/1421-0185/a000059")!).bold()
                }
                .font(.footnote).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 10)
            }
        }
    }

    @ViewBuilder private func measured(_ form: FaceForm) -> some View {
        let match = form.match
        Text(match.isClear ? "Your scan is closest to \(match.look.rawValue)." : "Your scan is between \(match.look.rawValue) and \(match.next.rawValue).").font(.subheadline.bold())
        VStack(alignment: .leading, spacing: 8) {
            size(form.foundHairline ? "Length, chin to hairline" : "Length, estimated", form.length)
            size("Forehead width", form.forehead)
            size("Jaw width", form.jaw)
            size("Chin width", form.chin)
            Text("In percent of the width at your cheeks.\(form.foundHairline ? "" : " The hairline was not found.") Hair or a beard can change these numbers.").font(.footnote).foregroundStyle(.secondary)
        }
        Divider()
    }

    private func size(_ name: String, _ share: Float) -> some View {
        LabeledContent(name) { Text("\(Int((share * 100).rounded()))%").monospacedDigit() }.font(.subheadline)
    }

    private func row(_ opinion: GlassesGuide.Opinion, of count: Int) -> some View {
        Button { shape = opinion.shape } label: {
            HStack(spacing: 12) {
                GlassesIcon(shape: opinion.shape).stroke(style: StrokeStyle(lineWidth: 1.5, lineJoin: .round)).frame(width: 44, height: 20)
                Text(opinion.shape.rawValue)
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 2) {
                    if opinion.picks > 0 { Text("\(opinion.picks) of \(count) for").foregroundStyle(.green) }
                    if opinion.warnings > 0 { Text("\(opinion.warnings) of \(count) against").foregroundStyle(.orange) }
                }
                .font(.subheadline).monospacedDigit()
            }
            .foregroundStyle(opinion.shape == shape ? Color.accentColor : .primary)
            .frame(minHeight: 32)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityHint("Shows this shape on your face")
        .accessibilityAddTraits(opinion.shape == shape ? .isSelected : [])
    }
}
