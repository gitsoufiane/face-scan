import AVFoundation
import FaceCore

/// Takes one front photo with the skin recognition of the camera. ARKit cannot do this, so it needs its own camera session.
final class PortraitCamera: NSObject, @unchecked Sendable {
    /// A photo in its own camera space. Its place in face space is found later from its depth.
    struct Portrait: Sendable {
        let depth: DepthFrame
        /// Gray picture: white is skin.
        let skin: FacePhoto
    }

    let session = AVCaptureSession()
    var onPortrait: (@Sendable (Portrait) -> Void)?
    private let output = AVCapturePhotoOutput()
    private let faces = AVCaptureMetadataOutput()
    private let queue = DispatchQueue(label: "face-scan.portrait", qos: .userInitiated)
    private var isPrepared = false
    private var camera: AVCaptureDevice?
    private var formats: (image: AVCaptureDevice.Format, depth: AVCaptureDevice.Format?)?
    private var isWanted = false
    private var isTaking = false
    /// Face images in a row that look straight at the phone.
    private var steady = 0

    /// Must be called before ARKit starts. Directly after ARKit stops, the same step takes 9 seconds on iPhone 17.
    /// False when this iPhone cannot separate skin from hair.
    func prepare() async -> Bool {
        await withCheckedContinuation { result in queue.async { result.resume(returning: self.configure()) } }
    }

    /// ARKit must be paused. Two running camera sessions stop each other.
    func start() {
        queue.async {
            guard self.isPrepared else { return }
            self.steady = 0
            // This order matters: a new format before the start would wait 9 seconds for ARKit.
            self.session.startRunning()
            self.restoreFormat()
            self.isWanted = true
        }
    }

    func stop() {
        queue.async {
            self.isWanted = false
            if self.session.isRunning { self.session.stopRunning() }
        }
    }

    private func configure() -> Bool {
        if isPrepared { return true }
        guard AVCaptureDevice.authorizationStatus(for: .video) == .authorized,
              let camera = AVCaptureDevice.default(.builtInTrueDepthCamera, for: .video, position: .front),
              let input = try? AVCaptureDeviceInput(device: camera) else { return false }
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        session.sessionPreset = .photo
        guard session.canAddInput(input), session.canAddOutput(output), session.canAddOutput(faces) else { return false }
        session.addInput(input)
        session.addOutput(output)
        session.addOutput(faces)
        guard output.isDepthDataDeliverySupported, faces.availableMetadataObjectTypes.contains(.face) else { return false }
        guard enableResults() else { return false }
        faces.metadataObjectTypes = [.face]
        faces.setMetadataObjectsDelegate(self, queue: queue)
        // A mirrored photo would exchange left and right.
        guard let connection = output.connection(with: .video) else { return false }
        if connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = false
        }
        self.camera = camera
        formats = (camera.activeFormat, camera.activeDepthDataFormat)
        isPrepared = true
        return true
    }

    private func enableResults() -> Bool {
        output.isDepthDataDeliveryEnabled = true
        guard output.availableSemanticSegmentationMatteTypes.contains(.skin) else { return false }
        output.enabledSemanticSegmentationMatteTypes = [.skin]
        if let largest = output.largestPhoto { output.maxPhotoDimensions = largest }
        return true
    }

    /// ARKit leaves the camera in its own format, with small photos and other depth values.
    private func restoreFormat() {
        guard let camera, let formats else { return }
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        do {
            try camera.lockForConfiguration()
            camera.activeFormat = formats.image
            camera.activeDepthDataFormat = formats.depth
            camera.unlockForConfiguration()
        } catch { return }
        _ = enableResults()
    }

    func take() {
        isTaking = true
        let settings = AVCapturePhotoSettings(format: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange])
        settings.isDepthDataDeliveryEnabled = true
        settings.isDepthDataFiltered = false
        settings.maxPhotoDimensions = output.maxPhotoDimensions
        settings.enabledSemanticSegmentationMatteTypes = [.skin]
        output.capturePhoto(with: settings, delegate: self)
    }
}

private extension DepthFrame {
    var summary: String {
        let values = depth.filter { $0 > 0 }.sorted()
        return "focal \(focal.x), \(values.count) values, nearest \(values.first ?? 0), middle \(values.isEmpty ? 0 : values[values.count / 2]) m"
    }
}

private extension AVCapturePhotoOutput {
    var largestPhoto: CMVideoDimensions? {
        let input = connection(with: .video)?.inputPorts.first?.input as? AVCaptureDeviceInput
        return input?.device.activeFormat.supportedMaxPhotoDimensions.max { $0.width < $1.width }
    }
}

extension PortraitCamera: AVCaptureMetadataOutputObjectsDelegate {
    func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput objects: [AVMetadataObject], from connection: AVCaptureConnection) {
        guard isWanted, !isTaking else { return }
        let face = objects.lazy.compactMap { $0 as? AVMetadataFaceObject }.first
        let isStraight = face.map { $0.hasYawAngle && ($0.yawAngle < 12 || $0.yawAngle > 348) && $0.bounds.height > 0.15 } ?? false
        steady = isStraight ? steady + 1 : 0
        if steady >= 10 { take() }
    }
}

extension PortraitCamera: AVCapturePhotoCaptureDelegate {
    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        let portrait = Portrait(photo)
        if CommandLine.arguments.contains("-trace") {
            FileHandle.standardError.write(Data("TRACE PORTRAIT photo \(photo.resolvedSettings.photoDimensions.width) depth \(portrait?.depth.summary ?? "none") skin \(photo.semanticSegmentationMatte(for: .skin) != nil) error \(error?.localizedDescription ?? "none")\n".utf8))
        }
        queue.async {
            self.isTaking = false
            self.steady = 0
            // Without a result, the next steady face starts a new photo.
            guard self.isWanted, let portrait else { return }
            self.isWanted = false
            self.session.stopRunning()
            self.onPortrait?(portrait)
        }
    }
}

private extension PortraitCamera.Portrait {
    init?(_ photo: AVCapturePhoto) {
        guard let data = photo.depthData?.converting(toDepthDataType: kCVPixelFormatType_DepthFloat32), let camera = data.cameraCalibrationData,
              let mask = photo.semanticSegmentationMatte(for: .skin)?.mattingImage else { return nil }
        let full = photo.resolvedSettings.photoDimensions, k = camera.intrinsicMatrix, reference = camera.intrinsicMatrixReferenceDimensions
        guard let lens = Lens(focal: SIMD2(k.columns.0.x, k.columns.1.y), center: SIMD2(k.columns.2.x, k.columns.2.y),
                              size: SIMD2(Float(reference.width), Float(reference.height)))?.cut(toShapeOf: SIMD2(Float(full.width), Float(full.height)))?.withPlausibleCenter(),
              let near = Self.values(data.depthDataMap, Float.self), let bright = Self.values(mask, UInt8.self),
              let small = lens.scaled(to: SIMD2(Float(near.width), Float(near.height))),
              let middle = lens.scaled(to: SIMD2(Float(bright.width), Float(bright.height))) else { return nil }
        if CommandLine.arguments.contains("-trace") {
            FileHandle.standardError.write(Data("TRACE PORTRAIT LENS reported \(k.columns.2.x) \(k.columns.2.y) of \(reference), used \(lens.center) of \(lens.size)\n".utf8))
        }
        depth = DepthFrame(width: near.width, height: near.height, depth: near.values.map { $0.isFinite && $0 > 0.15 && $0 < 0.8 ? $0 : 0 },
                           color: [UInt8](repeating: 0, count: near.values.count * 3), focal: small.focal, center: small.center, cameraToFace: matrix_identity_float4x4)
        skin = FacePhoto(width: bright.width, height: bright.height, pixels: bright.values.flatMap { [$0, $0, $0] },
                         focal: middle.focal, center: middle.center, cameraToFace: matrix_identity_float4x4)
    }

    private static func values<T>(_ image: CVPixelBuffer, _ type: T.Type) -> (width: Int, height: Int, values: [T])? {
        CVPixelBufferLockBaseAddress(image, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(image, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(image) else { return nil }
        let w = CVPixelBufferGetWidth(image), h = CVPixelBufferGetHeight(image), row = CVPixelBufferGetBytesPerRow(image)
        guard row >= w * MemoryLayout<T>.stride else { return nil }
        var out: [T] = []
        out.reserveCapacity(w * h)
        for y in 0..<h { out += UnsafeBufferPointer(start: (base + y * row).assumingMemoryBound(to: T.self), count: w) }
        return (w, h, out)
    }
}
