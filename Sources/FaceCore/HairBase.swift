import Foundation
import simd

/// The places where hair can grow on one head, and the shape of the head under it.
///
/// The camera sees the top and the back of the head only in scans with that step. Elsewhere, the shape is an estimate from the measured width
/// and the average proportions of 6,068 adults (ANSUR II, 2012).
public struct HairBase: Sendable {
    /// Average head length and height above the ear canal, as shares of the head width. Men and women differ by less than 1%.
    private static let lengthShare: Float = 1.29, heightShare: Float = 0.853
    /// The ear canal lies about this far below the deepest place of the nose bridge.
    private static let earBelowBridge: Float = 0.028
    /// Hair of the person that the scan contains. Its real thickness is not known.
    private static let ownHair: Float = 0.003

    static let columns = 180, rows = 90

    let center: SIMD3<Float>
    let up: SIMD3<Float>
    let forward: SIMD3<Float>
    /// Distance from the center to the skin, and to the outermost measured place, such as an ear. One value for each direction.
    let skin: [Float]
    let outer: [Float]
    /// Where long hair lies: on the ears at the sides, and on the skin at the top.
    let drape: [Float]
    /// 1 where hair grows on the head, 0 on bare skin. One value for each direction.
    let growth: [Float]
    /// Heights and depths of the face that place a beard.
    let marks: Marks
    /// The scan without the hair of the person.
    public let bald: FaceMesh
    /// Which triangles of the scan are in `bald`, to cut its texture in the same way.
    public let kept: [Bool]
    /// Closes the head where the scan has hair or nothing.
    let scalp: FaceMesh
    /// The part of each point of `scalp` that has hair.
    let scalpGrowth: [Float]
    /// Color of the own hair, and of the skin at the forehead. Shares of 0 to 1, as on a screen.
    public let hairColor: SIMD3<Float>?
    public let skinColor: SIMD3<Float>
    /// Estimated thickness of the own hair on the top, in metres.
    public let ownThickness: Float

    struct Marks: Sendable {
        /// Heights above the center.
        let bridge, noseBase, upperLip, lowerLip, chinFold, chin, chinBottom: Float
        /// Depths before the center.
        let bridgeDepth, chinBottomDepth: Float
        let halfMouth: Float
        /// From the nose bridge straight back to the front of the ears.
        let ear: Float
        let hairline: Float
    }

    /// Nil when nose, chin or the sides of the head were not found.
    public init?(head: FaceMesh, report: FaceReport, fit: GlassesFit) {
        let o = report.outline
        forward = SIMD3(0, o.forward.x, o.forward.y)
        up = SIMD3(0, o.forward.y, -o.forward.x)
        let f = forward, u = up, bridge = SIMD3(0, o.noseBridge.x, o.noseBridge.y)

        // The widest part of the head lies above the ears. Loose hair can stand out, so the outermost points do not count.
        var sides: [[Float]] = [[], []]
        for p in head.positions {
            let q = p - bridge, h = simd_dot(q, u), d = -simd_dot(q, f)
            if h > 0.015, h < 0.055, d > 0.07, d < 0.13, abs(q.x) > 0.04 { sides[q.x > 0 ? 0 : 1].append(abs(q.x)) }
        }
        guard sides.allSatisfy({ $0.count > 200 }) else { return nil }
        let half = sides.map { $0.sorted()[Int(Float($0.count) * 0.9)] - Self.ownHair }
        let width = min(max(half[0] + half[1], fit.templeWidth), fit.templeWidth * 1.25)
        let axes = SIMD3<Float>(width / 2, 0, Self.lengthShare * width / 2)
        let lift: Float = 0.022, height = Self.heightShare * width - Self.earBelowBridge - lift
        let c = bridge + u * lift - f * (axes.z - 0.006) + SIMD3((half[0] - half[1]) / 2, 0, 0)
        center = c
        func local(_ p: SIMD3<Float>) -> SIMD3<Float> { let q = p - c; return SIMD3(q.x, simd_dot(q, u), simd_dot(q, f)) }
        /// An egg shape above, and a neck below.
        func model(_ d: SIMD3<Float>) -> Float { d.y > 0 ? 1 / simd_length(d / SIMD3(axes.x, height, axes.z)) : min(1 / simd_length(SIMD2(d.x, d.z) / SIMD2(axes.x, axes.z)), 0.17) }

        let places = head.positions.map(local)
        func mark(_ p: SIMD2<Float>) -> SIMD3<Float> { local(SIMD3(0, p.x, p.y)) }
        let m = Marks(bridge: mark(o.noseBridge).y, noseBase: mark(o.noseBase).y, upperLip: mark(o.upperLip).y, lowerLip: mark(o.lowerLip).y,
                      chinFold: mark(o.chinFold).y, chin: mark(o.chin).y, chinBottom: mark(o.chinBottom).y,
                      bridgeDepth: mark(o.noseBridge).z, chinBottomDepth: mark(o.chinBottom).z,
                      halfMouth: (report.values[.mouthWidth] ?? 0.050) / 2, ear: fit.ear ?? 0.095,
                      hairline: mark(o.brow).y + 0.052)
        marks = m

        // Mean and outermost distance, and lightness, for each direction.
        let n = Self.columns * Self.rows
        var sum = [Float](repeating: 0, count: n), count = sum, far = sum, light = sum, warm = sum
        var tones = [SIMD3<Float>](repeating: .zero, count: n)
        for (i, q) in places.enumerated() {
            let r = simd_length(q)
            guard r > 0.03 else { continue }
            let cell = Self.cell(q / r)
            far[cell] = max(far[cell], r)
            sum[cell] += r
            light[cell] += simd_dot(head.colors[i], SIMD3(repeating: 1 / 3))
            warm[cell] += Self.warmth(head.colors[i])
            tones[cell] += head.colors[i]
            count[cell] += 1
        }
        let isSeen = count.map { $0 > 0 }
        let mean = zip(sum, count).map { $1 > 0 ? $0 / $1 : 0 }

        // Forehead skin gives the normal lightness. Hair is recognized only when it differs clearly from it.
        var foreheadColors: [SIMD3<Float>] = [], hairColors: [SIMD3<Float>] = []
        for (i, q) in places.enumerated() {
            if abs(q.x) < 0.025, q.y > m.bridge + 0.030, q.y < m.bridge + 0.050, q.z > 0 { foreheadColors.append(head.colors[i]) }
            if Self.usual(q, m) > 0.03, q.z > -0.09 { hairColors.append(head.colors[i]) }
        }
        func median(_ v: [SIMD3<Float>]) -> SIMD3<Float>? { v.count > 50 ? SIMD3(v.map(\.x).median, v.map(\.y).median, v.map(\.z).median) : nil }
        let skinTone = median(foreheadColors) ?? SIMD3(0.75, 0.6, 0.5), hairTone = median(hairColors)
        skinColor = skinTone
        let bright = simd_reduce_add(skinTone) / 3, dark = hairTone.map { simd_reduce_add($0) / 3 } ?? bright
        let isClear = dark < bright * 0.72
        // Light on short hair makes it as light as skin, but it stays gray.
        let skinWarmth = Self.warmth(skinTone), hairWarmth = hairTone.map(Self.warmth) ?? skinWarmth, isGray = skinWarmth - hairWarmth > 0.15
        hairColor = isClear ? hairTone : nil

        var grows = [Float](repeating: 0, count: n)
        for i in 0..<n {
            let d = Self.direction(i), q = d * (isSeen[i] ? mean[i] : model(d)), usual = Self.usual(q, m)
            var value = simd_smoothstep(-0.004, 0.004, usual)
            let back = m.bridgeDepth - q.z, isEar = back > m.ear - 0.006 && back < m.ear + 0.022 && q.y < m.bridge - 0.012
            if isClear, isSeen[i], usual > (isEar ? -0.006 : back > m.ear + 0.045 ? -0.010 : back > 0.055 ? -0.040 : abs(q.x) < 0.040 ? -0.030 : -0.015), usual < 0.030 {
                let tone = light[i] / count[i], color = warm[i] / count[i]
                value = 1 - simd_smoothstep(dark + (bright - dark) * 0.35, dark + (bright - dark) * 0.75, tone)
                if isGray { value = max(value, 1 - simd_smoothstep(hairWarmth + (skinWarmth - hairWarmth) * 0.35, hairWarmth + (skinWarmth - hairWarmth) * 0.65, color)) }
            }
            grows[i] = value
        }
        // A dark spot on the skin is not hair. Hair is connected to the top of the head.
        var isJoined = [Bool](repeating: false, count: n), open = (0..<Self.columns).filter { grows[$0] > 0.3 }
        for i in open { isJoined[i] = true }
        while let i = open.popLast() {
            for j in Self.around[i] where !isJoined[j] && grows[j] > 0.3 {
                isJoined[j] = true
                open.append(j)
            }
        }
        for i in 0..<n where !isJoined[i] { grows[i] = 0 }
        // The back of the head is only partly seen, so its edge needs more smoothing.
        let near = Self.blurred(grows, passes: 2), wide = Self.blurred(grows, passes: 14)
        let grown = (0..<n).map { simd_mix(near[$0], wide[$0], simd_smoothstep(0.35, 0.75, -Self.direction($0).z)) }
        growth = grown

        // The scan decides the shape where it saw something. Its error becomes smaller with distance, so the head closes smoothly.
        let share = (0..<n).map { i -> Float in
            guard isSeen[i] else { return 1 }
            let d = Self.direction(i)
            return mean[i] / model(d)
        }
        // The curve of the forehead, continued under the hair, shows how thick the own hair is on the top.
        let steps = (0..<Self.columns).compactMap { column -> Float? in
            let d = Self.direction(Float(column) + 0.5, Float(Self.rows) / 2)
            guard d.z > 0.7 else { return nil }
            func at(_ row: Int) -> Int { row * Self.columns + column }
            guard let hair = (1..<Self.rows / 2).last(where: { isSeen[at($0)] && grown[at($0)] > 0.9 }),
                  let bare = (hair..<Self.rows / 2).first(where: { isSeen[at($0)] && grown[at($0)] < 0.1 }), bare - hair < 10,
                  bare + 6 < Self.rows, isSeen[at(bare + 6)] else { return nil }
            let slope = (share[at(bare)] - share[at(bare + 6)]) / 6
            return (share[at(hair)] - share[at(bare)] - slope * Float(bare - hair)) * model(Self.direction(at(hair)))
        }
        let step = steps.count > 8 ? steps.median : 0
        let thick = min(max(step, Self.ownHair), 0.040)
        ownThickness = thick
        let skinShare = (0..<n).map { i -> Float in
            let d = Self.direction(i), r = share[i] * model(d), top = simd_smoothstep(m.hairline - 0.030, m.hairline, d.y * r)
            return share[i] - simd_mix(Self.ownHair, thick, top) * simd_smoothstep(0.05, 0.5, grown[i]) / model(d)
        }
        let isGood = (0..<n).map { isSeen[$0] && Self.direction($0).y > -0.75 && share[$0] > 0.5 && share[$0] < 1.35 }
        let smooth = Self.blurred(Self.filled(skinShare, isGood, fallback: 1, passes: 220), passes: 12, where: grown)
        let shape = (0..<n).map { smooth[$0] * model(Self.direction($0)) }
        skin = shape
        let widestPlaces = Self.widest(zip(shape, far).enumerated().map { max($1.0, isGood[$0] ? min($1.1, $1.0 * 1.3) : 0) })
        outer = widestPlaces

        drape = (0..<n).map { i in
            let y = Self.direction(i).y * shape[i]
            return simd_mix(widestPlaces[i], shape[i], simd_smoothstep(m.bridge + 0.005, m.hairline - 0.020, y))
        }

        // The hair of the person leaves the scan, and the closed head shape takes its place.
        let hair = places.map { q in Self.sample(grown, simd_normalize(q)) > 0.8 }
        var keep = [Bool](), triangles: [UInt32] = []
        for t in stride(from: 0, to: head.triangles.count, by: 3) {
            let ids = head.triangles[t..<t + 3], stays = !ids.contains { hair[Int($0)] }
            keep.append(stays)
            if stays { triangles += ids }
        }
        kept = keep
        bald = FaceMesh(positions: head.positions, colors: head.colors, triangles: triangles)
        // The skin of the closed head continues the color of the seen skin around it.
        // Ears are redder than the head, and the edge of the hair is darker.
        let redness = (skinTone.x - skinTone.y) / max(skinTone.x, 0.02)
        let isBare = (0..<n).map { i -> Bool in
            guard isSeen[i], grown[i] < 0.30, Self.direction(i).y > -0.97 else { return false }
            let tone = tones[i] / count[i], back = m.bridgeDepth - Self.direction(i).z * mean[i]
            let isEar = back > m.ear - 0.012 && back < m.ear + 0.035 && Self.direction(i).y * mean[i] > m.noseBase - 0.010
            return simd_reduce_add(tone) / 3 > bright * (grown[i] < 0.04 ? 0.88 : 0.97) && !isEar && (tone.x - tone.y) / max(tone.x, 0.02) < redness + 0.07
        }
        let parts = (0..<3).map { part in Self.blurred(Self.filled((0..<n).map { count[$0] > 0 ? tones[$0][part] / count[$0] : 0 }, isBare, fallback: skinTone[part], passes: 120), passes: 3) }
        (scalp, scalpGrowth) = Self.closedHead(shape, grown, (0..<n).map { SIMD3(parts[0][$0], parts[1][$0], parts[2][$0]) }, center: c, up: u, forward: f, below: isSeen)
    }

    /// Skin is more red than blue. Black and gray hair have almost no color.
    private static func warmth(_ c: SIMD3<Float>) -> Float { c.x > 0.02 ? (c.x - c.z) / c.x : 0 }

    /// How far a place lies inside the usual hair area, in metres. Used where the color does not show the hairline.
    private static func usual(_ q: SIMD3<Float>, _ m: Marks) -> Float {
        let x = abs(q.x), back = m.bridgeDepth - q.z
        // Over the forehead, down in front of the ear, around it, and to the neck.
        let front = m.hairline - max(0, x - 0.030) * 0.25
        let temple = m.bridge + 0.012 + max(0, 0.072 - back) * 2.2
        let side = min(front, max(temple, m.bridge - 0.004))
        let around = m.bridge - 0.008 + 0.018 * exp(-pow((back - m.ear - 0.014) / 0.018, 2))
        let neck = m.noseBase - 0.028
        let start = back < m.ear ? simd_mix(front, side, simd_smoothstep(0.035, 0.060, back)) : simd_mix(around, neck, simd_smoothstep(m.ear + 0.022, m.ear + 0.050, back))
        return q.y - start
    }

    // MARK: Directions

    /// Column 0 looks back, and columns go over the right side of the person, the face and the left side. Row 0 is the top.
    static func direction(_ cell: Int) -> SIMD3<Float> { direction(Float(cell % columns) + 0.5, Float(cell / columns) + 0.5) }

    static func direction(_ column: Float, _ row: Float) -> SIMD3<Float> {
        let a = column / Float(columns) * 2 * .pi - .pi, b = row / Float(rows) * .pi
        return SIMD3(sin(b) * sin(a), cos(b), sin(b) * cos(a))
    }

    private static func coordinates(_ d: SIMD3<Float>) -> SIMD2<Float> {
        SIMD2((atan2(d.x, d.z) + .pi) / (2 * .pi) * Float(columns), acos(min(max(d.y, -1), 1)) / .pi * Float(rows))
    }

    static func cell(_ d: SIMD3<Float>) -> Int {
        let c = coordinates(d)
        return min(Int(c.y), rows - 1) * columns + Int(c.x) % columns
    }

    /// A value between the cells.
    static func sample(_ values: [Float], _ d: SIMD3<Float>) -> Float {
        let c = coordinates(d) - 0.5, x = c.x.rounded(.down), y = c.y.rounded(.down), fx = c.x - x, fy = c.y - y
        let x0 = (Int(x) + columns) % columns, x1 = (x0 + 1) % columns, y0 = min(max(Int(y), 0), rows - 1), y1 = min(max(Int(y) + 1, 0), rows - 1)
        return values.withUnsafeBufferPointer { v in
            simd_mix(simd_mix(v[y0 * columns + x0], v[y0 * columns + x1], fx), simd_mix(v[y1 * columns + x0], v[y1 * columns + x1], fx), fy)
        }
    }

    private static func neighbors(_ i: Int) -> [Int] {
        let x = i % columns, y = i / columns
        // Over a pole, the next place is on the other side.
        let above = y > 0 ? i - columns : (x + columns / 2) % columns, below = y < rows - 1 ? i + columns : y * columns + (x + columns / 2) % columns
        return [y * columns + (x + 1) % columns, y * columns + (x + columns - 1) % columns, above, below]
    }

    private static let around: [[Int]] = (0..<columns * rows).map(neighbors)

    /// Continues known values smoothly into unknown places, and slowly returns to the fallback.
    private static func filled(_ values: [Float], _ isKnown: [Bool], fallback: Float, passes: Int) -> [Float] {
        var v = zip(values, isKnown).map { $1 ? $0 : fallback }, next = v
        // Nearest known values first, so that few passes are enough.
        var known = isKnown
        for _ in 0..<rows {
            var newKnown = known, isDone = true
            for i in v.indices where !known[i] {
                let near = around[i].filter { known[$0] }
                guard !near.isEmpty else { continue }
                next[i] = fallback + (near.reduce(Float(0)) { $0 + v[$1] } / Float(near.count) - fallback) * 0.97
                newKnown[i] = true
                isDone = false
            }
            v = next
            known = newKnown
            if isDone { break }
        }
        for _ in 0..<passes {
            for i in v.indices where !isKnown[i] { next[i] = around[i].reduce(Float(0)) { $0 + v[$1] } / 4 }
            v = next
        }
        return v
    }

    private static func blurred(_ values: [Float], passes: Int, where weight: [Float]? = nil) -> [Float] {
        var v = values
        for _ in 0..<passes {
            let old = v
            for i in v.indices {
                let mean = (old[i] * 2 + around[i].reduce(Float(0)) { $0 + old[$1] }) / 6
                v[i] = simd_mix(old[i], mean, weight?[i] ?? 1)
            }
        }
        return v
    }

    private static func widest(_ values: [Float]) -> [Float] {
        blurred(values.indices.map { i in around[i].reduce(values[i]) { max($0, values[$1]) } }, passes: 1)
    }

    // MARK: Places

    /// The closed head under a hair color. On a shaved head, the roots only leave a shadow in the skin.
    public func scalp(hair: SIMD3<Float>, isShaved: Bool) -> FaceMesh {
        // Between the hairs, skin with short dark roots is visible.
        let normals = scalp.normals, colors = scalp.colors.indices.map { i -> SIMD3<Float> in
            let grows = scalpGrowth[i], n = normals[i]
            // The photo has the light of the room in it. The closed part needs its own, or it looks flat.
            let light = simd_dot(n, simd_normalize(up * 0.55 + forward * 0.55 + SIMD3(0.35, 0, 0)))
            let skin = scalp.colors[i] * simd_mix(1, 0.93 + 0.13 * light, simd_smoothstep(0.1, 0.7, grows))
            if isShaved { return simd_mix(skin, hair, .init(repeating: 0.16 * simd_smoothstep(0.05, 0.75, grows))) }
            let gray = SIMD3<Float>(repeating: simd_reduce_add(skin) / 3)
            return simd_mix(skin, hair * 0.50 + simd_mix(skin, gray, .init(repeating: 0.45)) * 0.34, .init(repeating: simd_smoothstep(0.30, 0.80, grows)))
        }
        return FaceMesh(positions: scalp.positions, colors: colors, triangles: scalp.triangles)
    }

    func local(_ p: SIMD3<Float>) -> SIMD3<Float> { let q = p - center; return SIMD3(q.x, simd_dot(q, up), simd_dot(q, forward)) }
    /// For each point of the scan, the part of its photo that stays, from 0 to 1. The photo ends softly at the hairline.
    /// The own hair in the photo makes a natural hairline for new hair of the same color.
    public func photo(of mesh: FaceMesh, keepsHairline: Bool) -> [Float] {
        let (from, to): (Float, Float) = keepsHairline ? (0.35, 0.78) : (0.03, 0.25)
        return mesh.positions.map { 1 - simd_smoothstep(from, to, Self.sample(growth, simd_normalize(local($0)))) }
    }

    /// The light on places near hair.
    public func light(under strands: [HairStrands]) -> HairLight { HairLight(strands, up: up, forward: forward) }

    /// The lowest point of the chin.
    public var chin: SIMD3<Float> { world(SIMD3(-center.x, marks.chinBottom, marks.chinBottomDepth + 0.02)) }

    func world(_ q: SIMD3<Float>) -> SIMD3<Float> { center + turned(q) }
    func turned(_ d: SIMD3<Float>) -> SIMD3<Float> { SIMD3(d.x, 0, 0) + up * d.y + forward * d.z }

    /// The head shape under the hair. It ends a little outside the hair area, just under the skin of the scan.
    private static func closedHead(_ shape: [Float], _ growth: [Float], _ skin: [SIMD3<Float>], center: SIMD3<Float>, up: SIMD3<Float>, forward: SIMD3<Float>, below isSeen: [Bool]) -> (FaceMesh, [Float]) {
        var positions: [SIMD3<Float>] = [], colors: [SIMD3<Float>] = [], hairy: [Float] = [], triangles: [UInt32] = []
        for y in 0...rows {
            for x in 0..<columns {
                let d = direction(Float(x), Float(y)), grows = sample(growth, d)
                let q = d * (sample(shape, d) - 0.0040 * (1 - simd_smoothstep(0, 0.2, grows)))
                positions.append(center + SIMD3(q.x, 0, 0) + up * q.y + forward * q.z)
                colors.append(skin[Self.cell(d)])
                hairy.append(grows)
            }
        }
        for y in 0..<rows {
            for x in 0..<columns {
                let cells = [y * columns + x] + around[y * columns + x]
                // The neck is open at the bottom, and its unseen back is closed.
                let isHidden = !isSeen[y * columns + x] && direction(y * columns + x).y > -0.80 && direction(y * columns + x).z < 0.1
                guard isHidden || cells.contains(where: { growth[$0] > 0.02 }) else { continue }
                let a = UInt32(y * columns + x), b = UInt32(y * columns + (x + 1) % columns), c = a + UInt32(columns), d = b + UInt32(columns)
                if y > 0 { triangles += [a, c, b] }
                if y < rows - 1 { triangles += [b, c, d] }
            }
        }
        return (FaceMesh(positions: positions, colors: colors, triangles: triangles), hairy)
    }
}

extension HairBase {
    /// For the diagnostic start of the app.
    public var summary: String {
        let left = growth.indices.filter { growth[$0] > 0.5 && Self.direction($0).x > 0 }.count, all = growth.filter { $0 > 0.5 }.count
        let top = scalp.positions.map { local($0).y }.max() ?? 0
        return "own hair \(Int((ownThickness * 1000).rounded())) mm, color \(hairColor.map { "\($0)" } ?? "unknown"), hair cells \(all) with \(left) left, top \(Int(((top - marks.bridge) * 1000).rounded())) mm above the nose bridge, scan kept \(kept.filter { $0 }.count * 100 / max(kept.count, 1))%"
    }
}

extension TextureLayout {
    /// The layout for a mesh that lost some of its triangles.
    public func keeping(_ kept: [Bool]) -> TextureLayout {
        TextureLayout(size: size, coordinates: kept.indices.filter { kept[$0] }.flatMap { coordinates[$0 * 3..<$0 * 3 + 3] })
    }
}
