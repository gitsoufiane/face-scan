import FaceCore
import SceneKit
import SwiftUI

enum ViewAngle: String, CaseIterable, Identifiable {
    case front = "Front", leftSide = "Left side", rightSide = "Right side"
    case leftThreeQuarter = "Left 3/4", rightThreeQuarter = "Right 3/4", below = "Below", above = "Above"
    var id: Self { self }

    /// Yaw and pitch of the camera in radians. The person's left is +x.
    var angles: SIMD2<Float> {
        switch self {
        case .front: [0, 0]
        case .leftSide: [.pi / 2, 0]
        case .rightSide: [-.pi / 2, 0]
        case .leftThreeQuarter: [.pi / 4, 0]
        case .rightThreeQuarter: [-.pi / 4, 0]
        case .below: [0, -0.9]
        case .above: [0, 0.9]
        }
    }
}

/// The position of the viewer. Two model views can share one, so that they always move together.
@MainActor final class Orbit {
    private let startDistance: Float, startTarget: SIMD3<Float>
    fileprivate(set) var yaw: Float = 0
    fileprivate(set) var pitch: Float = 0
    fileprivate(set) var distance: Float
    fileprivate(set) var target: SIMD3<Float>
    fileprivate var request = 0
    private var listeners: [ObjectIdentifier: (Bool) -> Void] = [:]

    init(distance: Float = 0.6, target: SIMD3<Float> = .zero) {
        startDistance = distance
        startTarget = target
        self.distance = distance
        self.target = target
    }

    fileprivate func listen(_ owner: AnyObject, _ update: @escaping (_ animated: Bool) -> Void) {
        listeners[ObjectIdentifier(owner)] = update
        update(false)
    }

    fileprivate func changed(animated: Bool = false) { listeners.values.forEach { $0(animated) } }

    fileprivate func show(_ angle: ViewAngle, request newRequest: Int) {
        guard newRequest != request else { return }
        request = newRequest
        yaw = angle.angles.x
        pitch = angle.angles.y
        distance = startDistance
        target = startTarget
        changed(animated: true)
    }
}

/// Makes a picture of what a model view shows.
@MainActor final class SceneCamera {
    fileprivate weak var view: SCNView?
    func picture() -> UIImage? { view?.snapshot() }
}

struct MeshSceneView: UIViewRepresentable {
    let mesh: FaceMesh
    var surface = ModelSurface.plain
    /// Degrees. Zero is light from the camera; 90 is light from the side.
    var lightAngle: Double = 35
    var angle = ViewAngle.front
    /// Increases for each angle request, so the same angle can be chosen again.
    var angleRequest = 0
    var markers: [SIMD3<Float>] = []
    var glasses: GlassesLook?
    var hair: HairLook?
    /// Dark hair needs a lighter background.
    var background: CGFloat = 0.07
    var orbit: Orbit?
    var sceneCamera: SceneCamera?
    var onTap: ((SIMD3<Float>) -> Void)?

    func makeCoordinator() -> Coordinator { Coordinator(orbit: orbit ?? Orbit()) }

    func makeUIView(context: Context) -> SCNView {
        let view = context.coordinator.makeView(background: background)
        sceneCamera?.view = view
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {
        let c = context.coordinator
        c.onTap = onTap
        c.setSurface(surface, mesh: mesh)
        c.setLight(degrees: lightAngle)
        c.setMarkers(markers)
        c.setGlasses(glasses)
        c.setHair(hair)
        c.orbit.show(angle, request: angleRequest)
    }

    @MainActor final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var onTap: ((SIMD3<Float>) -> Void)?
        let orbit: Orbit
        private let view = SCNView()
        private let face = SCNNode(), rig = SCNNode(), camera = SCNNode(), key = SCNNode(), markerRoot = SCNNode(), glassesRoot = SCNNode(), hairRoot = SCNNode()
        private var currentID: UUID?
        private var currentMarkers: [SIMD3<Float>] = []
        private var currentGlasses: UUID?
        /// The face without a shadow, and the point of the mesh for each of its corners.
        private var plainFace: SCNGeometry?
        private var background: CGFloat = 0
        private var corners: [UInt32]?
        private var currentHair: UUID?

        init(orbit: Orbit) { self.orbit = orbit }

        func makeView(background: CGFloat) -> SCNView {
            let scene = SCNScene()
            self.background = background
            scene.background.contents = UIColor(white: background, alpha: 1)
            camera.camera = SCNCamera()
            camera.camera?.fieldOfView = 30
            camera.camera?.zNear = 0.01
            camera.camera?.zFar = 5
            rig.addChildNode(camera)

            key.light = SCNLight()
            key.light?.type = .directional
            key.light?.intensity = 950
            camera.addChildNode(key)
            let ambient = SCNNode()
            ambient.light = SCNLight()
            ambient.light?.type = .ambient
            ambient.light?.intensity = 160
            for node in [rig, face, markerRoot, glassesRoot, hairRoot, ambient] { scene.rootNode.addChildNode(node) }

            view.scene = scene
            view.pointOfView = camera
            view.antialiasingMode = .multisampling4X
            view.preferredFramesPerSecond = DeviceCheck.screenRefreshRate
            let turn = UIPanGestureRecognizer(target: self, action: #selector(turn(_:)))
            turn.maximumNumberOfTouches = 1
            let move = UIPanGestureRecognizer(target: self, action: #selector(move(_:)))
            move.minimumNumberOfTouches = 2
            move.delegate = self
            let zoom = UIPinchGestureRecognizer(target: self, action: #selector(zoom(_:)))
            zoom.delegate = self
            let tap = UITapGestureRecognizer(target: self, action: #selector(tap(_:)))
            for gesture in [turn, move, zoom, tap] { view.addGestureRecognizer(gesture) }
            view.isAccessibilityElement = true
            view.accessibilityLabel = "3D model of the face"
            orbit.listen(self) { [weak self] animated in self?.applyOrbit(animated: animated) }
            return view
        }

        private func applyOrbit(animated: Bool) {
            SCNTransaction.begin()
            SCNTransaction.animationDuration = animated && !UIAccessibility.isReduceMotionEnabled ? 0.4 : 0
            rig.simdPosition = orbit.target
            rig.simdEulerAngles = [-orbit.pitch, orbit.yaw, 0]
            camera.simdPosition = [0, 0, orbit.distance]
            SCNTransaction.commit()
        }

        func gestureRecognizer(_ a: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith b: UIGestureRecognizer) -> Bool { true }

        func setSurface(_ surface: ModelSurface, mesh: FaceMesh) {
            guard surface.id != currentID else { return }
            currentID = surface.id
            corners = nil
            let material = SCNMaterial()
            material.isDoubleSided = true
            material.lightingModel = .lambert
            switch surface.paint {
            case .image(let image, let layout, let isLit) where layout.coordinates.count == mesh.triangles.count:
                face.geometry = Self.texturedGeometry(mesh, layout)
                corners = mesh.triangles
                material.lightingModel = isLit ? .lambert : .constant
                material.diffuse.contents = image
                material.diffuse.mipFilter = .linear
                material.diffuse.maxAnisotropy = 8
                material.diffuse.minificationFilter = .linear
                material.diffuse.magnificationFilter = .linear
            case .vertices(let colors) where colors.count == mesh.positions.count:
                face.geometry = Self.sharedGeometry(mesh, colors)
                material.diffuse.contents = UIColor.white
            case .plain, .vertices, .image:
                face.geometry = Self.sharedGeometry(mesh, nil)
                material.diffuse.contents = UIColor(white: 0.82, alpha: 1)
            }
            face.geometry?.materials = [material]
            plainFace = face.geometry
            currentGlasses = nil
            currentHair = nil
        }

        private static func source(_ values: [SIMD3<Float>], _ semantic: SCNGeometrySource.Semantic) -> SCNGeometrySource {
            SCNGeometrySource(data: values.withUnsafeBytes { Data($0) }, semantic: semantic, vectorCount: values.count,
                              usesFloatComponents: true, componentsPerVector: 3, bytesPerComponent: 4,
                              dataOffset: 0, dataStride: MemoryLayout<SIMD3<Float>>.stride)
        }

        private static func sharedGeometry(_ mesh: FaceMesh, _ colors: [SIMD3<Float>]?) -> SCNGeometry {
            var sources = [source(mesh.positions, .vertex), source(mesh.normals, .normal)]
            if let colors { sources.append(source(colors, .color)) }
            return SCNGeometry(sources: sources, elements: [SCNGeometryElement(indices: mesh.triangles, primitiveType: .triangles)])
        }

        private static func texturedGeometry(_ mesh: FaceMesh, _ layout: TextureLayout) -> SCNGeometry {
            let uv = layout.coordinates
            let places = SCNGeometrySource(data: uv.withUnsafeBytes { Data($0) }, semantic: .texcoord, vectorCount: uv.count,
                                           usesFloatComponents: true, componentsPerVector: 2, bytesPerComponent: 4,
                                           dataOffset: 0, dataStride: MemoryLayout<SIMD2<Float>>.stride)
            let corners = mesh.triangles.map(Int.init)
            return SCNGeometry(sources: [source(corners.map { mesh.positions[$0] }, .vertex), source(corners.map { mesh.normals[$0] }, .normal), places],
                               elements: [SCNGeometryElement(indices: Array(0..<UInt32(corners.count)), primitiveType: .triangles)])
        }

        func setLight(degrees: Double) {
            key.simdOrientation = simd_quatf(angle: Float(degrees) * .pi / 180, axis: [0, 1, 0])
                * simd_quatf(angle: -0.35, axis: [1, 0, 0])
        }

        func setMarkers(_ points: [SIMD3<Float>]) {
            guard points != currentMarkers else { return }
            currentMarkers = points
            markerRoot.childNodes.forEach { $0.removeFromParentNode() }
            let material = SCNMaterial()
            material.lightingModel = .constant
            material.diffuse.contents = UIColor.systemYellow
            material.readsFromDepthBuffer = false
            func add(_ geometry: SCNGeometry) -> SCNNode {
                geometry.materials = [material]
                let node = SCNNode(geometry: geometry)
                node.renderingOrder = 10
                markerRoot.addChildNode(node)
                return node
            }
            for p in points { add(SCNSphere(radius: 0.0015)).simdPosition = p }
            if points.count == 2, points[0] != points[1] {
                let line = add(SCNCylinder(radius: 0.0004, height: CGFloat(simd_distance(points[0], points[1]))))
                line.simdPosition = (points[0] + points[1]) / 2
                line.simdOrientation = simd_quatf(from: [0, 1, 0], to: simd_normalize(points[1] - points[0]))
            }
        }

        func setGlasses(_ glasses: GlassesLook?) {
            guard glasses?.id != currentGlasses else { return }
            currentGlasses = glasses?.id
            glassesRoot.childNodes.forEach { $0.removeFromParentNode() }
            face.geometry = plainFace
            guard let glasses else { return }
            if view.scene?.lightingEnvironment.contents == nil { view.scene?.lightingEnvironment.contents = GlassesNode.room }
            glassesRoot.addChildNode(glasses.node)
            if let material = face.geometry?.firstMaterial { GlassesNode.fadeNeck(material, chin: glasses.chin, background: background) }
            shade(glasses.light)
        }

        /// Darkens the skin where the glasses keep light away. Shadows on skin are a little warmer, because light also travels inside it.
        private func shade(_ light: [Float]) {
            guard let plainFace, plainFace.sources(for: .color).isEmpty else { return }
            let tones = light.map { SIMD3(pow($0, 0.9), pow($0, 1.05), pow($0, 1.1)) }, colors = corners.map { $0.map { tones[Int($0)] } } ?? tones
            guard colors.count == plainFace.sources.first?.vectorCount else { return }
            let shaded = SCNGeometry(sources: plainFace.sources + [Self.source(colors, .color)], elements: plainFace.elements)
            shaded.materials = plainFace.materials
            face.geometry = shaded
        }

        func setHair(_ hair: HairLook?) {
            guard hair?.id != currentHair else { return }
            currentHair = hair?.id
            hairRoot.childNodes.forEach { $0.removeFromParentNode() }
            face.geometry = plainFace
            face.renderingOrder = hair == nil ? 0 : HairNode.faceOrder
            guard let hair, let plainFace, let skin = HairNode.dressed(plainFace, corners: corners, hair) else { return }
            face.geometry = skin.solid
            hairRoot.addChildNode(skin.soft)
            hairRoot.addChildNode(hair.node)
        }

        @objc private func turn(_ g: UIPanGestureRecognizer) {
            let t = g.translation(in: view)
            g.setTranslation(.zero, in: view)
            // Close to the skin, the same finger movement turns the model less.
            let speed = 0.008 * min(1, orbit.distance / 0.4)
            orbit.yaw -= Float(t.x) * speed
            orbit.pitch = min(max(orbit.pitch + Float(t.y) * speed, -1.5), 1.5)
            orbit.changed()
        }

        @objc private func move(_ g: UIPanGestureRecognizer) {
            let t = g.translation(in: view)
            g.setTranslation(.zero, in: view)
            let scale = orbit.distance * 0.0008
            let shift = rig.simdOrientation.act([-Float(t.x) * scale, Float(t.y) * scale, 0])
            orbit.target = simd_clamp(orbit.target + shift, .init(repeating: -0.12), .init(repeating: 0.12))
            orbit.changed()
        }

        @objc private func zoom(_ g: UIPinchGestureRecognizer) {
            orbit.distance = min(max(orbit.distance / Float(g.scale), 0.12), 1)
            g.scale = 1
            orbit.changed()
        }

        @objc private func tap(_ g: UITapGestureRecognizer) {
            guard let onTap else { return }
            let options: [SCNHitTestOption: Any] = [.rootNode: face, .searchMode: SCNHitTestSearchMode.closest.rawValue]
            if let hit = view.hitTest(g.location(in: view), options: options).first { onTap(hit.simdWorldCoordinates) }
        }
    }
}
