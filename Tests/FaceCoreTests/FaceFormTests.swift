import Foundation
import simd
import Testing
@testable import FaceCore

struct FaceFormTests {
    /// Sides, and a forehead that becomes dark at the hairline. Widths are given by the height above the chin.
    private func mesh(_ o: FaceOutline, hairline: Float?, top: Float = 0.23, width: (Float) -> Float) -> FaceMesh {
        var positions: [SIMD3<Float>] = [], colors: [SIMD3<Float>] = []
        let up = SIMD2(o.forward.y, -o.forward.x)
        for h in stride(from: Float(0.0005), to: top, by: 0.001) {
            let color = SIMD3<Float>(repeating: h > (hairline ?? 1) ? 0.3 : 0.6)
            for k in 0..<20 {
                // Straight sides, from the front to behind the cheeks.
                let q = o.chinBottom + up * h + o.forward * (simd_dot(o.noseTip - o.chinBottom, o.forward) - 0.02 - Float(k) * 0.002)
                for x in [width(h) / 2, -width(h) / 2, Float(k) * 0.001 - 0.01] {
                    positions.append(SIMD3(x, q.x, q.y))
                    colors.append(color)
                }
            }
        }
        return FaceMesh(positions: positions, colors: colors, triangles: [])
    }

    @Test func sizesAreMeasured() throws {
        let o = try #require(KnownFace.mesh().report()).outline, up = SIMD2(o.forward.y, -o.forward.x)
        let brow = simd_dot(o.brow - o.chinBottom, up), lip = simd_dot(o.lowerLip - o.chinBottom, up)
        let hairline = brow + 0.060
        let form = try #require(FaceForm(mesh(o, hairline: hairline) { h in h < 0.025 ? 0.090 : h < lip + 0.005 ? 0.120 : h < brow + 0.010 ? 0.130 : 0.125 }, o))
        #expect(form.foundHairline)
        #expect(abs(form.length - hairline / 0.130) < 0.04)
        #expect(abs(form.forehead - 125 / 130) < 0.01 && abs(form.jaw - 120 / 130) < 0.01 && abs(form.chin - 90 / 130) < 0.01)
    }

    @Test func missingOrHiddenHairlineIsEstimated() throws {
        let o = try #require(KnownFace.mesh().report()).outline
        let brow = simd_dot(o.brow - o.chinBottom, SIMD2(o.forward.y, -o.forward.x))
        // No visible change of colour, and hair that covers the forehead.
        for hairline in [nil, brow + 0.005] {
            let form = try #require(FaceForm(mesh(o, hairline: hairline) { _ in 0.130 }, o))
            #expect(!form.foundHairline)
            #expect(abs(form.length - brow * 1.5 / 0.130) < 0.001)
        }
        // No forehead at all.
        #expect(FaceForm(mesh(o, hairline: nil, top: brow) { _ in 0.130 }, o) == nil)
    }

    @Test(arguments: [
        (FaceForm(length: 1.10, forehead: 0.89, jaw: 0.90, chin: 0.70), FaceLook.round),
        (FaceForm(length: 1.20, forehead: 0.95, jaw: 0.97, chin: 0.85), .square),
        (FaceForm(length: 1.40, forehead: 0.92, jaw: 0.86, chin: 0.66), .oval),
        (FaceForm(length: 1.35, forehead: 0.98, jaw: 0.78, chin: 0.50), .heart),
        (FaceForm(length: 1.70, forehead: 0.92, jaw: 0.90, chin: 0.72), .long),
        (FaceForm(length: 1.40, forehead: 0.80, jaw: 0.79, chin: 0.56), .diamond),
    ]) func typicalFacesGetTheirName(form: FaceForm, look: FaceLook) {
        #expect(form.match.look == look && form.match.isClear)
    }

    @Test func facesBetweenTwoNamesAreNotClear() {
        let match = FaceForm(length: 1.52, forehead: 0.915, jaw: 0.885, chin: 0.70).match
        #expect(Set([match.look, match.next]) == [.oval, .long] && !match.isClear)
    }

    @Test func extremeBrowHeightDoesNotCrashHairlineSearch() throws {
        let outline = try #require(KnownFace.mesh().report()).outline
        // Shift chinBottom far down so brow height exceeds the 65-row hairline grid (> 0.26 m).
        var dict = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(outline)) as? [String: Any])
        dict["chinBottom"] = [Double(outline.chinBottom.x - 0.18), Double(outline.chinBottom.y)]
        let shifted = try JSONDecoder().decode(FaceOutline.self, from: JSONSerialization.data(withJSONObject: dict))
        // Must return cleanly (nil or estimated) without an array out-of-bounds crash.
        let form = FaceForm(mesh(shifted, hairline: nil, top: 0.35) { _ in 0.130 }, shifted)
        #expect(form == nil || !form!.foundHairline)
    }
}
