import FaceCore
import SwiftUI

/// The first screen: the newest scan, what can be done with it, and all earlier sessions.
struct ScanListView: View {
    private enum Route: Hashable { case model(ScanInfo, SurfaceMode?) }
    private struct Comparison: Identifiable {
        let newer: ScanInfo, older: ScanInfo
        var id: UUID { newer.id }
    }

    @Environment(ScanStore.self) private var store
    @Environment(DeviceCheck.self) private var device
    @State private var path: [Route] = []
    @State private var isCapturing = false
    @State private var scanToDelete: ScanInfo?
    @State private var scanToDescribe: ScanInfo?
    /// Set when a capture ends. The questions appear after the camera screen has closed.
    @State private var newScan: ScanInfo?
    @State private var showsPerson = false
    @State private var reportScan: ScanInfo?
    @State private var planScan: ScanInfo?
    @State private var scanToChange: ScanInfo?
    @State private var scanForGlasses: ScanInfo?
    @State private var scanForHair: ScanInfo?
    @State private var comparison: Comparison?
    @State private var showsGuide = false
    @State private var showsGoal = false
    @State private var showsDevice = false

    var body: some View {
        @Bindable var store = store
        NavigationStack(path: $path) {
            List {
                if let newest = store.scans.first {
                    Section { hero(newest) }.listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
                    Section {
                        shortcuts(newest)
                    }
                        .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
                    ForEach(store.sessions) { session in
                        Section {
                            ForEach(session.scans) { row($0) }
                        } header: {
                            Text(session.date, format: .dateTime.weekday(.wide).day().month(.wide).hour().minute())
                        }
                    }
                } else { welcome }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("Face Scan")
            .toolbar {
                Button("About you", systemImage: "person.crop.circle") { showsPerson = true }
                Button("This iPhone", systemImage: "iphone.gen3") { showsDevice = true }
            }
            .sheet(isPresented: $showsGoal) { GoalView() }
            .sheet(isPresented: $showsPerson) { PersonView() }
            .sheet(item: $scanToDescribe) { ScanDetailsView(scan: $0) }
            .sheet(isPresented: $showsDevice) { DeviceView() }
            .navigationDestination(for: Route.self) { route in
                switch route { case .model(let scan, let mode): ScanDetailView(scan: scan, start: mode) }
            }
            .safeAreaInset(edge: .bottom) { newScanButton }
            .onChange(of: isCapturing) {
                device.isScanning = isCapturing
                if !isCapturing { Task { await device.update() } }
            }
            .onChange(of: store.scans.isEmpty) {
                if store.scans.isEmpty { path = [] }
            }
            .fullScreenCover(isPresented: $isCapturing, onDismiss: askForDetails) {
                CaptureView {
                    path = [.model($0, nil)]
                    newScan = $0
                }
            }
            .fullScreenCover(item: $scanForGlasses) { GlassesView(scan: $0) }
            .fullScreenCover(item: $scanForHair) { HairView(scan: $0) }
            .fullScreenCover(item: $scanToChange) { TryChangeView(scan: $0) }
            .fullScreenCover(item: $comparison) { CompareView(newer: $0.newer, older: $0.older) }
            .sheet(isPresented: $showsGuide) {
                GuideListView(scan: store.scans.first) { scan, mode in
                    showsGuide = false
                    path = [.model(scan, mode)]
                }
            }
            .sheet(item: $reportScan) { ReportView(scan: $0) }
            .sheet(item: $planScan) { PlanView(scan: $0) }
            .confirmationDialog("Delete this scan?", isPresented: .init(get: { scanToDelete != nil }, set: { if !$0 { scanToDelete = nil } }),
                                titleVisibility: .visible, presenting: scanToDelete) { scan in
                Button("Delete scan", role: .destructive) { store.delete(scan) }
            }
            .alert("Problem", isPresented: .init(get: { store.errorMessage != nil }, set: { if !$0 { store.errorMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(store.errorMessage ?? "") }
        }
    }

    private func hero(_ scan: ScanInfo) -> some View {
        let count = store.session(of: scan).scans.count
        let kind = scan.hasHead == true ? "Face and head" : scan.hasPhotos ? "Face with skin" : "Shape only"
        return Button { path = [.model(scan, nil)] } label: {
            ScanPicture(scan: scan)
                .frame(maxWidth: .infinity).frame(height: 260)
                .overlay(alignment: .topLeading) {
                    Text(count > 1 ? "\(kind) · \(count) scans" : kind)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(.ultraThinMaterial, in: .capsule)
                        .padding(14)
                }
                .overlay(alignment: .bottom) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Newest scan").font(.title2.bold())
                            Text(scan.date, format: .dateTime.day().month().hour().minute()).font(.subheadline)
                        }
                        Spacer()
                        Label("Open in 3D", systemImage: "rotate.3d").font(.subheadline.bold())
                            .padding(.horizontal, 14).padding(.vertical, 10).background(.ultraThinMaterial, in: .capsule)
                    }
                    .foregroundStyle(.white)
                    .padding(16)
                    .background(LinearGradient(colors: [.clear, .black.opacity(0.8)], startPoint: .top, endPoint: .bottom))
                }
                .clipShape(.rect(cornerRadius: 22))
        }
        .buttonStyle(.plain)
    }

    private var goalText: String {
        guard store.goal != nil, let next = store.nextGoalScan else { return "Track one change over weeks" }
        if store.goalStart == nil { return "Start deleted. Pick a new start." }
        return next > .now ? "Next: \(next.formatted(.dateTime.day().month(.abbreviated)))" : "Time for your next scan"
    }

    private func shortcuts(_ scan: ScanInfo) -> some View {
        let session = store.session(of: scan)
        let older = store.scans.first { !session.scans.contains($0) }
        return LazyVGrid(columns: [GridItem(spacing: 12), GridItem()], spacing: 12) {
            shortcut("Your plan", "Skin, face, hair and AI", "sparkles") { planScan = scan }
            shortcut(store.goal.map { $0.goal.title } ?? "My goal", goalText, store.goal?.goal.symbol ?? "target") { showsGoal = true }
            shortcut("Report", "Sizes, sides and changes", "chart.bar.xaxis") { reportScan = scan }
            shortcut("Try a change", "Move chin, nose or jaw", "slider.horizontal.3") { scanToChange = scan }
            shortcut("Glasses fit", "Sizes, shapes and colors", "eyeglasses") { scanForGlasses = scan }
            shortcut("Hair and beard", scan.hasHead == true ? "Try styles and colors" : "Needs a scan with sides", "comb", isMuted: scan.hasHead != true) { scanForHair = scan }
            if let older {
                shortcut("Compare", "This scan and the last session", "square.split.2x1") { comparison = Comparison(newer: scan, older: older) }
            }
            shortcut("Learn", "What studies prove", "book") { showsGuide = true }
        }
    }

    private func shortcut(_ title: String, _ text: String, _ symbol: String, isMuted: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                Image(systemName: symbol).font(.title2).foregroundStyle(isMuted ? AnyShapeStyle(.secondary) : AnyShapeStyle(.tint)).frame(height: 28).accessibilityHidden(true)
                Text(title).font(.headline).foregroundStyle(isMuted ? .secondary : .primary)
                Text(text).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 22))
        }
        .buttonStyle(.plain)
    }

    private func row(_ scan: ScanInfo) -> some View {
        NavigationLink(value: Route.model(scan, nil)) {
            HStack(spacing: 14) {
                ScanPicture(scan: scan).frame(width: 52, height: 60).clipShape(.rect(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 3) {
                    Text(scan.note ?? scan.date.formatted(date: .omitted, time: .shortened)).font(.headline).lineLimit(1)
                    Text([scan.note == nil ? nil : scan.date.formatted(date: .omitted, time: .shortened),
                          scan.weight.map { "\($0.formatted(.number.precision(.fractionLength(0...1)))) kg" },
                          scan.hasHead == true ? "Face and head" : scan.hasPhotos ? "Face with skin" : "Shape only"].compactMap { $0 }.joined(separator: ", "))
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            }
        }
        .swipeActions {
            Button("Delete", systemImage: "trash") { scanToDelete = scan }.tint(.red)
            Button("Details", systemImage: "pencil") { scanToDescribe = scan }.tint(.blue)
        }
        .contextMenu {
            Button("Your plan & AI", systemImage: "sparkles") { planScan = scan }
            Button("Report", systemImage: "chart.bar.xaxis") { reportScan = scan }
            Button("Glasses fit", systemImage: "eyeglasses") { scanForGlasses = scan }
            if scan.hasHead == true { Button("Hair and beard", systemImage: "comb") { scanForHair = scan } }
            Button("Details", systemImage: "pencil") { scanToDescribe = scan }
            Button("Delete", systemImage: "trash", role: .destructive) { scanToDelete = scan }
        }
    }

    /// Asks once for each session, because weight and conditions do not change within one hour.
    private func askForDetails() {
        guard let scan = newScan else { return }
        newScan = nil
        if !store.session(of: scan).hasDetails { scanToDescribe = scan }
    }

    private var welcome: some View {
        Section {
            VStack(alignment: .leading, spacing: 22) {
                Image(systemName: "faceid").font(.system(size: 64)).foregroundStyle(.tint).accessibilityHidden(true)
                Text("See your face in 3D").font(.title.bold())
                point("ruler", "Measure", "Sizes and angles, each with its error and its meaning.")
                point("arrow.left.and.right", "Compare left and right", "See where the two sides differ, and by how many millimetres.")
                point("clock.arrow.circlepath", "Follow changes", "Scan again later. The app tells you which changes are larger than the scan error.")
                point("slider.horizontal.3", "Try a change", "Move chin, nose or jaw by millimetres and see the new shape.")
                point("lock", "Private", "Scans stay on this iPhone, unless you share them.")
                Button("Learn what the app can show", systemImage: "book") { showsGuide = true }.buttonStyle(.bordered)
            }
            .padding(.vertical, 12)
        }
        .listRowBackground(Color.clear)
    }

    private func point(_ symbol: String, _ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 16) {
            Image(systemName: symbol).font(.title3).foregroundStyle(.tint).frame(width: 30).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(text).font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }

    /// Scans that still belong to the running session. A better average needs three.
    private var openSessionCount: Int? { store.missingScans > 0 ? store.sessions.first?.scans.count : nil }

    private var scanProblem: String? {
        switch DeviceFeature.faceScan.status(device.facts) {
        case .limited(let text), .locked(let text): text
        case .on: nil
        }
    }

    private var newScanButton: some View {
        VStack(spacing: 8) {
            if let scanProblem {
                Button { showsDevice = true } label: {
                    Label(scanProblem, systemImage: "info.circle")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .buttonStyle(.plain)
            } else if let count = openSessionCount {
                Text("Scan \(count) of \(TrustCheck.scanCount). Three scans give more exact numbers.")
                    .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            Button {
                device.isScanning = true
                isCapturing = true
            } label: {
                Label("New scan", systemImage: "faceid").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 8)
            }
            .buttonStyle(.borderedProminent)
            .disabled(!device.canScan)
        }
        .padding()
        .background(.bar)
    }
}

/// The front photo, or a symbol for scans without photos.
private struct ScanPicture: View {
    let scan: ScanInfo
    @Environment(ScanStore.self) private var store
    @State private var image: CGImage?

    var body: some View {
        Color(.tertiarySystemFill)
            .overlay {
                if let image { Image(decorative: image, scale: 1).resizable().scaledToFill() } else {
                    Image(systemName: "faceid").font(.title2).foregroundStyle(.secondary)
                }
            }
            .clipped()
            .task(id: scan.id) { image = await store.thumbnail(for: scan) }
            .accessibilityHidden(true)
    }
}
