import simd
import Testing
@testable import FaceCore

struct SculptTests {
    private let mesh = KnownFace.mesh()

    @Test func noChangeKeepsTheFace() throws {
        let sculpt = try #require(FaceSculpt(mesh))
        #expect(sculpt.applying([:]).mesh.positions == mesh.positions)
        #expect(sculpt.applying([.chinForward: 0]).mesh.positions == mesh.positions)
        #expect(FaceSculpt(FaceMesh(positions: [], colors: [], triangles: [])) == nil)
    }

    @Test func eachControlMovesItsPlaceByTheChosenSize() throws {
        let sculpt = try #require(FaceSculpt(mesh)), before = sculpt.outline
        for amount: Float in [-0.005, 0.005] {
            let chin = try #require(sculpt.applying([.chinForward: amount]).outline)
            #expect(abs(simd_dot(chin.chin - before.chin, before.forward) - amount) < 0.0006, "chin \(amount)")
            #expect(simd_distance(chin.noseTip, before.noseTip) < 0.0005)
            let tip = try #require(sculpt.applying([.noseTip: amount]).outline)
            #expect(abs(simd_dot(tip.noseTip - before.noseTip, before.forward) - amount) < 0.0006, "tip \(amount)")
            #expect(simd_distance(tip.chin, before.chin) < 0.0015)
        }
    }

    @Test func aStrongerChinMovesTheLipsBehindTheLine() throws {
        let sculpt = try #require(FaceSculpt(mesh))
        let before = try #require(sculpt.outline.values[.lowerLip]), after = try #require(sculpt.applying([.chinForward: 0.005]).outline?.values[.lowerLip])
        #expect(after < before - 0.001)
    }

    @Test func positiveSidewaysIsTheLeftSide() throws {
        let sculpt = try #require(FaceSculpt(mesh))
        let shift = try #require(sculpt.applying([.chinSide: 0.004]).mesh.report()?.values[.chinShift])
        #expect(shift > 0.002 && shift < 0.0045)
    }

    @Test func widthControlsChangeBothSidesEqually() throws {
        let sculpt = try #require(FaceSculpt(mesh))
        for control in [FaceSculpt.Control.noseWidth, .jawWidth, .cheeks] {
            let moved = sculpt.applying([control: control.limit]).mesh.positions
            var left: Float = 0, right: Float = 0
            for (a, b) in zip(mesh.positions, moved) { if a.x > 0 { left += b.x - a.x } else { right += a.x - b.x } }
            #expect(left > 0 && abs(left - right) < left * 0.01, "\(control)")
        }
        let before = try #require(mesh.report()?.values[.jawWidth]), after = try #require(sculpt.applying([.jawWidth: 0.006]).mesh.report()?.values[.jawWidth])
        #expect(abs(after - before - 0.006) < 0.0015)
    }

    /// A triangle that turns over shows as a black crack in the model.
    @Test func strongestChangesDoNotFoldTheSurface() throws {
        let sculpt = try #require(FaceSculpt(mesh))
        for sign: Float in [-1, 1] {
            let result = sculpt.applying(Dictionary(uniqueKeysWithValues: FaceSculpt.Control.allCases.map { ($0, sign * $0.limit * 2) })).mesh
            let farthest = zip(mesh.positions, result.positions).map { simd_distance($0, $1) }.max() ?? 0
            #expect(farthest < 0.02)
            #expect(result.positions.allSatisfy { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite })
            var turned = 0
            for t in stride(from: 0, to: mesh.triangles.count, by: 3) {
                let ids = (0..<3).map { Int(mesh.triangles[t + $0]) }
                func normal(_ p: [SIMD3<Float>]) -> SIMD3<Float> { simd_cross(p[ids[1]] - p[ids[0]], p[ids[2]] - p[ids[0]]) }
                if simd_dot(normal(mesh.positions), normal(result.positions)) < 0 { turned += 1 }
            }
            #expect(turned == 0)
        }
    }
}
