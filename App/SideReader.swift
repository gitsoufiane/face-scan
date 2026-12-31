import ARKit
import FaceCore

/// Follows the head while the phone sees its sides, its top and its back, and keeps the depth images and photos of them.
/// Face tracking stops when the face is out of view, so the measured shape shows where the head is.
final class SideReader: NSObject, ARSessionDelegate, @unchecked Sendable {
    enum Update: Sendable {
        case guidance(SidePath, problem: String?)
        case frame(DepthFrame)
        /// A later photo of the same step is steadier and replaces the earlier one.
        case photo(FacePhoto, step: Int)
        case failure(String)
    }

    let queue = DispatchQueue(label: "face-scan.sides", qos: .userInitiated)
    private let onUpdate: @Sendable (Update) -> Void
    private let tracker = HeadTracker()
    private var path = SidePath()
    private var hasStarted = false
    private var steadySince: TimeInterval?
    private var previous: (time: TimeInterval, pose: simd_float4x4)?
    private var lastMatch: TimeInterval = 0
    /// Images per step of 5 degrees, so that a slow turn does not fill the memory.
    private var frameCounts: [Int: Int] = [:]
    /// Speed of the head in the best photo of each step.
    private var photoSpeeds: [Int: Float] = [:]
    private var lastTrace: TimeInterval = 0
    private let isTracing = CommandLine.arguments.contains("-trace")

    /// Corners of a box around a head in face space.
    private static let corners: [SIMD3<Float>] = [Float(-0.09), 0.09].flatMap { x in
        [Float(-0.10), 0.18].flatMap { y in [Float(-0.19), 0.07].map { SIMD3(x, y, $0) } }
    }

    private let isVideoMirrored: Bool

    init(isVideoMirrored: Bool, onUpdate: @escaping @Sendable (Update) -> Void) {
        self.isVideoMirrored = isVideoMirrored
        self.onUpdate = onUpdate
    }

    /// With this setting, ARKit delivers depth images also when it sees no face.
    static func configuration() -> ARFaceTrackingConfiguration {
        let configuration = ARFaceTrackingConfiguration()
        configuration.isWorldTrackingEnabled = ARFaceTrackingConfiguration.supportsWorldTracking
        return configuration
    }

    func session(_ session: ARSession, didFailWithError error: Error) { onUpdate(.failure(error.localizedDescription)) }

    func session(_ session: ARSession, didUpdate frame: ARFrame) {
        guard path.current != nil, let depth = frame.capturedDepthData else { return }
        let time = frame.timestamp, camera = frame.camera.transform
        let face = frame.anchors.lazy.compactMap { $0 as? ARFaceAnchor }.first { $0.isTracked }
        guard var image = DepthFrame(depth, image: frame.capturedImage, camera: frame.camera, cameraToFace: face.map { $0.transform.inverse * camera } ?? camera) else {
            return onUpdate(.failure("This iPhone returned a depth image format that the app does not support."))
        }
        let agreement = face.flatMap { image.alignDepth(with: FaceMesh(tracking: $0.geometry)) }
        let facePose = agreement.flatMap { $0.spread < 0.006 && abs($0.offset) < 0.03 ? image.cameraToFace : nil }

        if !hasStarted {
            let last = previous
            previous = facePose.map { (time, $0) }
            guard let facePose, let last, Self.speed(last, (time, facePose)) < 0.3 else {
                steadySince = nil
                return onUpdate(.guidance(path, problem: "Look straight at the phone and hold still"))
            }
            let start = steadySince ?? time
            steadySince = start
            guard time - start > 0.7 else { return }
            hasStarted = true
            previous = nil
            lastMatch = time
        }

        guard let pose = tracker.follow(image, cameraToWorld: camera, cameraToFace: facePose) else {
            trace(time, "lost, face \(face != nil)")
            previous = nil
            if time - lastMatch > 1.5 { onUpdate(.guidance(path, problem: path.current == .top || path.current == .back ? "I lost your head. Move the phone back a little" : "I lost your head. Look at the phone again")) }
            return
        }
        lastMatch = time
        let speed = previous.map { Self.speed($0, (time, pose)) } ?? .infinity
        previous = (time, pose)
        let (turn, pitch) = HeadTracker.angles(pose), yaw = isVideoMirrored ? -turn : turn, over = SidePath.over(yaw: yaw, pitch: pitch), isTop = over != nil
        let distance = simd_length(SIMD3(pose.columns.3.x, pose.columns.3.y - 0.02, pose.columns.3.z + 0.07))
        _ = path.update(yaw: yaw, pitch: pitch)
        // The top and the back of the head are about 5 cm further from its middle than the sides.
        let extra: Float = isTop ? 0.05 : 0
        let problem: String? = distance < 0.27 + extra ? "Too close. Move the phone back" : distance > 0.52 + extra ? "Too far. Move the phone closer"
            : speed.isFinite && speed > 1 ? isTop ? "Too fast. Move more slowly" : "Too fast. Turn more slowly" : nil
        onUpdate(.guidance(path, problem: problem))
        trace(time, String(format: "yaw %.0f pitch %.0f distance %.2f speed %.1f face %@", yaw, pitch, distance, speed, face == nil ? "no" : "yes"))

        // Steps of the top start at 1000, so that they never mix with the sides.
        func step(_ degrees: Float) -> Int { over.map { 1000 + Int(($0 / degrees).rounded()) } ?? Int((yaw / degrees).rounded()) }
        guard isTop || abs(yaw) > 25, speed < 0.8, frameCounts[step(5), default: 0] < 3 else { return }
        frameCounts[step(5), default: 0] += 1
        let copy = DepthFrame(width: image.width, height: image.height, depth: image.depth, color: image.color,
                              focal: image.focal, center: image.center, cameraToFace: pose)
        let area = copy.cropped(to: Self.corners, margin: 0.01)
        onUpdate(.frame(isVideoMirrored ? area.mirrored() : area))
        let photoStep = step(20)
        guard over.map({ $0 > 30 }) ?? (abs(photoStep) >= 3), speed < photoSpeeds[photoStep, default: 0.85] - 0.05, let lens = Lens(frame.camera),
              let photo = FacePhoto(frame.capturedImage, flip: ImageFlip(horizontal: false, vertical: false), lens: lens, cameraToFace: pose, around: Self.corners) else { return }
        photoSpeeds[photoStep] = speed
        trace(time, String(format: "photo at yaw %.0f pitch %.0f, %d x %d, sharpness %.0f", yaw, pitch, photo.width, photo.height, photo.sharpness), always: true)
        onUpdate(.photo(isVideoMirrored ? photo.mirrored() : photo, step: photoStep))
    }

    /// Turn of the head compared with the phone, in radians per second.
    private static func speed(_ a: (time: TimeInterval, pose: simd_float4x4), _ b: (time: TimeInterval, pose: simd_float4x4)) -> Float {
        let turn = (simd_quatf(a.pose).inverse * simd_quatf(b.pose)).angle
        return min(turn, 2 * .pi - turn) / Float(max(b.time - a.time, 0.001))
    }

    private func trace(_ time: TimeInterval, _ text: String, always: Bool = false) {
        guard isTracing, always || time - lastTrace > 0.3 else { return }
        if !always { lastTrace = time }
        FileHandle.standardError.write(Data("TRACE SIDE \(text)\n".utf8))
    }
}
