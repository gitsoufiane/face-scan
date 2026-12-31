import simd
import Testing
@testable import FaceCore

struct GlassesTests {
    /// The known face, with straight sides behind it and an ear on each side.
    private func head(leftEar: Float = 0.095, rightEar: Float = 0.095, outline o: FaceOutline) -> FaceMesh {
        var positions: [SIMD3<Float>] = []
        for side: Float in [-1, 1] {
            for d in stride(from: Float(0.03), to: 0.16, by: 0.001) {
                for h in stride(from: Float(-0.03), to: 0.02, by: 0.001) {
                    let q = o.noseBridge - o.forward * d + SIMD2(o.forward.y, -o.forward.x) * h
                    let ear = side > 0 ? leftEar : rightEar
                    // An ear is about 3 cm deep, and its top is near the height of the nose bridge.
                    let isEar = d > ear && d < ear + 0.030 && h < 0.004
                    let out = 0.068 + (isEar ? min((d - ear) * 3, 0.014) : 0)
                    positions.append(SIMD3(side * out, q.x, q.y))
                }
            }
        }
        return FaceMesh(positions: positions, colors: Array(repeating: .one, count: positions.count), triangles: [])
    }

    private func report() throws -> (FaceMesh, FaceReport) {
        let mesh = KnownFace.mesh(), found = try #require(mesh.report())
        var values = found.values
        values[.eyeDistance] = 0.034
        values[.outerEyeDistance] = 0.086
        return (mesh, FaceReport(outline: found.outline, values: values))
    }

    @Test func earsAreFoundWhereTheyStandOut() throws {
        let (mesh, report) = try report()
        let fit = try #require(GlassesFit(face: mesh, head: head(outline: report.outline), report: report))
        #expect(abs(try #require(fit.ear) - 0.095) < 0.004)
        #expect(fit.arms?.contains(135) == true && fit.arms?.contains(155) == false)
    }

    @Test func unclearEarsGiveNoArmLength() throws {
        let (mesh, report) = try report()
        #expect(try #require(GlassesFit(face: mesh, head: head(rightEar: 0.115, outline: report.outline), report: report)).ear == nil)
        #expect(try #require(GlassesFit(face: mesh, head: head(leftEar: 0.3, outline: report.outline), report: report)).ear == nil)
        let without = try #require(GlassesFit(face: mesh, head: nil, report: report))
        #expect(without.arms == nil && !without.check(GlassesFrame(lens: 48, bridge: 18, arm: 145)).contains { $0.part == .arm })
    }

    @Test func framesAreComparedWithTheFace() throws {
        let (mesh, report) = try report()
        let fit = try #require(GlassesFit(face: mesh, head: nil, report: report))
        #expect(abs(try #require(fit.eyeCenters) - 0.060) < 1e-6)
        #expect(fit.lenses(bridge: 18) == 42...50)
        let width = Int((fit.templeWidth * 1000).rounded())
        #expect(fit.check(GlassesFrame(lens: 48, bridge: 18, arm: 145, width: width)).allSatisfy { $0.verdict == .fits })
        let wide = fit.check(GlassesFrame(lens: 56, bridge: 18, arm: 145, width: width + 10))
        #expect(wide.first { $0.part == .lens } == .init(part: .lens, verdict: .large, difference: 6))
        #expect(wide.first { $0.part == .width }?.verdict == .large)
        #expect(fit.check(GlassesFrame(lens: 40, bridge: 14, arm: 145)).first?.verdict == .small)
    }

    @Test func missingEyesAreNotGuessed() throws {
        let mesh = KnownFace.mesh(), report = try #require(mesh.report())
        let fit = try #require(GlassesFit(face: mesh, head: nil, report: report))
        #expect(fit.eyeCenters == nil && fit.lenses(bridge: 18) == nil)
        #expect(fit.check(GlassesFrame(lens: 48, bridge: 18, arm: 145)).isEmpty)
    }

    @Test(arguments: GlassesShape.allCases) func drawingHasTheRealSize(shape: GlassesShape) throws {
        let (mesh, report) = try report()
        let fit = try #require(GlassesFit(face: mesh, head: nil, report: report))
        let frame = GlassesFrame(lens: 50, bridge: 20, arm: 145, width: 136)
        for rim in GlassesRim.allCases {
            let model = fit.model(for: frame, shape: shape, rim: rim, color: .tortoise)
            // The known face is equal on both sides, so the frame is in its middle.
            let left = model.lenses.positions.map(\.x).filter { $0 > 0 }
            #expect(abs(left.min()! - 0.010) < 0.0004 && abs(left.max()! - 0.060) < 0.0004)
            #expect(model.frame.positions.allSatisfy { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite })
            #expect(model.frame.triangles.allSatisfy { Int($0) < model.frame.positions.count })
            // A closed surface with its faces outward has a positive volume.
            let p = model.frame.positions, t = model.frame.triangles.map(Int.init)
            let volume = stride(from: 0, to: t.count, by: 3).reduce(Float(0)) { $0 + simd_dot(p[t[$1]], simd_cross(p[t[$1 + 1]], p[t[$1 + 2]])) / 6 }
            #expect(volume > 0)
        }
    }

    private func height(_ p: SIMD3<Float>, _ fit: GlassesFit) -> Float { simd_dot(p - fit.seat, fit.forward) }

    @Test(arguments: GlassesShape.allCases) func lensesAndRimStayInFrontOfTheSkin(shape: GlassesShape) throws {
        let (mesh, report) = try report()
        let fit = try #require(GlassesFit(face: mesh, head: nil, report: report))
        for rim in GlassesRim.allCases {
            let model = fit.model(for: GlassesFrame(lens: 46, bridge: 18, arm: 140), shape: shape, rim: rim, color: .black)
            var compared = 0
            for p in model.lenses.positions {
                guard let skin = fit.skin.at(p.x - fit.seat.x, simd_dot(p - fit.seat, fit.up)) else { continue }
                compared += 1
                #expect(height(p, fit) > skin)
            }
            #expect(compared > 1000)
        }
    }

    @Test func frontIsCurvedAndTilted() throws {
        let (mesh, report) = try report()
        let fit = try #require(GlassesFit(face: mesh, head: nil, report: report))
        let lens = fit.model(for: GlassesFrame(lens: 50, bridge: 18, arm: 140), shape: .square, rim: .thick, color: .black).lenses.positions.filter { $0.x > fit.seat.x }
        let middle = (lens.map(\.x).min()! + lens.map(\.x).max()!) / 2, line = lens.filter { abs($0.x - middle) < 0.001 }
        let top = line.max { simd_dot($0, fit.up) < simd_dot($1, fit.up) }!, low = line.min { simd_dot($0, fit.up) < simd_dot($1, fit.up) }!
        // The lower edge is nearer to the cheeks, as on a worn frame.
        let tilt = atan2(height(top, fit) - height(low, fit), simd_dot(top - low, fit.up)) * 180 / .pi
        #expect(tilt > 7 && tilt < 12)
        let inner = lens.min { $0.x < $1.x }!, outer = lens.max { $0.x < $1.x }!
        #expect(height(inner, fit) - height(outer, fit) > 0.003)
    }

    @Test(arguments: GlassesShape.allCases) func allPartsAreValidForAllSizes(shape: GlassesShape) throws {
        let (mesh, report) = try report()
        let fit = try #require(GlassesFit(face: mesh, head: head(outline: report.outline), report: report))
        for rim in GlassesRim.allCases {
            for frame in [GlassesFrame(lens: 40, bridge: 14, arm: 120, width: 110), GlassesFrame(lens: 50, bridge: 18, arm: 145), GlassesFrame(lens: 60, bridge: 24, arm: 155, width: 165)] {
                let model = fit.model(for: frame, shape: shape, rim: rim, color: .tortoise)
                for part in [model.frame, model.metal, model.tips, model.pads, model.lenses, model.edges] {
                    #expect(part.positions.allSatisfy { simd_length($0).isFinite } && part.normals.allSatisfy { abs(simd_length($0) - 1) < 1e-3 })
                    #expect(part.triangles.allSatisfy { Int($0) < part.positions.count })
                }
                let light = fit.light(on: mesh, under: model, lens: .gray)
                #expect(light.count == mesh.positions.count && light.allSatisfy { $0 >= 0 && $0 <= 1 })
                #expect(light.contains { $0 < 0.8 } && light.contains { $0 == 1 })
            }
        }
    }

    @Test func plateHasNoOpenEdges() {
        // A ring with a known area.
        let plate = GlassesPlate(width: 0.025, low: -0.024, high: 0.024, halfDepth: 0.002, bevel: 0.001) { abs(simd_length($0) - 0.018) - 0.003 }
        var edges: [SIMD2<UInt32>: Int] = [:]
        for t in stride(from: 0, to: plate.triangles.count / 2, by: 3) {
            let v = plate.triangles[t..<t + 3].map { $0 }
            for k in 0..<3 { edges[SIMD2(v[k], v[(k + 1) % 3]), default: 0] += 1 }
        }
        // Only the cut in the middle, where both halves meet, may be open.
        let open = edges.keys.filter { edges[SIMD2($0.y, $0.x)] == nil }
        #expect(!open.isEmpty && open.allSatisfy { plate.positions[Int($0.x)].x == 0 && plate.positions[Int($0.y)].x == 0 })
        var volume: Float = 0
        for t in stride(from: 0, to: plate.triangles.count, by: 3) {
            let (a, b, c) = (plate.positions[Int(plate.triangles[t])], plate.positions[Int(plate.triangles[t + 1])], plate.positions[Int(plate.triangles[t + 2])])
            volume += simd_dot(a, simd_cross(b, c)) / 6
            let n = simd_cross(b - a, c - a), middle = plate.normals[Int(plate.triangles[t])]
            if simd_length(n) > 1e-9 { #expect(simd_dot(simd_normalize(n), middle) > -0.3) }
        }
        let full = Float.pi * (0.021 * 0.021 - 0.015 * 0.015) * 0.004
        #expect(volume < full && volume > full * 0.90)
    }

    @Test func shadowEndsSoftly() throws {
        let (mesh, report) = try report()
        let fit = try #require(GlassesFit(face: mesh, head: nil, report: report))
        let model = fit.model(for: GlassesFrame(lens: 50, bridge: 18, arm: 140), shape: .browline, rim: .thick, color: .black)
        let light = fit.light(on: mesh, under: model, lens: .gray)
        func height(_ i: Int) -> Float { simd_dot(mesh.positions[i] - fit.seat, fit.up) }
        // Below the frame, two neighbor points must never have a sudden step between them.
        var compared = 0, step: Float = 0
        for t in stride(from: 0, to: mesh.triangles.count, by: 3) {
            let (a, b) = (Int(mesh.triangles[t]), Int(mesh.triangles[t + 1]))
            guard height(a) < -0.040, simd_distance(mesh.positions[a], mesh.positions[b]) < 0.002, simd_dot(mesh.normals[a], mesh.normals[b]) > 0.98 else { continue }
            compared += 1
            step = max(step, abs(light[a] - light[b]))
        }
        #expect(compared > 1000)
        #expect(step < 0.08, "step \(step)")
    }

    @Test func darkLensesShadeTheEyesMore() throws {
        let (mesh, report) = try report()
        let fit = try #require(GlassesFit(face: mesh, head: nil, report: report))
        let model = fit.model(for: GlassesFrame(lens: 50, bridge: 18, arm: 140), shape: .square, rim: .thin, color: .gold)
        let clear = fit.light(on: mesh, under: model, lens: .clear).reduce(0, +), dark = fit.light(on: mesh, under: model, lens: .gray).reduce(0, +)
        #expect(dark < clear)
    }

    @Test(arguments: GlassesShape.allCases) func outlineIsClosedAndEven(shape: GlassesShape) {
        let line = shape.outline(), steps = line.indices.map { simd_distance(line[$0], line[($0 + 1) % line.count]) }
        #expect(steps.max()! < 2.5 * steps.min()!)
        #expect(abs(line.map(\.x).max()! - 0.5) < 1e-4 && abs(line.map(\.x).min()! + 0.5) < 1e-4)
        #expect(abs((line.map(\.y).max()! - line.map(\.y).min()!) - shape.height) < 0.05)
    }

    @Test func guidesDoNotContradictThemselves() {
        for guide in GlassesGuide.all {
            for (look, warned) in guide.warnings { #expect(guide.picks[look]?.isDisjoint(with: warned) == true) }
        }
        let round = GlassesGuide.opinions(for: .round)
        #expect(round.first == .init(shape: .rectangle, picks: 4, warnings: 0))
        #expect(round.last == .init(shape: .round, picks: 0, warnings: 3))
        #expect(GlassesGuide.opinions(for: .diamond).contains(.init(shape: .rectangle, picks: 1, warnings: 1)))
        #expect(FaceLook.allCases.allSatisfy { !GlassesGuide.opinions(for: $0).isEmpty && GlassesGuide.count(for: $0) > 0 })
    }

    @Test func everyPartInAllCasesIsChecked() throws {
        let (mesh, report) = try report()
        let fit = try #require(GlassesFit(face: mesh, head: head(outline: report.outline), report: report))
        let checked = Set(fit.check(GlassesFrame(lens: 48, bridge: 18, arm: 140, width: 135)).map(\.part))
        #expect(checked == Set(GlassesFit.Part.allCases))
    }
}
