import FaceCore
import SwiftUI

/// Frame sizes that match the face, and a check of one frame in its real size on the model.
struct GlassesView: View {
    let scan: ScanInfo
    @Environment(\.dismiss) private var dismiss
    @Environment(ScanStore.self) private var store
    @AppStorage("glassesLens") private var lens = 50
    @AppStorage("glassesBridge") private var bridge = 18
    @AppStorage("glassesArm") private var arm = 145
    /// Zero when it is not known.
    @AppStorage("glassesWidth") private var width = 0
    @AppStorage("glassesShape") private var shape = GlassesShape.rectangle
    @AppStorage("glassesRim") private var rim = GlassesRim.thick
    @AppStorage("glassesColor") private var color = GlassesColor.black
    /// Empty means automatic.
    @AppStorage("glassesFaceLookChoice") private var look = ""
    @AppStorage("glassesLensColor") private var glass = GlassesLens.clear
    @State private var drawn: GlassesLook?
    @State private var isDrawing = false
    @State private var orbit = Orbit(distance: 0.42, target: [0, 0.01, 0.02])
    @State private var fit: GlassesFit?
    @State private var mesh: FaceMesh?
    @State private var surface = ModelSurface.plain
    @State private var message: String?
    @State private var angle = ViewAngle.front
    @State private var angleRequest = 1

    private struct Choice: Equatable {
        let frame: GlassesFrame, shape: GlassesShape, rim: GlassesRim, color: GlassesColor, glass: GlassesLens
    }

    private var frame: GlassesFrame { GlassesFrame(lens: lens, bridge: bridge, arm: arm, width: width == 0 ? nil : width) }

    var body: some View {
        NavigationStack {
            Group {
                if let fit, let mesh { content(fit, mesh) } else if let message {
                    ContentUnavailableView("No glasses sizes", systemImage: "eyeglasses", description: Text(message))
                } else { ProgressView("Measuring for glasses") }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle("Glasses fit")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { AngleMenu(angle: $angle, request: $angleRequest) }
                ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } }
            }
        }
        .task { await load() }
    }

    private func content(_ fit: GlassesFit, _ mesh: FaceMesh) -> some View {
        VStack(spacing: 0) {
            MeshSceneView(mesh: mesh, surface: surface, angle: angle, angleRequest: angleRequest, glasses: drawn, background: 0.30, orbit: orbit)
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
                .task(id: Choice(frame: frame, shape: shape, rim: rim, color: color, glass: glass)) { await draw(fit, mesh) }
            ScrollView {
                VStack(spacing: 16) {
                    GlassesStyleCard(shape: $shape, rim: $rim, color: $color, glass: $glass)
                    GlassesRulesCard(look: $look, shape: $shape, form: fit.form)
                    sizes(fit)
                    check(fit)
                    limits(fit)
                }
                .padding(16)
            }
        }
    }

    private func draw(_ fit: GlassesFit, _ mesh: FaceMesh) async {
        isDrawing = true
        defer { isDrawing = false }
        let (frame, shape, rim, color, glass) = (frame, shape, rim, color, glass)
        let look = await Task.detached(priority: .userInitiated) {
            let model = fit.model(for: frame, shape: shape, rim: rim, color: color)
            return GlassesNode.look(model, color: color, lens: glass, light: fit.light(on: mesh, under: model, lens: glass), chin: fit.chin)
        }.value
        // A newer choice can be on its way already.
        if !Task.isCancelled { drawn = look }
    }

    private func sizes(_ fit: GlassesFit) -> some View {
        Card(title: "Look for") {
            row("Frame width", range(fit.frameWidths), "Like your face at the temples, \(millimetres(fit.templeWidth)).")
            if let lenses = fit.lenses(bridge: bridge) {
                row("Lens width", range(lenses), "With a \(bridge) mm bridge. Keeps your eyes near the middle of the lenses.")
            } else { row("Lens width", "Not measured", "The eyes were not found in the photo of this scan.") }
            if let nose = fit.noseAtBridge { row("Nose at the bridge", millimetres(nose), "Compare it with the bridge of a frame. Nose pads can be adjusted.") }
            if let arms = fit.arms {
                row("Arm length", range(arms), "About \(millimetres(fit.ear ?? 0)) to your ears, and 30 to 45 mm behind them.")
            } else { row("Arm length", "Not measured", "Your ears are not clear in this scan. Turn your head to both sides at the end of a scan, with hair behind the ears.") }
        }
    }

    private func check(_ fit: GlassesFit) -> some View {
        let checks = fit.check(frame)
        return Card(title: "Check a frame") {
            Text("Enter the three numbers from the inside of an arm, for example 50-18-145.").font(.subheadline).foregroundStyle(.secondary)
            Stepper("Lens \(lens) mm", value: $lens, in: GlassesFrame.lenses)
            Stepper("Bridge \(bridge) mm", value: $bridge, in: GlassesFrame.bridges)
            Stepper("Arm \(arm) mm", value: $arm, in: GlassesFrame.arms, step: 5)
            LabeledContent("Frame width") {
                Picker("Frame width", selection: $width) {
                    Text("Not known").tag(0)
                    ForEach(GlassesFrame.widths, id: \.self) { Text("\($0) mm").tag($0) }
                }
            }
            Divider()
            ForEach(checks) { item in
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Image(systemName: item.verdict == .fits ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(item.verdict == .fits ? .green : .orange).accessibilityHidden(true)
                    Text(text(item))
                }
                .accessibilityElement(children: .combine)
            }
            if frame.width == nil { Text("Add the frame width to check it. Shops often give it, or measure the front from hinge to hinge.").font(.footnote).foregroundStyle(.secondary) }
        }
    }

    private func limits(_ fit: GlassesFit) -> some View {
        Card {
            DisclosureGroup("How exact is it") {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Use these sizes to choose frames to try. They were not tested against an optician. A pair that already fits you well is the best check: enter its numbers here.")
                    Text("The distance between your eyes is \(fit.eyeCenters.map(millimetres) ?? "not measured"), from the middle of each eye opening. Do not use it to order lenses. An optician must measure your pupils.")
                    Text("The drawn lens width, bridge, arms and frame width have the real size. The lens height and the rim are typical for the style, because these numbers are not printed on a frame.")
                    Text("The frame has a typical curve, and it is tilted by 9 degrees and bent around the face by 6 degrees. An optician can change this for a real frame. The lenses are drawn without a prescription. Strong lenses make the eyes look smaller or larger.")
                    Text("The room in the reflections and the shadows on the skin are calculated. They are not the room of your scan.")
                    Link("How a frame is worn", destination: URL(string: "https://www.2020mag.com/article/chasing-excellence-through-mastery-of-position-of-wear-rxpertise")!).bold()
                    Link("Frame size and fit", destination: URL(string: "https://www.allaboutvision.com/eyewear/eyeglasses/fit/right-frames-size/")!).bold()
                    Link("Arm length", destination: URL(string: "https://www.allaboutvision.com/eyewear/eyeglasses/fit/eyeglasses-temple-size/")!).bold()
                }
                .font(.footnote).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 10)
            }
            .font(.headline)
        }
    }

    private func row(_ name: String, _ value: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline) {
                Text(name)
                Spacer(minLength: 8)
                Text(value).bold().monospacedDigit()
            }
            Text(text).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private func text(_ check: GlassesFit.Check) -> String {
        let name = check.part.rawValue, verb = check.part == .width ? "is" : "are", size = "\(check.difference) mm"
        return switch check.verdict {
        case .fits: "\(name): \(verb == "is" ? "fits" : "fit")"
        case .small: "\(name): \(verb) \(size) too \(check.part == .arm ? "short" : "narrow")"
        case .large: "\(name): \(verb) \(size) too \(check.part == .arm ? "long" : "wide")"
        }
    }

    private func range(_ r: ClosedRange<Int>) -> String { r.count == 1 ? "\(r.lowerBound) mm" : "\(r.lowerBound) to \(r.upperBound) mm" }
    private func millimetres(_ v: Float) -> String { String(format: "%.0f mm", v * 1000) }

    private func load() async {
        guard fit == nil else { return }
        do {
            guard let found = try await store.glassesFit(for: scan) else {
                message = "Nose, face sides or eyes were not found. Scan again with the full face in view."
                return
            }
            if scan.hasHead == true {
                (mesh, surface) = try await store.head(for: scan)
            } else {
                mesh = try await store.mesh(for: scan)
                surface = scan.hasPhotos ? try await store.photoSurface(for: scan) : ModelSurface(.plain)
            }
            fit = found
        } catch { message = error.localizedDescription }
    }
}
