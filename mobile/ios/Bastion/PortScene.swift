import SceneKit
import SwiftUI

@MainActor
final class PortScene: NSObject, ObservableObject {
    let scene = SCNScene()
    let camera = SCNNode()
    private let avatar = SCNNode()
    private let leftLeg = SCNNode()
    private let rightLeg = SCNNode()
    private let parcel = SCNNode()
    private let marker = SCNNode()
    private let palletBox = SCNNode()
    private var world = PortWorld()
    private var displayLink: CADisplayLink?
    private var previous: CFTimeInterval = 0
    private var phase: Float = 0
    private var cameraYaw: Float = 0
    private var cameraZoom: Double = 14
    var input = PortPoint.zero
    @Published private(set) var inRange = false
    @Published private(set) var holding = false
    @Published private(set) var count = 0

    override init() {
        super.init()
        buildPort()
        buildCharacter()
        refreshWorld()
    }

    func start() {
        guard displayLink == nil else { return }
        previous = 0
        let link = CADisplayLink(target: self, selector: #selector(frame(_:)))
        link.preferredFramesPerSecond = 30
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
        let focus = SCNVector3(p.x * 0.74, 0.25, p.z * 0.74 - 1)
        camera.position = SCNVector3(focus.x + sin(cameraYaw) * 12, 12,
                                     focus.z + cos(cameraYaw) * 12)
        camera.look(at: focus)
        camera.camera?.orthographicScale = cameraZoom
    }

    private func refreshWorld() {
        let p = world.position
        avatar.position = SCNVector3(p.x, 0, p.z)
        avatar.eulerAngles.y = world.yaw
        refreshCamera()
        let target = world.target
        marker.position = SCNVector3(target.x, 0.055, target.z)
        parcel.isHidden = !world.carrying
        palletBox.isHidden = world.carrying
        if holding != world.carrying { holding = world.carrying }
        if inRange != world.canInteract { inRange = world.canInteract }
        if count != world.delivered { count = world.delivered }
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
        box((PortWorld.halfWidth * 2, 0.65, PortWorld.halfDepth * 2), (0, -0.325, 0), 0x66635b)
        for side: Float in [-1, 1] {
            box((0.15, 0.08, 19.6), (side * 7.8, 0.03, 0), 0xc39b46)
            for i in -2...2 {
                box((0.35, 0.62, 0.35), (side * 7.65, 0.31, Float(i) * 4.15), 0x393d41, bevel: 0.055)
            }
        }
        for i in -3...3 {
            box((0.10, 0.012, 1.25), (0.02, 0.012, Float(i) * 2.7), 0xc1ac74)
        }
        for (index, item) in PortWorld.obstacles.enumerated() {
            let colors = [0x78544a, 0x536574, 0x40635f]
            box((item.width, item.height, item.depth), (item.x, item.height / 2, item.z), colors[index], bevel: 0.035)
            for rib in 1...7 {
                let x = item.x - item.width / 2 + Float(rib) * item.width / 8
                box((0.05, item.height - 0.12, 0.035), (x, item.height / 2, item.z + item.depth / 2), 0x303b40)
            }
        }
        // Original dockside crane and warehouses outside the walkable quay.
        for x: Float in [-9.9, -8.6] { box((0.26, 6.1, 0.26), (x, 2.55, -7), 0xa9763c) }
        box((5.6, 0.3, 0.48), (-8.1, 5.45, -7), 0xc29651)
        box((0.055, 2.2, 0.055), (-5.5, 4.25, -7), 0x30383b)
        for i in 0..<5 {
            let x = Float(i) * 5.4 - 14
            let h: Float = [3.6, 5.3, 3.1, 6.1, 4.4][i]
            box((4.1, h, 3.9), (x, h / 2 - 0.25, -18.5), 0x665f58)
            for j in 0..<3 {
                box((0.50, 0.6, 0.045), (x - 1.15 + Float(j) * 1.12, h * 0.65, -16.53), 0xe6b96f)
            }
        }

        let pickup = PortWorld.pickup
        palletBox.position = SCNVector3(pickup.x, 0, pickup.z)
        root.addChildNode(palletBox)
        box((0.83, 0.62, 0.68), (0, 0.32, 0), 0xad783d, parent: palletBox, bevel: 0.035)
        box((0.13, 0.64, 0.7), (0, 0.33, 0), 0xe2bd78, parent: palletBox)
        let destination = PortWorld.delivery
        box((1.75, 0.065, 1.6), (destination.x, 0.033, destination.z), 0x795632)
        let ring = SCNTorus(ringRadius: 0.96, pipeRadius: 0.048)
        ring.firstMaterial?.diffuse.contents = color(0xffc45e)
        ring.firstMaterial?.emission.contents = color(0xa16d25)
        marker.geometry = ring
        root.addChildNode(marker)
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
