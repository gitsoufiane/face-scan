import FaceCore
import SwiftUI

/// The person moves parts of the own face model by millimetres. Only the gray shape changes, never a photo.
struct TryChangeView: View {
    let scan: ScanInfo
    @Environment(\.dismiss) private var dismiss
    @Environment(ScanStore.self) private var store
    @State private var sculpt: FaceSculpt?
    @State private var changes: [FaceSculpt.Control: Float] = [:]
    @State private var control = FaceSculpt.Control.chinForward
    @State private var result: FaceSculpt.Result?
    @State private var surface = ModelSurface(.plain)
    @State private var original = ModelSurface(.plain)
    @State private var showsOriginal = false
    @State private var angle = ViewAngle.leftThreeQuarter
    @State private var angleRequest = 1
    @State private var message: String?

    private var hasChanges: Bool { changes.values.contains { $0 != 0 } }

    var body: some View {
        NavigationStack {
            Group {
                if let sculpt, let result { content(sculpt, result) } else if let message {
                    ContentUnavailableView("Cannot change this scan", systemImage: "face.dashed", description: Text(message))
                } else { ProgressView("Opening scan") }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle("Try a change")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Reset") { changes = [:] }.disabled(!hasChanges) }
                ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } }
            }
        }
        .task { await load() }
        .task(id: changes) { await apply() }
    }

    private func content(_ sculpt: FaceSculpt, _ result: FaceSculpt.Result) -> some View {
        MeshSceneView(mesh: showsOriginal ? sculpt.original : result.mesh, surface: showsOriginal ? original : surface, angle: angle, angleRequest: angleRequest)
            .ignoresSafeArea(edges: .horizontal)
            .overlay(alignment: .topLeading) {
                if let changed = result.outline {
                    VStack(spacing: 4) {
                        OutlinePair(before: sculpt.outline, after: changed).frame(width: 78, height: 120)
                        HStack(spacing: 6) {
                            Text("Before").foregroundStyle(.secondary)
                            Text("After").foregroundStyle(Color.accentColor)
                        }
                        .font(.caption2.weight(.semibold))
                    }
                    .padding(10)
                    .background(.ultraThinMaterial, in: .rect(cornerRadius: 16))
                    .padding(12)
                }
            }
            .safeAreaInset(edge: .bottom) { controls(sculpt, result) }
    }

    private func controls(_ sculpt: FaceSculpt, _ result: FaceSculpt.Result) -> some View {
        VStack(spacing: 14) {
            HStack {
                AngleMenu(angle: $angle, request: $angleRequest).labelStyle(.iconOnly).buttonStyle(.bordered)
                Spacer()
                Toggle("Show original", isOn: $showsOriginal).toggleStyle(.button).disabled(!hasChanges)
            }
            ScrollViewReader { reader in
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(FaceSculpt.Control.allCases) { item in
                            let amount = changes[item] ?? 0
                            let isChosen = item == control
                            Button { control = item } label: {
                                HStack(spacing: 5) {
                                    Text(item.rawValue)
                                    if amount != 0 {
                                        Text(text(amount))
                                            .font(.caption.bold().monospacedDigit())
                                            .foregroundStyle(isChosen ? Color.accentColor : .secondary)
                                    }
                                }
                                .font(.subheadline)
                                .lineLimit(1)
                                .padding(.horizontal, 12)
                                .frame(minHeight: 38)
                                .foregroundStyle(isChosen ? Color.accentColor : .primary)
                                .background(Color(.tertiarySystemBackground), in: .capsule)
                                .overlay { Capsule().strokeBorder(isChosen ? Color.accentColor : amount != 0 ? Color.secondary.opacity(0.4) : .clear, lineWidth: isChosen ? 2 : 1) }
                            }
                            .buttonStyle(.plain)
                            .id(item)
                            .accessibilityAddTraits(isChosen ? .isSelected : [])
                        }
                    }
                }
                .scrollIndicators(.hidden)
                .contentMargins(.horizontal, 16, for: .scrollContent)
                .padding(.horizontal, -16)
                .onChange(of: control, initial: true) { _, new in reader.scrollTo(new, anchor: .center) }
            }
            .sensoryFeedback(.selection, trigger: control)
            HStack {
                Text(control.rawValue).font(.headline)
                Spacer()
                Text(text(changes[control] ?? 0)).font(.title2.bold().monospacedDigit())
            }
            VStack(spacing: 2) {
                Slider(value: .init(get: { Double(changes[control] ?? 0) * 1000 }, set: { changes[control] = Float($0) / 1000 }),
                       in: -Double(control.limit * 1000)...Double(control.limit * 1000), step: 0.5) { Text(control.rawValue) }
                    // Zero is in the middle, so a filled left part would be misleading.
                    .tint(Color(.systemGray4))
                    .accessibilityValue(text(changes[control] ?? 0))
                HStack {
                    Text(control.ends.low)
                    Spacer()
                    Text(control.ends.high)
                }
                .font(.caption).foregroundStyle(.secondary)
            }
            Text(effect(sculpt, result)).font(.footnote)
                // Room for three lines, so the model does not move when the text changes.
                .frame(maxWidth: .infinity, minHeight: 52, alignment: .topLeading)
            Text("This only moves the surface. It does not predict surgery, treatment or weight loss.")
                .font(.footnote).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding()
        .background(.bar)
    }

    /// The side view numbers that a change moves without being asked for, plus a summary of active non-profile edits.
    private func effect(_ sculpt: FaceSculpt, _ result: FaceSculpt.Result) -> String {
        guard hasChanges else { return "Choose a part and move the slider." }
        guard let after = result.outline?.values else { return "The side line of this shape cannot be measured." }
        let before = sculpt.outline.values
        var lines = [MeasurementKind.upperLip, .lowerLip, .profileAngle].compactMap { kind -> String? in
            guard let oldValue = before[kind], let newValue = after[kind], abs(kind.display(newValue - oldValue)) >= 0.3 else { return nil }
            return "\(kind.name) \(kind.text(oldValue)) → \(kind.text(newValue))"
        }
        if lines.isEmpty {
            let active = FaceSculpt.Control.allCases.compactMap { item -> String? in
                guard let amount = changes[item], amount != 0 else { return nil }
                return "\(item.rawValue) \(text(amount))"
            }
            lines.append("Changed: \(active.joined(separator: ", ")). Side profile numbers stay the same.")
        }
        return lines.joined(separator: "\n")
    }

    private func text(_ value: Float) -> String { value == 0 ? "0 mm" : String(format: "%+.1f mm", value * 1000) }

    private func load() async {
        guard sculpt == nil else { return }
        do {
            let mesh = try await store.mesh(for: scan)
            guard let made = await Task.detached(priority: .userInitiated, operation: { FaceSculpt(mesh) }).value else {
                message = "Nose, lips and chin were not found. Scan again with the full face in view."
                return
            }
            result = made.applying([:])
            sculpt = made
        } catch { message = error.localizedDescription }
    }

    private func apply() async {
        guard let sculpt else { return }
        let changes = changes
        let next = await Task.detached(priority: .userInitiated) { sculpt.applying(changes) }.value
        // The slider can have moved on while this shape was calculated.
        guard !Task.isCancelled else { return }
        result = next
        surface = ModelSurface(.plain)
        if !hasChanges { showsOriginal = false }
    }
}

/// The side line before (gray) and after (blue) the change.
private struct OutlinePair: View {
    let before: FaceOutline
    let after: FaceOutline

    var body: some View {
        Canvas { context, size in
            let all = before.line + after.line
            guard let top = all.map(\.x).max(), let bottom = all.map(\.x).min(), let front = all.map(\.y).max(), let back = all.map(\.y).min(), top > bottom, front > back else { return }
            let scale = min(size.height / CGFloat(top - bottom), size.width / CGFloat(front - back))
            func path(_ line: [SIMD2<Float>]) -> Path {
                var path = Path()
                path.addLines(line.map { CGPoint(x: CGFloat(front - $0.y) * scale, y: CGFloat(top - $0.x) * scale) })
                return path
            }
            context.stroke(path(before.line), with: .color(.white.opacity(0.55)), style: StrokeStyle(lineWidth: 2, dash: [3, 3]))
            context.stroke(path(after.line), with: .color(.accentColor), style: StrokeStyle(lineWidth: 2, lineJoin: .round))
        }
        .accessibilityElement()
        .accessibilityLabel("Side line of the face before and after the change")
    }
}
