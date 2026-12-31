import Foundation
import simd

/// A frame with real thickness, on the face, in metres. Each part has its own material.
public struct GlassesModel: Sendable {
    /// Rims, bridge and arms, in the chosen color.
    public let frame: FaceMesh
    /// For each point of the frame: how much light of the room reaches it. Inner edges and the back get less.
    public let frameLight: [Float]
    /// Hinges, rivets and the wires of nose pads.
    public let metal: FaceMesh
    /// Dark plastic ends on metal arms.
    public let tips: FaceMesh
    /// Soft clear nose pads.
    public let pads: FaceMesh
    public let lenses: FaceMesh
    /// The cut edge of a lens, where no rim hides it.
    public let edges: FaceMesh
}

/// How far the skin comes forward, seen from the front. A frame must stay in front of it.
struct SkinDepth: Sendable, Equatable {
    static let cell: Float = 0.001, columns = 160, rows = 120
    /// A frame rests on the nose, so it may come very near.
    static let margin: Float = 0.0003
    private var depth = [Float](repeating: -.infinity, count: columns * rows)

    init(_ mesh: FaceMesh, seat: SIMD3<Float>, up: SIMD3<Float>, forward: SIMD3<Float>) {
        for p in mesh.positions {
            let q = p - seat
            guard let i = Self.index(q.x, simd_dot(q, up)) else { continue }
            depth[i] = max(depth[i], simd_dot(q, forward))
        }
    }

    private static func index(_ x: Float, _ y: Float) -> Int? {
        let c = Int((x / cell + Float(columns) / 2).rounded(.down)), r = Int((y / cell + Float(rows) / 2).rounded(.down))
        return c >= 0 && c < columns && r >= 0 && r < rows ? r * columns + c : nil
    }

    /// Nil where the scan has no skin.
    func at(_ x: Float, _ y: Float) -> Float? {
        guard let i = Self.index(x, y), depth[i].isFinite else { return nil }
        return depth[i]
    }

    /// The most forward skin near a place.
    func highest(near x: Float, _ y: Float, radius: Float) -> Float? {
        let steps = Int(radius / Self.cell)
        return (-steps...steps).flatMap { r in (-steps...steps).compactMap { at(x + Float($0) * Self.cell, y + Float(r) * Self.cell) } }.max()
    }

    /// Half width of the nose at a height, at some depth. Nil when the scan does not show it.
    func noseSide(_ side: Float, y: Float, depth goal: Float) -> Float? {
        for step in 0..<25 {
            let x = Float(step) * Self.cell
            if let found = highest(near: side * x, y, radius: 0.001), found < goal { return x }
        }
        return nil
    }
}

/// The width of the head beside the arms, for each distance behind the nose bridge and each height.
struct HeadSides: Sendable, Equatable {
    private static let cell: Float = 0.003, count = 45, low: Float = -0.030, rows = 15
    private var widths = [[Float]](repeating: [Float](repeating: 0, count: count * rows), count: 2)

    init(_ mesh: FaceMesh, seat: SIMD3<Float>, up: SIMD3<Float>, forward: SIMD3<Float>) {
        var found = [[[Float]]](repeating: [[Float]](repeating: [], count: Self.count * Self.rows), count: 2)
        for p in mesh.positions {
            let q = p - seat
            if let i = Self.index(-simd_dot(q, forward), simd_dot(q, up)) { found[q.x > 0 ? 0 : 1][i].append(abs(q.x)) }
        }
        widths = found.map { $0.map { $0.count > 2 ? $0.sorted()[$0.count * 9 / 10] : 0 } }
    }

    private static func index(_ behind: Float, _ height: Float) -> Int? {
        let c = Int((behind / cell).rounded(.down)), r = Int(((height - low) / cell).rounded(.down))
        return c >= 0 && c < count && r >= 0 && r < rows ? r * count + c : nil
    }

    /// The widest place that an arm covers with its height.
    func width(side: Float, behind: Float, height: Float) -> Float? {
        [Float(-0.0025), 0, 0.0025].compactMap { Self.index(behind, height + $0).map { widths[side > 0 ? 0 : 1][$0] } }.filter { $0 > 0 }.max()
    }
}

/// How a front is bent and worn. Common values: a curve of six diopters in the rims, a wrap of 6 to 8 degrees, and a tilt of 8 to 12 degrees.
struct GlassesBend {
    /// An optical curve of one diopter has a radius of 523 mm.
    static let lensRadius: Float = 0.523 / 6
    static let wrap: Float = 6 * .pi / 180
    static let tilt: Float = 9 * .pi / 180
    /// From the middle of the nose to the middle of a lens, and half a lens.
    let shift: Float, half: Float

    private var frontRadius: Float { shift / tan(Self.wrap) }
    private static let fade: Float = 0.006

    /// How far a point of the front lies behind its middle, and how fast this grows to the side and upward.
    func back(_ x: Float, _ y: Float) -> (depth: Float, slope: SIMD2<Float>) {
        let u = abs(x) - shift, k = max(0, 1 / Self.lensRadius - 1 / frontRadius) / 2, side: Float = x < 0 ? -1 : 1, a = half, over = abs(u) - a
        // The lens curve ends beside the lens, so the bridge does not bend back into the nose.
        var bowl = k * u * u, grow = 2 * k * u
        if over > 0 {
            let t = min(over, Self.fade)
            bowl = k * a * a + 2 * k * a * (t - t * t / (2 * Self.fade))
            grow = (u < 0 ? -1 : 1) * 2 * k * a * (1 - t / Self.fade)
        }
        return (x * x / (2 * frontRadius) + bowl + y * y / (2 * Self.lensRadius), SIMD2(x / frontRadius + side * grow, y / Self.lensRadius))
    }

    /// From the flat front (x, y, out of the face) to its bent and tilted form. The lower edge comes nearer to the cheeks.
    func placed(_ p: SIMD3<Float>) -> SIMD3<Float> { Self.tilted(SIMD3(p.x, p.y, p.z - back(p.x, p.y).depth)) }

    func turned(_ n: SIMD3<Float>, at p: SIMD3<Float>) -> SIMD3<Float> {
        let s = back(p.x, p.y).slope
        return simd_normalize(Self.tilted(SIMD3(n.x + n.z * s.x, n.y + n.z * s.y, n.z)))
    }

    private static func tilted(_ p: SIMD3<Float>) -> SIMD3<Float> { SIMD3(p.x, p.y * cos(tilt) - p.z * sin(tilt), p.z * cos(tilt) + p.y * sin(tilt)) }
}

extension GlassesFit {
    /// The eyes lie a little above the middle of the lenses.
    private static let middleY: Float = -0.006
    /// From the eye to the back of the lens. Common values are 12 to 14 mm.
    private static let eyeSpace: Float = 0.012

    /// All sizes of one front before it is bent.
    private struct Front {
        let lens: [SIMD2<Float>]
        let bend: GlassesBend
        let height: Float, hinge: SIMD2<Float>, bridgeY: Float, halfDepth: Float
        let isPlate: Bool, isBrow: Bool
        /// Half of the wire around a lens. Zero when there is no wire.
        let wire: Float
        /// Points behind the front that can touch the skin.
        var touching: [SIMD3<Float>] = []

        init(_ frame: GlassesFrame, _ shape: GlassesShape, _ rim: GlassesRim, temple: Float) {
            let width = Float(frame.lens) / 1000, shift = (Float(frame.bridge) / 1000 + width) / 2
            lens = shape.outline(points: 200).map { $0 * width }
            bend = GlassesBend(shift: shift, half: width / 2)
            height = width * shape.height
            isPlate = rim == .thick
            let isCornered = [.rectangle, .square, .wayfarer, .browline, .catEye].contains(shape)
            let y = min(height * (isCornered ? 0.37 : 0.27), 0.0155)
            isBrow = shape == .browline && isPlate
            wire = switch rim { case .thick: isBrow ? 0.0006 : 0; case .thin: 0.0007; case .half: 0.0005; case .none: 0 }
            halfDepth = isPlate ? 0.0021 : 0.0009
            let edge = lens.filter { $0.x > 0 }.min { abs($0.y - y) < abs($1.y - y) }!.x + shift, least: Float = isPlate ? 0.0052 : 0.0035
            hinge = SIMD2(max(frame.width.map { Float($0) / 2000 } ?? min(max(edge + least, temple / 2), edge + least + 0.0015), edge + least), y)
            bridgeY = height * (shape == .aviator ? 0.14 : 0.20)
            let reach: Float = isPlate ? 0.003 : max(wire * 2, 0.0004)
            touching = [Float(-1), 1].flatMap { side in
                lens.flatMap { p in [Float(0), reach].map { SIMD3(side * (p.x + shift + (p.x / simd_length(p)) * $0), p.y + p.y / simd_length(p) * $0, -halfDepth) } }
            }
            if isPlate, !isBrow { touching += (-6...6).map { SIMD3(Float($0) * 0.001, bridgeY - 0.002, -halfDepth) } }
        }

        /// Where a plastic frame rests on the nose, from 0 to 1. It is thicker there.
        func padding(_ p: SIMD2<Float>) -> Float {
            guard isPlate, !isBrow, p.x < bend.shift else { return 0 }
            let y = (p.y - (bridgeY - 0.0105)) / 0.0058, x = max(0, p.x - (bend.shift - bend.half) - 0.004) / 0.004
            return exp(-y * y - x * x)
        }

        /// The flat shape of a plastic front.
        func plate(_ p: SIMD2<Float>) -> Float {
            let q = SIMD2(p.x - bend.shift, p.y), n = SIMD2(q.x / bend.half, q.y / (height / 2)), toLens = GlassesPlate.distance(q, to: lens)
            let top = simd_smoothstep(-0.2, 1, n.y), nose = simd_smoothstep(0.35, 1, -n.x)
            var d = toLens - (isBrow ? 0.0012 + 0.0040 * top : (0.0030 + 0.0011 * top) * (1 - 0.28 * nose) + 0.0009 * padding(p))
            if isBrow { d = max(d, -0.004 - 0.003 * n.x - p.y) }
            // The corner gets lower toward the hinge, where it has the height of the arm.
            let end = bend.shift + bend.half - 0.008, t = min(max((p.x - end) / (hinge.x - end), 0), 1), tall = 0.0033 + 0.0055 * (1 - t) * (1 - t)
            let corner = SIMD2((hinge.x + end) / 2, hinge.y - 0.0036 * (1 - t) * (1 - t))
            d = GlassesPlate.join(d, GlassesPlate.box(p - corner, half: SIMD2((hinge.x - end) / 2, tall), round: 0.0012) * 0.9, 0.004)
            if !isBrow {
                let gap = bend.shift - bend.half, bow = 0.0016 * (1 - min(1, p.x / gap) * min(1, p.x / gap))
                d = GlassesPlate.join(d, GlassesPlate.box(p - SIMD2(0, bridgeY + bow), half: SIMD2(gap + 0.001, 0.0024), round: 0.001), 0.005)
            }
            return max(d, -toLens)
        }
    }

    /// How far the front stands before the nose bridge, so that no part of the rim touches the skin and the lenses leave room for the eyes.
    public func distance(of frame: GlassesFrame, shape: GlassesShape, rim: GlassesRim) -> Float { distance(Front(frame, shape, rim, temple: templeWidth)) }

    private func distance(_ front: Front) -> Float {
        let touch = front.touching.compactMap { p -> Float? in
            let q = front.bend.placed(p)
            return skin.at(q.x, q.y + Self.middleY).map { $0 - q.z + SkinDepth.margin }
        }.max() ?? 0.004
        let eyeX = (eyeCenters ?? 0.062) / 2, lens = front.bend.placed(SIMD3(eyeX, 0.004, -0.001)).z
        let eyes = [Float(-1), 1].compactMap { skin.highest(near: $0 * eyeX, -0.002, radius: 0.004) }.max().map { $0 + Self.eyeSpace - lens }
        return max(touch, eyes ?? touch, 0.004)
    }

    /// A frame with the printed sizes. The lens height and the thickness of the rim are typical, because they are not printed.
    public func model(for frame: GlassesFrame, shape: GlassesShape, rim: GlassesRim, color: GlassesColor) -> GlassesModel {
        let front = Front(frame, shape, rim, temple: templeWidth), bend = front.bend, out = distance(front), seat = seat, up = up, forward = forward
        /// From the head: to the side, upward, and forward from the nose bridge.
        func world(_ p: SIMD3<Float>) -> SIMD3<Float> { seat + SIMD3(p.x, 0, 0) + up * p.y + forward * p.z }
        func direction(_ n: SIMD3<Float>) -> SIMD3<Float> { SIMD3(n.x, 0, 0) + up * n.y + forward * n.z }
        func onHead(_ p: SIMD3<Float>) -> SIMD3<Float> { bend.placed(p) + SIMD3(0, Self.middleY, out) }
        func place(_ p: SIMD3<Float>) -> SIMD3<Float> { world(onHead(p)) }

        var body = Tubes(), metal = Tubes(), tips = Tubes(), pads = Tubes()
        var plateLight: [Float] = [], platePositions: [SIMD3<Float>] = [], plateNormals: [SIMD3<Float>] = [], plateTriangles: [UInt32] = []
        if front.isPlate {
            let top = front.height / 2 + 0.009
            let plate = GlassesPlate(width: front.hinge.x + 0.003, low: -top, high: top, halfDepth: front.halfDepth, bevel: 0.0011, extra: { 0.0026 * front.padding($0) }) { front.plate($0) }
            platePositions = plate.positions.map(place)
            plateNormals = zip(plate.normals, plate.positions).map { direction(bend.turned($0, at: $1)) }
            plateTriangles = plate.triangles
            plateLight = zip(plate.positions, plate.normals).map { p, n in
                // The wall around a lens lies between the lens and the skin.
                let q = SIMD2(abs(p.x), p.y), wall = 1 - simd_smoothstep(0.0001, 0.0008, GlassesPlate.distance(SIMD2(q.x - bend.shift, q.y), to: front.lens))
                return (1 - 0.65 * wall * (1 - max(n.z, 0))) * (0.45 + 0.55 * simd_smoothstep(-0.6, 0.3, n.z))
            }
        }

        for side: Float in [-1, 1] {
            if front.wire > 0 {
                let n = front.lens.count
                let rings = front.lens.indices.map { i -> Tubes.Ring in
                    let p = front.lens[i], t = simd_normalize(front.lens[(i + 1) % n] - front.lens[(i + n - 1) % n]), o = SIMD2(t.y, -t.x)
                    // A half rim holds the lens from below with a thin thread.
                    let isHalf = rim == .half, size = isHalf ? 0.00015 + 0.0009 * simd_smoothstep(-0.05, 0.35, p.y / front.height) : front.wire
                    let middle = SIMD3(side * (p.x + bend.shift + o.x * size), p.y + o.y * size, 0)
                    // Inside the plastic of a browline, the wire is thinner and does not show.
                    let hidden = front.isPlate ? simd_smoothstep(-0.0001, 0.0006, -front.plate(SIMD2(abs(middle.x), middle.y))) : 0
                    return Tubes.Ring(center: place(middle), a: direction(bend.turned(SIMD3(side * o.x, o.y, 0), at: middle)) * size,
                                      b: direction(bend.turned(SIMD3(0, 0, 1), at: middle)) * (isHalf ? size * 0.9 : 0.0009 - 0.0006 * hidden), exponent: 1)
                }
                front.isPlate ? metal.add(rings, closed: true) : body.add(rings, closed: true)
            }
            arm(side, front, frame, color, onHead, world, &body, &metal, &tips)
            // A plastic frame rests on its own thicker rim.
            if !front.isPlate || front.isBrow { nosePad(side, front, onHead, world, &metal, &pads) }
        }
        if !front.isPlate || front.isBrow {
            // The bridge joins the inner edges, in the upper part.
            for y in shape == .aviator ? [front.height * 0.10, front.height * 0.40] : [front.bridgeY] {
                let edge = front.lens.filter { $0.x < 0 }.min { abs($0.y - y) < abs($1.y - y) }!.x + bend.shift
                let x = rim == .none ? edge + 0.003 : edge - front.wire * 0.5, arch: Float = y > front.height * 0.3 ? 0.0004 : 0.0026
                let path = (0...16).map { i -> SIMD3<Float> in
                    let t = Float(i) / 8 - 1
                    return place(SIMD3(t * x, y + arch * (1 - t * t), rim == .none ? 0.0010 : -0.0004 + 0.0018 * (1 - t * t)))
                }
                // Thin at both ends, where it is joined to the wire.
                func size(_ t: Float) -> SIMD2<Float> { SIMD2(0.0008, 0.0008) + SIMD2(0.0003, 0.0001) * simd_smoothstep(0, 0.2, min(t, 1 - t)) }
                front.isBrow ? metal.add(path: path, up: up, size: size, exponent: 1) : body.add(path: path, up: up, size: size, exponent: 1)
                if rim == .none { for s: Float in [-1, 1] { metal.ball(place(SIMD3(s * x, y, 0.0014)), [direction([1, 0, 0]) * 0.0013, up * 0.0013, forward * 0.0006]) } }
            }
        }

        let tubes = body.mesh, first = UInt32(platePositions.count), all = platePositions + tubes.positions
        var colors = [SIMD3<Float>](repeating: .one, count: all.count)
        colors.withUnsafeMutableBufferPointer { buffer in
            nonisolated(unsafe) let out = buffer
            let part = 4096
            DispatchQueue.concurrentPerform(iterations: (all.count + part - 1) / part) { k in
                for i in k * part..<min((k + 1) * part, all.count) { out[i] = color.value(at: all[i] - seat) }
            }
        }
        let mesh = FaceMesh(positions: all, normals: plateNormals + tubes.normals, colors: colors, triangles: plateTriangles + tubes.triangles.map { $0 + first })
        let light = plateLight + tubes.normals.map { 0.5 + 0.5 * simd_smoothstep(-0.7, 0.3, simd_dot($0, forward)) }
        let glass = lenses(front, place) { direction(bend.turned($0, at: $1)) }
        return GlassesModel(frame: mesh, frameLight: light, metal: metal.mesh, tips: tips.mesh, pads: pads.mesh, lenses: glass.lenses, edges: rim == .none || rim == .half ? glass.edges : FaceMesh(positions: [], colors: [], triangles: []))
    }

    /// An arm goes from the hinge to the ear beside the head, and bends down behind the ear.
    private func arm(_ side: Float, _ front: Front, _ frame: GlassesFrame, _ color: GlassesColor, _ onHead: (SIMD3<Float>) -> SIMD3<Float>, _ world: (SIMD3<Float>) -> SIMD3<Float>,
                     _ body: inout Tubes, _ metal: inout Tubes, _ tips: inout Tubes) {
        let isPlate = front.isPlate, thick: Float = isPlate ? 0.0018 : 0.0006, x = front.hinge.x - (isPlate ? thick + 0.0002 : 0.0008)
        let start = onHead(SIMD3(side * x, front.hinge.y, isPlate ? -front.halfDepth - 0.0001 : -0.0030)), total = Float(frame.arm) / 1000
        let earDepth = -(ear ?? 0.095), reach = max(start.z - earDepth, 0.05), earHeight = (earTop ?? 0) + 0.0015
        // The arm lies on the hair, because a scan cannot show hair that is pressed down. Loose hair farther out is not followed.
        let widest = templeWidth / 2 + 0.011, earX = min(sides.width(side: side, behind: -earDepth - 0.006, height: earHeight) ?? templeWidth / 2, widest) + thick + 0.0004
        let steps = 30
        var line = (0...steps).map { i -> SIMD3<Float> in
            let t = Float(i) / Float(steps), z = start.z - reach * t, height = start.y + (earHeight - start.y) * t
            let straight = abs(start.x) + (max(earX, abs(start.x) - 0.010) - abs(start.x)) * t
            // Beside the head an arm may touch, but it must not cut into the skin.
            let skin = z < -0.006 ? min(sides.width(side: side, behind: -z, height: height) ?? 0, widest) + thick + 0.0004 : 0
            return SIMD3(max(straight, skin), height, z)
        }
        for _ in 0..<6 { for i in 2..<steps { line[i].x = max(line[i].x, (line[i - 1].x + line[i + 1].x) / 2) } }
        for _ in 0..<4 { for i in 2..<steps { line[i].x = (line[i - 1].x + 2 * line[i].x + line[i + 1].x) / 4 } }
        let rest = max(total - reach, 0)
        if rest > 0.004 {
            let end = line[steps]
            // The bend starts softly at the ear and goes down at about 45 degrees.
            for i in 1...12 {
                let s = rest * Float(i) / 12, angle = min(s / 0.018, 1) * 0.85, before = line.last!
                let height = before.y - sin(angle) * rest / 12, z = before.z - cos(angle) * rest / 12
                // It stays on the hair behind the ear. The ear itself is wider, so the head is measured above it.
                let hair = min(sides.width(side: side, behind: -z, height: earHeight + 0.004) ?? 0, end.x + 0.004) + thick + 0.0004
                line.append(SIMD3(max(end.x, hair) - 0.004 * simd_smoothstep(0.3, 1, Float(i) / 12), height, z))
            }
        }
        for _ in 0..<3 { for i in steps..<max(steps, line.count - 1) { line[i].x = (line[i - 1].x + 2 * line[i].x + line[i + 1].x) / 4 } }
        let path = line.map { world(SIMD3(side * $0.x, $0.y, $0.z)) }
        if isPlate {
            body.add(path: path, up: up, size: { t in
                let s = t * total, tip = simd_smoothstep(reach + 0.004, total, s)
                return SIMD2(0.0033 - 0.0011 * simd_smoothstep(0, 0.055, s) + 0.0010 * tip, thick - 0.0004 * simd_smoothstep(0, 0.05, s))
            }, exponent: 0.45, hasRoundStart: false)
            // A small hinge on the inner side.
            let h = SIMD3(side * (x - 0.0026), front.hinge.y, -front.halfDepth - 0.0022), middle = world(onHead(h))
            metal.add(path: [middle - up * 0.0022, middle - up * 0.0008, middle + up * 0.0008, middle + up * 0.0022], height: 0.0011, width: 0.0011, up: forward)
        } else {
            let edge = front.lens.filter { $0.x > 0 }.min { abs($0.y - front.hinge.y) < abs($1.y - front.hinge.y) }!.x + front.bend.shift, isBare = front.wire == 0
            let corner = [SIMD3(side * (isBare ? edge - 0.003 : edge), front.hinge.y, isBare ? 0.0010 : -0.0005), SIMD3(side * (x - 0.0012), front.hinge.y, 0.0005), SIMD3(side * (x - 0.0001), front.hinge.y, -0.0008)].map { world(onHead($0)) }
            if isBare { metal.ball(corner[0], [SIMD3(0.0013, 0, 0), up * 0.0013, forward * 0.0007]) }
            // One piece from the lens around the corner to the ear, with a small round hinge behind the corner.
            body.add(path: corner + path, up: up, size: { t in SIMD2(0.0007 + 0.0006 * simd_smoothstep(0, 0.03, t) - 0.0002 * t, thick) }, exponent: 0.75)
            let hinge = path[0] + (path[1] - path[0]) * 0.35 - SIMD3(side * 0.0006, 0, 0)
            metal.add(path: [hinge - up * 0.0017, hinge, hinge + up * 0.0017], up: forward, size: { _ in SIMD2(0.0009, 0.0009) }, exponent: 1)
            // A plastic end makes a metal arm soft at the ear.
            let last = path.suffix(from: max(0, path.count - 18))
            tips.add(path: Array(last), up: up, size: { t in SIMD2(0.0016 + 0.0008 * simd_smoothstep(0.3, 1, t), 0.0013) }, exponent: 0.7)
        }
    }

    /// Pads carry a frame on both sides of the nose.
    private func nosePad(_ side: Float, _ front: Front, _ onHead: (SIMD3<Float>) -> SIMD3<Float>, _ world: (SIMD3<Float>) -> SIMD3<Float>,
                         _ metal: inout Tubes, _ pads: inout Tubes) {
        let y = front.bridgeY - 0.0095, edge = front.lens.filter { $0.x < 0 }.min { abs($0.y - y) < abs($1.y - y) }!.x + front.bend.shift
        let rim = onHead(SIMD3(side * edge, y, -front.halfDepth * 0.6)), depth = rim.z - 0.0055
        guard let nose = skin.noseSide(side, y: rim.y, depth: depth) else { return }
        // The pad follows the side of the nose, which gets wider downward and backward.
        let deeper = skin.noseSide(side, y: rim.y, depth: depth - 0.004) ?? nose + 0.002, lower = skin.noseSide(side, y: rim.y - 0.005, depth: depth) ?? nose + 0.001
        let back = simd_normalize(SIMD3(side * min(max(deeper - nose, 0.001), 0.004), 0, -0.004)), down = simd_normalize(SIMD3(side * min(max(lower - nose, 0), 0.004), -0.005, 0))
        let away = simd_normalize(simd_cross(back, down)) * side
        let outward = away.x * side > 0 ? away : -away
        func turned(_ v: SIMD3<Float>) -> SIMD3<Float> { world(v) - world(.zero) }
        let center = SIMD3(side * min(nose + 0.0010, edge - 0.0008), rim.y, depth) , hold = center + outward * 0.0015
        pads.ball(world(center), [turned(outward) * 0.0010, turned(down) * 0.0062, turned(back) * 0.0036])
        let from = onHead(SIMD3(side * (edge - 0.0002), y + 0.003, -front.halfDepth * 0.5)), loop = SIMD3((from.x + hold.x) / 2 + side * 0.0012, from.y + 0.0004, min(from.z, hold.z) - 0.0012)
        metal.add(path: [from, loop, hold].map(world), height: 0.00045, width: 0.00045, up: up)
        metal.ball(world(hold), [turned(outward) * 0.0006, turned(down) * 0.0016, turned(back) * 0.0012])
    }

    /// Curved lenses. They have the printed width.
    private func lenses(_ front: Front, _ place: (SIMD3<Float>) -> SIMD3<Float>, _ turn: (SIMD3<Float>, SIMD3<Float>) -> SIMD3<Float>) -> (lenses: FaceMesh, edges: FaceMesh) {
        let isBare = front.wire == 0 && !front.isPlate, rings = 14, n = front.lens.count, z: Float = isBare ? 0.0006 : 0, groove: Float = isBare ? 1 : 1.012, thickness: Float = 0.0020
        var positions: [SIMD3<Float>] = [], normals: [SIMD3<Float>] = [], triangles: [UInt32] = [], edge: [SIMD3<Float>] = [], edgeNormals: [SIMD3<Float>] = [], edgeTriangles: [UInt32] = []
        for side: Float in [-1, 1] {
            let first = UInt32(positions.count)
            func add(_ p: SIMD2<Float>) {
                let q = SIMD3(side * (p.x + front.bend.shift), p.y, z)
                positions.append(place(q))
                normals.append(turn(SIMD3(0, 0, 1), q))
            }
            func face(_ a: UInt32, _ b: UInt32, _ c: UInt32) { triangles += side > 0 ? [a, b, c] : [a, c, b] }
            add(.zero)
            for r in 1...rings { front.lens.forEach { add($0 * groove * Float(r) / Float(rings)) } }
            for k in 0..<UInt32(n) {
                let next = (k + 1) % UInt32(n)
                face(first, first + 1 + k, first + 1 + next)
                for r in 0..<UInt32(rings - 1) {
                    let a = first + 1 + r * UInt32(n), b = a + UInt32(n)
                    face(a + k, b + k, b + next)
                    face(a + k, b + next, a + next)
                }
            }
            let start = UInt32(edge.count)
            for i in 0..<n {
                let p = front.lens[i], t = simd_normalize(front.lens[(i + 1) % n] - front.lens[(i + n - 1) % n])
                for back in [z, z - thickness] {
                    let q = SIMD3(side * (p.x + front.bend.shift), p.y, back)
                    edge.append(place(q))
                    edgeNormals.append(turn(SIMD3(side * t.y, -t.x, 0), q))
                }
                let a = start + UInt32(i) * 2, b = start + UInt32((i + 1) % n) * 2
                edgeTriangles += side > 0 ? [a, a + 1, b + 1, a, b + 1, b] : [a, b + 1, a + 1, a, b, b + 1]
            }
        }
        return (FaceMesh(positions: positions, normals: normals, colors: Array(repeating: .one, count: positions.count), triangles: triangles),
                FaceMesh(positions: edge, normals: edgeNormals, colors: Array(repeating: .one, count: edge.count), triangles: edgeTriangles))
    }
}

/// Builds closed tubes with a round or box-like section.
struct Tubes {
    struct Ring {
        let center: SIMD3<Float>
        /// Half axes of the section.
        let a: SIMD3<Float>
        let b: SIMD3<Float>
        /// 1 is an ellipse. A smaller number gives a soft box.
        var exponent: Float = 0.85
    }

    private static let sides = 24
    private var positions: [SIMD3<Float>] = []
    private var triangles: [UInt32] = []

    var mesh: FaceMesh { FaceMesh(positions: positions, colors: Array(repeating: .one, count: positions.count), triangles: triangles) }

    mutating func add(_ rings: [Ring], closed: Bool) {
        guard rings.count > 1 else { return }
        let first = UInt32(positions.count), n = UInt32(Self.sides), count = UInt32(rings.count)
        for ring in rings {
            for k in 0..<Self.sides {
                let angle = Float(k) / Float(Self.sides) * 2 * .pi
                func soft(_ v: Float) -> Float { (v < 0 ? -1 : 1) * pow(abs(v), ring.exponent) }
                positions.append(ring.center + ring.a * soft(cos(angle)) + ring.b * soft(sin(angle)))
            }
        }
        // The section turns with or against the path. The faces must look outward in both cases.
        let turnsRight = simd_dot(simd_cross(rings[0].a, rings[0].b), rings[1].center - rings[0].center) > 0
        func triangle(_ a: UInt32, _ b: UInt32, _ c: UInt32) { triangles += turnsRight ? [a, b, c] : [a, c, b] }
        for r in 0..<(closed ? count : count - 1) {
            for k in 0..<n {
                let a = first + r * n + k, b = first + r * n + (k + 1) % n
                let c = first + (r + 1) % count * n + k, d = first + (r + 1) % count * n + (k + 1) % n
                triangle(a, b, c)
                triangle(b, d, c)
            }
        }
        guard !closed else { return }
        for k in 1..<(n - 1) {
            let last = first + (count - 1) * n
            triangle(first, first + k + 1, first + k)
            triangle(last, last + k, last + k + 1)
        }
    }

    mutating func add(path: [SIMD3<Float>], height: Float, width: Float, up: SIMD3<Float>) { add(path: path, up: up, size: { _ in SIMD2(height, width) }) }

    /// A smooth bar through some points, with round ends. `size` gives half the height and half the width for each part of the way.
    mutating func add(path: [SIMD3<Float>], up: SIMD3<Float>, size: (Float) -> SIMD2<Float>, exponent: Float = 0.85, hasRoundStart: Bool = true) {
        var line: [SIMD3<Float>] = []
        // Short parts need finer steps for round ends.
        let length = zip(path, path.dropFirst()).reduce(Float(0)) { $0 + simd_distance($1.0, $1.1) }, fine: Float = length < 0.03 ? 0.0002 : 0.0008
        for i in 0..<(path.count - 1) {
            let a = path[max(i - 1, 0)], b = path[i], c = path[i + 1], d = path[min(i + 2, path.count - 1)]
            let steps = max(2, Int((simd_distance(b, c) / fine).rounded(.up)))
            // The tangents get shorter beside short parts, so that the curve does not swing out.
            let m1 = simd_distance(a, c) > 0 ? simd_normalize(c - a) * simd_distance(b, c) : .zero
            let m2 = simd_distance(b, d) > 0 ? simd_normalize(d - b) * simd_distance(b, c) : .zero
            for s in 0..<steps {
                let t = Float(s) / Float(steps), t2 = t * t, t3 = t2 * t
                line.append(b * (2 * t3 - 3 * t2 + 1) + m1 * (t3 - 2 * t2 + t) + c * (3 * t2 - 2 * t3) + m2 * (t3 - t2))
            }
        }
        line.append(path.last!)
        var way: [Float] = [0]
        for (a, b) in zip(line, line.dropFirst()) { way.append(way.last! + simd_distance(a, b)) }
        let total = max(way.last!, 1e-6)
        add(line.indices.map { i in
            let along = simd_normalize(line[min(i + 1, line.count - 1)] - line[max(i - 1, 0)])
            let side = simd_normalize(simd_cross(up, along)), top = simd_cross(along, side), s = size(way[i] / total), round = min(s.x, s.y)
            // The ends are round, as on a polished part.
            let near = min(min(hasRoundStart ? way[i] : round, total - way[i]) / round, 1), scale = max(0.25, (1 - (1 - near) * (1 - near)).squareRoot())
            return Ring(center: line[i], a: top * (s.x - round * (1 - scale)), b: side * s.y * scale, exponent: exponent)
        }, closed: false)
    }

    /// A rounded body with three half axes.
    mutating func ball(_ center: SIMD3<Float>, _ axes: [SIMD3<Float>]) {
        add((1..<12).map { i in
            let angle = Float(i) / 12 * .pi
            return Ring(center: center - axes[2] * cos(angle), a: axes[0] * sin(angle), b: axes[1] * sin(angle), exponent: 1)
        }, closed: false)
    }
}
