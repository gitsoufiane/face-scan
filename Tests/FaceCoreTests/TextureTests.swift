import Foundation
import simd
import Testing
@testable import FaceCore

@Suite struct TextureTests {
    private static let head = SyntheticHead()
    private static let mesh = try! Reconstructor().reconstruct(head.frames(noise: 0.0005, poseShift: 0, poseAngle: 0)).mesh

    /// Mean distance on the photo, in millimetres of skin, between the true and the estimated position of a mark.
    private func misplacement(_ photo: FacePhoto, _ truth: simd_float4x4) -> Float {
        var right = photo
        right.cameraToFace = truth
        let seen = right.visibility(of: Self.mesh)
        let d = Self.mesh.positions.indices.filter { seen[$0] > 0.5 }.compactMap { i -> Float? in
            guard let a = photo.project(Self.mesh.positions[i]), let b = right.project(Self.mesh.positions[i]) else { return nil }
            return simd_distance(a, b) * photo.millimetresPerPixel
        }
        return d.reduce(0, +) / Float(d.count)
    }

    @Test func photosAlignAndTextureShowsTheRealMarks() throws {
        let (photos, truth) = Self.head.photos(poseShift: 0.002, poseAngle: 0.012)
        let start = Date()
        let (texture, aligned) = try #require(TextureBuilder().build(mesh: Self.mesh, photos: photos))
        let seconds = Date().timeIntervalSince(start)
        let before = zip(photos, truth).dropFirst().map(misplacement), after = zip(aligned, truth).dropFirst().map(misplacement)

        // Compare fine detail at triangle centers with the true skin color.
        var a: [Float] = [], b: [Float] = [], places: [SIMD3<Float>] = []
        let layout = texture.layout
        for t in stride(from: 0, to: Self.mesh.triangles.count / 3, by: 3) {
            let ids = (0..<3).map { Int(Self.mesh.triangles[t * 3 + $0]) }
            let p = ids.map { Self.mesh.positions[$0] }.reduce(.zero, +) / 3
            guard ids.allSatisfy({ Self.mesh.normals[$0].z > 0.3 }) else { continue }
            let c = layout.corners(t)
            let uv = (c.0 + c.1 + c.2) / 3
            let i = (Int(uv.y.rounded()) * layout.size + Int(uv.x.rounded())) * 3
            let truth = Self.head.skinColor(p)
            a.append(Float(texture.color[i]))
            b.append(truth.x)
            places.append(p)
        }
        // Shading is not part of the skin, so both sides lose their average over 5 mm.
        let grid = VertexGrid(points: places, cell: 0.005)
        func detail(_ v: [Float]) -> [Float] {
            places.indices.map { i in
                var sum: Float = 0, n: Float = 0
                grid.forEachNear(places[i]) { j, _ in sum += v[j]; n += 1 }
                return v[i] - sum / n
            }
        }
        let correlation = Self.correlation(detail(a), detail(b))
        print("photo misplacement mm before", before, "after", after, "| detail correlation", correlation,
              "| coverage", texture.photoCoverage, "| seconds", seconds)
        #expect(after.allSatisfy { $0 < 0.25 })
        #expect(correlation > 0.6)
        #expect(texture.photoCoverage > 0.9)
    }

    @Test func rednessFindsTheRedPatch() throws {
        let (photos, _) = Self.head.photos(poseShift: 0, poseAngle: 0)
        let texture = try #require(TextureBuilder().build(mesh: Self.mesh, photos: photos)).texture
        func redness(_ x: Float) -> Float {
            var sum: Float = 0, n: Float = 0
            for t in 0..<Self.mesh.triangles.count / 3 {
                let p = Self.mesh.positions[Int(Self.mesh.triangles[t * 3])]
                guard simd_distance(p, SIMD3(x, -0.025, 0.035)) < 0.010 else { continue }
                let corners = texture.layout.corners(t), c = (corners.0 + corners.1 + corners.2) / 3
                let i = (Int(c.y.rounded()) * texture.layout.size + Int(c.x.rounded())) * 3
                sum += Float(texture.skin[i])
                n += 1
            }
            return sum / n
        }
        print("redness left patch", redness(0.040), "right cheek", redness(-0.040))
        #expect(redness(0.040) > redness(-0.040) + 40)
        #expect(abs(redness(-0.040) - 128) < 25)
    }

    @Test func darkSpotsFindFrecklesAndNotTheLipBorder() throws {
        let (photos, _) = Self.head.photos(poseShift: 0, poseAngle: 0)
        let texture = try #require(TextureBuilder().build(mesh: Self.mesh, photos: photos)).texture
        var freckles: [Float] = [], clear: [Float] = [], border: [Float] = []
        for t in 0..<Self.mesh.triangles.count / 3 {
            let p = (0..<3).map { Self.mesh.positions[Int(Self.mesh.triangles[t * 3 + $0])] }.reduce(.zero, +) / 3, q = p * 1000
            let c = texture.layout.corners(t), m = (c.0 + c.1 + c.2) / 3
            let value = Float(texture.skin[(Int(m.y.rounded()) * texture.layout.size + Int(m.x.rounded())) * 3 + 1])
            guard p.z > 0.03, abs(q.x) < 35 else { continue }
            let lip = simd_length(SIMD2(q.x / 24, (q.y + 50) / 7))
            if abs(lip - 0.93) < 0.05 { border.append(value) }
            guard q.y > -35, q.y < 30 else { continue }
            let freckle = sin(q.x * 1.9 + sin(q.y * 0.7)) * sin(q.y * 2.1 + sin(q.z * 0.9)) * sin(q.z * 1.7 + 1)
            if freckle > 0.8 { freckles.append(value) } else if freckle < 0 { clear.append(value) }
        }
        func median(_ v: [Float]) -> Float { v.sorted()[v.count / 2] }
        print("spots: freckles", median(freckles), freckles.count, "clear skin", median(clear), clear.count, "lip border", median(border), border.count)
        #expect(median(freckles) > 60)
        #expect(median(clear) < 30)
        #expect(median(border) < 45)
    }

    @Test func turningAPhotoUprightKeepsEveryPointOnTheSamePixel() {
        var pixels = [UInt8](repeating: 0, count: 40 * 30 * 3)
        for i in 0..<(40 * 30) { pixels[i * 3] = UInt8(i % 251); pixels[i * 3 + 1] = UInt8(i / 251) }
        // The camera is rolled by 90 degrees, like the iPhone sensor in portrait.
        for angle: Float in [.pi / 2, -.pi / 2, .pi, 0] {
            let pose = simd_float4x4(rotation: simd_quatf(angle: angle, axis: [0, 0, 1]), translation: [0, 0, 0.3])
            let photo = FacePhoto(width: 40, height: 30, pixels: pixels, focal: [50, 50], center: [21, 14], cameraToFace: pose)
            let turned = photo.upright()
            #expect(turned.cameraToFace.inverse.rotate([0, 1, 0]).y > 0.99)
            for p: SIMD3<Float> in [[0, 0, 0], [0.03, 0.02, 0.01], [-0.04, 0.03, 0]] {
                let a = photo.project(p)!, b = turned.project(p)!
                let i = (Int(a.y.rounded()) * 40 + Int(a.x.rounded())) * 3, j = (Int(b.y.rounded()) * turned.width + Int(b.x.rounded())) * 3
                #expect(photo.pixels[i] == turned.pixels[j] && photo.pixels[i + 1] == turned.pixels[j + 1])
            }
        }
    }

    @Test func everyTriangleHasItsOwnPlaceInTheTexture() throws {
        let layout = TextureLayout(mesh: Self.mesh)
        let owners = layout.owners(), count = Self.mesh.triangles.count / 3
        var shared = 0, scales: [Float] = []
        for t in 0..<count {
            let c = layout.corners(t), middle = (c.0 + c.1 + c.2) / 3
            let owner = Int(owners[Int(middle.y.rounded()) * layout.size + Int(middle.x.rounded())])
            let a = c.1 - c.0, b = c.2 - c.0, area = abs(a.x * b.y - a.y * b.x)
            if owner < 0 {
                // A thin triangle can lie between the pixel centers. Its skin is then stored by the triangles beside it.
                let longest = max(simd_length(a), simd_length(b), simd_length(a - b))
                if area / longest > 1.5 { shared += 1 }
            } else {
                // Rounding can end just across the border to a neighbour that shares a vertex.
                let mine = Set((0..<3).map { Self.mesh.triangles[t * 3 + $0] })
                if !(0..<3).contains(where: { mine.contains(Self.mesh.triangles[owner * 3 + $0]) }) { shared += 1 }
            }
            let p = (0..<3).map { Self.mesh.positions[Int(Self.mesh.triangles[t * 3 + $0])] }
            let onFace = simd_length(simd_cross(p[1] - p[0], p[2] - p[0])) * 1e6
            if onFace > 0.01 { scales.append((area / onFace).squareRoot()) }
        }
        scales.sort()
        let used = Float(owners.count { $0 >= 0 }) / Float(owners.count)
        print("layout: shared", shared, "of", count, "| pixels per mm median", scales[scales.count / 2], "lowest 5%", scales[scales.count / 20], "| used", used)
        #expect(shared == 0)
        #expect(scales[scales.count / 20] > 7)
        let copy = try #require(TextureLayout(encoded: layout.encoded(), size: layout.size))
        #expect(copy.coordinates == layout.coordinates)
        #expect(TextureLayout(encoded: Data([1, 2, 3]), size: 4096) == nil)
    }

    @Test func invalidLensNumbersAreRejected() throws {
        let size = SIMD2<Float>(1920, 1440), good = SIMD2<Float>(1300, 1300), center = SIMD2<Float>(960, 720)
        #expect(Lens(focal: .zero, center: .zero, size: size) == nil)
        #expect(Lens(focal: good, center: center, size: .zero) == nil)
        #expect(Lens(focal: SIMD2(.nan, 1300), center: center, size: size) == nil)
        #expect(Lens(focal: SIMD2(.infinity, 1300), center: center, size: size) == nil)

        let video = try #require(Lens(focal: good, center: center, size: size))
        #expect(video.scaled(to: .zero) == nil)
        let photo = try #require(video.scaled(to: SIMD2(4032, 3024)))
        #expect(abs(photo.focal.x - 2730) < 0.1)
        let pose = simd_float4x4(rotation: simd_quatf(angle: 0, axis: [0, 1, 0]), translation: [0, 0, 0.3])
        let area = try #require(photo.area(around: [[-0.05, 0, 0], [0.05, 0, 0]], cameraToFace: pose, margin: 0.02))
        #expect(abs(area.x.count - 1274) < 4)
        var broken = pose
        broken.columns.3.x = .nan
        #expect(photo.area(around: [[0, 0, 0]], cameraToFace: broken, margin: 0.02) == nil)
        #expect(photo.area(around: [], cameraToFace: pose, margin: 0.02) == nil)
        #expect(photo.area(around: [[0, 0, 1]], cameraToFace: pose, margin: 0.02) == nil)
    }

    @Test func eyesComeFromTheFrontPhotoOnly() throws {
        let photos = Self.head.photos(poseShift: 0, poseAngle: 0).photos
        let eye = try #require(Self.mesh.positions.filter { abs($0.x - 0.032) < 0.002 && abs($0.y - 0.028) < 0.002 }.max { $0.z < $1.z })
        // In the other photos the eye looks different, as after a blink.
        let changed = photos.enumerated().map { k, photo -> FacePhoto in
            guard k > 0, let place = photo.project(eye) else { return photo }
            var pixels = photo.pixels
            let r = Int(5 / photo.millimetresPerPixel)
            for y in max(0, Int(place.y) - r)..<min(photo.height, Int(place.y) + r) {
                for x in max(0, Int(place.x) - r)..<min(photo.width, Int(place.x) + r) {
                    pixels[(y * photo.width + x) * 3] = 0
                    pixels[(y * photo.width + x) * 3 + 1] = 255
                }
            }
            return FacePhoto(width: photo.width, height: photo.height, pixels: pixels, focal: photo.focal, center: photo.center, cameraToFace: photo.cameraToFace)
        }
        let texture = try #require(TextureBuilder().build(mesh: Self.mesh, photos: changed)).texture
        var red: Float = 0, green: Float = 0
        for t in 0..<Self.mesh.triangles.count / 3 where simd_distance(Self.mesh.positions[Int(Self.mesh.triangles[t * 3])], eye) < 0.003 {
            let c = texture.layout.corners(t), m = (c.0 + c.1 + c.2) / 3
            let i = (Int(m.y.rounded()) * texture.layout.size + Int(m.x.rounded())) * 3
            red += Float(texture.color[i])
            green += Float(texture.color[i + 1])
        }
        print("eye color red to green", red / green)
        #expect(red > green * 1.15)
    }

    @Test func mirroredPhotoIsRecognized() {
        func scene(_ p: SIMD2<Float>) -> Float { simd_distance(p, SIMD2(0.4, 0.45)) < 0.25 ? 180 + 40 * p.x : 60 + 50 * p.y }
        let video = Thumbnail { scene($0) }
        for h in [false, true] {
            for v in [false, true] {
                // The photo is brighter and slightly moved, as a real one is.
                let photo = Thumbnail { p in
                    let q = SIMD2(h ? 1 - p.x : p.x, v ? 1 - p.y : p.y) + SIMD2(0.01, -0.01)
                    return scene(q) * 1.2 + 10
                }
                let result = photo.flip(matching: video)
                #expect(result.flip == ImageFlip(horizontal: h, vertical: v))
                #expect(result.similarity > 0.9)
            }
        }
    }

    @Test func noPhotosGiveNoTexture() {
        #expect(TextureBuilder().build(mesh: Self.mesh, photos: []) == nil)
    }

    private static func correlation(_ a: [Float], _ b: [Float]) -> Float {
        let n = Float(a.count), ma = a.reduce(0, +) / n, mb = b.reduce(0, +) / n
        var ab: Float = 0, aa: Float = 0, bb: Float = 0
        for (x, y) in zip(a, b) { ab += (x - ma) * (y - mb); aa += (x - ma) * (x - ma); bb += (y - mb) * (y - mb) }
        return ab / (aa * bb).squareRoot()
    }

    @Test func portraitIsFoundFromItsDepthAlone() throws {
        let frames = Self.head.frames(noise: 0.0005, poseShift: 0, poseAngle: 0, extraViews: [(6, 5)])
        var portrait = try #require(frames.last)
        let truth = portrait.cameraToFace
        portrait.cameraToFace = matrix_identity_float4x4
        let built = try Reconstructor().reconstruct(Array(frames.dropLast()), portrait: portrait)
        let found = try #require(built.portraitPose)
        let shift = simd_distance(found.columns.3, truth.columns.3) * 1000
        print("portrait camera error mm", shift)
        #expect(shift < 2)
        #expect(Self.mesh.positions.allSatisfy { simd_distance(found.inverse.transform($0), truth.inverse.transform($0)) < 0.0015 })

        portrait.depth = portrait.depth.map { $0 > 0 ? 0.4 : 0 }
        #expect(try Reconstructor().reconstruct(Array(frames.dropLast()), portrait: portrait).portraitPose == nil)
    }

    @Test func hairIsLeftOutOfTheMapsAndSkinStays() throws {
        let photos = Self.head.photos(poseShift: 0, poseAngle: 0).photos, front = photos[0]
        // The left half of the picture is hair.
        var gray = [UInt8](repeating: 255, count: front.width * front.height * 3)
        for y in 0..<front.height { for x in 0..<(front.width / 2) { for c in 0..<3 { gray[(y * front.width + x) * 3 + c] = 0 } } }
        let mask = SkinMask(picture: FacePhoto(width: front.width, height: front.height, pixels: gray, focal: front.focal, center: front.center, cameraToFace: front.cameraToFace))
        let plain = try #require(TextureBuilder().build(mesh: Self.mesh, photos: photos)).texture
        let masked = try #require(TextureBuilder().build(mesh: Self.mesh, photos: photos, mask: mask)).texture
        #expect(plain.color == masked.color)
        var hair = 0, before = 0, wrong = 0
        for t in 0..<(Self.mesh.triangles.count / 3) {
            let ids = (0..<3).map { Int(Self.mesh.triangles[t * 3 + $0]) }
            let p = ids.map { Self.mesh.positions[$0] }.reduce(.zero, +) / 3
            guard ids.allSatisfy({ Self.mesh.normals[$0].z > 0.6 }), let uv = front.project(p), abs(uv.x - Float(front.width / 2)) > 20 else { continue }
            let c = plain.layout.corners(t), place = (c.0 + c.1 + c.2) / 3
            let i = (Int(place.y.rounded()) * plain.layout.size + Int(place.x.rounded())) * 3 + 1
            if uv.x < Float(front.width / 2) {
                before += plain.skin[i] > 60 ? 1 : 0
                hair += masked.skin[i] > 60 ? 1 : 0
            } else if plain.skin[i] != masked.skin[i] { wrong += 1 }
        }
        print("spots in the hair half: before", before, "after", hair, "| changed on skin", wrong)
        #expect(before > 20)
        #expect(hair == 0)
        #expect(wrong == 0)
    }

    @Test func lensNumbersFitEveryPhotoSize() throws {
        // Values of an iPhone 17. The lens numbers belong to 4032 x 3040 pixels, but the photo has 4032 x 3024 or fewer.
        let camera = try #require(Lens(focal: SIMD2(2753, 2753), center: SIMD2(2034.7, 1531.5), size: SIMD2(4032, 3040)))
        for photo in [SIMD2<Float>(4032, 3024), SIMD2(1440, 1080)] {
            let depth = try #require(camera.cut(toShapeOf: photo)?.scaled(to: SIMD2(640, 480)))
            #expect(abs(depth.focal.x - 437) < 0.1 && abs(depth.focal.y - 437) < 0.1)
            #expect(abs(depth.center.x - 322.6) < 0.2 && abs(depth.center.y - 241.5) < 0.2)
        }
    }

    @Test func wrongLensCenterIsReplacedByTheMiddle() throws {
        // Reported by an iPhone 17 for one photo, although the axis was near 2035, 1523.
        let wrong = try #require(Lens(focal: SIMD2(2769, 2769), center: SIMD2(1603, 2452), size: SIMD2(4032, 3024)))
        #expect(wrong.withPlausibleCenter()?.center == SIMD2(2015.5, 1511.5))
        let right = try #require(Lens(focal: SIMD2(2753, 2753), center: SIMD2(2034.7, 1523.5), size: SIMD2(4032, 3024)))
        #expect(right.withPlausibleCenter()?.center == right.center)
    }
}
