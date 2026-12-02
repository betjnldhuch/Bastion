import Foundation

struct PortPoint: Equatable, Decodable {
    var x: Float
    var z: Float
    static let zero = PortPoint(x: 0, z: 0)

    func distance(to point: PortPoint) -> Float { hypot(x - point.x, z - point.z) }
}

struct PortObstacle: Decodable {
    let x: Float
    let z: Float
    let width: Float
    let depth: Float
    let height: Float
}

enum PortModel: String, Decodable { case box, container, warehouse }
enum PortMaterial: String, Decodable { case redSteel, blueSteel, greenSteel, goldSteel, darkSteel, concrete }

struct PortMapObject: Decodable {
    let id: String
    let model: PortModel
    let material: PortMaterial
    let x, z, baseY, width, depth, height: Float
    let solid: Bool
    var obstacle: PortObstacle { PortObstacle(x: x, z: z, width: width, depth: depth, height: height) }
}

struct PortMap: Decodable {
    let version: Int
    let halfWidth, halfDepth: Float
    let spawn, pickup, delivery: PortPoint
    let objects: [PortMapObject]

    enum Invalid: Error { case invalidMap, missingResource }

    static func decode(_ data: Data) throws -> PortMap {
        guard data.count <= 512 * 1024 else { throw Invalid.invalidMap }
        let map = try JSONDecoder().decode(Self.self, from: data)
        guard map.version == 1, (2...100).contains(map.halfWidth), (2...100).contains(map.halfDepth),
              map.objects.count <= 256, Set(map.objects.map(\.id)).count == map.objects.count else {
            throw Invalid.invalidMap
        }
        for item in map.objects {
            guard !item.id.isEmpty, item.id.count <= 64,
                  [item.x, item.z, item.baseY].allSatisfy({ $0.isFinite && abs($0) <= 500 }),
                  [item.width, item.depth, item.height].allSatisfy({ (0.02...200).contains($0) }),
                  !item.solid || item.baseY == 0 else { throw Invalid.invalidMap }
        }
        guard [map.spawn, map.pickup, map.delivery].allSatisfy({ map.isWalkable(x: $0.x, z: $0.z) }) else {
            throw Invalid.invalidMap
        }
        return map
    }

    static func bundled() throws -> PortMap {
        #if SWIFT_PACKAGE
        let url = Bundle.module.url(forResource: "training-port", withExtension: "json", subdirectory: "Maps")
        #else
        let url = Bundle.main.url(forResource: "training-port", withExtension: "json")
        #endif
        guard let url else { throw Invalid.missingResource }
        return try decode(Data(contentsOf: url))
    }

    func isWalkable(x: Float, z: Float) -> Bool {
        let radius: Float = 0.38
        guard x.isFinite, z.isFinite,
              abs(x) <= halfWidth - radius, abs(z) <= halfDepth - radius else { return false }
        return !objects.contains {
            $0.solid && abs(x - $0.x) < $0.width / 2 + radius && abs(z - $0.z) < $0.depth / 2 + radius
        }
    }

    // Safe offline fallback when an app bundle is missing the manifest.
    static let fallback = PortMap(version: 1, halfWidth: 8, halfDepth: 10,
        spawn: PortPoint(x: 0, z: 4.8), pickup: PortPoint(x: -4.8, z: -3), delivery: PortPoint(x: 4.6, z: 4.5),
        objects: [
            PortMapObject(id: "red", model: .container, material: .redSteel, x: -5.25, z: -6.5, baseY: 0, width: 3.5, depth: 2.5, height: 2.1, solid: true),
            PortMapObject(id: "blue", model: .container, material: .blueSteel, x: 3.65, z: -4.5, baseY: 0, width: 4.6, depth: 1.9, height: 1.95, solid: true),
            PortMapObject(id: "green", model: .container, material: .greenSteel, x: 5.85, z: -1.3, baseY: 0, width: 1.7, depth: 3.2, height: 1.65, solid: true)
        ])
    static let training = (try? bundled()) ?? fallback
}

struct PortWorld {
    let map: PortMap
    static var halfWidth: Float { PortMap.training.halfWidth }
    static var halfDepth: Float { PortMap.training.halfDepth }
    static var pickup: PortPoint { PortMap.training.pickup }
    static var delivery: PortPoint { PortMap.training.delivery }
    static var obstacles: [PortObstacle] { PortMap.training.objects.filter(\.solid).map(\.obstacle) }

    private(set) var position: PortPoint

    init(map: PortMap = .training) {
        self.map = map
        position = map.spawn
    }
    private(set) var carrying = false
    private(set) var delivered = 0
    private(set) var yaw: Float = 0

    var target: PortPoint { carrying ? map.delivery : map.pickup }
    var canInteract: Bool { position.distance(to: target) < 1.65 }

    mutating func move(input: PortPoint, seconds: Float) {
        guard input.x.isFinite, input.z.isFinite, seconds.isFinite, seconds > 0 else { return }
        let length = hypot(input.x, input.z)
        guard length > 0.07 else { return }
        let distance = min(seconds, 0.08) * (carrying ? 3.1 : 4.2) / max(1, length)
        let x = position.x + input.x * distance
        let z = position.z + input.z * distance
        if isWalkable(x: x, z: position.z) { position.x = x }
        if isWalkable(x: position.x, z: z) { position.z = z }
        yaw = atan2(-input.x, -input.z)
    }

    private func isWalkable(x: Float, z: Float) -> Bool {
        map.isWalkable(x: x, z: z)
    }

    @discardableResult
    mutating func interact() -> Bool {
        guard canInteract else { return false }
        if carrying { delivered += 1 }
        carrying.toggle()
        return true
    }
}
