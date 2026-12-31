import ARKit
import AVFoundation
import FaceCore
import SwiftUI

/// Checks the hardware and keeps the result up to date while the app is open.
@MainActor @Observable
final class DeviceCheck {
    private(set) var facts: DeviceFacts
    /// The check for hair recognition opens a camera session, and that would stop a running scan.
    var isScanning = false

    init() {
        facts = Self.currentFacts(recognizesHair: nil)
    }

    var canScan: Bool { DeviceFeature.faceScan.isUsable(facts) }

    func update() async {
        let new = Self.currentFacts(recognizesHair: facts.recognizesHair)
        facts = new
        if !isScanning, new.hasDepthCamera, new.cameraAccess == .allowed, new.recognizesHair == nil {
            facts.recognizesHair = await Task.detached { Self.recognizesHair() }.value
        }
        trace()
    }

    private static func currentFacts(recognizesHair: Bool?) -> DeviceFacts {
        var new = DeviceFacts()
        new.hasDepthCamera = ARFaceTrackingConfiguration.isSupported
        new.cameraAccess = switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: .allowed
        case .notDetermined: .notAsked
        default: .refused
        }
        new.followsTurnedHead = ARFaceTrackingConfiguration.supportsWorldTracking
        if new.hasDepthCamera {
            let format = CaptureSession.configuration().videoFormat
            new.photoPixels = Self.photoPixels(format)
            let camera = ARFaceTrackingConfiguration.configurableCaptureDeviceForPrimaryCamera
            new.holdsBrightness = camera.map { $0.isExposureModeSupported(.locked) && $0.isWhiteBalanceModeSupported(.locked) } ?? false
        }
        do {
            new.freeBytes = try URL.applicationSupportDirectory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage
        } catch { new.freeBytes = nil }
        new.refreshRate = Self.screenRefreshRate
        new.isLowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        new.isTooHot = [.serious, .critical].contains(ProcessInfo.processInfo.thermalState)
        // This part of the hardware does not change, so one check is enough.
        new.recognizesHair = recognizesHair
        return new
    }

    static var screenRefreshRate: Int {
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.screen.maximumFramesPerSecond }.max() ?? 60
    }

    private static func photoPixels(_ format: ARConfiguration.VideoFormat) -> Int {
        let video = Int(format.imageResolution.width * format.imageResolution.height)
        guard #available(iOS 26.0, *) else {
            // Before iOS 26, ARKit does not tell the photo size. The largest format of the camera with the same shape is used.
            let sizes = ARFaceTrackingConfiguration.configurableCaptureDeviceForPrimaryCamera?.activeFormat.supportedMaxPhotoDimensions ?? []
            return max(video, sizes.map { Int($0.width) * Int($0.height) }.max() ?? 0)
        }
        let size = format.defaultPhotoSettings.maxPhotoDimensions
        return max(video, Int(size.width) * Int(size.height))
    }

    /// Only prepares a session. The camera does not start.
    nonisolated private static func recognizesHair() -> Bool {
        guard let camera = AVCaptureDevice.default(.builtInTrueDepthCamera, for: .video, position: .front),
              let input = try? AVCaptureDeviceInput(device: camera) else { return false }
        let session = AVCaptureSession(), output = AVCapturePhotoOutput()
        session.beginConfiguration()
        session.sessionPreset = .photo
        guard session.canAddInput(input), session.canAddOutput(output) else { return false }
        session.addInput(input)
        session.addOutput(output)
        session.commitConfiguration()
        output.isDepthDataDeliveryEnabled = output.isDepthDataDeliverySupported
        return output.availableSemanticSegmentationMatteTypes.contains(.skin)
    }

    private func trace() {
        guard CommandLine.arguments.contains("-trace") else { return }
        let text = DeviceFeature.allCases.map { "\($0.rawValue) \($0.status(facts))" }.joined(separator: "\nTRACE DEVICE ")
        FileHandle.standardError.write(Data("TRACE DEVICE \(text)\nTRACE DEVICE \(facts)\n".utf8))
    }
}

private extension DeviceFeature {
    var title: String {
        switch self {
        case .faceScan: "Face scan"
        case .sides: "Ears and hair"
        case .skin: "Skin detail"
        case .color: "Steady color"
        case .motion: "Smooth 3D model"
        case .hair: "Hair and skin recognition"
        }
    }

    var symbol: String {
        switch self {
        case .faceScan: "faceid"
        case .sides: "ear"
        case .skin: "circle.dotted.circle"
        case .color: "sun.max"
        case .motion: "rotate.3d"
        case .hair: "comb"
        }
    }
}

/// Shows which features this iPhone unlocks, and why others are locked.
struct DeviceView: View {
    @Environment(DeviceCheck.self) private var device
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var showsCard = false
    @State private var card = CardCheck.saved

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button { showsCard = true } label: { Label("Check with a bank card", systemImage: "creditcard") }
                } header: { Text("Accuracy") } footer: { Text(card?.summary ?? "Shows how exact the camera of this iPhone measures in millimetres.") }
                Section {
                    ForEach(DeviceFeature.allCases) { row($0, $0.status(device.facts)) }
                } footer: { Text("The app checks this iPhone each time you open it.") }
                if device.facts.cameraAccess == .refused, let url = URL(string: UIApplication.openSettingsURLString) {
                    Button("Open Settings") { openURL(url) }
                }
            }
            .navigationTitle("This iPhone")
            .toolbar { Button("Done") { dismiss() } }
            .onAppear { card = CardCheck.saved }
            .sheet(isPresented: $showsCard, onDismiss: { card = CardCheck.saved }) { CardCheckView() }
        }
    }

    private func row(_ feature: DeviceFeature, _ status: DeviceFeature.Status) -> some View {
        let (word, symbol, color, text): (String, String, Color, String) = switch status {
        case .on(let text): ("On", "checkmark.circle.fill", .green, text)
        case .limited(let text): ("Limited", "exclamationmark.triangle.fill", .orange, text)
        case .locked(let text): ("Locked", "lock.fill", .secondary, text)
        }
        return HStack(alignment: .top, spacing: 14) {
            Image(systemName: feature.symbol).font(.title3).foregroundStyle(.tint).frame(width: 32).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(feature.title).font(.headline)
                Label(word, systemImage: symbol).font(.footnote.bold()).foregroundStyle(color)
                Text(text).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}
