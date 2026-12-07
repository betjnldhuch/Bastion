import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

struct RoleplayEndpoint: Hashable {
    let url: URL
    init?(_ text: String) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var parts = URLComponents(string: value), parts.scheme?.lowercased() == "https",
              let host = parts.host, !host.isEmpty, parts.user == nil, parts.password == nil,
              parts.query == nil, parts.fragment == nil, parts.path.isEmpty || parts.path == "/",
              parts.port.map({ (1...65535).contains($0) }) ?? true else { return nil }
        parts.scheme = "https"
        parts.path = ""
        guard let parsed = parts.url else { return nil }
        url = parsed
    }

    static func catalog(_ text: String) -> [String: RoleplayEndpoint] {
        var result: [String: RoleplayEndpoint] = [:]
        for line in Catalog.lines(text) {
            let entry = line.split(separator: "=", maxSplits: 1)
            guard entry.count == 2, entry[0].trimmingCharacters(in: .whitespaces).lowercased() == "ios" else { continue }
            let pair = entry[1].split(separator: "|", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard pair.count == 2, let split = pair[0].lastIndex(of: ":"),
                  let game = ServerEndpoint(host: String(pair[0][..<split]), port: String(pair[0][pair[0].index(after: split)...])),
                  let endpoint = RoleplayEndpoint(pair[1]) else { continue }
            result[game.address] = endpoint
        }
        return result
    }
}

struct GameDialog: Decodable {
    let id, revision, style: Int
    let title, body, first, second: String
    var isList: Bool { [2, 4, 5].contains(style) }
    var rows: [String] {
        var result = body.components(separatedBy: "\n")
        if result.last == "" { result.removeLast() }
        if style == 5 && !result.isEmpty { result.removeFirst() }
        return result
    }
    var listHeader: String? { style == 5 ? body.components(separatedBy: "\n").first : nil }
    var isTable: Bool { style == 4 || style == 5 }
    var isInventory: Bool {
        style == 5 && title.hasPrefix("Сумка") && columns.first == "Вещь"
    }
    var columns: [String] { listHeader?.components(separatedBy: "\t") ?? [] }
    func cells(at row: Int) -> [String] {
        guard rows.indices.contains(row) else { return [] }
        return rows[row].components(separatedBy: "\t")
    }

    // hud.inc sends a hidden dialog. It updates the panel and must not block play.
    var isStatusPanel: Bool { title == "[hud]" || title.hasPrefix("[hud]") }

    // ui.inc: caption "[ui:NAME]", JSON object in the body. Same names as Android.
    var customWindowName: String? {
        guard title.hasPrefix("[ui:"), let end = title.firstIndex(of: "]") else { return nil }
        let start = title.index(title.startIndex, offsetBy: 4)
        guard end > start else { return nil }
        let name = String(title[start..<end])
        guard name.range(of: "^[A-Za-z][A-Za-z0-9_-]{0,31}$", options: .regularExpression) != nil else { return nil }
        return name
    }
}

// The same payload consumed by BastionUI.open on Android and PC.
struct SharedDialogPayload: Encodable {
    let window: String
    let button1, button2: String
    let data: Payload

    struct Content: Encodable {
        let style: Int
        let caption, text: String
    }

    enum Payload: Encodable {
        case samp(Content)
        case jsonText(String)

        func encode(to encoder: Encoder) throws {
            switch self {
            case .samp(let content):
                try content.encode(to: encoder)
            case .jsonText(let text):
                var container = encoder.singleValueContainer()
                try container.encode(text)
            }
        }
    }

    init(_ dialog: GameDialog) {
        button1 = dialog.first
        button2 = dialog.second
        if let name = dialog.customWindowName {
            window = name
            data = .jsonText(dialog.body.isEmpty ? "{}" : dialog.body)
        } else {
            window = "samp"
            data = .samp(Content(style: dialog.style, caption: dialog.title, text: dialog.body))
        }
    }

    static func canPresent(_ dialog: GameDialog) -> Bool {
        if dialog.isStatusPanel { return false }
        if dialog.customWindowName != nil {
            guard dialog.body.utf8.count <= 65536, let raw = dialog.body.data(using: .utf8),
                  let object = try? JSONSerialization.jsonObject(with: raw),
                  object is [String: Any] else { return false }
            return true
        }
        // Account passwords and free text stay on the native form until the
        // server actually sends them as [ui:] windows.
        return [0, 2, 4, 5].contains(dialog.style) &&
            dialog.body.utf8.count <= 65536 && !dialog.isInventory
    }

    static func validResponse(button: Int, row: Int, text: String, dialog: GameDialog) -> Bool {
        guard button == 0 || button == 1, text.utf8.count <= 512,
              !text.unicodeScalars.contains(where: { $0.value == 0 }) else { return false }
        if dialog.customWindowName != nil {
            return row == -1 || (0...32766).contains(row)
        }
        if button == 0 { return row == -1 || (dialog.isList && dialog.rows.indices.contains(row)) }
        return dialog.isList ? dialog.rows.indices.contains(row) : row == -1
    }
}

enum InventoryIcon {
    // Shared with the Android/PC inventory artwork in the repository.
    static func asset(for name: String) -> String? {
        switch name.lowercased() {
        case "бургер": return "burger"
        case "хот-дог": return "hotdog"
        case "аптечка": return "medkit"
        case "ремкомплект": return "repair_kit"
        case "пицца": return "pizza"
        case "вода": return "water"
        case "пиво": return "beer"
        case "сигареты": return "cigarettes"
        case "бинт": return "bandage"
        case "цветы": return "flowers"
        case "игральные кости": return "dice"
        case "маска": return "mask"
        case "материалы": return "materials"
        case "семена конопли": return "seeds"
        case "марихуана": return "weed"
        case "кокаин": return "cocaine"
        case "рыба": return "fish"
        case "домкрат": return "jack"
        case "паспорт": return "passport"
        case "медкарта": return "medcard"
        case "лицензии": return "licenses"
        case "канистра бензина": return "canister"
        default: return name.lowercased().hasPrefix("одежда:") ? "outfit" : nil
        }
    }

    static func symbol(for name: String) -> String {
        switch name.lowercased() {
        case "бургер", "хот-дог", "пицца": return "fork.knife"
        case "вода", "пиво": return "waterbottle"
        case "аптечка", "бинт": return "cross.case"
        case "ремкомплект", "домкрат": return "wrench.and.screwdriver"
        case "цветы": return "leaf"
        case "игральные кости": return "die.face.5"
        case "маска": return "theatermasks"
        case "материалы": return "shippingbox"
        case "семена конопли", "марихуана": return "leaf"
        case "рыба": return "fish"
        case "паспорт", "медкарта", "лицензии", "выписка из тира": return "doc.text"
        case "канистра бензина": return "fuelpump"
        default: return name.lowercased().hasPrefix("одежда:") ? "tshirt" : "shippingbox"
        }
    }
}

// Original low-poly stand-ins; IDs select a silhouette, not imported GTA assets.
enum VehicleSilhouette: String {
    case sedan, sports, truck, bus, motorcycle, boat, aircraft

    init(model: Int) {
        switch model {
        case 411, 415, 429, 451, 477, 480, 494, 502, 503, 506, 541, 555, 558, 559, 560, 562, 565, 587, 602, 603:
            self = .sports
        case 403, 408, 414, 422, 433, 443, 455, 456, 478, 482, 498, 499, 514, 515, 524, 525, 530, 531, 532, 543, 552, 578, 582, 588, 600, 609:
            self = .truck
        case 431, 437: self = .bus
        case 448, 461, 462, 463, 468, 471, 481, 509, 510, 521, 522, 523, 581, 586:
            self = .motorcycle
        case 430, 446, 452, 453, 454, 472, 473, 484, 493, 595: self = .boat
        case 417, 425, 447, 460, 464, 465, 469, 476, 487, 488, 497, 511, 512, 513, 519, 520, 548, 553, 563, 577, 592, 593:
            self = .aircraft
        default: self = .sedan
        }
    }
}

struct NearbyVehicle: Decodable {
    let id, model: Int
    let x, y, z, angle: Double
    let occupied: Bool?
    let health: Double?

    func distance(from world: WorldSnapshot) -> Double? {
        guard isValid else { return nil }
        let d = hypot(hypot(x-world.x, y-world.y), z-world.z)
        return d.isFinite && d <= 81 ? d : nil
    }

    var heading: Float {
        Float(angle.truncatingRemainder(dividingBy: 360) * .pi / 180)
    }

    var isValid: Bool {
        (0...65535).contains(id) && (400...611).contains(model)
            && [x,y,z,angle].allSatisfy { $0.isFinite }
    }
}

struct NearbyPlayer: Decodable {
    let name: String
    let x, y: Double
    let z: Double?
    let heading: Double?
    let skin, vehicleID, seat: Int?
}

// A local floating origin avoids large world coordinates in the renderer.
// open.mp Z is vertical; SceneKit Y is vertical and north points towards -Z.
struct LocalWorldPoint: Equatable {
    static let visibleRadius = 81.0
    let x, y, z: Float

    init?(player: NearbyPlayer, relativeTo world: WorldSnapshot) {
        self.init(x: player.x, y: player.y, z: player.z ?? world.z, relativeTo: world)
    }

    init?(waypoint: GPSWaypoint, relativeTo world: WorldSnapshot) {
        self.init(x: waypoint.x, y: waypoint.y, z: waypoint.z, relativeTo: world)
    }

    init?(vehicle: NearbyVehicle, relativeTo world: WorldSnapshot) {
        guard vehicle.isValid else { return nil }
        self.init(x: vehicle.x, y: vehicle.y, z: vehicle.z, relativeTo: world)
    }

    private init?(x: Double, y: Double, z: Double, relativeTo world: WorldSnapshot) {
        let dx = x - world.x
        let dy = z - world.z
        let dz = world.y - y
        guard dx.isFinite, dy.isFinite, dz.isFinite,
              hypot(hypot(dx, dy), dz) <= Self.visibleRadius else { return nil }
        self.x = Float(dx)
        self.y = Float(dy)
        self.z = Float(dz)
    }
}

struct GPSWaypoint: Decodable {
    let x, y, z: Double

    // Bearing uses the same north-up convention as the existing radar.
    func offset(from world: WorldSnapshot) -> (east: Double, north: Double)? {
        let east = x - world.x, north = y - world.y
        guard east.isFinite, north.isFinite, z.isFinite,
              abs(east) <= 100000, abs(north) <= 100000 else { return nil }
        return (east, north)
    }

    func distance(from world: WorldSnapshot) -> Double? {
        guard let delta = offset(from: world), world.z.isFinite else { return nil }
        let distance = hypot(hypot(delta.east, delta.north), z-world.z)
        return distance.isFinite ? distance : nil
    }

    func bearing(from world: WorldSnapshot) -> Double? {
        guard let delta = offset(from: world), hypot(delta.east, delta.north) > 0.01 else { return nil }
        return (atan2(delta.east, delta.north) * 180 / .pi + 360).truncatingRemainder(dividingBy: 360)
    }
}

struct GameCheckpoint: Decodable {
    let x, y, z, radius: Double
    let inside: Bool

    var waypoint: GPSWaypoint { GPSWaypoint(x: x, y: y, z: z) }

    func distance(from world: WorldSnapshot) -> Double? {
        guard radius.isFinite, radius > 0 else { return nil }
        return waypoint.distance(from: world)
    }
}

// Same north-up world extent as forum/static/map.js and the 12x12 radar tiles.
struct BastionMapProjection {
    static let minimum = -3000.0
    static let maximum = 3000.0
    static let extent = maximum - minimum

    static func normalized(x: Double, y: Double) -> (u: Double, v: Double)? {
        guard x.isFinite, y.isFinite, (minimum...maximum).contains(x),
              (minimum...maximum).contains(y) else { return nil }
        return ((x-minimum)/extent, (maximum-y)/extent)
    }

    static func world(u: Double, v: Double) -> (x: Double, y: Double)? {
        guard u.isFinite, v.isFinite, (0...1).contains(u), (0...1).contains(v) else { return nil }
        return (minimum+u*extent, maximum-v*extent)
    }
}

struct VehicleControlState: Decodable {
    let canEnterPassenger: Bool?
    let seat: Int?
    let canEnter: Bool
    let vehicleID: Int?
    let canControl: Bool
}

struct WorldSnapshot: Decodable {
    let nick: String
    let spawned: Bool
    let x, y, z: Double
    let dialog: GameDialog?
    let messages: [String]
    let nearby: [NearbyPlayer]
    let sequence: Int
    let canKey: Bool?
    let canMove: Bool?
    let testWalking: Bool?
    var walkingAvailable: Bool { canMove ?? testWalking ?? false }
    let health, armour: Double?
    let vehicles: [NearbyVehicle]?
    let gps: GPSWaypoint?
    let checkpoint, raceCheckpoint: GameCheckpoint?
    let virtualWorld, interior: Int?
    let drive: VehicleControlState?
    let testDrive: VehicleControlState?
    var vehicleControl: VehicleControlState? { drive ?? testDrive }
    let heading: Double?
    let skin: Int?

    var usesOutdoorMap: Bool {
        virtualWorld == 0 && interior == 0 && BastionMapProjection.normalized(x: x, y: y) != nil
    }

    // The hidden [hud] dialog is a status update, not a window the player must answer.
    var interaction: GameDialog? {
        guard let dialog, !dialog.isStatusPanel else { return nil }
        return dialog
    }

    var nearestVehicles: [NearbyVehicle] {
        var seen = Set<Int>()
        return (vehicles ?? []).compactMap { car -> (NearbyVehicle, Double)? in
            guard let distance = car.distance(from: self), seen.insert(car.id).inserted else { return nil }
            return (car, distance)
        }.sorted { a, b in
            a.1 == b.1 ? a.0.id < b.0.id : a.1 < b.1
        }.prefix(48).map { $0.0 }
    }
}

enum RoleplayShortcut: String, CaseIterable {
    case inventory = "/invlist"
    case stats = "/stats"
    case gps = "/gps"
    case quest = "/quest"
    case cars = "/cars"
    case passport = "/passport"
    case licenses = "/licenses"
    case help = "/help"

    var title: String {
        switch self {
        case .inventory: return "Сумка"
        case .stats: return "Персонаж"
        case .gps: return "GPS"
        case .quest: return "Задания"
        case .cars: return "Транспорт"
        case .passport: return "Паспорт"
        case .licenses: return "Лицензии"
        case .help: return "Помощь"
        }
    }

    var icon: String {
        switch self {
        case .inventory: return "backpack"
        case .stats: return "person.crop.circle"
        case .gps: return "location"
        case .quest: return "list.bullet.clipboard"
        case .cars: return "car"
        case .passport: return "person.text.rectangle"
        case .licenses: return "creditcard"
        case .help: return "questionmark.circle"
        }
    }
}

struct JoinRequest: Encodable { let nick, serverPassword, installation: String }
struct EmptyRequest: Encodable { }
struct DialogRequest: Encodable {
    let id, revision, sequence, row: Int
    let accepted: Bool
    let text: String
}
enum InteractionKey: String, Encodable, CaseIterable {
    case alt = "Alt", horn = "H", secondary = "F", yes = "Y", no = "N"
}
struct KeyRequest: Encodable { let key: InteractionKey; let sequence: Int }
struct ChatRequest: Encodable { let text: String; let sequence: Int }
// Screen stick uses x right / z down; open.mp uses x east / y north.
struct WalkIntent: Equatable {
    let dx, dy: Double
    init?(x: Double, down: Double) {
        let magnitude = hypot(x,down)
        guard magnitude.isFinite, magnitude > 0.12 else { return nil }
        let divisor = max(1,magnitude)
        dx = x/divisor
        dy = -down/divisor
    }
}

enum PlayerOrientation {
    static func radians(_ heading: Double?) -> Float? {
        guard let heading, heading.isFinite else { return nil }
        return Float(heading.truncatingRemainder(dividingBy:360) * .pi / 180)
    }
}

struct MoveRequest: Encodable { let dx, dy: Double; let sequence: Int }
struct DriveRequest: Encodable { let action: String; let dx, dy: Double; let sequence: Int }
struct GameLogin: Decodable { let token: String; let state: WorldSnapshot }
struct EmptyResponse: Decodable { }
struct GameFailure: Error, LocalizedError {
    let code: Int
    let text: String
    var errorDescription: String? { text }
}

private final class SameServer: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

final class RoleplayAPI {
    let endpoint: RoleplayEndpoint
    private let session: URLSession
    init(_ endpoint: RoleplayEndpoint) {
        self.endpoint = endpoint
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForRequest = 8
        config.timeoutIntervalForResource = 12
        session = URLSession(configuration: config, delegate: SameServer(), delegateQueue: nil)
    }
    deinit { session.invalidateAndCancel() }

    func post<Body: Encodable, Output: Decodable>(_ operation: String, token: String? = nil,
                                                  body: Body, as: Output.Type) async throws -> Output {
        let base = endpoint.url.appendingPathComponent("bastion/v1")
        var request = URLRequest(url: base.appendingPathComponent(operation))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let token { request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
        request.httpBody = try JSONEncoder().encode(body)
        #if canImport(Darwin)
        let (data, response) = try await session.data(for: request)
        #else
        // FoundationNetworking on older Linux Swift releases lacks this async overload.
        let (data, response): (Data, URLResponse) = try await withCheckedThrowingContinuation { continuation in
            session.dataTask(with: request) { data, response, error in
                if let error { continuation.resume(throwing: error) }
                else if let data, let response { continuation.resume(returning: (data, response)) }
                else { continuation.resume(throwing: URLError(.badServerResponse)) }
            }.resume()
        }
        #endif
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        guard http.statusCode == 200 else {
            let result = try? JSONDecoder().decode([String:String].self, from: data)
            throw GameFailure(code: http.statusCode, text: result?["error"] ?? "Сервер вернул HTTP \(http.statusCode).")
        }
        return try JSONDecoder().decode(Output.self, from: data)
    }
}
