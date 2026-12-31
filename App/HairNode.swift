import FaceCore
import SceneKit

/// Hair, a beard and the closed head, ready to show. A new one gets a new id, so the view knows when to draw again.
struct HairLook: @unchecked Sendable {
    let id = UUID()
    /// Built once and never changed after that.
    let node: SCNNode
    /// For each point of the scan: the light that reaches it, and the part of the photo that stays.
    let skin: [SIMD2<Float>]
    let chin: SIMD3<Float>
}

/// What to draw: a style, a beard and their color.
struct HairChoice: Equatable, Sendable {
    let style: HairStyle, length: Float, beard: BeardStyle, beardLength: Float
}

/// Draws hairs as thin bands that always turn toward the viewer.
enum HairNode {
    static func look(_ base: HairBase, on head: FaceMesh, _ choice: HairChoice, color: SIMD3<Float>, keepsHairline: Bool) -> HairLook {
        autoreleasepool {
            // SceneKit keeps everything that a background thread makes until its changes are committed. Without this,
            // each change of a style keeps up to 100 MB.
            SCNTransaction.begin()
            defer {
                SCNTransaction.commit()
                SCNTransaction.flush()
            }
            let strands = [base.hair(choice.style, length: choice.length, color: color), base.beard(choice.beard, length: choice.beardLength, color: color)]
            let light = base.light(under: strands), isOwn = choice.style == .own, root = SCNNode()
            if !isOwn { root.addChildNode(closed(base.scalp(hair: color, isShaved: choice.style == .shaved), light, chin: base.chin)) }
            for node in strands.compactMap({ make($0, light) }) { root.addChildNode(node) }
            let photo = isOwn ? [Float](repeating: 1, count: head.positions.count) : base.photo(of: head, keepsHairline: keepsHairline && choice.style != .shaved)
            return HairLook(node: root, skin: zip(light.at(head.positions), photo).map { SIMD2($0, $1) }, chin: base.chin)
        }
    }

    private static func source<T>(_ values: [T], _ semantic: SCNGeometrySource.Semantic, _ parts: Int) -> SCNGeometrySource {
        SCNGeometrySource(data: values.withUnsafeBytes { Data($0) }, semantic: semantic, vectorCount: values.count, usesFloatComponents: true,
                          componentsPerVector: parts, bytesPerComponent: 4, dataOffset: 0, dataStride: MemoryLayout<T>.stride)
    }

    // MARK: Skin

    /// The face comes after the dense hair, so that the end of the neck fades into hair behind it. The loose hair comes last.
    static let faceOrder = 4

    private static let passSkin = "#pragma varyings\nfloat2 skin;\n#pragma body\nout.skin = _geometry.texcoords[1];"

    /// Light on the skin, the soft end of the photo at the hairline, and the soft end of the neck.
    private static let skinLight = """
    #pragma varyings
    float2 skin;
    #pragma arguments
    float3 chin;
    float soft;
    #pragma transparent
    #pragma body
    float3 place = (scn_frame.inverseViewTransform * float4(_surface.position, 1.0)).xyz;
    float jaw = 0.30 * clamp(chin.z - place.z, 0.0, 0.09);
    float keep = in.skin.y * smoothstep(-0.018, -0.001, place.y - chin.y - jaw);
    if (keep < 0.01 || (in.skin.y > 0.995) == (soft > 0.5)) { discard_fragment(); }
    // Shadows on skin are a little warmer, because light also travels inside it.
    float3 light = pow(float3(clamp(in.skin.x, 0.02, 1.0)), float3(0.80, 0.95, 1.0));
    _output.color = float4(_output.color.rgb * light * keep, keep);
    """

    /// The face of the scan under drawn hair. `corners` tells the point of the scan for each corner, when each triangle has its own corners.
    static func dressed(_ plain: SCNGeometry, corners: [UInt32]?, _ look: HairLook) -> (solid: SCNGeometry, soft: SCNNode)? {
        let skin = corners.map { $0.map { look.skin[Int($0)] } } ?? look.skin
        guard skin.count == plain.sources.first?.vectorCount, let own = plain.firstMaterial else { return nil }
        // Without a photo, the second place still needs a first one.
        let first = plain.sources(for: .texcoord).isEmpty ? [source(skin, .texcoord, 2)] : []
        let sources = plain.sources + first + [source(skin, .texcoord, 2)]
        // The soft end of the photo must not hide the hairs that start there, so it is drawn apart and leaves no depth.
        func part(isSoft: Bool) -> SCNGeometry? {
            guard let material = own.copy() as? SCNMaterial else { return nil }
            let geometry = SCNGeometry(sources: sources, elements: plain.elements)
            light(material, chin: look.chin, isSoft: isSoft)
            geometry.materials = [material]
            return geometry
        }
        guard let solid = part(isSoft: false), let end = part(isSoft: true) else { return nil }
        let soft = SCNNode(geometry: end)
        soft.renderingOrder = faceOrder + 1
        return (solid, soft)
    }

    private static func light(_ material: SCNMaterial, chin: SIMD3<Float>, isSoft: Bool) {
        material.shaderModifiers = [.geometry: passSkin, .fragment: skinLight]
        material.setValue(SCNVector3(chin), forKey: "chin")
        material.setValue(NSNumber(value: isSoft ? 1 : 0), forKey: "soft")
        material.blendMode = .alpha
        material.writesToDepthBuffer = !isSoft
    }

    private static func closed(_ mesh: FaceMesh, _ light: HairLight, chin: SIMD3<Float>) -> SCNNode {
        let linear = mesh.colors.map { SIMD3(pow($0.x, 2.2), pow($0.y, 2.2), pow($0.z, 2.2)) }, skin = light.at(mesh.positions).map { SIMD2($0, 1) }
        let geometry = SCNGeometry(sources: [source(mesh.positions, .vertex, 3), source(mesh.normals, .normal, 3), source(linear, .color, 3), source(skin, .texcoord, 2), source(skin, .texcoord, 2)],
                                   elements: [SCNGeometryElement(indices: mesh.triangles, primitiveType: .triangles)])
        let material = SCNMaterial()
        material.isDoubleSided = true
        material.lightingModel = .constant
        material.diffuse.contents = CGColor(gray: 1, alpha: 1)
        HairNode.light(material, chin: chin, isSoft: false)
        geometry.materials = [material]
        let node = SCNNode(geometry: geometry), end = SCNNode(geometry: geometry.copy() as? SCNGeometry)
        node.renderingOrder = -1
        if let soft = material.copy() as? SCNMaterial {
            HairNode.light(soft, chin: chin, isSoft: true)
            end.geometry?.materials = [soft]
            end.renderingOrder = 1
            node.addChildNode(end)
        }
        return node
    }

    // MARK: Hairs

    /// The band gets its width here. A band is never thinner than a pixel, because thinner lines flicker. It becomes more transparent instead.
    ///
    /// The light is also calculated here, once for each point of a hair and not for each pixel. This keeps the picture smooth while it turns.
    /// It follows the measurements of Marschner and others (2003): a white line of light from the surface of a hair, and a second,
    /// colored one from light that went through it. Both lie at slightly different places, because the surface has tilted scales.
    private static let shine = """
    #pragma varyings
    float4 shown;
    #pragma arguments
    float core;
    #pragma body
    float open = _geometry.texcoords[1].x, odd = _geometry.texcoords[1].y - 0.5;
    {
        float3 eye = (scn_node.inverseModelViewTransform * float4(0.0, 0.0, 0.0, 1.0)).xyz;
        float3 toEye = eye - _geometry.position.xyz, t = _geometry.tangent.xyz, n = _geometry.normal;
        float far = length(toEye);
        float3 v = toEye / far, side = cross(t, v);
        float size = length(side), real = abs(_geometry.texcoords[0].x), least = far * (core > 0.5 ? 0.00030 : 0.00021);
        if (size > 0.0001) { _geometry.position.xyz += side / size * max(real, least) * sign(_geometry.texcoords[0].x); }

        float3 key = normalize((scn_node.inverseModelViewTransform * float4(0.54, 0.34, 0.77, 0.0)).xyz);
        float3 fill = normalize((scn_node.inverseModelViewTransform * float4(-0.75, 0.25, 0.45, 0.0)).xyz);
        float3 lights[3] = { key, float3(0.0, 0.97, 0.243), fill };
        float power[3] = { 1.0, 0.90, 0.45 };
        float wide[3] = { 0.0, 0.16, 0.10 };
        float3 tint = _geometry.color.rgb, through = 0.80 * pow(tint, float3(0.70)), sum = float3(0.0);
        float sv = dot(t, v), tv = asin(clamp(sv, -1.0, 1.0));
        float3 vp = v - t * sv;
        float vl = length(vp);
        for (int i = 0; i < 3; i++) {
            float3 l = lights[i];
            float sl = clamp(dot(t, l), -1.0, 1.0), middle = (asin(sl) + tv) * 0.5 + odd * 0.14;
            float3 lp = l - t * sl;
            float around = saturate(0.5 + 0.5 * dot(lp, vp) / max(length(lp) * vl, 0.0001));
            float b1 = 0.11 + wide[i], b2 = 0.20 + wide[i], d1 = (middle + 0.06) / b1, d2 = (middle - 0.10) / b2;
            float m1 = exp(-0.5 * d1 * d1) * 0.11 / b1 * sqrt(around), m2 = exp(-0.5 * d2 * d2) * 0.20 / b2 * around * around * around * around;
            // Hair under the chin still gets light that comes back from the clothes and the room.
            float facing = max(saturate(dot(n, l) * 0.65 + 0.35), 0.22);
            // Light that goes from hair to hair takes the color of the hair.
            float3 soft = tint * (0.24 + 0.56 * sqrt(1.0 - sl * sl));
            sum += power[i] * facing * (soft + (float3(0.24) * m1 + through * m2) * open);
        }
        // In light hair, more light arrives in the depth.
        float3 depth = 0.13 + 0.87 * pow(float3(clamp(open, 0.01, 1.0)), 1.05 - 0.60 * saturate(tint * 1.5));
        out.shown = float4(sum * depth, core > 0.5 ? 1.0 : min(real / least, 1.0));
    }
    """

    private static let show = """
    #pragma varyings
    float4 shown;
    #pragma body
    _output.color = float4(in.shown.rgb * in.shown.a, in.shown.a);
    """

    private static func make(_ strands: HairStrands, _ light: HairLight) -> SCNNode? {
        guard !strands.isEmpty else { return nil }
        let n = strands.pointsPerHair, count = strands.positions.count * 2, open = light.at(strands.positions)
        // Position 3, normal 3, tangent 4, color 3, half width with side, light, and a random number for each hair: 16 numbers for each corner.
        var data = [Float](repeating: 0, count: count * 16)
        data.withUnsafeMutableBufferPointer { buffer in
            nonisolated(unsafe) let out = buffer
            DispatchQueue.concurrentPerform(iterations: strands.count) { h in
                let odd = Float((h &* 7919) % 1000) / 1000
                for k in 0..<n {
                    let i = h * n + k, p = strands.positions[i], normal = strands.normals[i], c = strands.colors[i]
                    let step = strands.positions[h * n + min(k + 1, n - 1)] - strands.positions[h * n + max(k - 1, 0)]
                    let along = simd_length(step) > 1e-7 ? simd_normalize(step) : SIMD3<Float>(0, 1, 0)
                    for s in 0..<2 {
                        let o = (i * 2 + s) * 16
                        // SceneKit reads vertex colors as linear light, not as screen colors.
                        let values: (Float, Float, Float, Float, Float, Float, Float, Float, Float, Float, Float, Float, Float, Float, Float, Float) =
                            (p.x, p.y, p.z, normal.x, normal.y, normal.z, along.x, along.y, along.z, 1, pow(c.x, 2.2), pow(c.y, 2.2), pow(c.z, 2.2),
                             strands.widths[i] * (s == 0 ? -1 : 1), open[i], odd)
                        withUnsafeBytes(of: values) { UnsafeMutableRawBufferPointer(rebasing: UnsafeMutableRawBufferPointer(out)[o * 4..<o * 4 + 64]).copyMemory(from: $0) }
                    }
                }
            }
        }
        // The dense inside of the hair hides everything behind it, and only the loose outside is transparent. So each part draws only what can be seen.
        func pieces(_ isShown: (Int, Float) -> Bool) -> [UInt32] {
            var indices = [UInt32]()
            indices.reserveCapacity(strands.count * (n - 1) * 6)
            for h in 0..<strands.count {
                for k in h * n..<(h + 1) * n - 1 where isShown(h, max(open[k], open[k + 1])) {
                    let a = UInt32(k * 2)
                    indices.append(contentsOf: [a, a + 1, a + 2, a + 1, a + 3, a + 2])
                }
            }
            return indices
        }
        let inside = pieces { h, light in h % 2 == 0 && light < 0.42 }, outside = pieces { _, light in light > 0.16 }
        let bytes = data.withUnsafeBytes { Data($0) }
        func source(_ semantic: SCNGeometrySource.Semantic, _ parts: Int, _ offset: Int) -> SCNGeometrySource {
            SCNGeometrySource(data: bytes, semantic: semantic, vectorCount: count, usesFloatComponents: true, componentsPerVector: parts,
                              bytesPerComponent: 4, dataOffset: offset * 4, dataStride: 64)
        }
        let sources = [source(.vertex, 3, 0), source(.normal, 3, 3), source(.tangent, 4, 6), source(.color, 3, 10), source(.texcoord, 2, 13), source(.texcoord, 2, 14)]
        let root = SCNNode()
        for (isCore, indices) in [(true, inside), (false, outside)] where !indices.isEmpty {
            let material = SCNMaterial()
            material.lightingModel = .constant
            material.isDoubleSided = true
            material.diffuse.contents = CGColor(gray: 1, alpha: 1)
            material.blendMode = isCore ? .replace : .alpha
            material.writesToDepthBuffer = isCore
            material.shaderModifiers = [.geometry: shine, .fragment: isCore ? show : show.replacingOccurrences(of: "#pragma body", with: "#pragma transparent\n#pragma body")]
            material.setValue(NSNumber(value: isCore ? 1 : 0), forKey: "core")
            let part = SCNGeometry(sources: sources, elements: [SCNGeometryElement(indices: indices, primitiveType: .triangles)])
            part.materials = [material]
            let node = SCNNode(geometry: part)
            node.renderingOrder = isCore ? faceOrder - 1 : faceOrder + 2
            root.addChildNode(node)
        }
        return root
    }
}
