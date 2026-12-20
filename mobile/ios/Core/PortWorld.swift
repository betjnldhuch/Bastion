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

struct PortVertex {
    let x, y, z: Float
}

struct PortSurfaceTriangle {
    let a, b, c: PortVertex

    func height(x: Float, z: Float) -> Float? {
        let denominator = (b.z - c.z) * (a.x - c.x) + (c.x - b.x) * (a.z - c.z)
        guard abs(denominator) > 0.000001 else { return nil }
        let u = ((b.z - c.z) * (x - c.x) + (c.x - b.x) * (z - c.z)) / denominator
        let v = ((c.z - a.z) * (x - c.x) + (a.x - c.x) * (z - c.z)) / denominator
        let w = 1 - u - v
        guard u >= -0.00001, v >= -0.00001, w >= -0.00001 else { return nil }
        return a.y * u + b.y * v + c.y * w
    }
}

struct PortRamp: Decodable {
    let x, z, width, depth, height: Float

    // A single triangle mesh supplies both the rendered surface and ground collision.
    var vertices: [PortVertex] {
        let w = width / 2, d = depth / 2
        return [PortVertex(x:x-w,y:0,z:z-d), PortVertex(x:x+w,y:0,z:z-d),
                PortVertex(x:x-w,y:height,z:z), PortVertex(x:x+w,y:height,z:z),
                PortVertex(x:x-w,y:0,z:z+d), PortVertex(x:x+w,y:0,z:z+d)]
    }

    static let indices: [Int32] = [0,2,1,1,2,3,2,4,3,3,4,5]

    func surface(x px: Float, z pz: Float) -> Float {
        guard abs(px - x) <= width / 2, abs(pz - z) <= depth / 2 else { return 0 }
        let points = vertices
        var result: Float = 0
        for i in stride(from: 0, to: Self.indices.count, by: 3) {
            let tri = PortSurfaceTriangle(a: points[Int(Self.indices[i])],
                b: points[Int(Self.indices[i+1])], c: points[Int(Self.indices[i+2])])
            if let h = tri.height(x: px, z: pz) { result = max(result,h) }
        }
        return result
    }
}

struct PortMap: Decodable {
    let version: Int
    let halfWidth, halfDepth: Float
    let spawn, pickup, delivery: PortPoint
    let objects: [PortMapObject]
    var ramps: [PortRamp]? = nil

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
        guard (map.ramps ?? []).count <= 32 else { throw Invalid.invalidMap }
        for ramp in map.ramps ?? [] {
            guard ramp.x.isFinite, ramp.z.isFinite, (1...20).contains(ramp.width),
                  (2...30).contains(ramp.depth), (0.1...1.5).contains(ramp.height),
                  ramp.height * 2 / ramp.depth <= 0.5,
                  abs(ramp.x) + ramp.width / 2 <= map.halfWidth,
                  abs(ramp.z) + ramp.depth / 2 <= map.halfDepth,
                  !map.objects.contains(where: { $0.solid && abs($0.x-ramp.x) < ($0.width+ramp.width)/2
                      && abs($0.z-ramp.z) < ($0.depth+ramp.depth)/2 }) else { throw Invalid.invalidMap }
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

    func ground(x: Float, z: Float) -> Float {
        (ramps ?? []).map { $0.surface(x: x, z: z) }.max() ?? 0
    }

    func isWalkable(x: Float, z: Float, radius: Float = 0.38, feet: Float = 0) -> Bool {
        guard x.isFinite, z.isFinite,
              abs(x) <= halfWidth - radius, abs(z) <= halfDepth - radius else { return false }
        return !objects.contains {
            $0.solid && feet < $0.baseY + $0.height && abs(x - $0.x) < $0.width / 2 + radius && abs(z - $0.z) < $0.depth / 2 + radius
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

// Bundled assets only: no arbitrary file paths or remote resource downloads.
enum PortAssets {
    static func data(_ name: String, extension ext: String, maxBytes: Int) throws -> Data {
        #if SWIFT_PACKAGE
        let url = Bundle.module.url(forResource: name, withExtension: ext, subdirectory: "Maps")
        #else
        let url = Bundle.main.url(forResource: name, withExtension: ext)
        #endif
        guard let url else { throw PortMap.Invalid.missingResource }
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size > 0, size <= maxBytes else { throw PortMap.Invalid.invalidMap }
        let data = try Data(contentsOf: url)
        guard data.count <= maxBytes else { throw PortMap.Invalid.invalidMap }
        return data
    }
}

struct PortMesh: Decodable {
    let version: Int
    let positions, uv: [Float]
    let indices: [UInt32]

    static func decode(_ data: Data) throws -> PortMesh {
        guard data.count <= 2 * 1024 * 1024 else { throw PortMap.Invalid.invalidMap }
        let mesh = try JSONDecoder().decode(Self.self, from: data)
        let count = mesh.positions.count / 3
        guard mesh.version == 1, (3...20000).contains(count), mesh.positions.count == count * 3,
              mesh.uv.count == count * 2, (3...120000).contains(mesh.indices.count),
              mesh.indices.count.isMultiple(of: 3),
              mesh.positions.allSatisfy({ $0.isFinite && abs($0) <= 100 }),
              mesh.uv.allSatisfy({ $0.isFinite && abs($0) <= 100 }),
              mesh.indices.allSatisfy({ $0 < UInt32(count) }) else {
            throw PortMap.Invalid.invalidMap
        }
        return mesh
    }

    static func roof() throws -> PortMesh {
        try decode(PortAssets.data("warehouse-roof.mesh", extension: "json", maxBytes: 2 * 1024 * 1024))
    }
}

struct PortTexture {
    let width, height: Int
    let rgba: [UInt8]

    // Small, intentionally restricted P3 texture format for our own assets.
    static func decode(_ data: Data) throws -> PortTexture {
        guard data.count <= 1024 * 1024, let text = String(data: data, encoding: .utf8) else {
            throw PortMap.Invalid.invalidMap
        }
        let words = text.split(whereSeparator: { $0.isWhitespace })
        guard words.count >= 4, words[0] == "P3", let w = Int(words[1]), let h = Int(words[2]),
              (1...256).contains(w), (1...256).contains(h), words[3] == "255",
              words.count == 4 + w * h * 3 else { throw PortMap.Invalid.invalidMap }
        var rgba: [UInt8] = []
        rgba.reserveCapacity(w * h * 4)
        for i in 0..<(w*h) {
            for j in 0..<3 {
                guard let channel = UInt8(words[4 + i * 3 + j]) else { throw PortMap.Invalid.invalidMap }
                rgba.append(channel)
            }
            rgba.append(255)
        }
        return PortTexture(width: w, height: h, rgba: rgba)
    }

    static func roof() throws -> PortTexture {
        try decode(PortAssets.data("roof-metal", extension: "ppm", maxBytes: 1024 * 1024))
    }
}

struct PortSector: Hashable {
    let x, z: Int
    init(x: Int, z: Int) { self.x = x; self.z = z }
    init(point: PortPoint) {
        x = Int(floor(point.x / 16))
        z = Int(floor(point.z / 16))
    }
    func distance(to other: PortSector) -> Int { max(abs(x - other.x), abs(z - other.z)) }
}

struct PortStreamingIndex {
    let groups: [PortSector: [PortMapObject]]

    init(map: PortMap) {
        groups = Dictionary(grouping: map.objects) { PortSector(point: PortPoint(x: $0.x, z: $0.z)) }
    }

    // Keep an extra sector of hysteresis to avoid repeated load/unload at a border.
    func visible(near point: PortPoint, previous: Set<PortSector>) -> Set<PortSector> {
        guard point.x.isFinite, point.z.isFinite, abs(point.x) <= 10000, abs(point.z) <= 10000 else { return [] }
        let center = PortSector(point: point)
        return Set(groups.keys.filter { sector in
            // Preserve large models that overlap the active region even if their center lies outside it.
            let distance = sector.distance(to: center)
            let reach = groups[sector]?.map { Int(ceil(max($0.width, $0.depth) / 32)) }.max() ?? 0
            return distance <= 2 + reach + (previous.contains(sector) ? 1 : 0)
        })
    }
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
        elevation = map.ground(x: map.spawn.x, z: map.spawn.z)
    }
    private(set) var carrying = false
    private(set) var delivered = 0
    private(set) var yaw: Float = 0
    private(set) var elevation: Float = 0
    private(set) var verticalSpeed: Float = 0
    private(set) var grounded = true
    private(set) var driving = false
    private(set) var vehiclePosition = PortPoint(x: 3, z: 7)
    private(set) var vehicleYaw: Float = 0
    private(set) var vehicleSpeed: Float = 0

    var target: PortPoint { carrying ? map.delivery : map.pickup }
    var canInteract: Bool { !driving && grounded && position.distance(to: target) < 1.65 }
    var canUseVehicle: Bool { driving ? abs(vehicleSpeed) < 0.3 : (!carrying && grounded && position.distance(to: vehiclePosition) < 2.6) }

    mutating func move(input: PortPoint, seconds: Float) {
        guard input.x.isFinite, input.z.isFinite, seconds.isFinite, seconds > 0 else { return }
        let dt = min(seconds, 0.08)
        let length = hypot(input.x, input.z)
        guard length.isFinite else { return }
        if driving {
            drive(input: input, length: length, seconds: dt)
            return
        }
        if length > 0.07 {
            let distance = dt * (carrying ? 3.1 : 4.2) / max(1, length)
            // Substeps prevent crossing thin colliders at low frame rates.
            let steps = max(1, Int(ceil(hypot(input.x * distance, input.z * distance) / 0.08)))
            for _ in 0..<steps {
                let x = position.x + input.x * distance / Float(steps)
                let z = position.z + input.z * distance / Float(steps)
                if canStep(x: x, z: position.z) { position.x = x }
                if canStep(x: position.x, z: z) { position.z = z }
                if grounded {
                    let ground = map.ground(x: position.x, z: position.z)
                    if abs(elevation-ground) <= 0.16 { elevation = ground }
                }
            }
            yaw = atan2(-input.x, -input.z)
        }
        let ground = map.ground(x: position.x, z: position.z)
        // Solid boxes may support the avatar only when descending from above.
        let surface = map.objects.filter {
            $0.solid && abs(position.x-$0.x) <= $0.width/2 + 0.38 && abs(position.z-$0.z) <= $0.depth/2 + 0.38
                && elevation >= $0.baseY + $0.height - 0.001
        }.map { $0.baseY + $0.height }.max() ?? ground
        let floor = max(ground, surface)
        if grounded && elevation > floor + 0.001 { grounded = false }
        if !grounded {
            verticalSpeed -= 9.81 * dt
            elevation += verticalSpeed * dt
            if elevation <= floor {
                elevation = floor
                verticalSpeed = 0
                grounded = true
            }
        } else { elevation = floor }
    }

    private func canStep(x: Float, z: Float) -> Bool {
        let ground = map.ground(x: x, z: z)
        return ground <= elevation + (grounded ? 0.16 : 0)
            && map.isWalkable(x: x, z: z, feet: elevation)
    }

    @discardableResult
    mutating func jump() -> Bool {
        guard grounded, !carrying, !driving else { return false }
        grounded = false
        verticalSpeed = 4.4
        return true
    }

    @discardableResult
    mutating func toggleVehicle() -> Bool {
        guard canUseVehicle else { return false }
        if driving {
            for offset in [PortPoint(x: 1.7,z: 0), PortPoint(x: -1.7,z: 0),
                           PortPoint(x: 0,z: 1.7), PortPoint(x: 0,z: -1.7)] {
                let x = vehiclePosition.x + offset.x, z = vehiclePosition.z + offset.z
                if map.isWalkable(x: x, z: z) {
                    position = PortPoint(x: x, z: z)
                    elevation = map.ground(x: x, z: z)
                    vehicleSpeed = 0
                    driving = false
                    return true
                }
            }
            return false
        }
        guard map.isWalkable(x: vehiclePosition.x, z: vehiclePosition.z, radius: 1.2) else { return false }
        driving = true
        position = vehiclePosition
        elevation = map.ground(x: position.x, z: position.z)
        vehicleSpeed = 0
        return true
    }

    private mutating func drive(input: PortPoint, length: Float, seconds dt: Float) {
        let target = length > 0.07 ? min(1, length) * 6 : 0
        vehicleSpeed += min(3 * dt, max(-7 * dt, target - vehicleSpeed))
        if length > 0.07 { vehicleYaw = atan2(-input.x, -input.z) }
        advanceVehicle(seconds: dt)
    }

    mutating func drive(buttons: DriveInput, seconds: Float) {
        guard driving, seconds.isFinite, seconds > 0 else { return }
        let dt = min(seconds, 0.08)
        let throttle = Float(buttons.throttle)
        let braking = throttle * vehicleSpeed < 0
        let target: Float = braking ? 0 : (throttle < 0 ? -3 : throttle * 6)
        let step: Float = (braking ? 9 : throttle == 0 ? 5 : 3) * dt
        vehicleSpeed += min(step, max(-step, target - vehicleSpeed))
        // Positive yaw turns towards negative X in the port coordinate system.
        vehicleYaw -= Float(buttons.steering) * vehicleSpeed * dt * 0.38
        advanceVehicle(seconds: dt)
    }

    private mutating func advanceVehicle(seconds dt: Float) {
        let distance = vehicleSpeed * dt
        let steps = max(1, Int(ceil(abs(distance) / 0.08)))
        for _ in 0..<steps {
            let x = vehiclePosition.x - sin(vehicleYaw) * distance / Float(steps)
            let z = vehiclePosition.z - cos(vehicleYaw) * distance / Float(steps)
            let ground = map.ground(x: x, z: z)
            if map.isWalkable(x: x, z: z, radius: 1.2) && abs(ground - elevation) <= 0.12 {
                vehiclePosition = PortPoint(x: x, z: z)
                elevation = ground
            } else { vehicleSpeed = 0; break }
        }
        position = vehiclePosition
        yaw = vehicleYaw
    }

    @discardableResult
    mutating func interact() -> Bool {
        guard canInteract else { return false }
        if carrying { delivered += 1 }
        carrying.toggle()
        return true
    }
}
