import Foundation
import simd

public enum ReconstructionError: LocalizedError {
    case tooFewFrames(Int)
    case emptySurface

    public var errorDescription: String? {
        switch self {
        case .tooFewFrames(let n): "Only \(n) clear frames were captured. Scan again in even light and move more slowly."
        case .emptySurface: "The depth frames did not form a surface. Scan again at about 30 cm distance."
        }
    }
}

public struct Reconstruction: Sendable {
    public let mesh: FaceMesh
    /// The face with hair, ears and neck. Less exact than `mesh`, because hair and neck move between images.
    public let head: FaceMesh?
    public let usedFrames: Int
    public let rejectedFrames: Int
    /// Mean distance between single frames and the merged surface, in metres.
    public let frameResidual: Float
    /// Areas that the sensor did not measure. Skin that the cleaning removes later does not count as missing.
    public let missingAreas: [FaceArea]
    /// Camera of the separate front photo. Nil when there was none, or when its shape did not fit.
    public let portraitPose: simd_float4x4?
    /// Tracked and corrected camera position of every used frame.
    let poses: [(tracked: simd_float4x4, corrected: simd_float4x4)]
    /// The same for the images of the turned head.
    let sidePoses: [(tracked: simd_float4x4, corrected: simd_float4x4)]

    /// Applies the correction of the most similar depth frame to a photo that was taken near it.
    public func corrected(_ trackedPose: simd_float4x4) -> simd_float4x4 { Self.corrected(trackedPose, poses) }

    public var usedSideFrames: Int { sidePoses.count }

    /// Nil when the depth image near this photo did not fit the head.
    public func correctedSide(_ trackedPose: simd_float4x4) -> simd_float4x4? {
        let near = sidePoses.contains { simd_length($0.tracked.columns.3 - trackedPose.columns.3) < 0.04 }
        return near ? Self.corrected(trackedPose, sidePoses) : nil
    }

    fileprivate static func corrected(_ trackedPose: simd_float4x4, _ poses: [(tracked: simd_float4x4, corrected: simd_float4x4)]) -> simd_float4x4 {
        func difference(_ a: simd_float4x4, _ b: simd_float4x4) -> Float {
            simd_length(a.columns.3 - b.columns.3) + 0.1 * simd_length(a.columns.2 - b.columns.2)
        }
        guard let near = poses.min(by: { difference($0.tracked, trackedPose) < difference($1.tracked, trackedPose) }) else { return trackedPose }
        return near.corrected * near.tracked.inverse * trackedPose
    }
}

public struct Reconstructor: Sendable {
    public var lower = SIMD3<Float>(-0.105, -0.135, -0.10)
    public var upper = SIMD3<Float>(0.105, 0.135, 0.095)
    public var voxel: Float = 0.00125
    public var truncation: Float = 0.006
    public var refinementPasses = 2
    public var minimumFrames = 12
    public var minimumWeight: Float = 1.5

    public init() {}

    /// `sides` are images of the sides, the top and the back of the head, with positions from `HeadTracker`. They only extend the head model.
    public func reconstruct(_ input: [DepthFrame], sides: [DepthFrame] = [], portrait: DepthFrame? = nil, progress: (Double) -> Void = { _ in }) throws -> Reconstruction {
        guard input.count >= minimumFrames else { throw ReconstructionError.tooFewFrames(input.count) }
        var frames = input.sorted { Self.offAxis($0) < Self.offAxis($1) }
        let normals = Self.inParallel(frames.count) { [frames] in frames[$0].normals() }
        let volume = FusionVolume(min: lower, max: upper, voxel: voxel, truncation: truncation)
        let steps = Double(frames.count * (refinementPasses + 1))
        var done = 0.0
        func tick() { done += 1; progress(done / steps) }

        // Start at the front view and grow outward, so each new frame overlaps the known surface.
        var accepted: [Int] = []
        for i in frames.indices {
            if i > 0, refinementPasses > 0, let fit = align(frames[i], normals[i], to: volume) {
                frames[i].cameraToFace = fit.pose
            }
            volume.integrate(frames[i], normals: normals[i])
            accepted.append(i)
            tick()
        }

        var residuals: [Float] = []
        for _ in 0..<refinementPasses {
            accepted = []
            residuals = []
            for i in frames.indices {
                if let fit = goodFit(frames[i], normals[i], to: volume, near: accepted.map { frames[$0] }) {
                    frames[i].cameraToFace = fit.pose
                    accepted.append(i)
                    residuals.append(fit.residual)
                }
                tick()
            }
            guard accepted.count >= minimumFrames else { throw ReconstructionError.tooFewFrames(accepted.count) }
            volume.reset()
            for i in accepted { volume.integrate(frames[i], normals: normals[i]) }
        }

        let surface = volume.extractMesh(minimumWeight: minimumWeight).largestPiece()
        let mesh = surface.smoothed(passes: 2).cleanedFace()
        guard mesh.triangles.count > 3000 else { throw ReconstructionError.emptySurface }
        var portraitPose: simd_float4x4?
        if var portrait, let nose = mesh.positions.max(by: { $0.z < $1.z }) {
            // The person looks straight at the phone again, so the direction is about the same as in the most frontal image.
            portrait.cameraToFace = frames[accepted[0]].cameraToFace
            portraitPose = locate(portrait, in: volume, noseTip: nose)
        }
        let (head, sidePoses) = Self.head(accepted.map { (frames[$0], normals[$0]) }, sides)
        return Reconstruction(mesh: mesh, head: head, usedFrames: accepted.count,
                              rejectedFrames: frames.count - accepted.count,
                              frameResidual: residuals.isEmpty ? 0 : residuals.reduce(0, +) / Float(residuals.count),
                              missingAreas: surface.missingAreas(), portraitPose: portraitPose,
                              poses: accepted.map { (frames[$0].trackedPose, frames[$0].cameraToFace) }, sidePoses: sidePoses)
    }

    /// Merges the same frames again in a larger space, with the positions that the face has already fixed.
    private static func head(_ frames: [(frame: DepthFrame, normals: [SIMD3<Float>])], _ sides: [DepthFrame])
        -> (mesh: FaceMesh?, sidePoses: [(tracked: simd_float4x4, corrected: simd_float4x4)]) {
        let volume = FusionVolume(min: SIMD3(-0.125, -0.165, sides.isEmpty ? -0.165 : -0.225), max: SIMD3(0.125, 0.185, 0.10), voxel: 0.0015, truncation: 0.006)
        for (frame, normals) in frames {
            let eye = frame.cameraToFace.columns.3
            let pitch = atan2(eye.y, simd_length(SIMD2(eye.x, eye.z))) * 180 / .pi
            // Nodding bends the neck, so those images would show it at a second place.
            volume.integrate(frame, normals: normals) { height in
                abs(pitch) < 12 ? 1 : min(max((height + 0.12) / 0.05, 0.02), 1)
            }
        }
        let poses = add(sides, to: volume)
        // Dark hair returns little light, so many places of the back are measured only a few times.
        let everything = volume.extractMesh(minimumWeight: 0.1)
        let whole = everything.keeping { !isClothing(everything.positions[$0]) }
        guard whole.triangles.count > 3000 else { return (nil, []) }
        return (whole.largestPiece().untanglingBorders().largestPiece().fillingHoles(maximumPerimeter: 0.27, maximumSize: 0.27 / .pi).denoised(passes: 2), poses)
    }

    /// Adds each side from the front outward, so that every image overlaps the surface that is already there.
    private static func add(_ sides: [DepthFrame], to volume: FusionVolume) -> [(tracked: simd_float4x4, corrected: simd_float4x4)] {
        var matcher = Reconstructor()
        matcher.lower = HeadTracker.lower
        matcher.upper = HeadTracker.upper
        var poses: [(tracked: simd_float4x4, corrected: simd_float4x4)] = []
        let views = sides.map { frame -> (frame: DepthFrame, side: SidePath.Side, angle: Float) in
            let (yaw, pitch) = HeadTracker.angles(frame.cameraToFace)
            return SidePath.over(yaw: yaw, pitch: pitch).map { (frame, .top, $0) } ?? (frame, yaw > 0 ? .left : .right, abs(yaw))
        }
        for side in SidePath.Side.allCases {
            var correction = matrix_identity_float4x4
            for (frame, _, _) in views.filter({ $0.side == side }).sorted(by: { $0.angle < $1.angle }) {
                var image = HeadTracker.headOnly(frame, correction * frame.cameraToFace)
                let normals = image.normals()
                guard let fit = matcher.align(image, normals, to: volume), fit.residual < 0.0025, fit.overlap > 0.45 else { continue }
                image.cameraToFace = fit.pose
                correction = fit.pose * frame.cameraToFace.inverse
                poses.append((frame.trackedPose, fit.pose))
                volume.integrate(image, normals: normals)
            }
        }
        return poses
    }

    /// Below the ears, everything far from the axis of the neck is shoulder or clothing.
    private static func isClothing(_ p: SIMD3<Float>) -> Bool {
        // The back of the neck is further from this axis than its sides.
        let depth = p.z + 0.035
        let distance = simd_length(SIMD2(p.x, depth < 0 ? depth * 0.7 : depth))
        // The lower border rises toward the back, because only loose pieces of the neck are measured there.
        return p.y < -0.142 + max(0, -0.02 - p.z) * 0.68 || (p.y < -0.095 && distance > 0.072) || (p.y < -0.045 && distance > (p.z < 0 ? 0.080 : 0.100))
    }

    private static let parts = 12

    /// Uses all processor cores and keeps the order of the results.
    private static func inParallel<T>(_ count: Int, _ work: (Int) -> T) -> [T] {
        [T](unsafeUninitializedCapacity: count) { buffer, filled in
            nonisolated(unsafe) let buffer = buffer, work = work
            DispatchQueue.concurrentPerform(iterations: count) { (buffer.baseAddress! + $0).initialize(to: work($0)) }
            filled = count
        }
    }

    private static func offAxis(_ frame: DepthFrame) -> Float {
        let c = frame.cameraToFace.columns.3
        return 1 - c.z / simd_length(SIMD3(c.x, c.y, c.z))
    }

    /// A strongly turned head can get stuck in a wrong position. The correction of the most similar good frame then gives a better start.
    func goodFit(_ frame: DepthFrame, _ normals: [SIMD3<Float>], to volume: FusionVolume, near good: [DepthFrame])
        -> (pose: simd_float4x4, residual: Float, overlap: Float)? {
        func fit(_ frame: DepthFrame) -> (pose: simd_float4x4, residual: Float, overlap: Float)? {
            align(frame, normals, to: volume).flatMap { $0.residual < 0.002 && $0.overlap > 0.5 ? $0 : nil }
        }
        if let first = fit(frame) { return first }
        var again = frame
        again.cameraToFace = Reconstruction.corrected(frame.trackedPose, good.map { ($0.trackedPose, $0.cameraToFace) })
        return fit(again)
    }

    /// Moves a frame until its points lie on the merged surface. The jaw and neck are ignored because they move.
    func align(_ frame: DepthFrame, _ normals: [SIMD3<Float>], to volume: FusionVolume)
        -> (pose: simd_float4x4, residual: Float, overlap: Float)? {
        let stride = max(1, Int((Float(frame.width * frame.height) / 19_200).squareRoot()))
        var points: [SIMD3<Float>] = [], pointNormals: [SIMD3<Float>] = []
        for y in Swift.stride(from: 0, to: frame.height, by: stride) {
            for x in Swift.stride(from: 0, to: frame.width, by: stride) {
                let i = y * frame.width + x
                guard frame.depth[i] > 0, normals[i] != .zero else { continue }
                let p = frame.unproject(x: x, y: y, depth: frame.depth[i])
                let q = frame.cameraToFace.transform(p)
                guard q.y > -0.06, simd_clamp(q, lower, upper) == q else { continue }
                points.append(p)
                pointNormals.append(normals[i])
            }
        }
        guard points.count > 200 else { return nil }

        var pose = frame.cameraToFace
        var residual: Float = .infinity, overlap: Float = 0
        for _ in 0..<20 {
            // The number of parts is fixed, so every device adds in the same order and gets the same result.
            let parts = Self.inParallel(Self.parts) { [points, pointNormals, pose] part in
                var solver = RigidSolver()
                var sum: Float = 0
                var hits = 0
                for i in (points.count * part / Self.parts)..<(points.count * (part + 1) / Self.parts) {
                    let q = pose.transform(points[i])
                    guard let s = volume.sample(q), simd_dot(s.normal, pose.rotate(pointNormals[i])) > 0.6 else { continue }
                    solver.add(point: q, normal: s.normal, residual: s.distance, weight: huberWeight(s.distance, 0.0015))
                    sum += abs(s.distance)
                    hits += 1
                }
                return (solver: solver, sum: sum, hits: hits)
            }
            var solver = RigidSolver()
            for part in parts { solver.add(part.solver) }
            let sum = parts.reduce(Float(0)) { $0 + $1.sum }, hits = parts.reduce(0) { $0 + $1.hits }
            guard hits > 200, let step = solver.solve() else { return nil }
            residual = sum / Float(hits)
            overlap = Float(hits) / Float(points.count)
            pose = step * pose
            let moved = simd_length(SIMD3(step.columns.3.x, step.columns.3.y, step.columns.3.z))
            if moved < 0.00002, abs(step.columns.0.y) + abs(step.columns.0.z) + abs(step.columns.1.z) < 0.0001 { break }
        }
        let shift = simd_distance(pose.columns.3, frame.cameraToFace.columns.3)
        return shift < 0.05 ? (pose, residual, overlap) : nil
    }
}
