import SceneKit
import simd
import UIKit
import SwiftUI

@MainActor
final class PortScene: NSObject, ObservableObject {
    let scene = SCNScene()
    let camera = SCNNode()
    private let avatar = SCNNode()
    private let vehicle = SCNNode()
    private let leftLeg = SCNNode()
    private let rightLeg = SCNNode()
    private let parcel = SCNNode()
    private let marker = SCNNode()
    private let palletBox = SCNNode()
    private var world = PortWorld()
    private var textures: [String: UIImage] = [:]
    private lazy var streaming = PortStreamingIndex(map: world.map)
    private var activeSectors: [PortSector: SCNNode] = [:]
    private var lastSector: PortSector?
    private lazy var roofGeometry = loadRoof()
    private var displayLink: CADisplayLink?
    private var previous: CFTimeInterval = 0
    private var phase: Float = 0
    private var cameraYaw: Float = 0
    private var cameraZoom: Double = 14
    var input = PortPoint.zero
    @Published private(set) var inRange = false
    @Published private(set) var holding = false
    @Published private(set) var count = 0
    @Published private(set) var canJump = true
    @Published private(set) var canUseVehicle = false
    @Published private(set) var driving = false
    @Published private(set) var speedKPH = 0

    override init() {
        super.init()
        buildPort()
        buildCharacter()
        buildVehicle()
        refreshWorld()
    }

    func start(fps: Int) {
        let rate = Float(fps)
        let range = CAFrameRateRange(minimum: 30, maximum: rate, preferred: rate)
        if let displayLink {
            displayLink.preferredFrameRateRange = range
            return
        }
        previous = 0
        let link = CADisplayLink(target: self, selector: #selector(frame(_:)))
        link.preferredFrameRateRange = range
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    func stop() {
        displayLink?.invalidate()
        displayLink = nil
        input = .zero
        previous = 0
    }

    @objc private func frame(_ link: CADisplayLink) {
        defer { previous = link.timestamp }
        guard previous != 0 else { return }
        let dt = Float(max(0, min(link.timestamp - previous, 0.08)))
        let before = world.position
        // The stick follows the camera: up always moves away from the viewer.
        let c = cos(cameraYaw), s = sin(cameraYaw)
        let worldInput = PortPoint(x: input.x * c + input.z * s,
                                   z: -input.x * s + input.z * c)
        world.move(input: worldInput, seconds: dt)
        let moved = world.position.distance(to: before)
        if moved > 0.0001 {
            phase += moved * 5.5
            leftLeg.eulerAngles.x = sin(phase) * 0.42
            rightLeg.eulerAngles.x = -leftLeg.eulerAngles.x
        } else {
            leftLeg.eulerAngles.x = 0
            rightLeg.eulerAngles.x = 0
        }
        refreshWorld()
    }

    func interact() {
        guard world.interact() else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        refreshWorld()
    }

    func jump() {
        if world.jump() { refreshWorld() }
    }

    func toggleVehicle() {
        if world.toggleVehicle() {
            input = .zero
            refreshWorld()
        }
    }

    func rotateCamera(by radians: Float) {
        guard radians.isFinite else { return }
        cameraYaw = (cameraYaw + radians).truncatingRemainder(dividingBy: 2 * .pi)
        refreshCamera()
    }

    func zoomCamera(by factor: Double) {
        guard factor.isFinite, factor > 0 else { return }
        cameraZoom = min(22, max(9, cameraZoom / factor))
        refreshCamera()
    }

    func resetCamera() {
        cameraYaw = 0
        cameraZoom = 14
        refreshCamera()
    }

    private func refreshCamera() {
        let p = world.position
        let focus = SCNVector3(p.x * 0.74, 0.25 + world.elevation, p.z * 0.74 - 1)
        camera.position = SCNVector3(focus.x + sin(cameraYaw) * 12, 12 + world.elevation,
                                     focus.z + cos(cameraYaw) * 12)
        camera.look(at: focus)
        camera.camera?.orthographicScale = cameraZoom
    }

    private func refreshWorld() {
        let p = world.position
        avatar.position = SCNVector3(p.x, world.elevation, p.z)
        avatar.isHidden = world.driving
        let car = world.vehiclePosition
        vehicle.position = SCNVector3(car.x, world.map.ground(x: car.x, z: car.z), car.z)
        vehicle.eulerAngles.y = world.vehicleYaw
        avatar.eulerAngles.y = world.yaw
        refreshCamera()
        updateMapSectors()
        let target = world.target
        marker.position = SCNVector3(target.x, world.map.ground(x: target.x, z: target.z) + 0.055, target.z)
        parcel.isHidden = !world.carrying
        palletBox.isHidden = world.carrying
        if holding != world.carrying { holding = world.carrying }
        if inRange != world.canInteract { inRange = world.canInteract }
        if count != world.delivered { count = world.delivered }
        let jumpAllowed = world.grounded && !world.carrying && !world.driving
        if canJump != jumpAllowed { canJump = jumpAllowed }
        if canUseVehicle != world.canUseVehicle { canUseVehicle = world.canUseVehicle }
        if driving != world.driving { driving = world.driving }
        let speed = Int(world.vehicleSpeed * 3.6)
        if speedKPH != speed { speedKPH = speed }
    }

    private func color(_ hex: Int) -> UIColor {
        UIColor(red: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255,
                blue: CGFloat(hex & 255) / 255, alpha: 1)
    }

    @discardableResult
    private func box(_ size: (Float, Float, Float), _ at: (Float, Float, Float), _ tint: Int,
                     parent: SCNNode? = nil, bevel: CGFloat = 0) -> SCNNode {
        let geometry = SCNBox(width: CGFloat(size.0), height: CGFloat(size.1), length: CGFloat(size.2), chamferRadius: bevel)
        geometry.firstMaterial?.diffuse.contents = color(tint)
        let node = SCNNode(geometry: geometry)
        node.position = SCNVector3(at.0, at.1, at.2)
        (parent ?? scene.rootNode).addChildNode(node)
        return node
    }

    private func buildPort() {
        let root = scene.rootNode
        scene.background.contents = color(0x997956)
        scene.fogColor = color(0x997956)
        scene.fogStartDistance = 43
        scene.fogEndDistance = 84
        camera.camera = SCNCamera()
        camera.camera?.usesOrthographicProjection = true
        camera.camera?.orthographicScale = 14
        camera.camera?.zFar = 120
        root.addChildNode(camera)

        let sky = SCNNode()
        sky.light = SCNLight()
        sky.light?.type = .ambient
        sky.light?.color = color(0xd4dbe3)
        sky.light?.intensity = 530
        root.addChildNode(sky)
        let sun = SCNNode()
        sun.light = SCNLight()
        sun.light?.type = .directional
        sun.light?.color = color(0xffdaa0)
        sun.light?.intensity = 1100
        sun.light?.castsShadow = true
        sun.light?.shadowMapSize = CGSize(width: 1024, height: 1024)
        sun.light?.orthographicScale = 20
        sun.light?.shadowColor = UIColor.black.withAlphaComponent(0.35)
        sun.eulerAngles = SCNVector3(-1.04, -0.65, 0)
        root.addChildNode(sun)

        box((110, 0.3, 100), (0, -0.79, 0), 0x274e5a)
        let floor = box((world.map.halfWidth * 2, 0.65, world.map.halfDepth * 2), (0, -0.325, 0), 0x66635b)
        applyTexture(.concrete, to: floor, repeatCount: 6)
        buildRamps()
        for side: Float in [-1, 1] {
            box((0.15, 0.08, world.map.halfDepth * 2 - 0.4), (side * (world.map.halfWidth - 0.2), 0.03, 0), 0xc39b46)
            for i in -2...2 {
                box((0.35, 0.62, 0.35), (side * (world.map.halfWidth - 0.35), 0.31, Float(i) * world.map.halfDepth * 0.415), 0x393d41, bevel: 0.055)
            }
        }
        for i in -3...3 {
            box((0.10, 0.012, 1.25), (0.02, 0.012, Float(i) * world.map.halfDepth * 0.27), 0xc1ac74)
        }
        updateMapSectors()

        let pickup = world.map.pickup
        palletBox.position = SCNVector3(pickup.x, 0, pickup.z)
        root.addChildNode(palletBox)
        box((0.83, 0.62, 0.68), (0, 0.32, 0), 0xad783d, parent: palletBox, bevel: 0.035)
        box((0.13, 0.64, 0.7), (0, 0.33, 0), 0xe2bd78, parent: palletBox)
        let destination = world.map.delivery
        box((1.75, 0.065, 1.6), (destination.x, 0.033, destination.z), 0x795632)
        let ring = SCNTorus(ringRadius: 0.96, pipeRadius: 0.048)
        ring.firstMaterial?.diffuse.contents = color(0xffc45e)
        ring.firstMaterial?.emission.contents = color(0xa16d25)
        marker.geometry = ring
        root.addChildNode(marker)
    }

    private func materialColor(_ material: PortMaterial) -> UIColor {
        switch material {
        case .redSteel: return color(0x78544a)
        case .blueSteel: return color(0x536574)
        case .greenSteel: return color(0x40635f)
        case .goldSteel: return color(0xb18846)
        case .darkSteel: return color(0x30383b)
        case .concrete: return color(0x66635b)
        }
    }

    private func texture(_ material: PortMaterial) -> UIImage {
        if let existing = textures[material.rawValue] { return existing }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: CGSize(width: 128, height: 128), format: format).image { context in
            let cg = context.cgContext
            cg.setFillColor(materialColor(material).cgColor)
            cg.fill(CGRect(x: 0, y: 0, width: 128, height: 128))
            // Original deterministic surface details, no imported game textures.
            for i in 0..<384 {
                let x = (i * 73 + 19) % 128
                let y = (i * 47 + i / 3) % 128
                let opacity: CGFloat = material == .concrete ? 0.10 : 0.06
                cg.setFillColor((i.isMultiple(of: 2) ? UIColor.white : UIColor.black).withAlphaComponent(opacity).cgColor)
                cg.fill(CGRect(x: CGFloat(x), y: CGFloat(y), width: 2, height: material == .concrete ? 2 : 5))
            }
        }
        textures[material.rawValue] = image
        return image
    }

    private func applyTexture(_ material: PortMaterial, to node: SCNNode, repeatCount: Float = 1) {
        guard let surface = node.geometry?.firstMaterial else { return }
        surface.diffuse.contents = texture(material)
        surface.diffuse.wrapS = .repeat
        surface.diffuse.wrapT = .repeat
        surface.diffuse.contentsTransform = SCNMatrix4MakeScale(repeatCount, repeatCount, 1)
        surface.roughness.contents = material == .concrete ? 0.95 : 0.65
    }

    private func loadRoof() -> SCNGeometry? {
        guard let mesh = try? PortMesh.roof() else { return nil }
        let count = mesh.positions.count / 3
        let vertices = (0..<count).map { i in
            SIMD3<Float>(mesh.positions[i*3], mesh.positions[i*3+1], mesh.positions[i*3+2])
        }
        var normals = Array(repeating: SIMD3<Float>(0, 0, 0), count: count)
        for i in stride(from: 0, to: mesh.indices.count, by: 3) {
            let a = Int(mesh.indices[i]), b = Int(mesh.indices[i+1]), c = Int(mesh.indices[i+2])
            let n = simd_cross(vertices[b] - vertices[a], vertices[c] - vertices[a])
            normals[a] += n; normals[b] += n; normals[c] += n
        }
        let points = vertices.map { SCNVector3($0.x, $0.y, $0.z) }
        let normalPoints = normals.map { n -> SCNVector3 in
            let v = simd_length(n) > 0.00001 ? simd_normalize(n) : SIMD3<Float>(0, 1, 0)
            return SCNVector3(v.x, v.y, v.z)
        }
        let uv = (0..<count).map { CGPoint(x: CGFloat(mesh.uv[$0*2]), y: CGFloat(mesh.uv[$0*2+1])) }
        let data = mesh.indices.withUnsafeBufferPointer { Data(buffer: $0) }
        let element = SCNGeometryElement(data: data, primitiveType: .triangles,
                                         primitiveCount: mesh.indices.count / 3, bytesPerIndex: 4)
        let geometry = SCNGeometry(sources: [SCNGeometrySource(vertices: points),
            SCNGeometrySource(normals: normalPoints), SCNGeometrySource(textureCoordinates: uv)], elements: [element])
        let material = SCNMaterial()
        material.diffuse.contents = externalRoofTexture() ?? texture(.darkSteel)
        material.diffuse.wrapS = .repeat
        material.diffuse.wrapT = .repeat
        geometry.materials = [material]
        return geometry
    }

    private func externalRoofTexture() -> UIImage? {
        guard let texture = try? PortTexture.roof(),
              let provider = CGDataProvider(data: Data(texture.rgba) as CFData),
              let image = CGImage(width: texture.width, height: texture.height,
                  bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: texture.width * 4,
                  space: CGColorSpaceCreateDeviceRGB(),
                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
                  provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        else { return nil }
        return UIImage(cgImage: image)
    }

    private func updateMapSectors() {
        let center = PortSector(point: world.position)
        guard center != lastSector else { return }
        lastSector = center
        let wanted = streaming.visible(near: world.position, previous: Set(activeSectors.keys))
        for sector in Array(activeSectors.keys) where !wanted.contains(sector) {
            activeSectors.removeValue(forKey: sector)?.removeFromParentNode()
        }
        for sector in wanted where activeSectors[sector] == nil {
            let root = SCNNode()
            root.name = "sector_\(sector.x)_\(sector.z)"
            buildMapObjects(streaming.groups[sector] ?? [], parent: root)
            scene.rootNode.addChildNode(root)
            activeSectors[sector] = root
        }
    }

    private func buildMapObjects(_ objects: [PortMapObject], parent: SCNNode) {
        for item in objects {
            let node = box((item.width, item.height, item.depth),
                           (item.x, item.baseY + item.height / 2, item.z), 0xffffff,
                           parent: parent, bevel: item.model == .container ? 0.035 : 0)
            node.name = item.id
            applyTexture(item.material, to: node, repeatCount: item.model == .warehouse ? 3 : 1)
            if item.model == .container && item.height > 0.2 {
                for rib in 1...7 {
                    let x = item.x - item.width / 2 + Float(rib) * item.width / 8
                    box((0.05, item.height - 0.12, 0.035),
                        (x, item.baseY + item.height / 2, item.z + item.depth / 2), 0x303b40, parent: parent)
                }
            } else if item.model == .warehouse {
                if let geometry = roofGeometry {
                    let roof = SCNNode(geometry: geometry)
                    roof.position = SCNVector3(item.x, item.baseY + item.height, item.z)
                    roof.scale = SCNVector3(item.width + 0.16, 0.8, item.depth + 0.16)
                    parent.addChildNode(roof)
                }
                for j in 0..<3 {
                    box((0.50, 0.6, 0.045),
                        (item.x + Float(j - 1) * item.width / 4,
                         item.baseY + item.height * 0.65, item.z + item.depth / 2 + 0.025), 0xe6b96f, parent: parent)
                }
            }
        }
    }

    private func buildRamps() {
        for ramp in world.map.ramps ?? [] {
            let vertices = ramp.vertices.map { SCNVector3($0.x, $0.y, $0.z) }
            let indices = PortRamp.indices
            let geometry = SCNGeometry(sources: [SCNGeometrySource(vertices: vertices)],
                                       elements: [SCNGeometryElement(indices: indices, primitiveType: .triangles)])
            let mat = SCNMaterial()
            mat.diffuse.contents = color(0xb9a078)
            mat.isDoubleSided = true
            mat.lightingModel = .constant
            geometry.materials = [mat]
            let node = SCNNode(geometry: geometry)
            node.position.y = 0.012
            scene.rootNode.addChildNode(node)
        }
    }

    private func buildVehicle() {
        scene.rootNode.addChildNode(vehicle)
        box((1.35,0.42,1.8), (0,0.52,0), 0xc49a45, parent: vehicle, bevel: 0.09)
        box((1.15,0.50,0.9), (0,0.94,0.15), 0x344452, parent: vehicle, bevel: 0.08)
        for x: Float in [-0.64,0.64] {
            for z: Float in [-0.65,0.65] {
                let wheel = SCNNode(geometry: SCNCylinder(radius: 0.29, height: 0.20))
                wheel.geometry?.firstMaterial?.diffuse.contents = color(0x25292d)
                wheel.eulerAngles.z = .pi / 2
                wheel.position = SCNVector3(x,0.29,z)
                vehicle.addChildNode(wheel)
            }
            box((0.28,0.12,0.04), (x*0.7,0.55,-0.92), 0xffe0a0, parent: vehicle)
            box((0.28,0.12,0.04), (x*0.7,0.55,0.92), 0x9d3434, parent: vehicle)
        }
    }

    private func buildCharacter() {
        scene.rootNode.addChildNode(avatar)
        avatar.addChildNode(leftLeg)
        avatar.addChildNode(rightLeg)
        leftLeg.position = SCNVector3(-0.14, 0.76, 0)
        rightLeg.position = SCNVector3(0.14, 0.76, 0)
        for leg in [leftLeg, rightLeg] {
            box((0.21, 0.57, 0.24), (0, -0.28, 0), 0x3e4957, parent: leg, bevel: 0.035)
            box((0.24, 0.15, 0.35), (0, -0.66, -0.043), 0x342f2c, parent: leg, bevel: 0.025)
        }
        box((0.57, 0.63, 0.35), (0, 1.02, 0), 0xb47d3f, parent: avatar, bevel: 0.07)
        box((0.59, 0.075, 0.36), (0, 1.10, 0), 0xe3bb75, parent: avatar)
        box((0.36, 0.36, 0.35), (0, 1.51, 0), 0xbf8d66, parent: avatar, bevel: 0.08)
        box((0.42, 0.13, 0.44), (0, 1.70, -0.03), 0x414d59, parent: avatar, bevel: 0.045)
        for side: Float in [-1, 1] {
            box((0.17, 0.50, 0.22), (side * 0.35, 1.01, -0.02), 0xa76f3d, parent: avatar, bevel: 0.05)
        }
        avatar.addChildNode(parcel)
        box((0.61, 0.48, 0.46), (0, 0.92, -0.34), 0xd0a363, parent: parcel, bevel: 0.04)
    }
}
