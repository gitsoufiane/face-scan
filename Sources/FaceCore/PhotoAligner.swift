import Foundation
import simd

/// Moves each photo until its skin marks lie on the same place of the 3D model as in the other photos.
/// Tracking alone leaves errors of a millimetre or more, which would blur the texture.
struct PhotoAligner {
    /// Blur in millimetres of skin, from coarse to fine.
    private static let levels: [Float] = [4, 2, 1, 0.6]
    private let factor: Int

    private let mesh: FaceMesh

    init(mesh: FaceMesh, photos: [FacePhoto]) {
        self.mesh = mesh
        // About half a millimetre per pixel is enough to place marks to a tenth of a millimetre.
        factor = max(1, Int((0.45 / (photos.first?.millimetresPerPixel ?? 0.11)).rounded()))
    }

    /// The first photo is the reference and does not move.
    func align(_ input: [FacePhoto]) -> [FacePhoto] {
        guard input.count > 1 else { return input }
        var photos = input
        let images = photos.map(detailImages)
        for round in 0..<3 {
            for i in photos.indices.dropFirst() {
                let others = round == 0 ? Array(0..<i) : photos.indices.filter { $0 != i }
                let reference = reference(from: others, photos, images)
                photos[i].cameraToFace = alignOne(photos[i], images[i], to: reference)
            }
        }
        return photos
    }

    /// Dividing by a wide blur removes shading, so only skin marks and edges remain.
    /// The mask keeps the background out; otherwise the edge of the face would look like a mark.
    private func detailImages(_ photo: FacePhoto) -> [FloatImage] {
        let mask = photo.faceMask(mesh, factor: factor)
        var gray = photo.reduced(by: factor) { simd_dot($0, SIMD3(0.299, 0.587, 0.114)) + 4 }
        for i in gray.data.indices { gray.data[i] *= mask.data[i] }
        let pixel = photo.millimetresPerPixel * Float(factor)
        return Self.levels.map { sigma in
            var fine = gray.blurred(sigma: sigma / pixel)
            let fineMask = mask.blurred(sigma: sigma / pixel)
            let wide = gray.blurred(sigma: sigma * 4 / pixel), wideMask = mask.blurred(sigma: sigma * 4 / pixel)
            for i in fine.data.indices {
                fine.data[i] = fineMask.data[i] > 0.3 && wideMask.data[i] > 0.05
                    ? (fine.data[i] / fineMask.data[i]) / (wide.data[i] / wideMask.data[i]) - 1 : 0
            }
            return fine
        }
    }

    private struct Reference {
        var values: [[Float]]
        var weights: [Float]
    }

    private func reference(from others: [Int], _ photos: [FacePhoto], _ images: [[FloatImage]]) -> Reference {
        let n = mesh.positions.count
        var result = Reference(values: Array(repeating: [Float](repeating: 0, count: n), count: Self.levels.count),
                               weights: [Float](repeating: 0, count: n))
        for o in others {
            let seen = photos[o].visibility(of: mesh)
            let faceToCamera = photos[o].cameraToFace.inverse
            for v in 0..<n where seen[v] > 0.3 {
                guard let uv = photos[o].projectCamera(faceToCamera.transform(mesh.positions[v])) else { continue }
                let place = FacePhoto.reducedPlace(uv, factor)
                let samples = images[o].map { $0.sample(place) }
                guard !samples.contains(where: { $0 == nil }) else { continue }
                let w = seen[v] * seen[v]
                for l in samples.indices { result.values[l][v] += samples[l]! * w }
                result.weights[v] += w
            }
        }
        for v in 0..<n where result.weights[v] > 0 {
            for l in result.values.indices { result.values[l][v] /= result.weights[v] }
        }
        return result
    }

    private func alignOne(_ photo: FacePhoto, _ images: [FloatImage], to reference: Reference) -> simd_float4x4 {
        let seen = photo.visibility(of: mesh)
        let shared = mesh.positions.indices.filter { seen[$0] > 0.35 && reference.weights[$0] > 0 }
        guard shared.count > 2000 else { return photo.cameraToFace }
        var pose = photo.cameraToFace
        for (level, image) in images.enumerated() {
            let before = pose
            var firstCost: Float = 0, lastCost: Float = 0
            for step in 0..<12 {
                let faceToCamera = pose.inverse
                var solver = RigidSolver()
                var cost: Float = 0, total: Float = 0
                for v in shared {
                    let p = mesh.positions[v]
                    let c = faceToCamera.transform(p)
                    guard let uv = photo.projectCamera(c) else { continue }
                    let place = FacePhoto.reducedPlace(uv, factor)
                    guard let value = image.sample(place),
                          let right = image.sample(place + SIMD2(1, 0)), let left = image.sample(place - SIMD2(1, 0)),
                          let down = image.sample(place + SIMD2(0, 1)), let up = image.sample(place - SIMD2(0, 1)) else { continue }
                    let gx = (right - left) / 2 * photo.focal.x / Float(factor)
                    let gy = (down - up) / 2 * photo.focal.y / Float(factor)
                    // Derivative of the projection u = cx - fx x/z, v = cy + fy y/z.
                    let inCamera = SIMD3(-gx / c.z, gy / c.z, (gx * c.x - gy * c.y) / (c.z * c.z))
                    let gradient = pose.rotate(inCamera)
                    let r = value - reference.values[level][v]
                    let w = huberWeight(r, 0.03) * seen[v]
                    solver.add(point: p, normal: gradient, residual: r, weight: w)
                    cost += w * r * r
                    total += w
                }
                guard total > 0 else { break }
                holdNear(photo.cameraToFace, pose, weight: total, &solver)
                lastCost = cost / total
                if step == 0 { firstCost = lastCost }
                guard let update = solver.solve() else { break }
                // The solver moves the face points; the camera makes the opposite move.
                pose = update.inverse * pose
                if simd_length(update.columns.3 - SIMD4(0, 0, 0, 1)) < 0.000005 { break }
            }
            if lastCost > firstCost { pose = before }
        }
        let start = photo.cameraToFace
        let change = pose * start.inverse
        let middle = SIMD3<Float>(0, 0, 0.04)
        let moved = simd_distance(change.transform(middle), middle)
        let turned = simd_quatf(change).angle
        return moved < 0.008 && min(turned, 2 * .pi - turned) < 0.09 ? pose : start
    }

    /// The depth sensor already gives a good position. A movement of 3 mm needs clear evidence in the image.
    private func holdNear(_ start: simd_float4x4, _ pose: simd_float4x4, weight: Float, _ solver: inout RigidSolver) {
        let change = start * pose.inverse
        for axis in 0..<3 {
            for side: Float in [-0.06, 0.06] {
                var corner = SIMD3<Float>.zero
                corner[axis] = side
                let moved = change.transform(corner) - corner
                for k in 0..<3 {
                    var direction = SIMD3<Float>.zero
                    direction[k] = 1
                    solver.add(point: corner + moved, normal: direction, residual: moved[k], weight: weight * 2)
                }
            }
        }
    }
}
