import FaceCore
import simd
import SwiftUI

/// Two scans in the same position: a slider between them, a map of the change, and the volume in each area.
struct CompareView: View {
    private enum Mode: String, CaseIterable, Identifiable {
        case shape = "Shape", photo = "Photo", change = "Change"
        var id: Self { self }
    }

    let newer: ScanInfo
    let older: ScanInfo
    var startsWithPhoto = false
    @Environment(\.dismiss) private var dismiss
    @Environment(ScanStore.self) private var store
    @State private var newMesh: FaceMesh?
    @State private var oldMesh: FaceMesh?
    @State private var newPhoto: ModelSurface?
    @State private var oldPhoto: ModelSurface?
    @State private var lightComparison: ScanLight.Comparison?
    @State private var changeSurface: ModelSurface?
    @State private var regions: [RegionChange] = []
    @State private var mode = Mode.shape
    @State private var split = 0.5
    @State private var angle = ViewAngle.front
    @State private var angleRequest = 0
    @State private var orbit = Orbit()
    @State private var message: String?

    private var hasPhotos: Bool { newer.hasPhotos && older.hasPhotos }

    var body: some View {
        NavigationStack {
            Group {
                if let newMesh, let oldMesh { content(newMesh, oldMesh) } else if let message {
                    ContentUnavailableView("Cannot compare", systemImage: "exclamationmark.triangle", description: Text(message))
                } else { ProgressView("Aligning the two scans") }
            }
            .navigationTitle("Compare")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { AngleMenu(angle: $angle, request: $angleRequest) }
                ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } }
            }
        }
        .task {
            if startsWithPhoto, hasPhotos { mode = .photo }
            await load()
        }
    }

    private func content(_ new: FaceMesh, _ old: FaceMesh) -> some View {
        VStack(spacing: 12) {
            Picker("View", selection: $mode) {
                ForEach(Mode.allCases.filter { $0 != .photo || hasPhotos }) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)
            if !newer.isMeasured(like: older) {
                Label("An earlier version of the app made one of these scans. A small part of the difference can come from that.", systemImage: "exclamationmark.triangle")
                    .font(.footnote).foregroundStyle(.orange).padding(.horizontal)
            }
            if mode == .photo, let lightComparison {
                let color: Color = switch lightComparison.match {
                case .good: .green
                case .caution: .secondary
                case .mismatch: .orange
                }
                let symbol = switch lightComparison.match {
                case .good: "sun.max.fill"
                case .caution: "info.circle.fill"
                case .mismatch: "exclamationmark.triangle.fill"
                }
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: symbol).foregroundStyle(color)
                    Text("**\(lightComparison.headline).** \(lightComparison.detail)")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 14))
                .padding(.horizontal)
            }
            if mode == .change { change(new) } else { slider(new, old) }
        }
        .padding(.vertical, 8)
    }

    private func slider(_ new: FaceMesh, _ old: FaceMesh) -> some View {
        GeometryReader { area in
            let x = area.size.width * split
            ZStack(alignment: .leading) {
                MeshSceneView(mesh: new, surface: mode == .photo ? newPhoto ?? .plain : .plain, angle: angle, angleRequest: angleRequest, orbit: orbit)
                MeshSceneView(mesh: old, surface: mode == .photo ? oldPhoto ?? .plain : .plain, angle: angle, angleRequest: angleRequest, orbit: orbit)
                    .mask(alignment: .leading) { Rectangle().frame(width: x) }
                    // The model below receives all touches, and the shared orbit moves both.
                    .allowsHitTesting(false)
                Rectangle().fill(.white).frame(width: 2).offset(x: x - 1).allowsHitTesting(false)
                Image(systemName: "arrow.left.and.right.circle.fill")
                    .font(.system(size: 40)).foregroundStyle(.black, .white)
                    .contentShape(Circle())
                    .offset(x: x - 20)
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .padding(.bottom, 24)
                    .gesture(DragGesture(coordinateSpace: .named("compare")).onChanged { split = min(max($0.location.x / area.size.width, 0.05), 0.95) })
                    .accessibilityElement()
                    .accessibilityLabel("Divider between the two scans")
                    .accessibilityValue(Text(split, format: .percent.precision(.fractionLength(0))))
                    .accessibilityAdjustableAction { split = min(max(split + ($0 == .increment ? 0.1 : -0.1), 0.05), 0.95) }
            }
            .coordinateSpace(.named("compare"))
            .overlay(alignment: .topLeading) { date(older).padding(10) }
            .overlay(alignment: .topTrailing) { date(newer).padding(10) }
        }
    }

    private func date(_ scan: ScanInfo) -> some View {
        Text(scan.date, format: .dateTime.day().month().hour().minute())
            .font(.footnote.bold()).padding(.horizontal, 10).padding(.vertical, 6).background(.ultraThinMaterial, in: .capsule)
    }

    private func change(_ new: FaceMesh) -> some View {
        VStack(spacing: 8) {
            MeshSceneView(mesh: new, surface: changeSurface ?? .plain, lightAngle: 0, angle: angle, angleRequest: angleRequest, orbit: orbit)
            HeatLegend(low: "Further in", high: "Further out")
            List {
                Section {
                    ForEach(regions) { item in
                        HStack {
                            Text(item.region.rawValue)
                            Spacer()
                            Text(abs(item.volume) < 0.05 ? "0.0 cm³" : String(format: "%+.1f cm³", item.volume))
                                .monospacedDigit()
                                .foregroundStyle(item.isReal ? .orange : .secondary)
                        }
                    }
                } header: { Text("Volume change since the older scan") } footer: {
                    Text(regions.contains(where: \.isReal)
                         ? "Orange values are larger than the usual difference between two scans. Weight, sleep, salt and jaw position can all cause them."
                         : "All values are within the usual difference between two scans, so there is no clear change.")
                }
            }
            .listStyle(.insetGrouped)
            .frame(maxHeight: 280)
        }
    }

    private func load() async {
        guard newMesh == nil else { return }
        do {
            let new = try await store.mesh(for: newer), old = try await store.mesh(for: older)
            let (moved, difference, volumes) = await Task.detached(priority: .userInitiated) {
                let compared = new.comparison(with: old)
                return (compared.aligned, compared.difference, new.volumeChange(compared.difference))
            }.value
            changeSurface = ModelSurface(.vertices(difference.values.map { HeatColor.color($0, limit: 0.003) }))
            regions = volumes
            newMesh = new
            oldMesh = moved
            if hasPhotos {
                newPhoto = try await store.photoSurface(for: newer)
                oldPhoto = try await store.photoSurface(for: older)
                let newLight = await store.light(for: newer)
                let oldLight = await store.light(for: older)
                lightComparison = ScanLight.compare(newer: newLight, older: oldLight, newerDate: newer.date, olderDate: older.date)
            }
        } catch {
            if newMesh == nil { message = error.localizedDescription } else { store.errorMessage = error.localizedDescription }
        }
    }
}

enum HeatColor {
    static let low = SIMD3<Float>(0.12, 0.42, 0.95), middle = SIMD3<Float>(repeating: 0.88), high = SIMD3<Float>(0.95, 0.42, 0.08)

    static func color(_ value: Float, limit: Float) -> SIMD3<Float> {
        guard !value.isNaN else { return SIMD3(repeating: 0.28) }
        let t = min(max(value / limit, -1), 1)
        return simd_mix(middle, t > 0 ? high : low, SIMD3(repeating: abs(t)))
    }
}

struct HeatLegend: View {
    let low: String
    let high: String

    var body: some View {
        func color(_ c: SIMD3<Float>) -> Color { Color(red: Double(c.x), green: Double(c.y), blue: Double(c.z)) }
        return HStack {
            Text(low)
            LinearGradient(colors: [color(HeatColor.low), color(HeatColor.middle), color(HeatColor.high)], startPoint: .leading, endPoint: .trailing)
                .frame(height: 8).clipShape(.capsule).accessibilityHidden(true)
            Text(high)
        }
        .font(.caption).foregroundStyle(.secondary).padding(.horizontal)
    }
}

struct AngleMenu: View {
    @Binding var angle: ViewAngle
    @Binding var request: Int

    var body: some View {
        Menu("View angle", systemImage: "rotate.3d") {
            ForEach(ViewAngle.allCases) { item in
                Button(item.rawValue) {
                    angle = item
                    request += 1
                }
            }
        }
    }
}
