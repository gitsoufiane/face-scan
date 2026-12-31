import Foundation
import simd

public struct FaceTexture: Sendable {
    public let layout: TextureLayout
    /// RGB bytes, `size` x `size`.
    public let color: [UInt8]
    /// RGB bytes: redness, dark spots, fine lines. Values below half of `lowestSkinValue` mean no data.
    public let skin: [UInt8]
    /// The distance to zero survives image compression.
    public static let lowestSkinValue: Float = 16
    /// Share of the surface that at least one photo shows.
    public let photoCoverage: Float
}

public struct TextureBuilder: Sendable {
    public var size = 4096

    public init() {}

    /// Aligns the photos to the mesh and merges them. The most frontal photo must come first.
    /// Photos that an earlier call has already aligned stay where they are. This is used for the head with its hair.
    public func build(mesh: FaceMesh, photos: [FacePhoto], mask: SkinMask? = nil, areAligned: Bool = false) -> (texture: FaceTexture, photos: [FacePhoto])? {
        guard !photos.isEmpty, !mesh.triangles.isEmpty else { return nil }
        let aligned = areAligned ? photos : PhotoAligner(mesh: mesh, photos: photos).align(photos)
        var weights = singleSourceForEyes(aligned.map { smoothWeights($0.visibility(of: mesh, awayFromOutlines: areAligned), mesh) }, mesh)
        let lows = aligned.map(LowBand.init)
        let gains = colorGains(mesh, aligned, lows, weights, isDamped: areAligned)
        let fallbackGain = vertexColorGain(mesh, aligned, lows, weights)
        if areAligned { weights = withoutBackground(weights, mesh, aligned, lows, gains, fallbackGain) }
        let maps = aligned.enumerated().map { SkinMaps(photo: $1, mesh: mesh, weights: weights[$0]) }
        let bare = mask?.skin(of: mesh) ?? [Float](repeating: 1, count: mesh.positions.count)

        let count = mesh.triangles.count / 3
        let layout = TextureLayout(mesh: mesh, size: size)
        let owners = layout.owners(), size = size
        let usable = (0..<count).map { t in
            aligned.indices.filter { k in (0..<3).reduce(Float(0)) { $0 + weights[k][Int(mesh.triangles[t * 3 + $1])] } > 0.02 }
        }
        var color = [UInt8](repeating: 0, count: size * size * 3)
        var skin = [UInt8](repeating: 0, count: size * size * 3)
        let inverses = aligned.map(\.cameraToFace.inverse)
        color.withUnsafeMutableBufferPointer { color in
            skin.withUnsafeMutableBufferPointer { skin in
                nonisolated(unsafe) let color = color, skin = skin
                DispatchQueue.concurrentPerform(iterations: size) { y in
                    for x in 0..<size where owners[y * size + x] >= 0 {
                        let t = Int(owners[y * size + x])
                        let ia = Int(mesh.triangles[t * 3]), ib = Int(mesh.triangles[t * 3 + 1]), ic = Int(mesh.triangles[t * 3 + 2])
                        let corner = layout.corners(t)
                        let e1 = corner.1 - corner.0, e2 = corner.2 - corner.0, d = SIMD2(Float(x), Float(y)) - corner.0
                        let area = e1.x * e2.y - e1.y * e2.x
                        let u = (d.x * e2.y - d.y * e2.x) / area, v = (e1.x * d.y - e1.y * d.x) / area
                        let p = mesh.positions[ia] * (1 - u - v) + mesh.positions[ib] * u + mesh.positions[ic] * v
                        var low = SIMD3<Float>.zero, lowTotal: Float = 0
                        var high = SIMD3<Float>.zero, skinSum = SIMD3<Float>.zero, highTotal: Float = 0
                        for k in usable[t] {
                            let w = max(0, weights[k][ia] * (1 - u - v) + weights[k][ib] * u + weights[k][ic] * v)
                            guard w > 0.001, let uv = aligned[k].projectCamera(inverses[k].transform(p)),
                                  let full = aligned[k].color(uv), let soft = lows[k].color(uv) else { continue }
                            low += soft * gains[k] * w
                            lowTotal += w
                            // A high power lets one photo supply the fine detail alone. The front photo is preferred,
                            // so that the middle of the face comes from one moment.
                            let sharp = pow(k == 0 ? w * 1.25 : w, 20) + 1e-30
                            high += (full - soft) * gains[k] * sharp
                            skinSum += maps[k].sample(uv) * sharp
                            highTotal += sharp
                        }
                        let i = (y * size + x) * 3
                        var rgb = (mesh.colors[ia] * (1 - u - v) + mesh.colors[ib] * u + mesh.colors[ic] * v) * 255 * fallbackGain
                        if lowTotal > 0 {
                            // Where the photos of a head hardly see a place, they can show the room behind it. The depth images know its color.
                            let trust = areAligned ? simd_smoothstep(0.02, 0.15, lowTotal) : 1
                            rgb = simd_mix(rgb, low / lowTotal + high / highTotal, SIMD3(repeating: trust))
                            // Hair is not a spot or a line, so there the maps return to the value of normal skin.
                            let share = bare[ia] * (1 - u - v) + bare[ib] * u + bare[ic] * v
                            let normal = SIMD3<Float>(128, FaceTexture.lowestSkinValue, FaceTexture.lowestSkinValue)
                            let s = simd_clamp(normal + (skinSum / highTotal - normal) * share, SIMD3(repeating: FaceTexture.lowestSkinValue), SIMD3(repeating: 255))
                            for c in 0..<3 { skin[i + c] = UInt8(s[c]) }
                        }
                        rgb = simd_clamp(rgb, .zero, SIMD3(repeating: 255))
                        for c in 0..<3 { color[i + c] = UInt8(rgb[c]) }
                    }
                }
            }
        }
        let isFilled = owners.map { $0 >= 0 }
        color = fillingEmptyPixels(color, isFilled: isFilled, size: size)
        skin = fillingEmptyPixels(skin, isFilled: isFilled, size: size)
        let texture = FaceTexture(layout: layout, color: color, skin: skin,
                                  photoCoverage: Float(usable.count { !$0.isEmpty }) / Float(count))
        return (texture, aligned)
    }

    /// Fades each photo out before it reaches a hidden area, so that no hard border appears.
    private func smoothWeights(_ seen: [Float], _ mesh: FaceMesh) -> [Float] {
        faded(seen.map { max(0, $0 - 0.2) / 0.8 }, mesh)
    }

    /// At the outline of dark hair, a photo can show the bright room behind the head. There it is much brighter than the depth images say.
    private func withoutBackground(_ weights: [[Float]], _ mesh: FaceMesh, _ photos: [FacePhoto], _ lows: [LowBand], _ gains: [SIMD3<Float>], _ meshGain: SIMD3<Float>) -> [[Float]] {
        weights.indices.map { k in
            guard k > 0 else { return weights[k] }
            return faded(weights[k].indices.map { v in
                guard weights[k][v] > 0, let seen = photos[k].project(mesh.positions[v]).flatMap(lows[k].color) else { return weights[k][v] }
                let photo = simd_reduce_add(seen * gains[k]) / 3, known = simd_reduce_add(mesh.colors[v] * meshGain) * 85
                return photo > known * 2 + 15 ? 0 : weights[k][v]
            }, mesh)
        }
    }

    private func faded(_ base: [Float], _ mesh: FaceMesh) -> [Float] {
        var w = base
        for _ in 0..<8 {
            var sums = w, counts = [Float](repeating: 1, count: w.count)
            for t in stride(from: 0, to: mesh.triangles.count, by: 3) {
                for (a, b) in [(0, 1), (1, 2), (2, 0)] {
                    let i = Int(mesh.triangles[t + a]), j = Int(mesh.triangles[t + b])
                    sums[i] += w[j]
                    counts[i] += 1
                    sums[j] += w[i]
                    counts[j] += 1
                }
            }
            for i in w.indices { w[i] = min(base[i], sums[i] / counts[i]) }
        }
        return w
    }

    /// Eyes and lids move between photos. Mixing them gives a blurred eye, so the front photo supplies them alone.
    private func singleSourceForEyes(_ weights: [[Float]], _ mesh: FaceMesh) -> [[Float]] {
        guard weights.count > 1 else { return weights }
        // Face tracking puts the origin of every face at the same place, with the eyes 28 mm above it.
        let height: Float = 0.028
        var out = weights
        for (v, p) in mesh.positions.enumerated() where p.z > 0 {
            let place = SIMD2((abs(p.x) - 0.032) / 0.022, (p.y - height) / 0.015)
            // 1 in the eye, fading to 0 around it, and only where the front photo sees the skin.
            let eye = min(max((1.4 - simd_length(place)) / 0.4, 0), 1) * min(max((weights[0][v] - 0.05) / 0.2, 0), 1)
            for k in 1..<weights.count { out[k][v] *= 1 - eye }
        }
        return out
    }

    /// Brings all photos to the brightness and color of the first one.
    /// Matches the brightness of each photo to the photos before it. Around a head, the light really changes from side to side,
    /// and a full match would add up until the skin is white. `isDamped` therefore keeps each photo close to its own brightness.
    private func colorGains(_ mesh: FaceMesh, _ photos: [FacePhoto], _ lows: [LowBand], _ weights: [[Float]], isDamped: Bool) -> [SIMD3<Float>] {
        var gains = [SIMD3<Float>(repeating: 1)]
        for k in photos.indices.dropFirst() {
            var ratios: [SIMD3<Float>] = []
            for v in stride(from: 0, to: mesh.positions.count, by: 7) where weights[k][v] > 0.3 {
                guard let o = (0..<k).max(by: { weights[$0][v] < weights[$1][v] }), weights[o][v] > 0.3,
                      let a = photos[k].project(mesh.positions[v]).flatMap(lows[k].color),
                      let b = photos[o].project(mesh.positions[v]).flatMap(lows[o].color), a.min() > 5, b.min() > 5 else { continue }
                ratios.append(b * gains[o] / a)
            }
            let gain = Self.median(ratios) ?? SIMD3(repeating: 1)
            gains.append(isDamped ? SIMD3(sqrt(gain.x), sqrt(gain.y), sqrt(gain.z)) : gain)
        }
        return gains
    }

    private func vertexColorGain(_ mesh: FaceMesh, _ photos: [FacePhoto], _ lows: [LowBand], _ weights: [[Float]]) -> SIMD3<Float> {
        var ratios: [SIMD3<Float>] = []
        for v in stride(from: 0, to: mesh.positions.count, by: 11) where weights[0][v] > 0.4 {
            guard let a = photos[0].project(mesh.positions[v]).flatMap(lows[0].color), mesh.colors[v].min() > 0.02 else { continue }
            ratios.append(a / (mesh.colors[v] * 255))
        }
        return Self.median(ratios) ?? SIMD3(repeating: 1)
    }

    private static func median(_ values: [SIMD3<Float>]) -> SIMD3<Float>? {
        guard values.count > 50 else { return nil }
        func middle(_ c: Int) -> Float { values.map { $0[c] }.sorted()[values.count / 2] }
        return simd_clamp(SIMD3(middle(0), middle(1), middle(2)), SIMD3(repeating: 0.5), SIMD3(repeating: 2))
    }
}

/// The soft part of a photo: overall color without skin detail.
private struct LowBand {
    static let factor = 8
    let channels: [FloatImage]

    init(_ photo: FacePhoto) {
        // About 2.5 mm of skin.
        let sigma = 2.5 / photo.millimetresPerPixel / Float(Self.factor)
        channels = (0..<3).map { c in photo.reduced(by: Self.factor) { $0[c] }.blurred(sigma: sigma) }
    }

    func color(_ p: SIMD2<Float>) -> SIMD3<Float>? {
        let q = FacePhoto.reducedPlace(p, Self.factor)
        guard let r = channels[0].sample(q), let g = channels[1].sample(q), let b = channels[2].sample(q) else { return nil }
        return SIMD3(r, g, b)
    }
}

extension FacePhoto {
    func color(_ p: SIMD2<Float>) -> SIMD3<Float>? {
        guard p.x >= 0, p.y >= 0, p.x < Float(width - 1), p.y < Float(height - 1) else { return nil }
        let x = Int(p.x), y = Int(p.y), fx = p.x - Float(x), fy = p.y - Float(y)
        return pixels.withUnsafeBufferPointer { d in
            func at(_ x: Int, _ y: Int) -> SIMD3<Float> {
                let i = (y * width + x) * 3
                return SIMD3(Float(d[i]), Float(d[i + 1]), Float(d[i + 2]))
            }
            return (at(x, y) * (1 - fx) + at(x + 1, y) * fx) * (1 - fy) + (at(x, y + 1) * (1 - fx) + at(x + 1, y + 1) * fx) * fy
        }
    }
}
