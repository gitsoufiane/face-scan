import Foundation
import simd
import Testing
@testable import FaceCore

private struct SurfaceError { let mean: Float, p95: Float, worst: Float }

private func error(of mesh: FaceMesh, against head: SyntheticHead) -> SurfaceError {
    let e = mesh.positions.map { abs(head.trueDistance($0)) * 1000 }.sorted()
    return SurfaceError(mean: e.reduce(0, +) / Float(e.count), p95: e[e.count * 95 / 100], worst: e.last!)
}

@Suite(.serialized) struct ReconstructionTests {
    @Test func recoversKnownHeadFromNoisyFrames() throws {
        let head = SyntheticHead()
        let frames = head.frames(noise: 0.0008, poseShift: 0.003, poseAngle: 0.026)
        let start = Date()
        let result = try Reconstructor().reconstruct(frames)
        let refined = error(of: result.mesh, against: head)
        var unrefinedSettings = Reconstructor()
        unrefinedSettings.refinementPasses = 0
        let raw = error(of: try unrefinedSettings.reconstruct(frames).mesh, against: head)
        print("refined mm:", refined, "| tracking only mm:", raw, "| vertices", result.mesh.positions.count,
              "used", result.usedFrames, "rejected", result.rejectedFrames, "seconds", Date().timeIntervalSince(start))
        #expect(refined.mean < 0.4)
        #expect(refined.p95 < 1.0)
        #expect(refined.mean < raw.mean)
    }

    @Test func normalsPointOutward() throws {
        let mesh = try Reconstructor().reconstruct(SyntheticHead().frames(noise: 0, poseShift: 0, poseAngle: 0)).mesh
        let head = SyntheticHead()
        let outward = mesh.positions.indices.filter {
            head.distance(mesh.positions[$0] + mesh.normals[$0] * 0.002) > head.distance(mesh.positions[$0])
        }
        #expect(Double(outward.count) > Double(mesh.positions.count) * 0.99)
    }

    @Test func asymmetryFindsBumpOnCorrectSide() throws {
        func scan(_ bump: Float) throws -> FaceMesh {
            try Reconstructor().reconstruct(
                SyntheticHead(leftCheekBump: bump).frames(noise: 0.0008, poseShift: 0.003, poseAngle: 0.026)).mesh
        }
        func cheek(_ mesh: FaceMesh, _ d: SurfaceDifference, side: Float) -> Float {
            let v = mesh.positions.indices.filter {
                simd_distance(SIMD2(mesh.positions[$0].x, mesh.positions[$0].y), SIMD2(side * 0.038, -0.025)) < 0.005
                    && !d.values[$0].isNaN && mesh.normals[$0].z > 0
            }.map { d.values[$0] * 1000 }
            return v.reduce(0, +) / Float(v.count)
        }
        let even = try scan(0), bumped = try scan(0.003)
        let evenResult = even.asymmetry(), bumpedResult = bumped.asymmetry()
        let left = cheek(bumped, bumpedResult, side: 1), right = cheek(bumped, bumpedResult, side: -1)
        print("symmetric head median mm:", evenResult.median * 1000, "p90", evenResult.percentile90 * 1000,
              "| 3 mm bump: left", left, "right", right)
        #expect(evenResult.median < 0.0004)
        #expect(left > 1.8 && left < 3.6)
        #expect(right < -1.8 && right > -3.6)

        let change = bumped.difference(from: even)
        #expect(cheek(bumped, change, side: 1) > 1.8)
        #expect(abs(cheek(bumped, change, side: -1)) < 0.6)

        let volumes = bumped.volumeChange(change)
        print("volume cc:", volumes.map { "\($0.region.rawValue) \($0.volume) limit \($0.threshold) \($0.isReal)" })
        let leftVolume = volumes.filter { [.leftCheek, .leftUnderEye, .leftJaw, .lips].contains($0.region) }.reduce(0) { $0 + $1.volume }
        let bumpedHead = SyntheticHead(leftCheekBump: 0.003)
        let truth = SurfaceDifference(values: even.positions.map { -bumpedHead.trueDistance($0) }, mesh: even)
        let trueVolume = even.volumeChange(truth).filter { [.leftCheek, .leftUnderEye, .leftJaw, .lips].contains($0.region) }.reduce(0) { $0 + $1.volume }
        print("left side volume measured", leftVolume, "true", trueVolume)
        #expect(trueVolume > 0.5 && abs(leftVolume - trueVolume) < 0.5)
        #expect(volumes.first { $0.region == .rightCheek }?.isReal == false)
    }

    @Test func rejectsUnusableInput() {
        #expect(throws: ReconstructionError.self) { try Reconstructor().reconstruct([]) }
        let empty = DepthFrame(width: 64, height: 48, depth: .init(repeating: 0, count: 64 * 48),
                               color: .init(repeating: 0, count: 64 * 48 * 3), focal: [60, 60], center: [32, 24],
                               cameraToFace: simd_float4x4(rotation: simd_quatf(ix: 0, iy: 0, iz: 0, r: 1), translation: [0, 0, 0.3]))
        #expect(throws: ReconstructionError.self) { try Reconstructor().reconstruct(Array(repeating: empty, count: 20)) }
    }

    @Test func depthOffsetIsMeasuredInSideViewsAndRemoved() throws {
        let head = SyntheticHead()
        let exact = head.frames(noise: 0, poseShift: 0, poseAngle: 0)
        let tracked = try Reconstructor().reconstruct(exact).mesh
        var shifted = head.frames(noise: 0.0008, poseShift: 0.003, poseAngle: 0.026)
        for i in shifted.indices {
            // The tracked camera is 10 mm too close to the face; the depth values themselves are right.
            shifted[i].moveCamera(back: -0.010)
            let result = shifted[i].alignDepth(with: tracked)
            let agreement = try #require(result)
            #expect(abs(agreement.offset - 0.010) < 0.004)
            #expect(agreement.spread < 0.003)
        }
        let corrected = error(of: try Reconstructor().reconstruct(shifted).mesh, against: head)
        print("10 mm camera offset, corrected mm:", corrected)
        #expect(corrected.mean < 0.4)
        #expect(corrected.p95 < 1)
    }

    @Test func confirmedAsymmetryDropsWhatOnlyOneScanShows() throws {
        func scan(_ bump: Float, _ seed: UInt64) throws -> FaceMesh {
            try Reconstructor().reconstruct(
                SyntheticHead(leftCheekBump: bump).frames(noise: 0.0008, poseShift: 0.003, poseAngle: 0.026, seed: seed)).mesh
        }
        func cheek(_ mesh: FaceMesh, _ d: SurfaceDifference) -> Float {
            let v = mesh.positions.indices.filter {
                simd_distance(SIMD2(mesh.positions[$0].x, mesh.positions[$0].y), SIMD2(0.038, -0.025)) < 0.005
                    && !d.values[$0].isNaN && mesh.normals[$0].z > 0
            }.map { d.values[$0] * 1000 }
            return v.reduce(0, +) / Float(max(v.count, 1))
        }
        let bumped = try scan(0.003, 1), again = try scan(0.003, 2), flat = try scan(0, 3)
        #expect(cheek(bumped, bumped.confirmedAsymmetry(with: [again, again])) > 1.6)
        #expect(cheek(bumped, bumped.confirmedAsymmetry(with: [again, flat])) < 0.5)
    }

    @Test func coverageNamesTheUnscannedSide() throws {
        let all = SyntheticHead().frames(noise: 0, poseShift: 0, poseAngle: 0)
        let oneSided = all.filter { $0.cameraToFace.columns.3.x > -0.02 }
        let missing = try Reconstructor().reconstruct(oneSided).mesh.missingAreas()
        #expect(missing.contains(.rightCheek) && !missing.contains(.leftCheek) && !missing.contains(.front))
    }

    @Test func twoTrianglesThatFaceOppositeSidesAreAFlap() {
        let positions: [SIMD3<Float>] = [[0, 0, 0], [1, 0, 0], [0, 1, 0], [1, 1, 0]]
        let good = FaceMesh(positions: positions, colors: positions, triangles: [0, 1, 2, 1, 3, 2])
        let turned = FaceMesh(positions: positions, colors: positions, triangles: [0, 1, 2, 1, 2, 3])
        #expect(good.untanglingBorders().triangles.count == 6)
        #expect(turned.untanglingBorders().triangles.isEmpty)
    }

    /// A comb-shaped hole of 4 cm has an edge of half a metre.
    @Test func jaggedHolesAreClosedByTheirSize() {
        let side = 60, step: Float = 0.001
        let positions = (0..<side * side).map { SIMD3(Float($0 % side) * step, Float($0 / side) * step, 0) }
        var triangles: [UInt32] = []
        for y in 0..<side - 1 { for x in 0..<side - 1 where !(10..<50 ~= x && 10..<50 ~= y && (y < 14 || x / 2 % 2 == 0)) {
            let a = UInt32(y * side + x), b = a + 1, c = a + UInt32(side), d = c + 1
            triangles += [a, b, d, a, d, c]
        } }
        let mesh = FaceMesh(positions: positions, colors: positions, triangles: triangles)
        #expect(mesh.fillingHoles(maximumPerimeter: 0.2).triangles.count == triangles.count)
        #expect(mesh.fillingHoles(maximumPerimeter: 0.2, maximumSize: 0.05).triangles.count == triangles.count)
        #expect(mesh.fillingHoles(maximumPerimeter: 0.2, maximumSize: 0.06).triangles.count > triangles.count)
    }

    @Test func closesSmallHolesWithOutwardTriangles() {
        // A flat 5 x 5 grid without its middle square.
        var points: [SIMD3<Float>] = [], triangles: [UInt32] = []
        for y in 0..<6 { for x in 0..<6 { points.append([Float(x) * 0.001, Float(y) * 0.001, 0]) } }
        for y in 0..<5 { for x in 0..<5 where !(x == 2 && y == 2) {
            let i = UInt32(y * 6 + x)
            triangles += [i, i + 1, i + 7, i, i + 7, i + 6]
        } }
        let open = FaceMesh(positions: points, colors: points, triangles: triangles)
        let closed = open.fillingHoles(maximumPerimeter: 0.010)
        #expect(closed.triangles.count == open.triangles.count + 12)
        #expect(closed.normals.allSatisfy { $0.z > 0.99 })
    }

    @Test func noseBridgeIsNotTheSlopingForehead() throws {
        // Heights in mm above the nose tip and depth in mm: nose, bridge at 41, brow, then a forehead that slopes far back.
        let outline: [(Float, Float)] = [(-80, 40), (-60, 48), (-30, 58), (0, 80), (41, 55), (50, 58), (64, 50), (90, 30)]
        var points: [SIMD3<Float>] = []
        for (a, b) in zip(outline, outline.dropFirst()) {
            for step in 0..<40 {
                let t = Float(step) / 40
                points.append(SIMD3(0, a.0 + (b.0 - a.0) * t, a.1 + (b.1 - a.1) * t) / 1000)
            }
        }
        let mesh = FaceMesh(positions: points, colors: points, triangles: [])
        let profile = try #require(FaceProfile(mesh: mesh))
        #expect(abs(profile.noseBridge.y - 0.041) < 0.002)
    }

    @Test func liveCoverageAgreesWithTheFinishedModel() throws {
        let frames = SyntheticHead().frames(noise: 0.0005, poseShift: 0, poseAngle: 0)
        func check(_ input: [DepthFrame]) throws -> (live: Set<FaceArea>, model: Set<FaceArea>) {
            var live = LiveCoverage()
            for f in input { live.add(f.measuredDirections()) }
            print("live", FaceArea.allCases.map { "\($0.rawValue) \(live.share($0))" })
            return (Set(FaceArea.allCases.filter { !live.isMeasured($0) }), Set(try Reconstructor().reconstruct(input).missingAreas))
        }
        func lifted(_ degrees: Float) -> [DepthFrame] {
            SyntheticHead().frames(noise: 0.0005, poseShift: 0, poseAngle: 0, extraViews: (0..<14).map { (Float($0 % 3 - 1) * 8, -degrees) })
        }
        let noTurn = frames.filter { $0.cameraToFace.columns.3.x < 0.05 }
        let low = lifted(28), high = lifted(44)
        let complete = try check(high + high + high), chinTooLow = try check(low + low + low), half = try check(noTurn + noTurn)
        print("missing: complete", complete, "| chin too low", chinTooLow, "| one side", half)
        #expect(complete.live.isEmpty && complete.model.isEmpty)
        #expect(chinTooLow.live == [.underChin] && chinTooLow.model == [.underChin])
        // The live check may ask for more than the model needs, but never for less.
        #expect(half.model.isSubset(of: half.live))
        #expect(half.live.contains(.leftCheek))
    }

    @Test func headContainsTheFaceAndClosesTangledHoles() throws {
        let result = try Reconstructor().reconstruct(SyntheticHead().frames(noise: 0.0005, poseShift: 0.002, poseAngle: 0.015))
        let head = try #require(result.head), truth = SyntheticHead()
        let errors = head.positions.map { abs(truth.trueDistance($0)) * 1000 }.sorted()
        print("head points", head.positions.count, "median error mm", errors[errors.count / 2], "p95", errors[errors.count * 95 / 100])
        #expect(errors[errors.count / 2] < 0.3 && errors[errors.count * 95 / 100] < 1)
        #expect(head.positions.map(\.z).min()! < result.mesh.positions.map(\.z).min()! + 0.002)

        // Two holes that touch in one corner cannot be closed directly.
        let center = result.mesh.positions.indices.min { simd_distance(result.mesh.positions[$0], [0, 0.05, 0.055]) < simd_distance(result.mesh.positions[$1], [0, 0.05, 0.055]) }!
        let middle = result.mesh.positions[center]
        let torn = result.mesh.keeping { i in
            let p = result.mesh.positions[i] - middle
            return i == center || simd_length(p) > 0.004 || abs(p.x) < 0.0008
        }
        func openings(_ mesh: FaceMesh) -> Int {
            var uses: [SIMD2<UInt32>: Int] = [:]
            for i in mesh.triangles.indices {
                let a = mesh.triangles[i], b = mesh.triangles[i - i % 3 + (i + 1) % 3]
                if simd_distance(mesh.positions[Int(a)], middle) < 0.012 { uses[SIMD2(min(a, b), max(a, b)), default: 0] += 1 }
            }
            return uses.filter { $0.value == 1 && simd_distance(mesh.positions[Int($0.key.x)], middle) < 0.008 && simd_distance(mesh.positions[Int($0.key.y)], middle) < 0.008 }.count
        }
        #expect(openings(torn) > 0)
        #expect(openings(torn.untanglingBorders().fillingHoles(maximumPerimeter: 0.09)) == 0)
    }

    @Test func recordedFrameIsReadBackUnchanged() throws {
        let frame = try #require(SyntheticHead().frames(noise: 0.0005, poseShift: 0.002, poseAngle: 0.01).first)
        let copy = try #require(DepthFrame(encoded: frame.encoded()))
        #expect(copy.depth == frame.depth && copy.color == frame.color && copy.cameraToFace == frame.cameraToFace)
        #expect(copy.trackedPose == frame.trackedPose && copy.focal == frame.focal && copy.center == frame.center)
        #expect(DepthFrame(encoded: frame.encoded().dropLast()) == nil)
    }

    @Test func photoPoseGetsTheCorrectionOfTheNearestFrame() throws {
        let head = SyntheticHead()
        let exact = head.frames(noise: 0, poseShift: 0, poseAngle: 0)
        let result = try Reconstructor().reconstruct(head.frames(noise: 0.0005, poseShift: 0.003, poseAngle: 0.026))
        for i in [0, 3, 8, 12] {
            let truth = exact.min { simd_length($0.cameraToFace.columns.3 - result.poses[i].corrected.columns.3)
                < simd_length($1.cameraToFace.columns.3 - result.poses[i].corrected.columns.3) }!
            #expect(simd_length(result.corrected(result.poses[i].tracked).columns.3 - truth.cameraToFace.columns.3) < 0.0015)
        }
    }

    @Test func cleaningHandlesAnEmptyMesh() {
        let empty = FaceMesh(positions: [], colors: [], triangles: [])
        #expect(empty.cleanedFace().positions.isEmpty)
        #expect(empty.missingAreas().count == FaceArea.allCases.count)
    }

    @Test func meshSurvivesStorageAndExport() throws {
        let mesh = FaceMesh(positions: [[0, 0, 0], [0.01, 0, 0], [0, 0.01, 0]],
                            colors: Array(repeating: [1, 0, 0], count: 3), triangles: [0, 1, 2])
        let data = mesh.encoded()
        let copy = try #require(FaceMesh(encoded: data))
        #expect(copy.positions == mesh.positions && copy.colors == mesh.colors && copy.triangles == mesh.triangles)
        #expect(FaceMesh(encoded: data.dropLast()) == nil)
        #expect(FaceMesh(encoded: Data()) == nil)
        #expect(mesh.obj().contains("v 10.0 0.0 0.0 1.0 0.0 0.0"))
        #expect(mesh.obj().contains("f 1//1 2//2 3//3"))
    }

    /// Values of the front camera of an iPhone 17, from the middle of the image to the corner.
    private static let bends: [Float] = [0, 0.00052, 0.00214, 0.00489, 0.00860, 0.01268, 0.01598, 0.01695, 0.01417, 0.00695, -0.00762]
    private static let straightens: [Float] = [0, -0.00053, -0.00213, -0.00480, -0.00835, -0.01225, -0.01551, -0.01676, -0.01451, -0.00749, 0.00894]

    @Test func lensDistortionIsRemovedFromTheShape() throws {
        let head = SyntheticHead()
        let lens = try #require(LensDistortion(table: Self.bends, reach: 0.9275)), opposite = try #require(LensDistortion(table: Self.straightens, reach: 0.9275))
        let bent = head.frames(noise: 0.0005, poseShift: 0.002, poseAngle: 0.01).map { $0.rectified(by: opposite) }
        let before = error(of: try Reconstructor().reconstruct(bent).mesh, against: head)
        let after = error(of: try Reconstructor().reconstruct(bent.map { $0.rectified(by: lens) }).mesh, against: head)
        print("lens distortion, error mm before", before, "after", after)
        #expect(after.mean < before.mean * 0.8)
        #expect(after.mean < 0.2)
    }

    @Test func straightPhotoKeepsItsDetail() throws {
        let lens = try #require(LensDistortion(table: Self.bends, reach: 0.9275)), opposite = try #require(LensDistortion(table: Self.straightens, reach: 0.9275))
        let photo = SyntheticHead().photos(poseShift: 0, poseAngle: 0).photos[0]
        let twice = photo.rectified(by: opposite).rectified(by: lens)
        let difference = zip(photo.pixels, twice.pixels).reduce(0.0) { $0 + abs(Double($1.0) - Double($1.1)) } / Double(photo.pixels.count)
        print("photo bent and straightened: mean difference", difference, "of 255, sharpness", photo.sharpness, twice.sharpness)
        #expect(difference < 1)
        #expect(twice.sharpness > photo.sharpness * 0.8)
    }

    @Test func impossibleLensValuesAreRefused() throws {
        #expect(LensDistortion(table: [], reach: 0.9) == nil)
        #expect(LensDistortion(table: [0, .nan], reach: 0.9) == nil)
        #expect(LensDistortion(table: [0, 0.01], reach: 0) == nil)
        #expect(LensDistortion(table: [0, 0.01], reach: 0.9, centerOffset: SIMD2(.nan, 0)) == nil)
        #expect(LensDistortion(table: [0, 0.01], reach: 0.9, centerOffset: SIMD2(0.8, 0)) == nil)
        // Old encoded LensDistortion JSON without centerOffset decodes cleanly with zero offset.
        let legacy = Data(#"{"table":[0,0.01],"reach":0.9}"#.utf8)
        let decoded = try JSONDecoder().decode(LensDistortion.self, from: legacy)
        #expect(decoded == LensDistortion(table: [0, 0.01], reach: 0.9))
        let shifted = try #require(LensDistortion(table: Self.bends, reach: 0.9275, centerOffset: SIMD2(0.02, 0.03)))
        let flipped = shifted.mirroredVertically()
        #expect(flipped != shifted && flipped.mirroredVertically() == shifted)
    }

    @Test func failedAlignDepthLeavesCameraPoseUnchanged() throws {
        let head = SyntheticHead()
        let frame = try #require(head.frames(noise: 0, poseShift: 0, poseAngle: 0).first)
        var broken = frame
        broken.depth = broken.depth.map { _ in 0 }
        let before = broken.cameraToFace
        let mesh = try Reconstructor().reconstruct(head.frames(noise: 0, poseShift: 0, poseAngle: 0)).mesh
        #expect(broken.alignDepth(with: mesh) == nil)
        #expect(broken.cameraToFace == before)
    }

    @Test func singlePassComparisonMatchesSeparateAlignAndDifference() throws {
        let even = try Reconstructor().reconstruct(SyntheticHead(leftCheekBump: 0).frames(noise: 0.0005, poseShift: 0, poseAngle: 0)).mesh
        let bumped = try Reconstructor().reconstruct(SyntheticHead(leftCheekBump: 0.003).frames(noise: 0.0005, poseShift: 0, poseAngle: 0)).mesh
        let combined = bumped.comparison(with: even)
        let separateDiff = bumped.difference(from: even)
        #expect(combined.aligned.positions == even.aligned(to: bumped).positions)
        #expect(combined.difference.median == separateDiff.median && combined.difference.percentile90 == separateDiff.percentile90)
    }

    @Test func tinyPortraitFrameAndEmptyVolumeDoNotCrash() {
        let tiny = DepthFrame(width: 8, height: 8, depth: [Float](repeating: 0.3, count: 64), color: [UInt8](repeating: 0, count: 192),
                              focal: [10, 10], center: [4, 4], cameraToFace: matrix_identity_float4x4)
        let emptyVolume = FusionVolume(min: .zero, max: .zero, voxel: 0.01, truncation: 0.02)
        #expect(emptyVolume.extractMesh(minimumWeight: 1).positions.isEmpty)
        #expect(Reconstructor().locate(tiny, in: emptyVolume, noseTip: [0, 0, 0.05]) == nil)
    }

    /// A real scan lost all images of the strongest head turns, because the search started from a poor position.
    @Test func imageWithAPoorStartGetsASecondAttempt() throws {
        let frames = SyntheticHead().frames(noise: 0.0005, poseShift: 0, poseAngle: 0)
        let matcher = Reconstructor()
        let volume = FusionVolume(min: matcher.lower, max: matcher.upper, voxel: matcher.voxel, truncation: matcher.truncation)
        for frame in frames { volume.integrate(frame, normals: frame.normals()) }
        var lost = frames[0]
        let truth = lost.cameraToFace
        lost.cameraToFace.columns.3 += SIMD4(0.07, 0, 0, 0)
        let normals = lost.normals()
        #expect(matcher.align(lost, normals, to: volume).map { $0.residual < 0.002 && $0.overlap > 0.5 } != true)
        let found = try #require(matcher.goodFit(lost, normals, to: volume, near: Array(frames.dropFirst())))
        #expect(simd_distance(found.pose.columns.3, truth.columns.3) < 0.001)
    }
}
