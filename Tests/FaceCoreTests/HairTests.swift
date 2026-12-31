import simd
import Testing
@testable import FaceCore

struct HairTests {
    /// An egg-shaped head around the known face, with dark hair above a known line. The top and the back are missing, as in a real scan.
    private static func head(_ o: FaceOutline, hair: SIMD3<Float> = [0.12, 0.11, 0.11], thickness: Float = 0, spot: Bool = false) -> FaceMesh {
        let f = SIMD3(0, o.forward.x, o.forward.y), u = SIMD3(0, o.forward.y, -o.forward.x), bridge = SIMD3(0, o.noseBridge.x, o.noseBridge.y)
        // The known face gives eyes, nose and mouth. Forehead and sides come from the egg shape.
        let whole = KnownFace.mesh(), face = whole.keeping { abs(whole.positions[$0].x) < 0.045 && simd_dot(whole.positions[$0] - bridge, u) < 0.015 }
        var positions = face.positions, colors = face.positions.map { _ in SIMD3<Float>(0.75, 0.58, 0.48) }, triangles = face.triangles
        let first = UInt32(positions.count), columns = 361, rows = 180
        for r in 0..<rows {
            for c in 0..<columns {
                let a = (Float(c) / Float(columns - 1) * 280 - 140) * .pi / 180, h = 0.085 - Float(r) * 0.001
                let inset = h > 0 ? max(1 - pow(h / 0.105, 2), 0).squareRoot() : 1
                let isHair = h > 0.052 || (h > -0.03 && abs(a) > 1.25)
                let out = isHair ? thickness : 0
                let q = SIMD3(sin(a) * (0.077 * inset + out), 0, 0) + f * (cos(a) * (0.099 * inset + out) - 0.093) + u * h
                positions.append(abs(a) < 0.6 && h < 0.013 ? bridge - f * 0.09 : bridge + q)
                colors.append(isHair || (spot && abs(h - 0.040) < 0.004 && abs(q.x - 0.02) < 0.004) ? hair : [0.75, 0.58, 0.48])
                if r > 0, c > 0 {
                    let i = first + UInt32(r * columns + c), w = UInt32(columns)
                    triangles += [i - w - 1, i - 1, i, i - w - 1, i, i - w]
                }
            }
        }
        return FaceMesh(positions: positions, colors: colors, triangles: triangles)
    }

    private static func base(thickness: Float = 0, hair: SIMD3<Float> = [0.12, 0.11, 0.11], spot: Bool = false) throws -> (HairBase, FaceMesh) {
        let face = KnownFace.mesh(), found = try #require(face.report())
        var values = found.values
        values[.mouthWidth] = 0.050
        let report = FaceReport(outline: found.outline, values: values), head = head(report.outline, hair: hair, thickness: thickness, spot: spot)
        let fit = try #require(GlassesFit(face: face, head: head, report: report))
        return (try #require(HairBase(head: head, report: report, fit: fit)), head)
    }

    private static func isValid(_ s: HairStrands) -> Bool {
        s.positions.allSatisfy { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite } && s.normals.allSatisfy { abs(simd_length($0) - 1) < 0.01 }
            && s.colors.allSatisfy { $0.min() >= 0 && $0.max() <= 1 } && s.widths.allSatisfy { $0 > 0 } && s.positions.count == s.count * s.pointsPerHair
    }

    @Test func theHeadIsClosedWithTheRightSize() throws {
        let (base, _) = try Self.base()
        let scalp = base.scalp.positions.map(base.local)
        #expect(scalp.allSatisfy { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite })
        // The artificial head is 189 mm deep without hair. Its top is missing: from the width of 154 mm, it is about 103 mm above the nose bridge.
        let back = scalp.map(\.z).min()!, front = base.marks.bridgeDepth
        #expect(abs(front - back - 0.189) < 0.006, "length \(front - back)")
        let top = scalp.map(\.y).max()! - base.marks.bridge
        #expect(abs(top - 0.103) < 0.010, "height \(top)")
        // No hole in the upper half.
        #expect((0..<HairBase.columns * HairBase.rows).allSatisfy { HairBase.direction($0).y < 0.75 || base.growth[$0] > 0.9 })
    }

    @Test func ownHairLeavesTheScanAndSkinStays() throws {
        let (base, head) = try Self.base()
        #expect(base.kept.count == head.triangles.count / 3 && base.kept.filter { $0 }.count * 3 == base.bald.triangles.count)
        let own = try #require(base.hairColor)
        #expect(simd_distance(own, [0.12, 0.11, 0.11]) < 0.02 && simd_distance(base.skinColor, [0.75, 0.58, 0.48]) < 0.02)
        let used = Set(base.bald.triangles.map(Int.init))
        // The middle of the face stays complete.
        #expect(head.positions.indices.filter { let q = base.local(head.positions[$0]); return abs(q.x) < 0.04 && q.y < base.marks.bridge && q.z > 0 }.allSatisfy(used.contains))
        // The photo ends softly, so each place counts with the part that stays visible.
        let photo = base.photo(of: head, keepsHairline: false), kept = base.photo(of: head, keepsHairline: true)
        let dark = Int(used.filter { head.colors[$0].x < 0.3 && base.local(head.positions[$0]).y > base.marks.bridge }.reduce(Float(0)) { $0 + photo[$1] })
        #expect(zip(photo, kept).allSatisfy { $0 <= $1 })
        #expect(dark < head.colors.filter { $0.x < 0.3 }.count / 20, "\(dark) places with hair are left")
    }

    /// Thick hair must not make the head bigger.
    @Test func thicknessOfOwnHairIsRemoved() throws {
        let (thin, _) = try Self.base(), (thick, _) = try Self.base(thickness: 0.015)
        #expect(abs(thick.ownThickness - 0.015) < 0.006, "found \(thick.ownThickness)")
        #expect(thin.ownThickness < 0.007, "found \(thin.ownThickness)")
    }

    @Test func aDarkSpotOnTheForeheadIsNotHair() throws {
        let (plain, _) = try Self.base(), (spotted, _) = try Self.base(spot: true)
        #expect(zip(plain.growth, spotted.growth).allSatisfy { abs($0 - $1) < 0.2 })
    }

    /// Without a clear color, the usual hairline is used and the color is not guessed.
    @Test func lightHairGivesNoColor() throws {
        let (base, _) = try Self.base(hair: [0.74, 0.60, 0.46])
        #expect(base.hairColor == nil)
        #expect(!base.hair(.crew, length: 0.02, color: .one).isEmpty)
    }

    @Test(arguments: HairStyle.allCases) func hairIsValidAndStaysOutsideTheHead(style: HairStyle) throws {
        let (base, _) = try Self.base()
        for length in style.lengths.map({ [$0.lowerBound, style.usualLength, $0.upperBound] }) ?? [style.usualLength] {
            let hair = base.hair(style, length: length, color: [0.2, 0.15, 0.1])
            #expect(hair.isEmpty == (style == .own || style == .shaved))
            #expect(Self.isValid(hair))
            let inside = hair.positions.filter { let q = base.local($0), r = simd_length(q); return r < HairBase.sample(base.skin, q / r) - 0.002 }.count
            #expect(inside * 200 <= hair.positions.count, "\(inside) of \(hair.positions.count) points are inside the head")
            guard style != .own, style != .shaved else { continue }
            // No hair in front of the eyes, the nose or the mouth.
            let m = base.marks
            let covers = hair.positions.filter { let q = base.local($0); return abs(q.x) < 0.035 && q.z > m.bridgeDepth - 0.02 && q.y < m.bridge + 0.005 }.count
            #expect(covers == 0, "\(covers) points cover the face")
            // A hair is never longer than chosen.
            let n = hair.pointsPerHair, p = hair.positions
            let longest = stride(from: 0, to: p.count, by: n * 97).map { simd_distance(p[$0], p[$0 + n - 1]) }.max()!
            #expect(longest < length * 1.15 + 0.02)
        }
    }

    @Test(arguments: BeardStyle.allCases) func beardGrowsOnlyWhereItShould(style: BeardStyle) throws {
        let (base, _) = try Self.base(), m = base.marks
        for length in style.lengths.map({ [$0.lowerBound, style.usualLength, $0.upperBound] }) ?? [style.usualLength] {
            let beard = base.beard(style, length: length, color: [0.2, 0.15, 0.1])
            #expect(beard.isEmpty == (style == .own))
            #expect(Self.isValid(beard))
            let roots = stride(from: 0, to: beard.positions.count, by: beard.pointsPerHair).map { base.local(beard.positions[$0]) }
            #expect(roots.allSatisfy { $0.y < m.bridge + 0.006 && ($0.y < m.noseBase + 0.002 || abs($0.x) > 0.03) }, "hair on the nose or near the eyes")
            let lip = (m.upperLip + m.lowerLip) / 2
            #expect(!roots.contains { abs($0.x) < 0.015 && abs($0.y - lip) < 0.003 && $0.z > 0 }, "hair on the lips")
            let left = roots.filter { $0.x > 0 }.count
            #expect(roots.isEmpty || abs(Float(left) / Float(roots.count) - 0.5) < 0.03, "one side has more hair")
            switch style {
            case .moustache: #expect(roots.allSatisfy { $0.y > lip - 0.002 })
            case .goatee: #expect(roots.allSatisfy { $0.y < lip && abs($0.x) < 0.032 })
            case .strap: #expect(!roots.contains { abs($0.x) < 0.02 && $0.y > m.chinFold })
            default: break
            }
        }
    }

    /// The inside of thick hair is dark, its outside and places far away are not.
    @Test func hairKeepsLightAway() throws {
        let (base, head) = try Self.base(), hair = base.hair(.afro, length: 0.045, color: [0.2, 0.15, 0.1]), light = base.light(under: [hair]), n = hair.pointsPerHair
        func mean(_ v: [Float]) -> Float { v.reduce(0, +) / Float(v.count) }
        let roots = light.at(stride(from: 0, to: hair.positions.count, by: n).map { hair.positions[$0] }), ends = light.at(stride(from: n - 1, to: hair.positions.count, by: n).map { hair.positions[$0] })
        #expect(mean(roots) < mean(ends) * 0.8, "roots \(mean(roots)), ends \(mean(ends))")
        #expect((roots + ends).allSatisfy { $0 >= 0 && $0 <= 1 })
        #expect(light.at(base.chin) > 0.97)
        #expect(base.light(under: []).at(head.positions).allSatisfy { $0 == 1 })
    }

    @Test func chinHairReachesTheChosenLength() throws {
        let (base, _) = try Self.base(), beard = base.beard(.long, length: 0.09, color: .one), n = beard.pointsPerHair
        let lengths = stride(from: 0, to: beard.positions.count, by: n).map { i in (1..<n).reduce(Float(0)) { $0 + simd_distance(beard.positions[i + $1], beard.positions[i + $1 - 1]) } }
        #expect(lengths.max()! > 0.075 && lengths.max()! < 0.11, "\(lengths.max()!)")
    }

    @Test func aHeadWithoutSidesGivesNothing() throws {
        let face = KnownFace.mesh(), report = try #require(face.report()), fit = try #require(GlassesFit(face: face, head: nil, report: report))
        let narrow = face.keeping { abs(face.positions[$0].x) < 0.04 }
        #expect(HairBase(head: narrow, report: report, fit: fit) == nil)
        #expect(HairBase(head: FaceMesh(positions: [], colors: [], triangles: []), report: report, fit: fit) == nil)
    }

    @Test func barberFacts() {
        #expect(HairFacts.clipper(for: 0.003) == 1 && HairFacts.clipper(for: 0.009) == 3 && HairFacts.clipper(for: 0.040) == nil)
        #expect(abs(HairFacts.months(for: 0.0106) - 1) < 0.02)
        for style in HairStyle.allCases { #expect(style.lengths?.contains(style.usualLength) ?? true) }
        for style in BeardStyle.allCases { #expect(style.lengths?.contains(style.usualLength) ?? true) }
    }

    @Test func longBeardProducesOnlyFinitePointsAndValidLight() throws {
        let (base, head) = try Self.base()
        let beard = base.beard(.long, length: 0.14, color: [0.2, 0.15, 0.1])
        #expect(!beard.isEmpty)
        #expect(Self.isValid(beard))
        let light = base.light(under: [beard])
        let samples = light.at(head.positions)
        #expect(samples.allSatisfy { $0.isFinite && $0 >= 0 && $0 <= 1 })
    }
}
