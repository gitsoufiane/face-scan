import ARKit
import AVFoundation
import FaceCore
import Observation

enum HeadPosition: Int, CaseIterable, Identifiable {
    case front, right, farRight, fullRight, left, farLeft, fullLeft, chinUp, chinHigh, chinDown
    var id: Self { self }

    var instruction: String {
        switch self {
        case .front: "Look straight at the phone"
        case .right: "Turn your head a little to the right"
        case .farRight: "Turn further to the right"
        case .fullRight: "Turn right until you can just see the phone"
        case .left: "Turn your head a little to the left"
        case .farLeft: "Turn further to the left"
        case .fullLeft: "Turn left until you can just see the phone"
        case .chinUp: "Face forward and lift your chin"
        case .chinHigh: "Lift your chin higher, to show under your jaw"
        case .chinDown: "Face forward and lower your chin"
        }
    }

    /// Center of the position in degrees: yaw, then pitch. Positive yaw is a turn to the person's own right.
    var target: SIMD2<Float> {
        switch self {
        case .front: [0, 0]
        case .right: [19, 0]
        case .farRight: [37, 0]
        case .fullRight: [54, 0]
        case .left: [-19, 0]
        case .farLeft: [-37, 0]
        case .fullLeft: [-54, 0]
        case .chinUp: [0, -17]
        case .chinHigh: [0, -32]
        case .chinDown: [0, 18]
        }
    }

    /// The zones touch each other, so a slow head movement never passes through a dead area.
    init?(yaw: Float, pitch: Float) {
        switch (abs(yaw), pitch) {
        case (..<25, ...(-25)): self = .chinHigh
        case (..<25, ...(-11)): self = .chinUp
        case (..<25, 11...): self = .chinDown
        case (..<11, _): self = .front
        case (..<28, -25...25): self = yaw > 0 ? .right : .left
        case (..<46, -28...28): self = yaw > 0 ? .farRight : .farLeft
        case (..<75, -30...30): self = yaw > 0 ? .fullRight : .fullLeft
        default: return nil
        }
    }

    /// The areas that must be measured before this position is complete.
    var areas: [FaceArea] {
        switch self {
        case .chinHigh: [.underChin]
        case .fullRight: [.leftCheek, .leftJaw]
        case .fullLeft: [.rightCheek, .rightJaw]
        default: []
        }
    }

    /// Asked when the images are taken but an area is still not measured.
    var moreInstruction: String {
        switch self {
        case .chinHigh: "Lift your chin more, or move the phone lower"
        case .fullRight: "Turn a little more to the right"
        case .fullLeft: "Turn a little more to the left"
        default: instruction
        }
    }

    /// The positions that show an area. A turn to the right shows the left side of the face.
    static func showing(_ area: FaceArea) -> [HeadPosition] {
        switch area {
        case .front: [.front]
        case .leftCheek, .leftJaw: [.farRight, .fullRight]
        case .rightCheek, .rightJaw: [.farLeft, .fullLeft]
        case .underChin: [.chinUp, .chinHigh]
        }
    }
}

/// What the app sees now, and what must change before it can take an image.
struct Guidance: Equatable, Sendable {
    static let goodDistance: ClosedRange<Float> = 0.24...0.45

    var faceVisible = false
    var yaw: Float = 0
    var pitch: Float = 0
    /// Metres.
    var distance: Float = 0
    var isCentered = false
    var isStill = false
    var isRelaxed = false
    var depthMatches = true
    var mouthOpen = false
    var lightKelvin: Double?
    var lightLumens: Double?
    var isDark = false

    var distanceIsGood: Bool { Self.goodDistance.contains(distance) }
    var position: HeadPosition? { faceVisible ? HeadPosition(yaw: yaw, pitch: pitch) : nil }
    var isReady: Bool { faceVisible && distanceIsGood && isCentered && isStill && isRelaxed && depthMatches }

    /// The first problem to correct, or nil when the image can be used.
    var problem: String? {
        if !faceVisible { return "I cannot see your face. Look at the phone" }
        if distance > Self.goodDistance.upperBound { return "Too far. Move the phone closer" }
        if distance < Self.goodDistance.lowerBound { return "Too close. Move the phone back" }
        if !isCentered { return "Put your face in the middle of the circle" }
        if !isRelaxed { return mouthOpen ? "Close your mouth" : "Relax your face, no smile" }
        if !isStill { return "Too fast. Move more slowly" }
        if !depthMatches { return "Depth is unclear. Remove glasses and avoid strong light" }
        return nil
    }
}

@MainActor @Observable
final class CaptureSession {
    enum Phase: Equatable {
        case intro, scanning, sides, portrait, building(Double), texturing, review, failed(String)
    }

    nonisolated static let framesPerPosition = 10
    /// The sharpest one is used. More photos cost no time, because the depth images take longer.
    nonisolated static let photosPerPosition = 4
    private(set) var phase = Phase.intro
    private(set) var guidance = Guidance()
    private(set) var counts: [HeadPosition: Int] = [:]
    /// The position that the app asks for. Other open positions are accepted too.
    private(set) var current: HeadPosition? = .front
    private(set) var photoCounts: [HeadPosition: Int] = [:]
    private(set) var result: BuiltScan?
    private(set) var missing: [FaceArea] = []
    private(set) var sidePath = SidePath()
    private(set) var sideProblem: String?
    let arSession = ARSession()
    let portraitCamera = PortraitCamera()

    private var frames: [DepthFrame] = []
    private var lightSamples: [(kelvin: Double, lumens: Double)] = []
    private var isCameraLocked = false
    private var coverage = LiveCoverage()
    private var lens: LensDistortion?
    private var isVideoMirrored = false
    /// The sharpest photo of each position, with the camera position from face tracking.
    private var photos: [HeadPosition: FacePhoto] = [:]
    private let reader = FrameReader()
    /// Exists only while the sides of the head are scanned.
    private var sideReader: SideReader?
    private var sideFrames: [DepthFrame] = []
    private var sidePhotos: [Int: FacePhoto] = [:]
    private var hasFinishedSides = false
    private var portrait: PortraitCamera.Portrait?
    private var isPortraitReady = false
    private var lastWarning = Date.distantPast
    private let voice = AVSpeechSynthesizer()
    private let tone = FinishTone()
    private let tick = UIImpactFeedbackGenerator(style: .light)
    private let done = UINotificationFeedbackGenerator()

    var isCapturing: Bool { guidance.isReady && guidance.position.map(isOpen) == true }

    func isOpen(_ position: HeadPosition) -> Bool { !isComplete(position) }
    func isComplete(_ position: HeadPosition) -> Bool { fraction(position) >= 1 }

    func fraction(_ position: HeadPosition) -> Double {
        let depth = min(counts[position, default: 0], Self.framesPerPosition)
        let pictures = min(photoCounts[position, default: 0], Self.photosPerPosition)
        let images = Double(depth) / Double(2 * Self.framesPerPosition) + Double(pictures) / Double(2 * Self.photosPerPosition)
        guard let area = position.areas.map({ Double(min(coverage.share($0) / LiveCoverage.neededShare, 1)) }).min() else { return images }
        return (images + area) / 2
    }

    /// The images of the current position are taken, but an area is not measured completely.
    var needsMoreAngle: Bool {
        guard let current, counts[current, default: 0] >= Self.framesPerPosition else { return false }
        return !current.areas.allSatisfy(coverage.isMeasured)
    }

    func start() async {
        guard await AVCaptureDevice.requestAccess(for: .video) else {
            phase = .failed("Camera access is off. Turn it on in Settings > Apps > Face Scan.")
            return
        }
        do {
            // The person cannot always see the screen, so the voice must also work in silent mode.
            try AVAudioSession.sharedInstance().setCategory(.playback, options: .duckOthers)
        } catch { return fail(error) }
        isPortraitReady = await portraitCamera.prepare()
        frames = []
        lightSamples = []
        sideFrames = []
        sidePhotos = [:]
        hasFinishedSides = false
        portrait = nil
        result = nil
        missing = []
        photos = [:]
        counts = [:]
        photoCounts = [:]
        coverage = LiveCoverage()
        guidance = Guidance()
        current = .front
        phase = .scanning
        reader.reset()
        reader.onUpdate = { [weak self] update in
            Task { @MainActor in self?.handle(update) }
        }
        reader.setOpen(Set(HeadPosition.allCases))
        arSession.delegate = reader
        arSession.delegateQueue = reader.queue
        arSession.run(Self.configuration(), options: [.resetTracking, .removeExistingAnchors])
        say(HeadPosition.front.instruction)
    }

    /// The format with the largest image also allows 12-megapixel photos on iPhone 17.
    static func configuration() -> ARFaceTrackingConfiguration {
        let configuration = ARFaceTrackingConfiguration()
        let fourByThree = ARFaceTrackingConfiguration.supportedVideoFormats.filter {
            abs($0.imageResolution.width / $0.imageResolution.height - 4.0 / 3.0) < 0.01
        }
        if let best = fourByThree.max(by: { $0.imageResolution.width < $1.imageResolution.width }) { configuration.videoFormat = best }
        return configuration
    }

    func stop() {
        reader.setOpen([])
        releaseCamera()
        arSession.pause()
        portraitCamera.stop()
        voice.stopSpeaking(at: .immediate)
        tone.stop()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func releaseCamera() {
        isCameraLocked = false
        CameraLock.release()
    }

    private func handle(_ update: FrameReader.Update) {
        guard phase == .scanning else { return }
        switch update {
        case .guidance(let value):
            guidance = value
        case .lens(let value): lens = value
        case .mirroring(let value): isVideoMirrored = value
        case .failure(let text):
            stop()
            phase = .failed(text)
        case .frame(let frame, let position, let directions):
            guard isOpen(position) else { return }
            coverage.add(directions)
            frames.append(frame)
            if let k = guidance.lightKelvin, let l = guidance.lightLumens {
                lightSamples.append((k, l))
            }
            if !isCameraLocked {
                isCameraLocked = true
                CameraLock.hold()
            }
            counts[position, default: 0] += 1
            tick.impactOccurred()
            if counts[position] == Self.framesPerPosition, position == current, needsMoreAngle { say(position.moreInstruction) }
            finishIfComplete(position)
        case .photo(let photo, let position):
            guard isOpen(position) else { return }
            photoCounts[position, default: 0] += 1
            if let photo, photo.sharpness > photos[position]?.sharpness ?? -1 { photos[position] = photo }
            finishIfComplete(position)
        }
    }

    private func finishIfComplete(_ position: HeadPosition) {
        guard isComplete(position) else { return }
        done.notificationOccurred(.success)
        moveOn()
    }

    private func moveOn() {
        let open = HeadPosition.allCases.filter(isOpen)
        reader.setOpen(Set(open))
        guard let next = open.first else {
            arSession.pause()
            releaseCamera()
            if hasFinishedSides || !ARFaceTrackingConfiguration.supportsWorldTracking { finishSides() } else { startSides() }
            return
        }
        if next != current { say(next.instruction) }
        current = next
    }

    private func startSides() {
        sidePath = SidePath()
        sideProblem = nil
        let reader = SideReader(isVideoMirrored: isVideoMirrored) { [weak self] update in Task { @MainActor in self?.handle(update) } }
        sideReader = reader
        phase = .sides
        arSession.delegate = reader
        arSession.delegateQueue = reader.queue
        arSession.run(SideReader.configuration(), options: [.resetTracking, .removeExistingAnchors])
        say("Your face is complete. Now the rest of your head. " + sidePath.instruction)
    }

    private func handle(_ update: SideReader.Update) {
        guard phase == .sides else { return }
        switch update {
        case .guidance(let path, let problem):
            let isNew = path.instruction != sidePath.instruction
            sidePath = path
            sideProblem = problem
            if path.current == nil { return finishSides() }
            if isNew {
                done.notificationOccurred(.success)
                lastWarning = Date()
                say(path.instruction)
            } else if let problem, Date().timeIntervalSince(lastWarning) > 4 , !voice.isSpeaking {
                lastWarning = Date()
                say(problem)
            }
        case .frame(let frame):
            sideFrames.append(frame)
            tick.impactOccurred()
        case .photo(let photo, let step): sidePhotos[step] = photo
        case .failure(let text):
            stop()
            phase = .failed(text)
        }
    }

    /// Also used to skip the sides. The images that exist are kept.
    func finishSides() {
        arSession.pause()
        sideReader = nil
        hasFinishedSides = true
        guard isPortraitReady, portrait == nil else { return finishCapture() }
        phase = .portrait
        portraitCamera.onPortrait = { [weak self] portrait in
            Task { @MainActor in
                guard let self, self.phase == .portrait else { return }
                self.portrait = portrait
                self.finishCapture()
            }
        }
        say("One last photo. Look straight at the phone.")
        portraitCamera.start()
    }

    /// Also used to skip the last photo.
    func finishCapture() {
        portraitCamera.stop()
        phase = .building(0)
        done.notificationOccurred(.success)
        tone.play(.scanFinished)
        say("Scan complete. You can relax now.", after: FinishTone.Sound.scanFinished.duration)
    }

    func build() async {
        let input = frames, sides = sideFrames, sidePictures = sidePhotos.sorted { $0.key < $1.key }.map(\.value)
        let portraitLens = lens, frameLens = isVideoMirrored ? lens?.mirroredVertically() : lens, portrait = portrait
        let report: @Sendable (Double) -> Void = { [weak self] value in
            Task { @MainActor in
                if case .building(let old) = self?.phase, value > old { self?.phase = .building(value) }
            }
        }
        if CommandLine.arguments.contains("-trace") { await ScanRecorder.record(input, HeadPosition.allCases.compactMap { photos[$0] }, sides, sidePictures, frameLens, portrait) }
        let start = Date()
        do {
            let built = try await Task.detached(priority: .userInitiated) {
                func straight(_ frames: [DepthFrame], _ lens: LensDistortion?) -> [DepthFrame] { lens.map { lens in frames.map { $0.rectified(by: lens) } } ?? frames }
                return try Reconstructor().reconstruct(straight(input, frameLens), sides: straight(sides, frameLens),
                                                       portrait: portrait.flatMap { straight([$0.depth], portraitLens).first }, progress: report)
            }.value
            let shapeTime = Date().timeIntervalSince(start)
            phase = .texturing
            let taken = HeadPosition.allCases.compactMap { photos[$0] }
            let capturedLight: ScanLight? = {
                guard !lightSamples.isEmpty else { return nil }
                let ks = lightSamples.map(\.kelvin).sorted()
                let ls = lightSamples.map(\.lumens).sorted()
                return ScanLight(kelvin: ks[ks.count / 2], lumens: ls[ls.count / 2])
            }()
            let (scan, gaps) = await Task.detached(priority: .userInitiated) {
                let placed = taken.map { photo -> FacePhoto in
                    var photo = frameLens.map(photo.rectified) ?? photo
                    photo.cameraToFace = built.corrected(photo.cameraToFace)
                    return photo.upright()
                }
                let mask = built.portraitPose.flatMap { pose in portrait.map { portrait -> SkinMask in
                    var picture = portraitLens.map(portrait.skin.rectified) ?? portrait.skin
                    picture.cameraToFace = pose
                    return SkinMask(picture: picture.upright())
                } }
                let texture = TextureBuilder().build(mesh: built.mesh, photos: placed, mask: mask)
                let sideViews = sidePictures.compactMap { photo -> FacePhoto? in
                    guard let pose = built.correctedSide(photo.cameraToFace) else { return nil }
                    var photo = frameLens.map(photo.rectified) ?? photo
                    photo.cameraToFace = pose
                    return photo.upright()
                }
                return (BuiltScan(built, texture, sideViews, isStraight: frameLens != nil, hasSkinMask: mask != nil, light: capturedLight), built.missingAreas)
            }.value
            if CommandLine.arguments.contains("-trace") {
                let text = String(format: "TRACE BUILD frames %d used %d shape %.1f s, photos %d skin %.1f s, covered %.2f, missing %@, skin mask %@, side images %d used %d, side photos %d, top seen %.2f, back seen %.2f\n", input.count, built.usedFrames,
                                  shapeTime, taken.count, Date().timeIntervalSince(start) - shapeTime, scan.texture?.photoCoverage ?? 0,
                                  gaps.map(\.rawValue).description, scan.hasSkinMask ? "yes" : portrait == nil ? "no photo" : "no fit", sides.count, built.usedSideFrames, sidePictures.count, built.head?.topShare() ?? 0, built.head?.backShare() ?? 0)
                FileHandle.standardError.write(Data(text.utf8))
            }
            result = scan
            missing = gaps
            phase = .review
            if gaps.isEmpty {
                tone.play(.modelReady)
            } else {
                say("One area is missing. Look at the screen to finish.")
            }
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    /// Keeps all images and asks again only for the positions that show the missing areas.
    func scanMissingAreas() {
        let positions = Set(missing.flatMap(HeadPosition.showing))
        guard let first = HeadPosition.allCases.first(where: positions.contains) else { return }
        for position in positions {
            counts[position] = 0
            photoCounts[position] = 0
        }
        missing.forEach { coverage.clear($0) }
        guidance = Guidance()
        result = nil
        current = first
        phase = .scanning
        arSession.delegate = reader
        arSession.delegateQueue = reader.queue
        reader.setOpen(positions)
        arSession.run(Self.configuration(), options: [.resetTracking, .removeExistingAnchors])
        say(first.instruction)
    }

    func fail(_ error: Error) { phase = .failed(error.localizedDescription) }

    private func say(_ text: String, after delay: TimeInterval = 0) {
        voice.stopSpeaking(at: .immediate)
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: "en-US")
        utterance.preUtteranceDelay = delay
        voice.speak(utterance)
    }
}

/// A finished model with its photo texture. The texture is absent when no photo could be taken.
struct BuiltScan: Sendable {
    let reconstruction: Reconstruction
    let texture: FaceTexture?
    let headTexture: FaceTexture?
    let photos: [FacePhoto]
    let isStraight: Bool
    let hasSkinMask: Bool
    let light: ScanLight?

    init(_ reconstruction: Reconstruction, _ skin: (texture: FaceTexture, photos: [FacePhoto])?, _ sidePhotos: [FacePhoto] = [], isStraight: Bool, hasSkinMask: Bool = false, light: ScanLight? = nil) {
        self.isStraight = isStraight
        self.hasSkinMask = hasSkinMask
        self.light = light
        self.reconstruction = reconstruction
        texture = skin?.texture
        photos = skin?.photos ?? []
        headTexture = reconstruction.head.flatMap { head in
            skin.flatMap { TextureBuilder().build(mesh: head, photos: $0.photos + sidePhotos, areAligned: true)?.texture }
        }
    }
}

/// Keeps brightness and color constant during a scan, so that all photos match.
enum CameraLock {
    static func hold() { set(.locked, .locked) }
    static func release() { set(.continuousAutoExposure, .continuousAutoWhiteBalance) }

    private static func set(_ exposure: AVCaptureDevice.ExposureMode, _ balance: AVCaptureDevice.WhiteBalanceMode) {
        guard let camera = ARFaceTrackingConfiguration.configurableCaptureDeviceForPrimaryCamera,
              (try? camera.lockForConfiguration()) != nil else { return }
        if camera.isExposureModeSupported(exposure) { camera.exposureMode = exposure }
        if camera.isWhiteBalanceModeSupported(balance) { camera.whiteBalanceMode = balance }
        camera.unlockForConfiguration()
    }
}

/// Runs on its own queue. Reports what the camera sees and copies good depth frames out of ARKit.
final class FrameReader: NSObject, ARSessionDelegate, @unchecked Sendable {
    enum Update: Sendable {
        case guidance(Guidance)
        case lens(LensDistortion)
        /// True when the video of ARKit exchanges left and right.
        case mirroring(Bool)
        case failure(String)
        case frame(DepthFrame, HeadPosition, [DirectionCell: Float])
        /// Nil when the camera could not deliver a photo.
        case photo(FacePhoto?, HeadPosition)
    }

    let queue = DispatchQueue(label: "face-scan.frames", qos: .userInitiated)
    var onUpdate: (@Sendable (Update) -> Void)?
    private var open: Set<HeadPosition> = []
    private var previous: (time: TimeInterval, pose: simd_float4x4)?
    private var lastAccepted: TimeInterval = 0
    private var isTakingPhoto = false
    private var hasLens = false
    /// Nil until the first still photo. A still photo is never mirrored, so it shows if the video is. All results are given with the real left and right.
    private var isVideoMirrored: Bool?
    /// The camera refused a photo for this position, so the next still video image is used.
    private var needsVideoImage: HeadPosition?
    private var refusedPhotos = 0
    /// The video images of the last second. A photo takes its lens and head position from the one nearest in time.
    private var views: [View] = []

    private struct View {
        let time: TimeInterval
        let cameraToFace: simd_float4x4
        let points: [SIMD3<Float>]
        let lens: Lens
        let thumbnail: Thumbnail
    }
    private var photosTaken: [HeadPosition: Int] = [:]
    private let isTracing = CommandLine.arguments.contains("-trace")
    private var lastTrace: TimeInterval = 0

    func reset() {
        queue.async {
            self.open = []
            self.previous = nil
            self.lastAccepted = 0
            self.isTakingPhoto = false
            self.hasLens = false
            self.isVideoMirrored = nil
            self.needsVideoImage = nil
            self.refusedPhotos = 0
            self.views = []
            self.photosTaken = [:]
            self.lastTrace = 0
        }
    }

    func setOpen(_ positions: Set<HeadPosition>) {
        queue.async {
            for position in positions.subtracting(self.open) { self.photosTaken[position] = 0 }
            self.open = positions
        }
    }

    func session(_ session: ARSession, didFailWithError error: Error) {
        onUpdate?(.failure(error.localizedDescription))
    }

    func session(_ session: ARSession, didUpdate frame: ARFrame) {
        guard !open.isEmpty else { return }
        guard let face = frame.anchors.lazy.compactMap({ $0 as? ARFaceAnchor }).first, face.isTracked else {
            previous = nil
            onUpdate?(.guidance(Guidance()))
            return
        }
        // Depth arrives less often than color. Only frames that have both are useful.
        guard let depthData = frame.capturedDepthData else { return }
        if !hasLens, let lens = depthData.cameraCalibrationData.flatMap(LensDistortion.init) {
            hasLens = true
            onUpdate?(.lens(lens))
            if isTracing {
                let view = frame.displayTransform(for: .portrait, viewportSize: CGSize(width: 393, height: 852))
                FileHandle.standardError.write(Data("TRACE PREVIEW \(view) turns over \(view.a * view.d - view.b * view.c < 0)\n".utf8))
            }
        }
        let pose = face.transform.inverse * frame.camera.transform
        views.removeAll { frame.timestamp - $0.time > 1 }
        if let lens = Lens(frame.camera) { views.append(View(time: frame.timestamp, cameraToFace: pose, points: face.geometry.vertices, lens: lens,
                                                                       thumbnail: Thumbnail(frame.capturedImage))) }
        let last = previous
        previous = (frame.timestamp, pose)
        guard let last else { return }

        let eye = SIMD3(pose.columns.3.x, pose.columns.3.y, pose.columns.3.z)
        let turn = (simd_quatf(last.pose).inverse * simd_quatf(pose)).angle
        let turnSpeed = min(turn, 2 * .pi - turn) / Float(max(frame.timestamp - last.time, 0.001))
        func shape(_ key: ARFaceAnchor.BlendShapeLocation) -> Float { face.blendShapes[key]?.floatValue ?? 0 }

        var state = Guidance()
        state.faceVisible = true
        state.distance = simd_length(eye)
        state.yaw = atan2(isVideoMirrored == true ? -eye.x : eye.x, eye.z) * 180 / .pi
        state.pitch = atan2(eye.y, simd_length(SIMD2(eye.x, eye.z))) * 180 / .pi
        state.isStill = turnSpeed < 0.8
        state.mouthOpen = shape(.jawOpen) > 0.2
        state.isRelaxed = !state.mouthOpen && max(shape(.mouthSmileLeft), shape(.mouthSmileRight)) < 0.4

        guard var copy = DepthFrame(depthData, image: frame.capturedImage, camera: frame.camera, cameraToFace: pose) else {
            onUpdate?(.failure("This iPhone returned a depth image format that the app does not support."))
            return
        }
        if let middle = copy.project(pose.inverse.transform(.zero)) {
            let place = middle / SIMD2(Float(copy.width), Float(copy.height))
            state.isCentered = abs(place.x - 0.5) < 0.2 && abs(place.y - 0.5) < 0.2
        }
        let tracked = FaceMesh(tracking: face.geometry)
        let original = copy
        let agreement = copy.alignDepth(with: tracked)
        state.lightKelvin = frame.lightEstimate.map { Double($0.ambientColorTemperature) }
        state.lightLumens = frame.lightEstimate.map { Double($0.ambientIntensity) }
        state.isDark = (frame.lightEstimate?.ambientIntensity ?? 1000) < 250
        state.depthMatches = agreement.map { $0.spread < 0.006 && abs($0.offset) < 0.03 } ?? false
        trace(original, tracked, state, turnSpeed, frame.timestamp)
        onUpdate?(.guidance(state))

        guard state.isReady, let position = state.position, open.contains(position) else { return }
        if turnSpeed < 0.25 { takePhoto(session, frame, position) }
        guard let isVideoMirrored, frame.timestamp - lastAccepted > 0.06 else { return }
        lastAccepted = frame.timestamp
        let area = copy.cropped(to: tracked.positions)
        let cropped = isVideoMirrored ? area.mirrored() : area
        onUpdate?(.frame(cropped, position, cropped.measuredDirections()))
    }

    private func takePhoto(_ session: ARSession, _ current: ARFrame, _ position: HeadPosition) {
        if let waiting = needsVideoImage {
            needsVideoImage = nil
            if waiting == position {
                let photo = photo(from: current)
                tracePhoto(position, "video", current, photo, nil)
                onUpdate?(.photo(photo, position))
                return
            }
            // The head moved on before the replacement was taken, so this position asks again.
            photosTaken[waiting, default: 1] -= 1
        }
        guard !isTakingPhoto, photosTaken[position, default: 0] < CaptureSession.photosPerPosition else { return }
        photosTaken[position, default: 0] += 1
        guard refusedPhotos < 3 else {
            if isVideoMirrored == nil { setMirroring(false) }
            needsVideoImage = position
            return
        }
        isTakingPhoto = true
        session.captureHighResolutionFrame { [weak self] frame, error in
            guard let self else { return }
            queue.async {
                self.isTakingPhoto = false
                let photo = frame.flatMap { self.photo(from: $0) }
                self.tracePhoto(position, "photo", frame, photo, error)
                if let photo {
                    self.refusedPhotos = 0
                    self.onUpdate?(.photo(photo, position))
                } else {
                    self.refusedPhotos += 1
                    // A video image cannot show if the video is mirrored, so the first photo must be a still photo.
                    if self.isVideoMirrored == nil { self.photosTaken[position, default: 1] -= 1 } else { self.needsVideoImage = position }
                }
            }
        }
    }

    private func photo(from frame: ARFrame) -> FacePhoto? {
        guard let near = views.min(by: { abs($0.time - frame.timestamp) < abs($1.time - frame.timestamp) }) else { return nil }
        // On iPhone 17, a 12-megapixel photo has no valid lens numbers and is mirrored compared with the video.
        let match = Thumbnail(frame.capturedImage).flip(matching: near.thumbnail)
        guard match.similarity > 0.7 else { return nil }
        if isVideoMirrored == nil { setMirroring(match.flip.horizontal != match.flip.vertical) }
        let photo = FacePhoto(frame.capturedImage, flip: match.flip, lens: near.lens, cameraToFace: near.cameraToFace, around: near.points)
        return isVideoMirrored == true ? photo?.mirrored() : photo
    }

    private func setMirroring(_ value: Bool) {
        isVideoMirrored = value
        onUpdate?(.mirroring(value))
    }

    private func tracePhoto(_ position: HeadPosition, _ source: String, _ frame: ARFrame?, _ photo: FacePhoto?, _ error: Error?) {
        guard isTracing else { return }
        var text = "TRACE PHOTO \(position) \(source)"
        if let frame {
            let near = views.min { abs($0.time - frame.timestamp) < abs($1.time - frame.timestamp) }
            text += " image \(CVPixelBufferGetWidth(frame.capturedImage))x\(CVPixelBufferGetHeight(frame.capturedImage))"
            text += " anchors \(frame.anchors.count) time to video \(near.map { frame.timestamp - $0.time } ?? -1)"
            if let face = frame.anchors.lazy.compactMap({ $0 as? ARFaceAnchor }).first, let near {
                let own = face.transform.inverse * frame.camera.transform
                text += " position difference mm \(simd_length(own.columns.3 - near.cameraToFace.columns.3) * 1000)"
            }
            if let near {
                let match = Thumbnail(frame.capturedImage).flip(matching: near.thumbnail)
                text += " flip \(match.flip.horizontal) \(match.flip.vertical) similarity \(match.similarity)"
            }
        }
        text += " crop \(photo.map { "\($0.width)x\($0.height) sharpness \($0.sharpness) mm per pixel \($0.millimetresPerPixel)" } ?? "failed")"
        FileHandle.standardError.write(Data((text + " error \(error?.localizedDescription ?? "none")\n").utf8))
    }

    /// Writes the numbers behind each check to the console. Never writes images.
    private func trace(_ frame: DepthFrame, _ tracked: FaceMesh, _ state: Guidance, _ turnSpeed: Float, _ time: TimeInterval) {
        guard isTracing, time - lastTrace > 0.2 else { return }
        lastTrace = time
        var flipped = frame.depth
        for y in 0..<frame.height { flipped[(y * frame.width)..<((y + 1) * frame.width)].reverse() }
        var upsideDown: [Float] = []
        for y in (0..<frame.height).reversed() { upsideDown += frame.depth[(y * frame.width)..<((y + 1) * frame.width)] }
        func result(_ depth: [Float]) -> String {
            var f = frame
            f.depth = depth
            return f.alignDepth(with: tracked).map { String(format: "%.1f/%.1f", $0.offset * 1000, $0.spread * 1000) } ?? "none"
        }
        let line = String(format: "TRACE yaw %.0f pitch %.0f dist %.3f turn %.2f ", state.yaw, state.pitch, state.distance, turnSpeed)
            + "offset/spread mm \(result(frame.depth)) flipX \(result(flipped)) flipY \(result(upsideDown)) "
            + "position \(state.position.map { "\($0)" } ?? "-") problem \(state.problem ?? "none") open \(open.count)\n"
        FileHandle.standardError.write(Data(line.utf8))
    }
}

extension Thumbnail {
    /// Uses the brightness plane, which every camera format of ARKit has.
    init(_ image: CVPixelBuffer) {
        CVPixelBufferLockBaseAddress(image, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(image, .readOnly) }
        let w = CVPixelBufferGetWidth(image), h = CVPixelBufferGetHeight(image), row = CVPixelBufferGetBytesPerRowOfPlane(image, 0)
        let base = CVPixelBufferGetBaseAddressOfPlane(image, 0)?.assumingMemoryBound(to: UInt8.self)
        self.init { place in
            guard let base else { return 0 }
            return Float(base[min(h - 1, Int(place.y * Float(h))) * row + min(w - 1, Int(place.x * Float(w)))])
        }
    }
}

extension Lens {
    init?(_ camera: ARCamera) {
        let k = camera.intrinsics
        self.init(focal: SIMD2(k.columns.0.x, k.columns.1.y), center: SIMD2(k.columns.2.x, k.columns.2.y),
                  size: SIMD2(Float(camera.imageResolution.width), Float(camera.imageResolution.height)))
    }
}

extension FacePhoto {
    /// Converts only the area around the face. The margin includes ears, forehead and the area under the jaw.
    init?(_ image: CVPixelBuffer, flip: ImageFlip, lens: Lens, cameraToFace: simd_float4x4, around points: [SIMD3<Float>]) {
        let format = CVPixelBufferGetPixelFormatType(image)
        let fullRange = format == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
        guard fullRange || format == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
              let lens = lens.scaled(to: SIMD2(Float(CVPixelBufferGetWidth(image)), Float(CVPixelBufferGetHeight(image)))),
              let area = lens.area(around: points, cameraToFace: cameraToFace, margin: 0.09) else { return nil }
        let x0 = area.x.lowerBound, y0 = area.y.lowerBound, w = area.x.count, h = area.y.count
        let imageW = CVPixelBufferGetWidth(image), imageH = CVPixelBufferGetHeight(image)
        guard w > 200, h > 200, area.x.upperBound <= imageW, area.y.upperBound <= imageH else { return nil }

        CVPixelBufferLockBaseAddress(image, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(image, .readOnly) }
        guard let lumaBase = CVPixelBufferGetBaseAddressOfPlane(image, 0),
              let chromaBase = CVPixelBufferGetBaseAddressOfPlane(image, 1) else { return nil }
        let lumaRow = CVPixelBufferGetBytesPerRowOfPlane(image, 0), chromaRow = CVPixelBufferGetBytesPerRowOfPlane(image, 1)
        nonisolated(unsafe) let luma = lumaBase.assumingMemoryBound(to: UInt8.self)
        nonisolated(unsafe) let chroma = chromaBase.assumingMemoryBound(to: UInt8.self)
        var pixels = [UInt8](repeating: 0, count: w * h * 3)
        pixels.withUnsafeMutableBufferPointer { out in
            nonisolated(unsafe) let out = out
            DispatchQueue.concurrentPerform(iterations: h) { y in
                for x in 0..<w {
                    let ix = flip.horizontal ? imageW - 1 - x0 - x : x0 + x, iy = flip.vertical ? imageH - 1 - y0 - y : y0 + y
                    var l = Float(luma[iy * lumaRow + ix])
                    let c = (iy / 2) * chromaRow + (ix / 2) * 2
                    var cb = Float(chroma[c]) - 128, cr = Float(chroma[c + 1]) - 128
                    if !fullRange {
                        l = (l - 16) * 255 / 219
                        cb *= 255 / 224
                        cr *= 255 / 224
                    }
                    let rgb = simd_clamp(SIMD3(l + 1.402 * cr, l - 0.344 * cb - 0.714 * cr, l + 1.772 * cb),
                                         SIMD3(repeating: 0), SIMD3(repeating: 255))
                    let i = (y * w + x) * 3
                    out[i] = UInt8(rgb.x)
                    out[i + 1] = UInt8(rgb.y)
                    out[i + 2] = UInt8(rgb.z)
                }
            }
        }
        self.init(width: w, height: h, pixels: pixels, focal: lens.focal, center: lens.center - SIMD2(Float(x0), Float(y0)), cameraToFace: cameraToFace)
    }
}

extension LensDistortion {
    init?(_ camera: AVCameraCalibrationData) {
        guard let data = camera.lensDistortionLookupTable else { return nil }
        let size = camera.intrinsicMatrixReferenceDimensions, middle = camera.lensDistortionCenter
        let focal = camera.intrinsicMatrix.columns.0.x
        let principal = SIMD2(camera.intrinsicMatrix.columns.2.x, camera.intrinsicMatrix.columns.2.y)
        let centerOffset = middle == .zero ? SIMD2<Float>.zero : (SIMD2(Float(middle.x), Float(middle.y)) - principal) / focal
        let corner = SIMD2(Float(max(middle.x, size.width - middle.x)), Float(max(middle.y, size.height - middle.y)))
        self.init(table: data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }, reach: simd_length(corner) / focal, centerOffset: centerOffset)
    }
}

extension FaceMesh {
    init(tracking geometry: ARFaceGeometry) {
        let indices = geometry.triangleIndices.map { UInt32($0) }
        let colors = [SIMD3<Float>](repeating: .one, count: geometry.vertices.count)
        self.init(positions: geometry.vertices, colors: colors, triangles: indices)
    }
}

extension DepthFrame {
    init?(_ data: AVDepthData, image: CVPixelBuffer, camera: ARCamera, cameraToFace: simd_float4x4) {
        let map = data.converting(toDepthDataType: kCVPixelFormatType_DepthFloat32).depthDataMap
        let w = CVPixelBufferGetWidth(map), h = CVPixelBufferGetHeight(map)
        let imageW = CVPixelBufferGetWidth(image), imageH = CVPixelBufferGetHeight(image)
        let scale = SIMD2(Float(w) / Float(camera.imageResolution.width), Float(h) / Float(camera.imageResolution.height))
        let format = CVPixelBufferGetPixelFormatType(image)
        let fullRange = format == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
        guard abs(scale.x / scale.y - 1) < 0.01,
              fullRange || format == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange else { return nil }

        CVPixelBufferLockBaseAddress(map, .readOnly)
        CVPixelBufferLockBaseAddress(image, .readOnly)
        defer {
            CVPixelBufferUnlockBaseAddress(map, .readOnly)
            CVPixelBufferUnlockBaseAddress(image, .readOnly)
        }
        guard let depthBase = CVPixelBufferGetBaseAddress(map),
              let lumaBase = CVPixelBufferGetBaseAddressOfPlane(image, 0),
              let chromaBase = CVPixelBufferGetBaseAddressOfPlane(image, 1) else { return nil }
        let depthRow = CVPixelBufferGetBytesPerRow(map)
        let lumaRow = CVPixelBufferGetBytesPerRowOfPlane(image, 0), chromaRow = CVPixelBufferGetBytesPerRowOfPlane(image, 1)
        let luma = lumaBase.assumingMemoryBound(to: UInt8.self), chroma = chromaBase.assumingMemoryBound(to: UInt8.self)

        var depth = [Float](repeating: 0, count: w * h)
        var color = [UInt8](repeating: 0, count: w * h * 3)
        for y in 0..<h {
            let row = (depthBase + y * depthRow).assumingMemoryBound(to: Float.self)
            let iy = min(y * imageH / h, imageH - 1)
            for x in 0..<w {
                let d = row[x]
                guard d.isFinite, d > 0.15, d < 0.8 else { continue }
                let i = y * w + x
                depth[i] = d
                let ix = min(x * imageW / w, imageW - 1)
                var l = Float(luma[iy * lumaRow + ix])
                let c = (iy / 2) * chromaRow + (ix / 2) * 2
                var cb = Float(chroma[c]) - 128, cr = Float(chroma[c + 1]) - 128
                if !fullRange {
                    l = (l - 16) * 255 / 219
                    cb *= 255 / 224
                    cr *= 255 / 224
                }
                let rgb = SIMD3(l + 1.402 * cr, l - 0.344 * cb - 0.714 * cr, l + 1.772 * cb)
                let bytes = simd_clamp(rgb, SIMD3(repeating: 0), SIMD3(repeating: 255))
                color[i * 3] = UInt8(bytes.x)
                color[i * 3 + 1] = UInt8(bytes.y)
                color[i * 3 + 2] = UInt8(bytes.z)
            }
        }
        let k = camera.intrinsics
        self.init(width: w, height: h, depth: depth, color: color,
                  focal: SIMD2(k.columns.0.x, k.columns.1.y) * scale,
                  center: (SIMD2(k.columns.2.x, k.columns.2.y) + 0.5) * scale - 0.5,
                  cameraToFace: cameraToFace)
    }
}
