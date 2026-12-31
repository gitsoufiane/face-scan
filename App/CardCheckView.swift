import ARKit
import AVFoundation
import FaceCore
import SwiftUI
import Vision

extension CardCheck {
    private static let key = "cardCheck"

    /// The last result on this iPhone.
    static var saved: CardCheck? { UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(CardCheck.self, from: $0) } }

    func save() throws { UserDefaults.standard.set(try JSONEncoder().encode(self), forKey: Self.key) }

    var summary: String {
        String(format: "A bank card is %.1f mm long. The camera measured %.1f mm (%+.1f%%).", Self.long * 1000, long * 1000, error * 100)
    }

    /// What the error means for a face.
    var meaning: String {
        String(format: "For a face that is 130 mm wide, this is a constant error of about %.1f mm.", abs(error) * 130)
    }
}

/// Finds a bank card in the images of the depth camera. It keeps no image.
private final class CardReader: NSObject, ARSessionDelegate, @unchecked Sendable {
    enum Update: Sendable {
        case sample(CardCheck.Sample)
        /// A card shape is visible, but the image cannot be used.
        case unclear
        case nothing
        case failed(String)
    }

    let queue = DispatchQueue(label: "card-reader")
    private let onUpdate: @Sendable (Update) -> Void
    private var lens: LensDistortion?

    init(onUpdate: @escaping @Sendable (Update) -> Void) { self.onUpdate = onUpdate }

    func session(_ session: ARSession, didFailWithError error: Error) { onUpdate(.failed(error.localizedDescription)) }

    func session(_ session: ARSession, didUpdate frame: ARFrame) {
        guard let data = frame.capturedDepthData else { return }
        if lens == nil { lens = data.cameraCalibrationData.flatMap(LensDistortion.init) }
        let image = frame.capturedImage
        guard let depth = DepthFrame(data, image: image, camera: frame.camera, cameraToFace: matrix_identity_float4x4) else {
            return onUpdate(.failed("This iPhone returned a depth image format that the app does not support."))
        }
        let request = VNDetectRectanglesRequest()
        request.minimumAspectRatio = 0.5
        request.maximumAspectRatio = 0.75
        request.minimumSize = 0.15
        request.minimumConfidence = 0.6
        request.quadratureTolerance = 20
        request.maximumObservations = 4
        do { try VNImageRequestHandler(cvPixelBuffer: image, orientation: .up).perform([request]) } catch { return onUpdate(.failed(error.localizedDescription)) }
        guard let shapes = request.results, !shapes.isEmpty, let (bytes, w, h) = Self.brightness(image) else { return onUpdate(.nothing) }
        for shape in shapes {
            let corners = [shape.topLeft, shape.topRight, shape.bottomRight, shape.bottomLeft].map { SIMD2(Float($0.x) * Float(w) - 0.5, Float(1 - $0.y) * Float(h) - 0.5) }
            if let sample = CardCheck.measure(corners: corners, brightness: bytes, width: w, height: h, frame: depth, lens: lens) {
                if CommandLine.arguments.contains("-trace") {
                    FileHandle.standardError.write(Data("CARD \(sample.long * 1000) x \(sample.short * 1000) lens \(lens != nil)\n".utf8))
                }
                return onUpdate(.sample(sample))
            }
        }
        onUpdate(.unclear)
    }

    private static func brightness(_ image: CVPixelBuffer) -> ([UInt8], Int, Int)? {
        CVPixelBufferLockBaseAddress(image, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(image, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddressOfPlane(image, 0) else { return nil }
        let w = CVPixelBufferGetWidthOfPlane(image, 0), h = CVPixelBufferGetHeightOfPlane(image, 0), row = CVPixelBufferGetBytesPerRowOfPlane(image, 0)
        var bytes: [UInt8] = []
        bytes.reserveCapacity(w * h)
        for y in 0..<h { bytes.append(contentsOf: UnsafeRawBufferPointer(start: base + y * row, count: w)) }
        return (bytes, w, h)
    }
}

@MainActor @Observable
private final class CardCheckSession {
    let arSession = ARSession()
    private(set) var samples: [CardCheck.Sample] = []
    private(set) var result: CardCheck?
    private(set) var hint = "Hold the card in front of your chin"
    private(set) var problem: String?
    private var reader: CardReader?

    func start() async -> Bool {
        samples = []
        result = nil
        problem = nil
        guard await AVCaptureDevice.requestAccess(for: .video) else {
            problem = "Camera access is off. Turn it on in Settings > Apps > Face Scan."
            return false
        }
        let reader = CardReader { [weak self] update in Task { @MainActor in self?.handle(update) } }
        self.reader = reader
        arSession.delegate = reader
        arSession.delegateQueue = reader.queue
        arSession.run(CaptureSession.configuration(), options: [.resetTracking, .removeExistingAnchors])
        return true
    }

    func stop() {
        arSession.pause()
        reader = nil
    }

    private func handle(_ update: CardReader.Update) {
        guard result == nil, reader != nil else { return }
        switch update {
        case .nothing: hint = "No card found. Hold it flat to the phone, about 30 cm away"
        case .unclear: hint = "Almost. Hold it flat and still, with all four edges visible"
        case .failed(let text):
            problem = text
            stop()
        case .sample(let sample):
            hint = "Good. Hold still"
            samples.append(sample)
            guard let check = CardCheck(samples) else { return }
            stop()
            do {
                try check.save()
                result = check
            } catch { problem = "The result could not be saved: \(error.localizedDescription)" }
        }
    }
}

struct CardCheckView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(DeviceCheck.self) private var device
    @State private var session = CardCheckSession()
    @State private var isRunning = false

    var body: some View {
        NavigationStack {
            Group { if isRunning, session.result == nil, session.problem == nil { camera } else { text } }
                .navigationTitle("Accuracy check")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("Done") { dismiss() } }
        }
        .onChange(of: isRunning) {
            device.isScanning = isRunning
            UIApplication.shared.isIdleTimerDisabled = isRunning
        }
        .onChange(of: session.result) { if session.result != nil { isRunning = false } }
        .onChange(of: session.problem) { if session.problem != nil { isRunning = false } }
        .onDisappear {
            isRunning = false
            device.isScanning = false
            UIApplication.shared.isIdleTimerDisabled = false
            session.stop()
        }
    }

    private var camera: some View {
        VStack(spacing: 20) {
            Text(session.hint).font(.title3.bold()).multilineTextAlignment(.center).frame(minHeight: 60)
            CameraPreview(session: session.arSession).frame(maxWidth: 340, maxHeight: 440).clipShape(.rect(cornerRadius: 28))
            ProgressView(value: Double(session.samples.count), total: Double(CardCheck.neededImages))
                .accessibilityLabel("Images").accessibilityValue("\(session.samples.count) of \(CardCheck.neededImages)")
            Text("\(session.samples.count) of \(CardCheck.neededImages) images").font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
        .padding()
    }

    private var text: some View {
        ScrollView {
            VStack(spacing: 16) {
                if let problem = session.problem { Card { Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) } }
                if let check = session.result ?? CardCheck.saved {
                    Card(title: "Result") {
                        Text(String(format: "%+.1f%%", check.error * 100)).font(.system(.largeTitle, design: .rounded).bold().monospacedDigit())
                        Text(check.summary)
                        Text(check.meaning)
                        Text(check.date, format: .dateTime.day().month(.wide).year().hour().minute()).font(.footnote).foregroundStyle(.secondary)
                    }
                }
                Card(title: "Why") {
                    Text("Every bank card has the same size: 85.60 × 53.98 mm. The app measures your card with the same camera that scans your face. The difference shows the real error of the camera.")
                }
                Card(title: "How to do it") {
                    step(1, "Take a card with a color that is different from your skin and clothes.")
                    step(2, "Turn the side without numbers to the phone.")
                    step(3, "Hold it from behind, in front of your chin, about 30 cm from the phone. Keep all four edges visible.")
                }
                Text("The app keeps no picture of the card. A card is flat and hard, so this does not test hair or shiny skin. The app shows the error, but does not change your sizes.")
                    .font(.footnote).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 4)
            }
            .padding(16)
        }
        .safeAreaInset(edge: .bottom) {
            Button {
                Task {
                    isRunning = true
                    if await !session.start() { isRunning = false }
                }
            } label: { Text(CardCheck.saved == nil ? "Start" : "Check again").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 8) }
                .buttonStyle(.borderedProminent).padding().background(.bar)
                .disabled(!ARFaceTrackingConfiguration.isSupported || device.facts.cameraAccess == .refused)
        }
    }

    private func step(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: "\(number).circle.fill").foregroundStyle(.tint).frame(width: 24)
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
    }
}
