import CoreGraphics
import Foundation
import simd
import Testing
@testable import FaceCore

struct MeasurementTests {
    @Test func outlineMatchesKnownDistances() throws {
        let outline = try #require(FaceOutline(mesh: KnownFace.mesh(noise: 0.2)))
        let values = outline.values
        #expect(abs(try #require(values[.noseLength]) - KnownFace.distance(KnownFace.bridge, KnownFace.corners[4])) < 0.0012)
        #expect(abs(try #require(values[.noseHeight]) - KnownFace.distance(KnownFace.bridge, KnownFace.corners[5])) < 0.0012)
        #expect(abs(try #require(values[.noseDepth]) - KnownFace.distance(KnownFace.corners[5], KnownFace.corners[4])) < 0.0012)
        #expect(abs(outline.chin.x + 0.065) < 0.003)
        #expect(abs(outline.lowerLip.x + 0.039) < 0.0025)
        #expect(outline.chinBottom.x < outline.chin.x - 0.005)
        let lip = try #require(values[.lowerLip])
        #expect(lip < 0 && lip > -0.010)
    }

    @Test func tiltedHeadGivesTheSameNumbers() throws {
        let mesh = KnownFace.mesh()
        let straight = try #require(FaceOutline(mesh: mesh)).values
        for degrees: Float in [-6, 6] {
            let turn = simd_float4x4(rotation: simd_quatf(angle: degrees * .pi / 180, axis: SIMD3(1, 0, 0)), translation: .zero)
            let tilted = try #require(FaceOutline(mesh: mesh.transformed(by: turn))).values
            for (kind, value) in straight {
                #expect(abs(try #require(tilted[kind]) - value) < (kind.isAngle ? 1 : 0.0012), "\(kind) at \(degrees)°")
            }
        }
    }

    @Test func widthAndChinShiftAreMeasuredOnTheCorrectSide() throws {
        let middle = try #require(KnownFace.mesh().report())
        let shifted = try #require(KnownFace.mesh(chinShift: 3).report())
        #expect(abs(try #require(middle.values[.chinShift])) < 0.0003)
        // The still skin beside the chin hides a part of the shift, so the result is a careful lower value.
        let shift = try #require(shifted.values[.chinShift])
        #expect(shift > 0.0019 && shift < 0.0033)
        #expect(abs(try #require(middle.values[.cheekBalance])) < 0.0002)
        let width = try #require(middle.values[.faceWidth])
        #expect(width > 0.10 && width < 0.14)
    }

    @Test func reportWithoutPhotoLeavesPhotoValuesOut() throws {
        let report = try #require(KnownFace.mesh().report())
        #expect(report.landmarkProblem != nil)
        #expect(report.values[.eyeDistance] == nil && report.values[.mouthWidth] == nil)
        let copy = try JSONDecoder().decode(FaceReport.self, from: JSONEncoder().encode(report))
        #expect(copy.values == report.values && copy.outline == report.outline)
    }

    @Test func emptyMeshHasNoReport() {
        #expect(FaceMesh(positions: [], colors: [], triangles: []).report() == nil)
    }

    @Test func photoPixelLeadsBackToTheSurfacePoint() throws {
        let mesh = KnownFace.mesh()
        let pose = simd_float4x4(rotation: simd_quatf(angle: 0.1, axis: SIMD3(0, 1, 0)), translation: SIMD3(0.03, 0, 0.35))
        let photo = FacePhoto(width: 1500, height: 2000, pixels: [UInt8](repeating: 0, count: 9_000_000), focal: SIMD2(2700, 2700), center: SIMD2(750, 1000), cameraToFace: pose)
        let lookup = SurfaceLookup(mesh: mesh, camera: PhotoCamera(photo))
        for i in stride(from: 121 * 40 + 45, to: 121 * 130, by: 121 * 15 + 3) where mesh.normals[i].z > 0.5 {
            let pixel = try #require(photo.project(mesh.positions[i]))
            #expect(simd_distance(try #require(lookup.point(at: pixel, maximumPixels: 15)), mesh.positions[i]) < 0.0008)
        }
        #expect(lookup.point(at: SIMD2(5, 5), maximumPixels: 15) == nil)
    }

    @Test func pictureWithoutFaceHasNoPoints() throws {
        let context = try #require(CGContext(data: nil, width: 300, height: 400, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        #expect(try FacePoints.find(in: try #require(context.makeImage())) == nil)
    }

    @Test func nostrilCornersIgnoreUpperNoseSidewall() throws {
        // Real Vision 76-point nose outline from a slightly turned face where upper sidewall [1] has smaller x than nostril corner [2].
        let nose: [SIMD2<Float>] = [
            [194.3, 462.2], [159.2, 519.6], [159.3, 562.9], [178.7, 560.6],
            [198.3, 562.9], [219.6, 558.6], [241.5, 559.0], [238.5, 515.5],
        ]
        let pair = try #require(FacePoints.nostrilCorners(from: nose))
        #expect(pair.left == nose[2] && pair.right == nose[6])
        // Also works when mirrored horizontally (indices 2 and 6 swap x order).
        let mirrored = nose.map { SIMD2(400 - $0.x, $0.y) }
        let mirroredPair = try #require(FacePoints.nostrilCorners(from: mirrored))
        #expect(mirroredPair.left == mirrored[6] && mirroredPair.right == mirrored[2])
    }

    /// Standard deviations of 13 scans of one person on one day with an iPhone 17. A smaller stated error would report changes that are not real.
    @Test(arguments: [
        (.outerEyeDistance, 0.00113), (.noseBridgeAngle, 1.72), (.upperLip, 0.00090), (.profileAngle, 1.40), (.noseLength, 0.00068),
        (.jawWidth, 0.00090), (.lowerFace, 0.00095), (.eyeDistance, 0.00042), (.mouthWidth, 0.00077), (.chinShift, 0.00041),
    ] as [(MeasurementKind, Float)]) func statedErrorIsNotSmallerThanMeasured(kind: MeasurementKind, measured: Float) {
        #expect(kind.scanError >= measured * 0.95)
    }

    @Test func moreScansGiveASmallerMargin() throws {
        let one = try #require(Estimate(.noseLength, [0.045]))
        let three = try #require(Estimate(.noseLength, [0.0448, 0.045, 0.0452]))
        #expect(one.margin > three.margin * 1.5)
        #expect(abs(one.margin - 1.96 * MeasurementKind.noseLength.scanError) < 1e-6)
        #expect(one.smallestRealChange(from: one) > one.margin)
        #expect(Estimate(.noseLength, []) == nil)
        // Scans that disagree strongly must not look exact.
        let bad = try #require(Estimate(.noseLength, [0.040, 0.045, 0.050]))
        #expect(bad.margin > three.margin * 2)
    }

    @Test func marginHoldsTheTruthInAboutNinetyFiveOfHundredCases() throws {
        var random = SplitMix(state: 3), hits = 0
        for _ in 0..<4000 {
            let values = (0..<3).map { _ in 0.045 + MeasurementKind.noseLength.scanError * random.gaussian() }
            let estimate = try #require(Estimate(.noseLength, values))
            if abs(estimate.value - 0.045) <= estimate.margin { hits += 1 }
        }
        #expect(Double(hits) / 4000 > 0.92 && Double(hits) / 4000 < 0.98)
    }

    @Test func unchangedFaceRarelyShowsAChange() throws {
        #expect(erfc(Estimate.listLimit / Float(2).squareRoot()) * Float(MeasurementKind.allCases.count) <= 0.05)
        var random = SplitMix(state: 5), wrong = 0
        func session() -> [MeasurementKind: Estimate] {
            Dictionary(uniqueKeysWithValues: MeasurementKind.allCases.map { kind in
                (kind, Estimate(kind, (0..<3).map { _ in 0.05 + kind.scanError * random.gaussian() })!)
            })
        }
        for _ in 0..<2000 where !session().changes(since: session()).isEmpty { wrong += 1 }
        #expect(Double(wrong) / 2000 < 0.10)
    }

    @Test func clearChangesAreListedAndTheChosenSizeHasItsOwnLimit() throws {
        func session(_ mm: Float) throws -> [MeasurementKind: Estimate] {
            [.jawWidth: try #require(Estimate(.jawWidth, [mm / 1000, mm / 1000, mm / 1000]))]
        }
        let old = try session(126), small = try session(124.4)
        #expect(small.changes(since: old).isEmpty)
        #expect(small.changes(since: old, chosen: .jawWidth).map(\.kind) == [.jawWidth])
        #expect(abs(try #require(try session(123).changes(since: old).first).change + 0.003) < 1e-5)
        #expect(try session(123).changes(since: [:]).isEmpty)
    }

    @Test func comparisonMatchesTheStandard() throws {
        // Nose width of men: mean 36.13 mm, standard deviation 2.59 mm.
        #expect(abs(try #require(MeasurementKind.noseWidth.share(below: 0.03613, among: .men)) - 0.5) < 0.001)
        #expect(abs(try #require(MeasurementKind.noseWidth.share(below: 0.03872, among: .men)) - 0.841) < 0.002)
        let men = try #require(MeasurementKind.noseWidth.range(for: .men))
        #expect(abs(men.lowerBound - (0.03613 - 1.96 * 0.00259)) < 0.00002 && abs(men.upperBound - (0.03613 + 1.96 * 0.00259)) < 0.00002)
        for kind in MeasurementKind.allCases {
            guard let all = kind.range(for: .everyone), let men = kind.range(for: .men), let women = kind.range(for: .women) else { continue }
            #expect(all.lowerBound >= women.lowerBound && all.upperBound <= men.upperBound && all.lowerBound < men.lowerBound)
            let high = try #require(kind.share(below: all.upperBound, among: .everyone)), low = try #require(kind.share(below: all.lowerBound, among: .everyone))
            #expect(abs(high - low - 0.95) < 0.001)
        }
    }

    @Test func sizesWithOtherPointsAreNotCompared() {
        for kind in [MeasurementKind.faceHeight, .lowerFace, .noseHeight, .noseLength, .faceWidth, .jawWidth] {
            #expect(kind.range(for: .everyone) == nil && kind.share(below: 0.05, among: .everyone) == nil)
        }
    }

    @Test func proportionIsMeasuredAgainstTheWidth() throws {
        let height = try #require(Estimate(.faceHeight, [0.120])), width = try #require(Estimate(.faceWidth, [0.150])), lower = try #require(Estimate(.jawWidth, [0.135]))
        let proportion = try #require(FaceProportion([.faceHeight: height, .faceWidth: width, .jawWidth: lower]))
        #expect(abs(proportion.height - 80) < 0.001)
        #expect(abs(try #require(proportion.lowerWidth) - 90) < 0.001)
        #expect(proportion.margin > 1 && proportion.margin < 2)
        #expect(FaceProportion([:]) == nil)
    }
}
