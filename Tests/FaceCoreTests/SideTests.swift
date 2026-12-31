@testable import FaceCore
import simd
import Testing

struct SideTests {
    /// Moves a path through these angles and returns every new instruction.
    private func turn(_ path: inout SidePath, _ yaws: [Float]) -> [String] {
        yaws.compactMap { path.update(yaw: $0) ? path.instruction : nil }
    }

    private func lift(_ path: inout SidePath, _ pitches: [Float]) -> [String] {
        pitches.compactMap { path.update(yaw: 0, pitch: $0) ? path.instruction : nil }
    }

    @Test func bothSidesAndTheTopInOrder() {
        var path = SidePath()
        #expect(turn(&path, [0, 40, 90, 125]) == ["Good. Now look at the phone again"])
        #expect(path.current == .left && path.fraction(.left) == 1)
        #expect(turn(&path, [90, 40, 10]).count == 1)
        #expect(path.current == .right && path.fraction(.right) < 0.01)
        #expect(turn(&path, [-40, -90, -121]) == ["Good. Now look at the phone again"])
        #expect(turn(&path, [0]).count == 1 && path.current == .top)
        #expect(lift(&path, [20, 40, 60, 76]) == ["Good. Move on slowly, down behind your head"])
        #expect(path.current == .back && path.fraction(.top) == 1 && path.fraction(.back) < 0.05)
        #expect(!path.update(yaw: 180, pitch: 70) && path.fraction(.back) > 0.4)
        #expect(path.update(yaw: -179, pitch: 39) && path.instruction == "Scan complete")
        #expect(path.current == nil)
        #expect(turn(&path, [0]).isEmpty)
    }

    @Test func theOtherSideFirstAlsoCounts() {
        var path = SidePath()
        #expect(turn(&path, [0, -60, -100, -130, -60, 0]).isEmpty)
        #expect(path.current == .left && path.fraction(.right) == 1)
        #expect(turn(&path, [60, 122, 0]).count == 2 && path.current == .top)
    }

    @Test func aShortTurnIsAcceptedOnlyAfterTheEar() {
        var path = SidePath()
        #expect(turn(&path, [0, 60, 0]).isEmpty)
        #expect(path.current == .left)
        #expect(turn(&path, [85, 0]).count == 1)
        #expect(path.current == .right)
        #expect(turn(&path, [-85, 0]).count == 1 && path.current == .top)
        #expect(lift(&path, [40, 0]).isEmpty && path.current == .top)
        #expect(lift(&path, [55, 0]) == ["Scan complete"])
        // The back is optional for someone who cannot reach it.
        var short = SidePath()
        _ = turn(&short, [0, 125, 0, -125, 0])
        #expect(lift(&short, [80, 0]).last == "Scan complete" && short.current == nil)
    }

    @Test func aboveTheHeadLeftAndRightDoNotCount() {
        var path = SidePath()
        _ = path.update(yaw: 170, pitch: 80)
        #expect(path.fraction(.left) == 0 && path.fraction(.top) == 1)
        #expect(SidePath.over(yaw: 90, pitch: 30) == nil && SidePath.over(yaw: 0, pitch: 10) == nil && SidePath.over(yaw: 125, pitch: -10) == nil)
        #expect(SidePath.over(yaw: 0, pitch: 30) == 30 && SidePath.over(yaw: 180, pitch: 60) == 120 && SidePath.over(yaw: -175, pitch: 20) == 160)
    }

    private static let head = SyntheticHead()
    /// Views around both sides, without errors in the position.
    private static func views(_ yaws: [Float]) -> [DepthFrame] {
        Array(head.frames(noise: 0.0005, poseShift: 0, poseAngle: 0, extraViews: yaws.map { ($0, 0) }).suffix(yaws.count))
    }

    @Test func headIsFollowedWhereNoFaceIsVisible() throws {
        let yaws = Array(stride(from: Float(0), through: 132, by: 4)), tracker = HeadTracker()
        var worst: Float = 0
        for (yaw, view) in zip(yaws, Self.views(yaws)) {
            // The phone does not move. Only the head turns.
            let pose = try #require(tracker.follow(view, cameraToWorld: matrix_identity_float4x4, cameraToFace: yaw < 45 ? view.cameraToFace : nil), "lost at \(yaw)")
            worst = max(worst, simd_length(pose.columns.3 - view.cameraToFace.columns.3) * 1000)
        }
        print("sides: camera error mm", worst)
        #expect(worst < 8)
    }

    private static func above(_ pitches: [Float]) -> [DepthFrame] {
        Array(head.frames(noise: 0.0005, poseShift: 0, poseAngle: 0, extraViews: pitches.map { (0, $0) }).suffix(pitches.count))
    }

    @Test func headIsFollowedUntilThePhoneIsAboveIt() throws {
        let pitches = Array(stride(from: Float(0), through: 88, by: 4)), tracker = HeadTracker()
        for (pitch, view) in zip(pitches, Self.above(pitches)) {
            let pose = try #require(tracker.follow(view, cameraToWorld: matrix_identity_float4x4, cameraToFace: pitch < 30 ? view.cameraToFace : nil), "lost at \(pitch)")
            #expect(simd_length(pose.columns.3 - view.cameraToFace.columns.3) < 0.008)
            #expect(abs(HeadTracker.angles(pose).pitch - HeadTracker.angles(view.cameraToFace).pitch) < 2)
        }
    }

    /// The whole way: the phone moves over the head, its reported position drifts by 1 cm and 3 degrees, and the followed images are merged.
    @Test func topAndBackAreAddedToTheHeadButNotToTheFace() throws {
        let front = Self.head.frames(noise: 0.0005, poseShift: 0.002, poseAngle: 0.015), tracker = HeadTracker()
        let angles = Array(stride(from: Float(0), through: 148, by: 4))
        var followed: [DepthFrame] = [], worst: Float = 0
        for (angle, view) in zip(angles, Self.above(angles)) {
            let part = angle / 148, drift = simd_float4x4(rotation: simd_quatf(angle: 0.052 * part, axis: simd_normalize([1, 1, 0])), translation: SIMD3(0.004, 0.007, 0.006) * part)
            let pose = try #require(tracker.follow(view, cameraToWorld: drift * view.cameraToFace, cameraToFace: angle < 30 ? view.cameraToFace : nil), "lost at \(angle)")
            worst = max(worst, simd_length(pose.columns.3 - view.cameraToFace.columns.3) * 1000)
            guard angle > 25 else { continue }
            followed.append(DepthFrame(width: view.width, height: view.height, depth: view.depth, color: view.color, focal: view.focal, center: view.center, cameraToFace: pose))
        }
        let without = try Reconstructor().reconstruct(front), with = try Reconstructor().reconstruct(front, sides: followed.shuffled())
        let small = try #require(without.head), large = try #require(with.head)
        let errors = large.positions.filter { $0.y > 0.07 || $0.z < -0.07 }.map { abs(Self.head.trueDistance($0)) * 1000 }.sorted()
        print("over: camera error mm", worst, "top", small.topShare(), large.topShare(), "back", small.backShare(), large.backShare(), "median error mm", errors[errors.count / 2], "p95", errors[errors.count * 95 / 100])
        #expect(worst < 10)
        #expect(with.usedSideFrames == followed.count)
        #expect(large.topShare() > small.topShare() + 0.2 && large.backShare() > small.backShare() + 0.4)
        #expect(errors[errors.count / 2] < 0.6 && errors[errors.count * 95 / 100] < 2)
        #expect(with.mesh.positions == without.mesh.positions)
    }

    @Test func imageOfSomethingElseIsRefused() {
        let view = Self.views([0])[0], tracker = HeadTracker()
        #expect(tracker.follow(view, cameraToWorld: view.cameraToFace, cameraToFace: nil) == nil)
        #expect(tracker.follow(view, cameraToWorld: view.cameraToFace, cameraToFace: view.cameraToFace) != nil)
        var wall = view
        wall.depth = wall.depth.map { _ in 0.33 }
        #expect(tracker.follow(wall, cameraToWorld: wall.cameraToFace, cameraToFace: nil) == nil)
    }

    @Test func sidesExtendTheHeadButNotTheFace() throws {
        let front = Self.head.frames(noise: 0.0005, poseShift: 0.002, poseAngle: 0.015)
        let yaws = stride(from: Float(30), through: 125, by: 8).flatMap { [$0, -$0] }
        // The live position is a few millimetres wrong.
        let error = simd_float4x4(rotation: simd_quatf(angle: 0.01, axis: [0, 1, 0]), translation: [0.002, 0.001, -0.002])
        let sides = Self.views(yaws).map { v in
            DepthFrame(width: v.width, height: v.height, depth: v.depth, color: v.color, focal: v.focal, center: v.center, cameraToFace: error * v.cameraToFace)
        }
        let without = try Reconstructor().reconstruct(front), with = try Reconstructor().reconstruct(front, sides: sides)
        let small = try #require(without.head), large = try #require(with.head)
        let errors = large.positions.map { abs(Self.head.trueDistance($0)) * 1000 }.sorted()
        let backs = [small, large].map { mesh in mesh.positions.count { $0.z < -0.07 } }
        print("sides: used", with.usedSideFrames, "of", sides.count, "median error mm", errors[errors.count / 2], "p95", errors[errors.count * 95 / 100], "points at the back", backs)
        #expect(with.usedSideFrames == sides.count)
        #expect(errors[errors.count / 2] < 0.4 && errors[errors.count * 95 / 100] < 1.5)
        #expect(backs[1] > backs[0] * 2 && backs[1] > 3000)
        #expect(with.mesh.positions == without.mesh.positions)
        let far = simd_float4x4(rotation: simd_quatf(angle: .pi, axis: [0, 1, 0]), translation: [0, 0, -0.4])
        #expect(with.correctedSide(far) == nil && with.correctedSide(sides[0].cameraToFace) != nil)
    }
}
