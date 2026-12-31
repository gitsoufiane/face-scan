import FaceCore
import simd
import SwiftUI

enum SurfaceMode: String, CaseIterable, Identifiable {
    case photo = "Photo", head = "Head", shape = "Shape", symmetry = "Symmetry", relief = "Curves"
    case redness = "Redness", spots = "Dark spots", lines = "Fine lines"
    var id: Self { self }

    enum Group: String, CaseIterable, Identifiable {
        case look = "Look", form = "Shape", skin = "Skin"
        var id: Self { self }
        var modes: [SurfaceMode] {
            switch self {
            case .look: [.photo, .head]
            case .form: [.shape, .symmetry, .relief]
            case .skin: [.redness, .spots, .lines]
            }
        }
    }

    var group: Group { Group.allCases.first { $0.modes.contains(self) } ?? .look }

    /// Short name inside its group.
    var name: String {
        switch self {
        case .photo: "Face"
        case .shape: "Light"
        case .symmetry: "Left and right"
        default: rawValue
        }
    }

    var skinMap: SkinMap? {
        switch self {
        case .redness: .redness
        case .spots: .spots
        case .lines: .lines
        default: nil
        }
    }

    var needsPhotos: Bool { self == .photo || self == .head || skinMap != nil }

    func isAvailable(in scan: ScanInfo) -> Bool {
        self == .head ? scan.hasHead == true : scan.hasPhotos || !needsPhotos
    }
    var usesLight: Bool { !needsPhotos }

    func explanation(for scan: ScanInfo) -> String {
        let hasMask = scan.hasSkinMask == true
        return switch self {
        case .photo: "Your skin from the photos. Choose Close-up, then tap a place."
        case .head: "With hair, ears and neck. These parts move, so they are less exact than the face."
        case .shape: "Move the light to the side to see small shapes."
        case .relief: "Orange: ridges. Blue: folds and hollows."
        case .symmetry: "Orange: further out than the same place on the other side. Blue: further in."
        case .redness: "Red: redder than your typical skin. Lips are normally red."
        case .spots: "Brown: small places darker than the skin around them. " + (hasMask ? "Most hair is left out." : "Brows, lashes and beard also show.")
        case .lines: "Blue: thin dark lines. " + (hasMask ? "Most hair is left out." : "Hair also shows.") + " Light from one side makes lines stronger."
        }
    }
}

enum TrustCheck {
    static let scanCount = 3
}

struct ScanDetailView: View {
    private enum Tool { case turn, measure, closeUp }

    let scan: ScanInfo
    @Environment(ScanStore.self) private var store
    @State private var mesh: FaceMesh?
    @State private var loadError: String?
    @State private var mode: SurfaceMode
    @State private var surface = ModelSurface.plain
    /// The model that belongs to `surface`: the face, or the whole head.
    @State private var shownMesh: FaceMesh?
    @State private var isPreparing = false
    @State private var symmetry: SurfaceDifference?
    @State private var onlyConfirmed = false
    @State private var angle = ViewAngle.front
    @State private var angleRequest = 0
    @State private var light = 35.0
    @State private var tool = Tool.turn
    @State private var markers: [SIMD3<Float>] = []
    @State private var closeUp: CloseUpView.Target?
    @State private var exportFiles: [URL] = []
    @State private var showsReport = false
    @State private var showsPlan = false
    @State private var triesChange = false
    @State private var showsGlasses = false
    @State private var showsHair = false
    @State private var showsDetails = false
    @State private var topic: GuideTopic?
    @State private var comparison: ScanInfo?

    init(scan: ScanInfo, start: SurfaceMode? = nil) {
        self.scan = scan
        let first = start.flatMap { $0.isAvailable(in: scan) ? $0 : nil }
        _mode = State(initialValue: first ?? (scan.hasPhotos ? .photo : .shape))
    }

    var body: some View {
        Group {
            if let mesh = shownMesh ?? mesh {
                MeshSceneView(mesh: mesh, surface: surface, lightAngle: mode.usesLight && mode == .shape ? light : 0, angle: angle,
                              angleRequest: angleRequest, markers: markers, onTap: tool == .turn ? nil : { tapped($0, mesh) })
                    .ignoresSafeArea(edges: .horizontal)
                    .overlay(alignment: .top) { statusBadge.padding(8) }
                    .safeAreaInset(edge: .bottom) { controls }
            } else if let loadError {
                ContentUnavailableView("Cannot open scan", systemImage: "exclamationmark.triangle", description: Text(loadError))
            } else {
                ProgressView("Opening scan")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .navigationTitle(Text(scan.date, format: .dateTime.day().month().hour().minute()))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbar }
        .task { await load() }
        .task(id: SurfaceRequest(mode: mode, onlyConfirmed: onlyConfirmed, isLoaded: mesh != nil)) { await paint() }
        .sheet(isPresented: $showsReport) { ReportView(scan: scan) }
        .sheet(isPresented: $showsPlan) { PlanView(scan: scan) }
        .sheet(isPresented: $showsDetails) { ScanDetailsView(scan: store.scans.first { $0.id == scan.id } ?? scan) }
        .fullScreenCover(isPresented: $triesChange) { TryChangeView(scan: scan) }
        .fullScreenCover(isPresented: $showsGlasses) { GlassesView(scan: scan) }
        .fullScreenCover(isPresented: $showsHair) { HairView(scan: scan) }
        .sheet(item: $topic) { topic in
            NavigationStack {
                GuideTopicView(topic: topic).toolbar { Button("Done") { self.topic = nil } }
            }
        }
        .sheet(item: $closeUp) { CloseUpView(scan: scan, target: $0) }
        .fullScreenCover(item: $comparison) { other in
            CompareView(newer: scan.date > other.date ? scan : other, older: scan.date > other.date ? other : scan)
        }
    }

    private struct SurfaceRequest: Hashable {
        let mode: SurfaceMode
        let onlyConfirmed: Bool
        let isLoaded: Bool
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarTrailing) {
            Button("Report", systemImage: "chart.bar.xaxis") { showsReport = true }.disabled(mesh == nil)
            Menu("More", systemImage: "ellipsis.circle") {
                Button("Your plan & AI", systemImage: "sparkles") { showsPlan = true }.disabled(mesh == nil)
                Button("Try a change", systemImage: "slider.horizontal.3") { triesChange = true }.disabled(mesh == nil)
                Button("Glasses fit", systemImage: "eyeglasses") { showsGlasses = true }.disabled(mesh == nil)
                if scan.hasHead == true { Button("Hair and beard", systemImage: "comb") { showsHair = true }.disabled(mesh == nil) }
                Button("Scan details", systemImage: "pencil") { showsDetails = true }
                Menu("Compare with", systemImage: "square.split.2x1") {
                    ForEach(store.scans.filter { $0.id != scan.id }) { other in
                        Button { comparison = other } label: { Text(other.date, format: .dateTime.day().month().hour().minute()) }
                    }
                }
                .disabled(store.scans.count < 2)
                ShareLink("Share files", items: exportFiles).disabled(exportFiles.isEmpty)
            }
        }
    }

    @ViewBuilder private var statusBadge: some View {
        if let text = statusText {
            Text(text)
                .font(.callout.monospacedDigit())
                .multilineTextAlignment(.center)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(.ultraThinMaterial, in: .rect(cornerRadius: 14))
        }
    }

    private var statusText: String? {
        func millimetres(_ v: Float) -> String { String(format: "%.1f mm", v * 1000) }
        switch tool {
        case .measure:
            switch markers.count {
            case 0: return "Tap the first point"
            case 1: return "Tap the second point"
            default: return "Straight distance: \(millimetres(simd_distance(markers[0], markers[1])))"
            }
        case .closeUp: return "Tap a place to see the original photo"
        case .turn: break
        }
        if isPreparing { return "Preparing" }
        guard mode == .symmetry, let symmetry else { return nil }
        return onlyConfirmed ? "Seen in all \(TrustCheck.scanCount) scans: largest areas \(millimetres(symmetry.percentile90))"
            : "Left/right difference: typical \(millimetres(symmetry.median)), largest areas \(millimetres(symmetry.percentile90))"
    }

    private func modes(in group: SurfaceMode.Group) -> [SurfaceMode] { group.modes.filter { $0.isAvailable(in: scan) } }

    private var controls: some View {
        let groups = SurfaceMode.Group.allCases.filter { !modes(in: $0).isEmpty }
        return VStack(spacing: 12) {
            VStack(spacing: 10) {
                if groups.count > 1 {
                    Picker("View", selection: .init(get: { mode.group }, set: { if let first = modes(in: $0).first { mode = first } })) {
                        ForEach(groups) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }
                if modes(in: mode.group).count > 1 {
                    HStack(spacing: 8) {
                        ForEach(modes(in: mode.group)) { item in
                            Button { mode = item } label: { Text(item.name).lineLimit(1).minimumScaleFactor(0.8).frame(maxWidth: .infinity) }
                                .buttonStyle(.bordered)
                                .buttonBorderShape(.capsule)
                                .tint(mode == item ? .accentColor : .secondary)
                                .accessibilityAddTraits(mode == item ? .isSelected : [])
                        }
                    }
                }
            }
            .padding(.horizontal)
            if mode == .symmetry { trustRow.padding(.horizontal) }
            HStack(spacing: 12) {
                AngleMenu(angle: $angle, request: $angleRequest).labelStyle(.iconOnly).buttonStyle(.bordered)
                if mode == .shape {
                    Image(systemName: "sun.max").accessibilityHidden(true)
                    Slider(value: $light, in: -85...85) { Text("Light direction") }
                } else { Spacer() }
                toolButton("Measure", "ruler", .measure)
                if scan.hasPhotos { toolButton("Close-up", "plus.magnifyingglass", .closeUp) }
            }
            .padding(.horizontal)
            if mode == .symmetry || mode == .relief {
                HeatLegend(low: mode == .symmetry ? "Further in" : "Fold", high: mode == .symmetry ? "Further out" : "Ridge")
            }
            HStack(alignment: .top, spacing: 12) {
                Text(mode.explanation(for: scan))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    // Room for two lines, so the model does not move when the text changes.
                    .frame(maxWidth: .infinity, minHeight: 36, alignment: .topLeading)
                Button("What does this mean?", systemImage: "info.circle") { topic = mode.guide }
                    .labelStyle(.iconOnly).font(.title3).frame(minWidth: 44, minHeight: 44)
            }
            .padding(.horizontal)
        }
        .padding(.vertical, 12)
        .background(.bar)
    }

    @ViewBuilder private var trustRow: some View {
        let missing = TrustCheck.scanCount - store.trustGroup(for: scan).count
        if missing <= 0 {
            Toggle("Only differences seen in \(TrustCheck.scanCount) scans", isOn: $onlyConfirmed)
        } else {
            Label("Make \(missing) more today to confirm these differences", systemImage: "checkmark.seal")
                .font(.footnote).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func toolButton(_ name: String, _ symbol: String, _ value: Tool) -> some View {
        Toggle(name, systemImage: symbol, isOn: .init(get: { tool == value }, set: { isOn in
            tool = isOn ? value : .turn
            markers = []
        }))
        .toggleStyle(.button)
        .labelStyle(.iconOnly)
        .controlSize(.large)
    }

    private func tapped(_ point: SIMD3<Float>, _ mesh: FaceMesh) {
        switch tool {
        case .measure: markers = markers.count == 2 ? [point] : markers + [point]
        case .closeUp:
            guard let nearest = mesh.positions.indices.min(by: {
                simd_distance_squared(mesh.positions[$0], point) < simd_distance_squared(mesh.positions[$1], point)
            }) else { return }
            closeUp = .init(point: point, normal: mesh.normals[nearest])
        case .turn: break
        }
    }

    private func load() async {
        guard mesh == nil else { return }
        do {
            let loaded = try await store.mesh(for: scan)
            mesh = loaded
            exportFiles = try await store.exportFiles(for: scan, mesh: loaded)
        } catch {
            if mesh == nil { loadError = error.localizedDescription } else { store.errorMessage = error.localizedDescription }
        }
    }

    private func paint() async {
        guard let mesh else { return }
        isPreparing = true
        defer { isPreparing = false }
        do {
            let next: ModelSurface
            var nextMesh = mesh
            switch mode {
            case .photo: next = try await store.photoSurface(for: scan)
            case .head: (nextMesh, next) = try await store.head(for: scan)
            case .shape: next = ModelSurface(.plain)
            case .relief:
                next = await Task.detached { ModelSurface(.vertices(mesh.relief().map { HeatColor.color($0, limit: 0.0008) })) }.value
            case .symmetry:
                var others: [FaceMesh] = []
                if onlyConfirmed { for other in store.trustGroup(for: scan).dropFirst() { others.append(try await store.mesh(for: other)) } }
                let input = others
                let result = await Task.detached { input.isEmpty ? mesh.asymmetry() : mesh.confirmedAsymmetry(with: input) }.value
                guard !Task.isCancelled else { return }
                symmetry = result
                next = ModelSurface(.vertices(result.values.map { HeatColor.color($0, limit: 0.003) }))
            case .redness, .spots, .lines:
                guard let map = mode.skinMap else { return }
                next = try await store.skinSurface(map, for: scan)
            }
            // A newer choice may have started while this one was calculated.
            guard !Task.isCancelled else { return }
            surface = next
            shownMesh = nextMesh
        } catch {
            guard !Task.isCancelled else { return }
            surface = ModelSurface(.plain)
            shownMesh = mesh
            store.errorMessage = error.localizedDescription
        }
    }
}
