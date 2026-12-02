import Foundation

struct PortPoint: Equatable {
    var x: Float
    var z: Float
    static let zero = PortPoint(x: 0, z: 0)

    func distance(to point: PortPoint) -> Float { hypot(x - point.x, z - point.z) }
}

struct PortObstacle {
    let x: Float
    let z: Float
    let width: Float
    let depth: Float
    let height: Float
}

struct PortWorld {
    static let halfWidth: Float = 8
    static let halfDepth: Float = 10
    static let pickup = PortPoint(x: -4.8, z: -3)
    static let delivery = PortPoint(x: 4.6, z: 4.5)
    static let obstacles = [
        PortObstacle(x: -5.25, z: -6.5, width: 3.5, depth: 2.5, height: 2.1),
        PortObstacle(x: 3.65, z: -4.5, width: 4.6, depth: 1.9, height: 1.95),
        PortObstacle(x: 5.85, z: -1.3, width: 1.7, depth: 3.2, height: 1.65)
    ]

    private(set) var position = PortPoint(x: 0, z: 4.8)
    private(set) var carrying = false
    private(set) var delivered = 0
    private(set) var yaw: Float = 0

    var target: PortPoint { carrying ? Self.delivery : Self.pickup }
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
        let radius: Float = 0.38
        guard abs(x) <= Self.halfWidth - radius, abs(z) <= Self.halfDepth - radius else { return false }
        return !Self.obstacles.contains {
            abs(x - $0.x) < $0.width / 2 + radius && abs(z - $0.z) < $0.depth / 2 + radius
        }
    }

    @discardableResult
    mutating func interact() -> Bool {
        guard canInteract else { return false }
        if carrying { delivered += 1 }
        carrying.toggle()
        return true
    }
}
