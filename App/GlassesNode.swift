import FaceCore
import SceneKit

/// Glasses ready to show, with their shadow on the face. A new one gets a new id, so the view knows when to draw again.
struct GlassesLook: @unchecked Sendable {
    let id = UUID()
    /// Built once and never changed after that.
    let node: SCNNode
    /// How much light reaches each point of the face mesh.
    let light: [Float]
    /// The lowest point of the chin.
    let chin: SIMD3<Float>
}

/// Materials of glasses: polished plastic, metal, soft pads, and coated lenses that reflect a room.
enum GlassesNode {
    static func look(_ model: GlassesModel, color: GlassesColor, lens: GlassesLens, light: [Float], chin: SIMD3<Float>) -> GlassesLook {
        autoreleasepool {
            // SceneKit keeps everything that a background thread makes until its changes are committed.
            SCNTransaction.begin()
            defer {
                SCNTransaction.commit()
                SCNTransaction.flush()
            }
            let root = SCNNode()
            func add(_ mesh: FaceMesh, _ material: SCNMaterial, order: Int, colors: [SIMD3<Float>]? = nil, light: [Float]? = nil, isPlastic: Bool = false) {
                guard !mesh.triangles.isEmpty else { return }
                var sources = [source(mesh.positions, .vertex), source(mesh.normals, .normal)]
                // SceneKit reads vertex colors as linear light, not as screen colors.
                if let colors { sources.append(source(colors.map { SIMD3(pow($0.x, 2.2), pow($0.y, 2.2), pow($0.z, 2.2)) }, .color)) }
                if let light {
                    let pairs = light.map { SIMD2($0, 0) }
                    sources.append(SCNGeometrySource(data: pairs.withUnsafeBytes { Data($0) }, semantic: .texcoord, vectorCount: pairs.count, usesFloatComponents: true,
                                                     componentsPerVector: 2, bytesPerComponent: 4, dataOffset: 0, dataStride: MemoryLayout<SIMD2<Float>>.stride))
                    material.shaderModifiers = [.geometry: "#pragma varyings\nfloat shade;\n#pragma body\nout.shade = _geometry.texcoords[0].x;",
                                                .fragment: "#pragma varyings\nfloat shade;\n#pragma body\n_output.color.rgb *= in.shade;"]
                }
                if isPlastic { material.shaderModifiers = (material.shaderModifiers ?? [:]).merging([.fragment: flat]) { $0 + $1 } }
                let geometry = SCNGeometry(sources: sources, elements: [SCNGeometryElement(indices: mesh.triangles, primitiveType: .triangles)])
                geometry.materials = [material]
                let node = SCNNode(geometry: geometry)
                node.renderingOrder = order
                root.addChildNode(node)
            }
            let isGold = color == .gold || color == .tortoise || color == .brown
            add(model.metal, metal(isGold ? GlassesColor.gold.value : GlassesColor.silver.value), order: 1)
            add(model.tips, plastic(SIMD3(0.05, 0.05, 0.055)), order: 1, isPlastic: true)
            add(model.pads, clear(0.24), order: 3)
            if color.isMetal {
                add(model.frame, metal(color.value), order: 1, light: model.frameLight)
            } else if color == .clear {
                add(model.frame, clear(0.13), order: 2)
            } else {
                add(model.frame, plastic(.one), order: 1, colors: model.frame.colors, light: model.frameLight, isPlastic: true)
            }
            // The cut edge of a dark lens is dark too.
            let cut = lens == .clear ? clear(0.22) : see(tint: lens.tint, cover: 1 - lens.light, coat: SIMD3(repeating: 0.04))
            cut.isDoubleSided = true
            add(model.edges, cut, order: 3)
            add(model.lenses, glass(lens), order: 4)
            return GlassesLook(node: root, light: light, chin: chin)
        }
    }

    /// At a flat angle, plastic would mirror a bright wall and look like metal. On a real frame, the head and small scratches prevent this.
    private static let flat = "_output.color.rgb *= mix(0.22, 1.0, smoothstep(0.05, 0.55, abs(dot(normalize(_surface.normal), normalize(_surface.view)))));"

    /// Hides the neck softly below the jaw. A scan has holes there, and the clothes are cut off.
    static func fadeNeck(_ material: SCNMaterial, chin: SIMD3<Float>, background: CGFloat) {
        material.shaderModifiers = [.fragment: """
        #pragma arguments
        float3 chin;
        float back;
        #pragma body
        float3 place = (scn_frame.inverseViewTransform * float4(_surface.position, 1.0)).xyz;
        // The jaw rises from the chin toward the ear, and the fade follows it a little below.
        float jaw = 0.30 * clamp(chin.z - place.z, 0.0, 0.09);
        float keep = smoothstep(-0.018, -0.001, place.y - chin.y - jaw);
        if (keep <= 0.0) { discard_fragment(); }
        _output.color.rgb = mix(float3(back), _output.color.rgb, keep);
        """]
        material.setValue(SCNVector3(chin), forKey: "chin")
        // The shader works in linear light.
        material.setValue(NSNumber(value: pow((Double(background) + 0.055) / 1.055, 2.4)), forKey: "back")
    }

    private static func cgColor(_ c: SIMD3<Float>) -> CGColor { CGColor(srgbRed: CGFloat(c.x), green: CGFloat(c.y), blue: CGFloat(c.z), alpha: 1) }

    static func source(_ values: [SIMD3<Float>], _ semantic: SCNGeometrySource.Semantic) -> SCNGeometrySource {
        SCNGeometrySource(data: values.withUnsafeBytes { Data($0) }, semantic: semantic, vectorCount: values.count, usesFloatComponents: true,
                          componentsPerVector: 3, bytesPerComponent: 4, dataOffset: 0, dataStride: MemoryLayout<SIMD3<Float>>.stride)
    }

    private static func physical(_ color: SIMD3<Float>, metalness: CGFloat, roughness: CGFloat) -> SCNMaterial {
        let material = SCNMaterial()
        material.lightingModel = .physicallyBased
        material.diffuse.contents = cgColor(color)
        material.metalness.contents = NSNumber(value: Double(metalness))
        material.roughness.contents = NSNumber(value: Double(roughness))
        return material
    }

    private static func plastic(_ color: SIMD3<Float>) -> SCNMaterial { physical(color, metalness: 0, roughness: 0.20) }
    private static func metal(_ color: SIMD3<Float>) -> SCNMaterial { physical(color, metalness: 1, roughness: 0.27) }

    /// A lens lets most light through and reflects the room a little: more at a flat angle, as real glass does (Schlick, 1994).
    /// The coating of clear lenses reflects about 2 percent, with a weak green tone. Dark lenses reflect 4 percent.
    private static let mirror = """
    #pragma arguments
    float3 tint;
    float cover;
    float3 coat;
    float body;
    #pragma transparent
    #pragma body
    float3 n = normalize(_surface.normal), v = normalize(_surface.view);
    n = dot(n, v) < 0.0 ? -n : n;
    float3 r = normalize((scn_frame.inverseViewTransform * float4(reflect(-v, n), 0.0)).xyz);
    // A coating also makes the edges less bright than bare glass.
    float edge = 0.6 * pow(1.0 - saturate(dot(n, v)), 5.0);
    float3 part = coat + (1.0 - coat) * edge;
    // Large soft lights: one high in front, one at each side, and a bright ceiling. Hard edges would look like stickers.
    float front = exp(-pow((r.x + 0.34 + 0.35 * r.y) / 0.20, 2.0) - pow((r.y - 0.42) / 0.30, 2.0)) * smoothstep(-0.1, 0.4, r.z);
    float left = exp(-pow((r.z - 0.25) / 0.30, 2.0) - pow((r.y - 0.25) / 0.40, 2.0)) * smoothstep(0.55, 0.95, abs(r.x));
    float3 room = float3(0.96, 0.98, 1.03) * (front * 3.6 + left * 1.2) + mix(float3(0.12, 0.11, 0.10), float3(0.85, 0.87, 0.90), smoothstep(-0.2, 0.9, r.y));
    float3 light = part * room;
    // Thick clear plastic shows its form by its edges: there, light passes a longer way through it and bends away.
    float side = body * smoothstep(0.25, 1.0, 1.0 - saturate(dot(n, v)));
    float solid = saturate(cover + (1.0 - cover) * max(edge, 0.62 * side));
    _output.color = float4(tint + float3(0.30, 0.31, 0.32) * side * 0.62 + light, solid);
    """

    private static func glass(_ lens: GlassesLens) -> SCNMaterial {
        see(tint: lens.tint, cover: 1 - lens.light, coat: lens == .clear ? SIMD3(0.019, 0.026, 0.025) : SIMD3(repeating: 0.04))
    }

    /// Clear plastic: the skin stays visible through it, and its surface reflects like a lens without a coating.
    private static func clear(_ cover: Float) -> SCNMaterial {
        let material = see(tint: SIMD3(0.52, 0.54, 0.56) * cover, cover: cover, coat: SIMD3(repeating: 0.045), isThick: true)
        material.isDoubleSided = false
        material.writesToDepthBuffer = true
        return material
    }

    private static func see(tint: SIMD3<Float>, cover: Float, coat: SIMD3<Float>, isThick: Bool = false) -> SCNMaterial {
        let material = SCNMaterial()
        material.lightingModel = .constant
        material.isDoubleSided = true
        material.writesToDepthBuffer = false
        material.blendMode = .alpha
        material.shaderModifiers = [.fragment: mirror]
        material.setValue(SCNVector3(tint), forKey: "tint")
        material.setValue(NSNumber(value: cover), forKey: "cover")
        material.setValue(SCNVector3(coat), forKey: "coat")
        material.setValue(NSNumber(value: isThick ? 1 : 0), forKey: "body")
        return material
    }

    /// A room with bright windows, as a picture around the scene. Polished parts need something to reflect.
    static let room: CGImage? = {
        let width = 512, height = 256
        var pixels = [Float](repeating: 1, count: width * height * 4)
        func box(_ x: Float, _ y: Float, _ cx: Float, _ cy: Float, _ w: Float, _ h: Float) -> Float {
            let dx = abs(x - cx), d = SIMD2(min(dx, 1 - dx) - w, abs(y - cy) - h), far = max(d.x, d.y)
            return 1 - simd_smoothstep(-0.03, 0.03, far)
        }
        for r in 0..<height {
            for c in 0..<width {
                let x = (Float(c) + 0.5) / Float(width), y = (Float(r) + 0.5) / Float(height)
                var light = simd_mix(SIMD3<Float>(0.40, 0.41, 0.43), SIMD3(0.10, 0.088, 0.078), SIMD3(repeating: simd_smoothstep(0.30, 0.72, y)))
                // Windows on all sides, so each side of the head gets a clear line of light.
                for k in 0..<4 {
                    let center = Float(k) / 4 + 0.10
                    light += SIMD3(1, 1.02, 1.06) * 4.5 * box(x, y, center, 0.34, 0.05, 0.10)
                }
                light += SIMD3(1, 0.97, 0.92) * 1.4 * box(x, y, 0.5, 0.03, 0.5, 0.035)
                let i = (r * width + c) * 4
                (pixels[i], pixels[i + 1], pixels[i + 2]) = (light.x, light.y, light.z)
            }
        }
        guard let space = CGColorSpace(name: CGColorSpace.extendedLinearSRGB), let provider = CGDataProvider(data: pixels.withUnsafeBytes { Data($0) } as CFData) else { return nil }
        let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.floatComponents.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        return CGImage(width: width, height: height, bitsPerComponent: 32, bitsPerPixel: 128, bytesPerRow: width * 16, space: space, bitmapInfo: info,
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }()
}
