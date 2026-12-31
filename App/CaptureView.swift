import ARKit
import FaceCore
import SwiftUI

struct CaptureView: View {
    let onFinish: (ScanInfo) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(ScanStore.self) private var store
    @Environment(DeviceCheck.self) private var device
    @State private var session = CaptureSession()
    @State private var reviewSurface: ModelSurface?
    @State private var isSaving = false

    /// Stays true while the texture is made, because both steps are one task.
    private var isBuilding: Bool {
        switch session.phase {
        case .building, .texturing: true
        default: false
        }
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            switch session.phase {
            case .intro: intro
            case .scanning: scanning
            case .sides: sides
            case .portrait: PortraitGuide(session: session.portraitCamera.session, onSkip: session.finishCapture)
            case .building(let value):
                ProgressView(value: value) { Text("Building your 3D model") }.padding(40)
            case .texturing:
                ProgressView { Text("Adding your skin from the photos") }.controlSize(.large)
            case .review:
                if let result = session.result { review(result) }
            case .failed(let message):
                ContentUnavailableView {
                    Label("Scan stopped", systemImage: "exclamationmark.triangle")
                } description: { Text(message) } actions: {
                    Button("Try again") { Task { await session.start() } }.buttonStyle(.borderedProminent)
                }
            }
        }
        .overlay(alignment: .topTrailing) {
            Button("Close", systemImage: "xmark") { dismiss() }
                .labelStyle(.iconOnly)
                .buttonStyle(.bordered)
                .buttonBorderShape(.circle)
                .controlSize(.large)
                .padding()
        }
        .task {
            UIApplication.shared.isIdleTimerDisabled = true
        }
        .task(id: isBuilding) { if isBuilding { await session.build() } }
        .alert("Problem", isPresented: .init(get: { store.errorMessage != nil }, set: { if !$0 { store.errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(store.errorMessage ?? "") }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            session.stop()
        }
    }

    private var intro: some View {
        VStack(spacing: 28) {
            Spacer()
            Image(systemName: "faceid").font(.system(size: 72)).foregroundStyle(.tint).accessibilityHidden(true)
            Text("Before you scan").font(.largeTitle.bold())
            VStack(alignment: .leading, spacing: 20) {
                tip("sun.max", "Face a window or a soft light. Avoid strong light from one side.")
                tip("eyeglasses", "Remove glasses and move hair off your face.")
                tip("face.smiling.inverse", "Relax your face. Close your mouth, teeth lightly together.")
                tip("iphone", "Keep the phone still, about 30 cm away. Turn your head slowly.")
                if DeviceFeature.sides.isUsable(device.facts) { tip("arrow.left.and.right", "At the end, you turn your head away from the phone, once to each side, and move the phone over your head to the back. This scans your ears and hair. You can skip it.") }
                tip("speaker.wave.2", "Turn on the sound. A voice tells you where to turn.")
            }
            Spacer()
            Button { Task { await session.start() } } label: { Text("Start scan").frame(maxWidth: .infinity) }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
        }
        .padding()
    }

    private func tip(_ symbol: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Image(systemName: symbol).foregroundStyle(.tint).frame(width: 28).accessibilityHidden(true)
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func review(_ result: BuiltScan) -> some View {
        VStack(spacing: 16) {
            Text(session.missing.isEmpty ? "Scan complete" : "One more step").font(.title2.bold()).padding(.top, 64)
            MeshSceneView(mesh: result.reconstruction.mesh, surface: reviewSurface ?? .plain, lightAngle: 35,
                          angle: session.missing.contains(.underChin) ? .below : .front, angleRequest: 1)
                .clipShape(.rect(cornerRadius: 20))
            Text(session.missing.isEmpty ? "All areas of your face were measured. Drag to turn the model."
                 : "Not measured: \(session.missing.map(\.rawValue).formatted(.list(type: .and))). Scan this area to finish. The images you already have are kept.")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            if result.texture == nil {
                Label("No sharp photos were taken, so this scan shows shape only.", systemImage: "exclamationmark.triangle")
                    .font(.footnote).foregroundStyle(.orange)
            }
            // An incomplete model gives wrong measurements, so it cannot be saved.
            if session.missing.isEmpty {
                Button { save(result) } label: { Text("Save scan").frame(maxWidth: .infinity) }
                    .buttonStyle(.borderedProminent)
                    .disabled(isSaving)
            } else {
                Button { session.scanMissingAreas() } label: { Text("Scan the missing area").frame(maxWidth: .infinity) }
                    .buttonStyle(.borderedProminent)
            }
        }
        .controlSize(.large)
        .padding()
        .task {
            guard let texture = result.texture else { return }
            reviewSurface = await Task.detached { TexturePainter.surface(color: texture) }.value
        }
        .onDisappear { reviewSurface = nil }
    }

    private func save(_ result: BuiltScan) {
        isSaving = true
        Task {
            do {
                let scan = try await store.save(result)
                dismiss()
                onFinish(scan)
            } catch {
                isSaving = false
                store.errorMessage = "The scan could not be saved: \(error.localizedDescription)"
            }
        }
    }

    private var sides: some View {
        SideGuide(path: session.sidePath, problem: session.sideProblem, onSkip: session.finishSides) {
            CameraPreview(session: session.arSession)
        }
    }

    private var scanning: some View {
        CaptureGuide(guidance: session.guidance, current: session.current, isCapturing: session.isCapturing,
                     needsMoreAngle: session.needsMoreAngle, previousLight: store.scans.first?.light, fraction: session.fraction) {
            CameraPreview(session: session.arSession)
        }
    }
}

/// The last step: one photo that shows which places are skin.
struct PortraitGuide: View {
    let session: AVCaptureSession
    let onSkip: () -> Void

    var body: some View {
        VStack(spacing: 24) {
            VStack(spacing: 6) {
                Text("Look straight at the phone").font(.title2.bold())
                Text("Last photo. It separates skin from hair").font(.headline).foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.center)
            .padding(.top, 72)
            PhotoPreview(session: session).frame(width: 300, height: 300).clipShape(Circle())
                .overlay { Circle().stroke(.white.opacity(0.3), lineWidth: 6) }
                .accessibilityHidden(true)
            Spacer(minLength: 0)
            Button("Finish without this photo", action: onSkip).buttonStyle(.bordered).controlSize(.large)
        }
        .padding()
    }
}

private struct PhotoPreview: UIViewRepresentable {
    final class Screen: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
    }

    let session: AVCaptureSession

    func makeUIView(context: Context) -> Screen {
        let view = Screen()
        if let layer = view.layer as? AVCaptureVideoPreviewLayer {
            layer.videoGravity = .resizeAspectFill
            layer.session = session
        }
        return view
    }

    func updateUIView(_ view: Screen, context: Context) {}
}

struct CameraPreview: UIViewRepresentable {
    let session: ARSession

    func makeUIView(context: Context) -> ARSCNView {
        let view = ARSCNView()
        view.session = session
        return view
    }

    func updateUIView(_ view: ARSCNView, context: Context) {}
}
