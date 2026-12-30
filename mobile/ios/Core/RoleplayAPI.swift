import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif
#if canImport(CryptoKit)
import CryptoKit
#endif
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

struct RoleplayLogin {
    private let storageKey: String
    private let defaults: UserDefaults
    private let published: RoleplayEndpoint?
    let requiresPassword: Bool
    let initialAddress: String
    var password = ""
    var address: String {
        didSet {
            if address != oldValue { password = "" }
        }
    }

    init(server: GameServer, published: RoleplayEndpoint?, requiresPassword: Bool,
         defaults: UserDefaults = .standard) {
        // The caller supplies the effective game address, including local overrides.
        let key = "roleplay.endpoint." + server.id
        let saved = defaults.string(forKey: key).flatMap { RoleplayEndpoint($0) }
        let initial = (published ?? saved)?.url.absoluteString ?? ""
        self.storageKey = key
        self.defaults = defaults
        self.published = published
        self.requiresPassword = requiresPassword
        self.initialAddress = initial
        self.address = initial
    }

    var automaticEndpoint: RoleplayEndpoint? {
        guard !requiresPassword, password.isEmpty, address == initialAddress else { return nil }
        return published
    }

    var manualEndpoint: RoleplayEndpoint? {
        guard !requiresPassword || !password.isEmpty else { return nil }
        return RoleplayEndpoint(address)
    }

    func rememberSuccessfulJoin(_ endpoint: RoleplayEndpoint) {
        // A catalog address must not turn into a manual fallback if later withdrawn.
        guard published == nil else { return }
        defaults.set(endpoint.url.absoluteString, forKey: storageKey)
    }
}

// accounts.inc sends these two window types via UI_Show. Keep both in
// native secure fields, including when a server sends an invalid payload.
struct AccountWindow {
    private struct Payload: Decodable {
        let name: String
        let min, max: Int?
        let error: String?
    }

    let registering: Bool
    let name: String?
    let error: String?
    let limits: ClosedRange<Int>?
    var heading: String { registering ? "Регистрация" : "Вход" }
    var prompt: String {
        if let limits { return "Придумай пароль от \(limits.lowerBound) до \(limits.upperBound) символов." }
        return registering ? "Придумай пароль для персонажа." : "Введи пароль персонажа."
    }

    init?(_ dialog: GameDialog) {
        guard dialog.style == 3, dialog.title == "[ui:login]" || dialog.title == "[ui:register]" else { return nil }
        registering = dialog.title == "[ui:register]"
        let payload = try? JSONDecoder().decode(Payload.self, from: Data(dialog.body.utf8))
        name = payload?.name
        error = payload?.error
        if registering, let low = payload?.min, let high = payload?.max,
           low > 0, high >= low, high <= 128 {
            limits = low...high
        } else {
            limits = nil
        }
    }
}

// quest.inc uses list indices for actions, not for the displayed steps.
struct QuestWindow: Decodable {
    struct Step: Decodable {
        let key, title, hint: String
        let reward: Int

        init(from decoder: Decoder) throws {
            var fields = try decoder.unkeyedContainer()
            key = try fields.decode(String.self)
            title = try fields.decode(String.self)
            hint = try fields.decode(String.self)
            reward = try fields.decode(Int.self)
        }
    }

    let intro, cur, cnt, need, sum: Int
    let steps: [Step]
}

struct GameDialog: Decodable {
    let id, revision, style: Int
    let title, body, first, second: String
    var isList: Bool { [2, 4, 5].contains(style) }
    var acceptsText: Bool { style == 1 || style == 3 }

    // Match server/ios/network.cpp gameText(..., 128). Never echo a password
    // or change whitespace/case to make an invalid credential fit.
    func inputWarning(_ value: String) -> String? {
        guard acceptsText else { return nil }
        if let account = AccountWindow(self) {
            if value.isEmpty { return "Введи пароль." }
            if let limits = account.limits, !limits.contains(value.unicodeScalars.count) {
                return account.prompt
            }
        }
        if value.unicodeScalars.count > 128 { return "Можно ввести не больше 128 символов." }
        if !value.unicodeScalars.allSatisfy(ChatRequest.supports) {
            return "Есть символы, которые сервер не поддерживает."
        }
        return nil
    }
    var questWindow: QuestWindow? {
        guard style == 2, title == "[ui:quest]", body.utf8.count <= 65536,
              let data = try? JSONDecoder().decode(QuestWindow.self, from: Data(body.utf8)),
              data.steps.indices.contains(data.cur), (0...1).contains(data.intro) else { return nil }
        return data
    }

    var isQuestOptions: Bool {
        style == 2 && title == "Первые шаги" &&
            rows == ["Пропустить это задание (без награды)", "Отказаться от всех заданий"]
    }

    func questConfirmation(row: Int) -> String? {
        let offset: Int
        if isQuestOptions { offset = 0 }
        else if questWindow?.intro == 0 { offset = 1 }
        else { return nil }
        if row == offset { return "Пропустить задание без награды?" }
        if row == offset + 1 { return "Отказаться от всей цепочки заданий?" }
        return nil
    }

    private struct Rules: Decodable { let rules: [[String]] }
    private struct Referral: Decodable { let error: String }
    private struct Gender: Decodable { let items: [String] }

    // Decode only the specific UI_Show formats supported by the native form.
    // Preserve id, revision and style so a stale answer is still rejected.
    var nativePresentation: GameDialog {
        func display(_ heading: String, _ text: String) -> GameDialog {
            GameDialog(id: id, revision: revision, style: style, title: heading,
                       body: text, first: first, second: second)
        }
        switch (style, title) {
        case (0, "[ui:rules]"):
            guard let data = try? JSONDecoder().decode(Rules.self, from: Data(body.utf8)),
                  !data.rules.isEmpty, data.rules.allSatisfy({ $0.count == 2 }) else { return self }
            let lines = data.rules.enumerated().map { index, pair in
                "\(index + 1). \(pair[0])\n\(pair[1])"
            }
            return display("Правила сервера", lines.joined(separator: "\n\n"))
        case (1, "[ui:referral]"):
            guard let data = try? JSONDecoder().decode(Referral.self, from: Data(body.utf8)) else { return self }
            let prompt = "Укажи ник друга в формате Имя_Фамилия или нажми «Пропустить»."
            return display("Кто тебя пригласил?", data.error.isEmpty ? prompt : prompt + "\n\n" + data.error)
        case (2, "[ui:gender]"):
            return display("Выбери пол персонажа", rows.joined(separator: "\n"))
        default: return self
        }
    }

    var rows: [String] {
        if style == 2 && title == "[ui:quest]" {
            guard let questWindow else { return [] }
            return questWindow.intro == 1 ? [first] : [first, "Пропустить задание", "Отказаться от квеста"]
        }
        if style == 2 && title == "[ui:gender]" {
            guard let data = try? JSONDecoder().decode(Gender.self, from: Data(body.utf8)),
                  data.items.count == 2, data.items.allSatisfy({
                      !$0.isEmpty && $0.rangeOfCharacter(from: .newlines) == nil
                  }) else { return [] }
            return data.items
        }
        var result = body.replacingOccurrences(of: "\r", with: "").components(separatedBy: "\n")
        if result.last == "" { result.removeLast() }
        if style == 5 && !result.isEmpty { result.removeFirst() }
        return result
    }
    var listHeader: String? { style == 5 ? body.replacingOccurrences(of: "\r", with: "").components(separatedBy: "\n").first : nil }
    var isTable: Bool { style == 4 || style == 5 }
    // A one-button information table can be dismissed like Escape on PC
    // when filtering has removed every row. Never accept a hidden item.
    var canDismissWithoutSelection: Bool {
        isTable && !isInventory && first == "Закрыть" && second.isEmpty
    }

    var isInventory: Bool {
        style == 5 && title.hasPrefix("Сумка") && columns.first == "Вещь"
    }
    var columns: [String] { listHeader?.components(separatedBy: "\t") ?? [] }
    func cells(at row: Int) -> [String] {
        guard rows.indices.contains(row) else { return [] }
        return rows[row].components(separatedBy: "\t")
    }
}

// Keep the original server indices, including blank rows. Only the header
// of a style-5 table is excluded from the numbering.
struct DialogList {
    let lines: [String]
    let indices: [Int]
    var searchable: Bool { lines.count > 12 }

    init(_ dialog: GameDialog, query: String) {
        let rows = dialog.isList ? dialog.rows : []
        lines = rows
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if term.isEmpty || rows.count <= 12 {
            indices = Array(rows.indices)
        } else {
            indices = rows.indices.filter { index in
                let plain = rows[index].replacingOccurrences(of: #"\{[0-9a-fA-F]{6}\}"#, with: "", options: .regularExpression)
                return plain.replacingOccurrences(of: #"\t+"#, with: " ", options: .regularExpression)
                    .lowercased().contains(term)
            }
        }
    }

    func selected(_ previous: Int) -> Int {
        indices.contains(previous) ? previous : (indices.first ?? -1)
    }
}

// The same payload consumed by BastionUI.open on Android and PC.
struct SharedDialogPayload: Encodable {
    let window = "samp"
    let button1, button2: String
    let data: Content

    struct Content: Encodable {
        let style: Int
        let caption, text: String
    }

    init(_ dialog: GameDialog) {
        button1 = dialog.first
        button2 = dialog.second
        data = Content(style: dialog.style, caption: dialog.title, text: dialog.body)
    }

    static func canPresent(_ dialog: GameDialog) -> Bool {
        // Keep account/password and custom JSON windows native until their
        // complete server capability negotiation has been tested.
        !dialog.isQuestOptions && [0, 2, 4, 5].contains(dialog.style) &&
            !dialog.title.hasPrefix("[ui:") && !dialog.title.hasPrefix("[hud]") &&
            dialog.body.utf8.count <= 65536 && !dialog.isInventory
    }

    static func validResponse(button: Int, row: Int, text: String, dialog: GameDialog) -> Bool {
        guard button == 0 || button == 1, text.utf8.count <= 512,
              !text.unicodeScalars.contains(where: { $0.value == 0 }) else { return false }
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

struct VehiclePaint: Equatable {
    let primary: UInt32?
    let secondary: UInt32?

    // Android vehicleColoursTable.h stores R in the low byte. Here the
    // renderer consumes 0xRRGGBB, independently of the host byte order.
    private static let palette: [UInt32] = [
        0x000000, 0xF5F5F5, 0x2A77A1, 0x840410, 0x263739, 0x86446E, 0xD78E10, 0x4C75B7,
        0xBDBEC6, 0x5E7072, 0x46597A, 0x656A79, 0x5D7E8D, 0x58595A, 0xD6DAD6, 0x9CA1A3,
        0x335F3F, 0x730E1A, 0x7B0A2A, 0x9F9D94, 0x3B4E78, 0x732E3E, 0x691E3B, 0x96918C,
        0x515459, 0x3F3E45, 0xA5A9A7, 0x635C5A, 0x3D4A68, 0x979592, 0x421F21, 0x5F272B,
        0x8494AB, 0x767B7C, 0x646464, 0x5A5752, 0x252527, 0x2D3A35, 0x93A396, 0x6D7A88,
        0x221918, 0x6F675F, 0x7C1C2A, 0x5F0A15, 0x193826, 0x5D1B20, 0x9D9872, 0x7A7560,
        0x989586, 0xADB0B0, 0x848988, 0x304F45, 0x4D6268, 0x162248, 0x272F4B, 0x7D6256,
        0x9EA4AB, 0x9C8D71, 0x6D1822, 0x4E6881, 0x9C9C98, 0x917347, 0x661C26, 0x949D9F,
        0xA4A7A5, 0x8E8C46, 0x341A1E, 0x6A7A8C, 0xAAAD8E, 0xAB988F, 0x851F2E, 0x6F8297,
        0x585853, 0x9AA790, 0x601A23, 0x20202C, 0xA4A096, 0xAA9D84, 0x78222B, 0x0E316D,
        0x722A3F, 0x7B715E, 0x741D28, 0x1E2E32, 0x4D322F, 0x7C1B44, 0x2E5B20, 0x395A83,
        0x6D2837, 0xA7A28F, 0xAFB1B1, 0x364155, 0x6D6C6E, 0x0F6A89, 0x204B6B, 0x2B3E57,
        0x9B9F9D, 0x6C8495, 0x4D8495, 0xAE9B7F, 0x406C8F, 0x1F253B, 0xAB9276, 0x134573,
        0x96816C, 0x64686A, 0x105082, 0xA19983, 0x385694, 0x525661, 0x7F6956, 0x8C929A,
        0x596E87, 0x473532, 0x44624F, 0x730A27, 0x223457, 0x640D1B, 0xA3ADC6, 0x695853,
        0x9B8B80, 0x620B1C, 0x5B5D5E, 0x624428, 0x731827, 0x1B376D, 0xEC6AAE, 0x000000,
        0x177517, 0x210606, 0x125478, 0x452A0D, 0x571E1E, 0x010701, 0x25225A, 0x2C89AA,
        0x8A4DBD, 0x35963A, 0xB7B7B7, 0x464C8D, 0x84888C, 0x817867, 0x817A26, 0x6A506F,
        0x583E6F, 0x8CB972, 0x824F78, 0x6D276A, 0x1E1D13, 0x1E1306, 0x1F2518, 0x2C4531,
        0x1E4C99, 0x2E5F43, 0x1E9948, 0x1E9999, 0x999976, 0x7C8499, 0x992E1E, 0x2C1E08,
        0x142407, 0x993E4D, 0x1E4C99, 0x198181, 0x1A292A, 0x16616F, 0x1B6687, 0x6C3F99,
        0x481A0E, 0x7A7399, 0x746D99, 0x53387E, 0x222407, 0x3E190C, 0x46210E, 0x991E1E,
        0x8D4C8D, 0x805B80, 0x7B3E7E, 0x3C1737, 0x733517, 0x781818, 0x83341A, 0x8E2F1C,
        0x7E3E53, 0x7C6D7C, 0x020C02, 0x072407, 0x163012, 0x16301B, 0x642B4F, 0x368452,
        0x999590, 0x818D96, 0x99991E, 0x7F994C, 0x839292, 0x788222, 0x2B3C99, 0x3A3A0B,
        0x8A794E, 0x0E1F49, 0x15371C, 0x15273A, 0x375775, 0x060820, 0x071326, 0x20394B,
        0x2C5089, 0x15426C, 0x103250, 0x241663, 0x692015, 0x8C8D94, 0x516013, 0x090F02,
        0x8C573A, 0x52888E, 0x995C52, 0x99581E, 0x993A63, 0x998F4E, 0x99311E, 0x0D1842,
        0x521E1E, 0x42420D, 0x4C991E, 0x082A1D, 0x96821D, 0x197F19, 0x3B141F, 0x745217,
        0x893F8D, 0x7E1A6C, 0x0B370B, 0x27450D, 0x071F24, 0x784573, 0x8A653A, 0x732617,
        0x319490, 0x56941D, 0x59163D, 0x1B8A2F, 0x38160B, 0x041804, 0x355D8E, 0x2E3F5B,
        0x561A28, 0x4E0E27, 0x706C67, 0x3B3E42, 0x2E2D33, 0x7B7E7D, 0x4A4442, 0x28344E,
    ]

    init(_ first: Int?, _ second: Int?) {
        func rgb(_ index: Int?) -> UInt32? {
            guard let index, Self.palette.indices.contains(index) else { return nil }
            return Self.palette[index]
        }
        primary = rgb(first)
        secondary = rgb(second)
    }
}

// All distances below are in camera space. Keep the anchor over its player
// even at an edge. A player outside the frame must not leave a floating tag.
struct NameplateFit {
    let scale: Float
    let shift: Float
    private let room: ClosedRange<Float>
    let half: Float

    init?(x: Float, depth: Float, aspect: Float, verticalFOV: Float, width: Float) {
        guard x.isFinite, depth > 0.05, aspect > 0, verticalFOV > 0, verticalFOV < 180,
              width.isFinite, width > 0 else { return nil }
        let edge = depth * tan(verticalFOV * .pi / 360) * aspect
        guard edge.isFinite, abs(x) < edge else { return nil }
        let size = min(Float(0.28), 1.6 * edge / width)
        let limit = max(0, edge * 0.96 - size * width / 2)
        scale = size
        shift = min(limit, max(-limit, x)) - x
        room = (-limit - x)...(limit - x)
        half = size * width / 2
    }

    // Test a short horizontal segment through the label, then verify the
    // original player's head and the proposed centre against the map.
    // A wall through a billboard does not justify moving a hidden name.
    func avoidingWall(contact: (Float) -> Float?, visible: () -> Bool, clear: (Float) -> Bool) -> Float {
        let reach = half + 0.09
        guard shift == 0, reach <= 1.25, let wall = contact(reach),
              wall.isFinite, abs(wall) <= reach, visible() else { return shift }
        let left = wall - reach, right = wall + reach
        func fits(_ offset: Float) -> Bool {
            abs(offset) <= min(1.05, reach + 0.22) && room.contains(offset) && clear(offset)
        }
        // A projecting cornice may cut just past the anchor. Try the
        // shorter shift first and keep the label attached to its owner.
        let first = wall >= 0 ? left : right
        if fits(first) { return first }
        let other = wall >= 0 ? right : left
        return fits(other) ? other : shift
    }
}

#if canImport(SceneKit)
import SceneKit
import QuartzCore
import simd
#if canImport(UIKit)
import UIKit
typealias VehicleTint = UIColor
private typealias VehicleTexture = UIImage
#else
import AppKit
typealias VehicleTint = NSColor
private typealias VehicleTexture = NSImage
#endif

extension WorldSnapshot {
    // Render names after the environment. Old servers use regular depth testing.
    // Never let the glyphs occlude subsequent scene geometry.
    func configureNameplate(_ plate: SCNNode) {
        let useDepth = nameTagLOS ?? true
        if plate.renderingOrder != 100 { plate.renderingOrder = 100 }
        func applyDepth(_ node: SCNNode) {
            guard let material = node.geometry?.firstMaterial else { return }
            if material.readsFromDepthBuffer != useDepth { material.readsFromDepthBuffer = useDepth }
            if material.writesToDepthBuffer { material.writesToDepthBuffer = false }
        }
        applyDepth(plate)
        if let backing = plate.childNode(withName: "nameBackground", recursively: false) {
            if backing.renderingOrder != 99 { backing.renderingOrder = 99 }
            applyDepth(backing)
        }
    }
}

extension VehiclePaint {
    static func paintColor(_ rgb: UInt32) -> VehicleTint {
        VehicleTint(red: CGFloat((rgb >> 16) & 255) / 255,
                green: CGFloat((rgb >> 8) & 255) / 255,
                blue: CGFloat(rgb & 255) / 255, alpha: 1)
    }

    func apply(to body: SCNNode) {
        VehicleFinish(body).update(self)
    }
}

// Geometry is shared by SceneKit clones. Copy only paintable materials once
// per vehicle and retain their original tint for snapshots without colours.
private final class VehicleFinish {
    private struct Slot {
        let surface: SCNMaterialProperty
        let original: Any?
        let primary: Bool
    }
    private var slots: [Slot] = []

    init(_ body: SCNNode) {
        prepare(body)
        body.enumerateChildNodes { part, _ in self.prepare(part) }
    }

    private func prepare(_ part: SCNNode) {
        guard let source = part.geometry,
              source.materials.contains(where: { $0.name == "paint.primary" || $0.name == "paint.secondary" }),
              let geometry = source.copy() as? SCNGeometry else { return }
        geometry.materials = source.materials.map { material in
            guard material.name == "paint.primary" || material.name == "paint.secondary",
                  let local = material.copy() as? SCNMaterial else { return material }
            let surface = material.diffuse.contents is VehicleTexture ? local.multiply : local.diffuse
            slots.append(Slot(surface: surface, original: surface.contents, primary: material.name == "paint.primary"))
            return local
        }
        part.geometry = geometry
    }

    func update(_ paint: VehiclePaint) {
        SCNTransaction.begin()
        SCNTransaction.disableActions = true
        defer { SCNTransaction.commit() }
        for slot in slots {
            if let rgb = slot.primary ? paint.primary : paint.secondary {
                slot.surface.contents = VehiclePaint.paintColor(rgb)
            } else {
                slot.surface.contents = slot.original
            }
        }
    }
}

final class VehicleVisual {
    let model: Int
    let node = SCNNode()
    private var lastHeading: Float?
    private static let linearMotion = CAMediaTimingFunction(name: .linear)
    private(set) var body: SCNNode?
    private(set) var roof: Float = 1
    private(set) var boardingTarget: SCNNode?

    // VehicleVisual owns the label for the whole time boarding is possible.
    // Avoid scanning every car's children on each server snapshot.
    func updateBoardingTarget(eligible: Bool, make: () -> SCNNode) {
        guard eligible else {
            if let boardingTarget {
                boardingTarget.removeFromParentNode()
                self.boardingTarget = nil
            }
            return
        }
        guard boardingTarget == nil else { return }
        let label = make()
        label.name = "boardingTarget"
        label.simdPosition.y = boardingHeight
        node.addChildNode(label)
        boardingTarget = label
    }

    private var boardingHeight: Float { min(4, max(1.05, roof + 0.18)) }

    private var source: SCNNode?
    private var finish: VehicleFinish?
    private var paint: VehiclePaint?

    init(model: Int) {
        self.model = model
        node.name = String(model)
    }

    // The local observer is the vehicle pivot. Animate the map once under
    // the camera, instead of trying to cancel that motion a transaction later.
    // Keep absolute coordinates in ActorMotion for boarding and detaching.
    @discardableResult
    func place(root: SCNNode, world: SCNNode, local: Bool, track: ActorMotion, heading: Float) -> Bool {
        let parent = local ? root : world
        let changed = node.parent !== parent
        let turn = lastHeading != heading
        guard changed || turn || (!local && track.poseChanged) else { return false }
        let target = local ? SIMD3<Float>.zero : track.position
        SCNTransaction.begin()
        if changed {
            SCNTransaction.disableActions = true
            // Cancel animations in the old coordinate space on this node only.
            node.removeAllAnimations()
            node.removeFromParentNode()
            parent.addChildNode(node)
        } else {
            SCNTransaction.animationTimingFunction = Self.linearMotion
            SCNTransaction.animationDuration = track.duration
        }
        if node.simdPosition != target { node.simdPosition = target }
        if changed || turn { PlayerOrientation.turn(node, to: heading) }
        lastHeading = heading
        SCNTransaction.commit()
        return true
    }

    // Keep motion and the boarding label on the same parent while a model
    // streams in. A paint change alone never replaces an imported mesh.
    @discardableResult
    func update(prototype: SCNNode?, paint next: VehiclePaint, fallback: () -> SCNNode) -> Bool {
        guard body == nil || source !== prototype || paint != next else { return false }
        let replace = body == nil || source !== prototype || (prototype == nil && paint?.primary != next.primary)
        if replace {
            let fresh = prototype?.clone() ?? fallback()
            finish = prototype == nil ? nil : VehicleFinish(fresh)
            body?.removeFromParentNode()
            node.addChildNode(fresh)
            // Measure just the vehicle, before any boarding or rider labels.
            // Imported models are Z-up with a rotation on their root.
            let (low, high) = fresh.boundingBox
            var top: Float = -.infinity
            for x in [low.x, high.x] {
                for y in [low.y, high.y] {
                    for z in [low.z, high.z] {
                        let corner = SIMD3<Float>(Float(x), Float(y), Float(z))
                        top = max(top, fresh.simdConvertPosition(corner, to: node).y)
                    }
                }
            }
            roof = top.isFinite ? min(4, max(0.75, top)) : 1
            boardingTarget?.simdPosition.y = boardingHeight
            body = fresh
            source = prototype
        }
        finish?.update(next)
        paint = next
        return replace
    }
}
#endif

struct NearbyVehicle: Decodable {
    let id, model: Int
    let color1, color2: Int?
    var paint: VehiclePaint { VehiclePaint(color1, color2) }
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
    let id: Int?
    let name: String
    let markerVisible: Bool?
    let rgb: UInt32?
    var showsMarker: Bool { markerVisible ?? true }
    var sceneKey: String { id.map { "player:\($0)" } ?? "legacy:\(name)" }
    var displayName: String {
        guard !name.isEmpty else { return "" }
        guard let id, (0..<1000).contains(id) else { return name }
        return "\(name) [\(id)]"
    }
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

    // Filter by the original network snapshot first. Recentring a visible
    // actor must neither reveal an excluded player nor drop a visible one.
    func relative(to origin: Self?) -> Self {
        guard let origin else { return self }
        return Self(x: x - origin.x, y: y - origin.y, z: z - origin.z)
    }

    private init(x: Float, y: Float, z: Float) {
        self.x = x
        self.y = y
        self.z = z
    }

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

// A target received before the last animation finishes includes some of
// the previous displacement. Use the same rule for passing cars and the
// observer, without guessing a position beyond the confirmed packet.
private struct TravelCarry {
    private var direction = SIMD2<Float>.zero
    private var shortRun = false

    mutating func duration(_ delta: SIMD2<Float>, elapsed: TimeInterval, remaining: TimeInterval) -> TimeInterval {
        let aligned = direction.x * delta.x + direction.y * delta.y > 0
        let outstanding = aligned ? max(0, remaining) : 0
        // Lose the old delay when the stream switches to faster updates.
        let carry = outstanding * (shortRun ? 0.50 : 0.90)
        shortRun = outstanding > 0.01
        direction = delta
        return min(0.32, max(0.08, elapsed + carry))
    }
}

// World geometry and stationary objects must move together when the local
// origin shifts. Only remote motion against a fixed origin uses the longer blend.
// Only accepted snapshots advance this clock. A camera frame or a new
// model for the same snapshot must not shorten the next stride.
struct SceneCadence {
    private(set) var last: TimeInterval?
    private(set) var interval: TimeInterval = 0.25
    private var lastMove: TimeInterval?
    private var horizontalEnd: TimeInterval?
    private var rideCarry = TravelCarry()

    // Snapshot coordinates are Z-up. A height correction must not restart
    // the horizontal travel or change the next packet's jump threshold.
    mutating func motion(from previous: SIMD3<Double>?, to current: SIMD3<Double>,
                         at time: TimeInterval, riding: Bool, reset: Bool) -> SceneMotion {
        let moved = previous != current
        let horizontal = previous?.x != current.x || previous?.y != current.y
        let travel = travelTime(at: time)
        var ride: TimeInterval?
        var step: SceneMotion.VehicleStep?
        var remaining: TimeInterval?
        if !reset, moved, !horizontal, let horizontalEnd, time >= (last ?? time), horizontalEnd > time {
            remaining = horizontalEnd - time
        }
        observe(time, reset: reset, moved: horizontal)
        if reset || !riding || !time.isFinite || travel <= 0 || travel > 0.55 {
            rideCarry = TravelCarry()
        } else if horizontal, let previous {
            // Even a very short reply can replace both position animations.
            // Match their clocks independently of the minimum speed sample.
            let delta = SIMD2(Float(current.x - previous.x), Float(current.y - previous.y))
            step = .init(displacement: SIMD2(delta.x, -delta.y), elapsed: travel)
            if travel >= 0.035 {
                // A late position can arrive without any duplicate before it.
                // Use the same elapsed time as the adjacent car, including
                // when the previous translation has already finished.
                ride = rideCarry.duration(delta, elapsed: travel, remaining: (horizontalEnd ?? time) - time)
            } else {
                rideCarry = TravelCarry()
            }
        }
        let scene = SceneMotion(originMoved: moved, reset: reset, interval: interval,
                                riding: riding, rideInterval: ride, remainingTravel: remaining, vehicleStep: step)
        if reset { horizontalEnd = nil }
        else if horizontal { horizontalEnd = time + scene.mapDuration }
        return scene
    }

    // Vehicle positions can update less often than player packets.
    // A repeat must not make a normal displacement look like a jump.
    func travelTime(at time: TimeInterval) -> TimeInterval {
        time - (lastMove ?? last ?? time)
    }

    mutating func observe(_ time: TimeInterval, reset: Bool, moved: Bool = true) {
        guard time.isFinite else { self = Self(); return }
        defer { last = time }
        if moved || reset || lastMove == nil { lastMove = time }
        guard !reset, let last else { interval = 0.25; return }
        let delta = time - last
        if delta > 0.55 || delta < 0 {
            lastMove = time
            interval = 0.25
            return
        }
        guard delta >= 0.035 else { return }
        let bounded = min(0.32, max(0.08, delta))
        interval += (bounded - interval) * 0.5
    }
}

// Bridge the gap between the end of one transform animation and the next
// packet. Repeated positions, HUD refreshes and gestures cannot renew it.
struct MotionRenderWindow {
    private var deadline: TimeInterval?

    mutating func update(_ motion: SceneMotion?, active: Bool, now: TimeInterval) {
        guard active, now.isFinite, motion?.reset != true else { deadline = nil; return }
        guard let motion, motion.originMoved, motion.mapDuration > 0 else { return }
        let duration = min(0.36, motion.mapDuration + 0.08)
        deadline = max(deadline ?? now, now + duration)
    }

    func remaining(at now: TimeInterval) -> TimeInterval {
        guard now.isFinite, let deadline else { return 0 }
        return min(0.36, max(0, deadline - now))
    }
}

struct SceneMotion {
    // Both displacements must span the same pair of samples. A car that
    // skipped a position, overtakes, or crosses the road keeps its own clock.
    struct VehicleStep {
        let displacement: SIMD2<Float> // SceneKit XZ
        let elapsed: TimeInterval

        func matches(_ other: SIMD2<Float>, over seconds: TimeInterval) -> Bool {
            guard abs(seconds - elapsed) < 0.001 else { return false }
            let d = displacement - other
            let travel2 = displacement.x * displacement.x + displacement.y * displacement.y
            // Within 5% of the same travel, with an absolute 20 cm ceiling.
            return d.x * d.x + d.y * d.y <= min(0.04, travel2 * 0.0025)
        }
    }

    let originMoved: Bool
    let reset: Bool

    var interval: TimeInterval? = nil
    var riding = false
    var rideInterval: TimeInterval? = nil
    var remainingTravel: TimeInterval? = nil
    var vehicleStep: VehicleStep? = nil
    var mapDuration: TimeInterval {
        let duration = remainingTravel ?? (riding ? rideInterval ?? interval : interval)
        return reset ? 0 : min(riding ? 0.28 : 0.16, duration ?? 0.10)
    }

    // Only the parent moves with the street. Its children keep absolute
    // SceneKit coordinates, including when a new checkpoint replaces one.
    static func position(x: Double, y: Double, z: Double) -> SIMD3<Float> {
        SIMD3(Float(x), Float(z), Float(-y))
    }

    static func gridCenter(x: Double, y: Double) -> SIMD3<Float> {
        position(x: (x / 5).rounded() * 5, y: (y / 5).rounded() * 5, z: 0)
    }

    func actorDuration(new: Bool, jump: Bool, boarding: Bool = false) -> TimeInterval {
        if new || jump || boarding || reset { return 0 }
        return originMoved ? mapDuration : (interval ?? 0.20)
    }

    static func jumped(from old: SIMD3<Float>, to next: SIMD3<Float>,
                       originShift: SIMD3<Float> = .zero, vehicle: Bool = false,
                       elapsed: TimeInterval = 0) -> Bool {
        // Compare in the same frame. A moving observer can otherwise
        // teleport stationary actors or hide a real jump in the same direction.
        let delta = next - (old + originShift)
        let travel = vehicle && elapsed > 0 && elapsed <= 0.65 ? Float(elapsed * 55 + 1) : 0
        let limit = max(10, travel)
        return delta.x * delta.x + delta.y * delta.y + delta.z * delta.z > limit * limit
    }
}

// Count actual SceneKit draws between confirmed movement samples.
// Do not force redraws to measure them. Idle, paused and loading intervals
// cannot dilute the walking or vehicle report.
struct MotionFrames {
    struct Gap {
        var length: TimeInterval = 0
        var beforeRender: TimeInterval?
        var beforeUpdate: TimeInterval?
        var interpolating: TimeInterval?
        var applyingScene: TimeInterval?
        var updating: TimeInterval? {
            guard let beforeRender, let beforeUpdate else { return nil }
            return beforeRender - beforeUpdate
        }
        var rendering: TimeInterval? { beforeRender.map { length - $0 } }
    }

    struct Sample {
        var frames = 0
        var intervals = 0
        var gaps = 0
        var longGaps = 0
        var seconds: TimeInterval = 0
        var peak = Gap()
        var longest: TimeInterval { peak.length }
        var rate: Double? { seconds >= 1 ? Double(frames) / seconds : nil }

        mutating func add(frames count: Int, seconds duration: TimeInterval, gap: Gap,
                          gaps measured: Int, longGaps delayed: Int) {
            frames += count
            intervals += 1
            gaps += measured
            longGaps += delayed
            seconds += duration
            if gap.length > peak.length { peak = gap }
        }
    }

    private(set) var walking = Sample()
    private(set) var riding = Sample()
    private var previous: (point: SIMD3<Float>, vehicle: Int?, sample: TimeInterval, started: TimeInterval)?
    private var pending = 0
    private var pendingGaps = 0
    private var pendingLongGaps = 0
    private var lastDraw: TimeInterval?
    private var renderStart: TimeInterval?
    private var updateStart: TimeInterval?
    private var peak = Gap()

    // Intersect the wait before updateAtTime with the scheduled movement
    // of the camera origin. A new packet replaces the previous animation.
    // Count only time after the last actual draw, never overlapping twice.
    private var animation: Range<TimeInterval>?
    private var covered: TimeInterval = 0
    private var waitCoverage: TimeInterval?

    // Measure the portion of the wait that *overlaps* application of scene
    // changes on the main thread. This can overlap interpolation as well.
    // A render can begin and even finish before the scene update returns.
    private var applyingSince: TimeInterval?
    private var applied: TimeInterval = 0
    private var waitApplying: TimeInterval?

    private func liveApplication(until now: TimeInterval) -> TimeInterval {
        guard let lastDraw, let applyingSince else { return 0 }
        return max(0, now - max(applyingSince, lastDraw))
    }

    mutating func beginScene(at time: TimeInterval) {
        guard previous != nil, time.isFinite, applyingSince == nil else { return }
        applyingSince = time
    }

    mutating func endScene(at time: TimeInterval) {
        if time.isFinite { applied += liveApplication(until: time) }
        applyingSince = nil
    }

    private func overlap(until end: TimeInterval) -> TimeInterval {
        guard let lastDraw, let animation else { return 0 }
        return max(0, min(animation.upperBound, end) - max(animation.lowerBound, lastDraw))
    }

    mutating func animate(at time: TimeInterval, duration: TimeInterval) {
        guard previous != nil, time.isFinite, duration.isFinite else { return }
        covered += overlap(until: time)
        animation = duration > 0 ? time..<(time + duration) : nil
    }

    mutating func willUpdate(at time: TimeInterval) {
        updateStart = previous != nil && time.isFinite ? time : nil
        waitCoverage = updateStart.map { covered + overlap(until: $0) }
        waitApplying = updateStart.map { applied + liveApplication(until: $0) }
        renderStart = nil
    }

    mutating func willRender(at time: TimeInterval) {
        renderStart = previous != nil && time.isFinite ? time : nil
    }

    mutating func rendered(at time: TimeInterval? = nil) {
        defer {
            renderStart = nil
            updateStart = nil
            waitCoverage = nil
            covered = 0
            waitApplying = nil
            applied = 0
        }
        guard previous != nil else { return }
        pending += 1
        guard let time, time.isFinite else { return }
        // Only commit these counts when the next position confirms motion.
        if let lastDraw, time > lastDraw {
            pendingGaps += 1
            if time - lastDraw > 0.100 { pendingLongGaps += 1 }
        }
        // Keep the two parts of the same peak, never unrelated maxima.
        if let lastDraw, time - lastDraw > peak.length {
            peak = Gap(length: time - lastDraw)
            if let renderStart, (lastDraw...time).contains(renderStart) {
                peak.beforeRender = renderStart - lastDraw
                if let updateStart, (lastDraw...renderStart).contains(updateStart) {
                    peak.beforeUpdate = updateStart - lastDraw
                    peak.interpolating = waitCoverage.map { min($0, updateStart - lastDraw) }
                    peak.applyingScene = waitApplying.map { min($0, updateStart - lastDraw) }
                }
            }
        }
        lastDraw = time
    }

    mutating func pause() {
        pending = 0
        previous = nil
        clearDraw()
        peak = Gap()
    }

    private mutating func clearDraw() {
        pendingGaps = 0
        pendingLongGaps = 0
        lastDraw = nil
        renderStart = nil
        updateStart = nil
        animation = nil
        covered = 0
        waitCoverage = nil
        applyingSince = nil
        applied = 0
        waitApplying = nil
    }

    // The sample identifies duplicates, but the counters span actual
    // renderer observation times. On resume the last packet may be old.
    mutating func observe(point: SIMD3<Float>, vehicle: Int?, at sample: TimeInterval,
                          observedAt clock: TimeInterval? = nil) {
        let now = clock ?? sample
        guard now.isFinite, sample.isFinite, point.x.isFinite, point.y.isFinite, point.z.isFinite
            else { pause(); return }
        if previous?.sample == sample { return }
        // A repeated target during interpolation is not a stop. Keep the
        // pending frames until the next movement confirms the interval.
        if let last = previous, last.vehicle == vehicle, sample > last.sample,
           point == last.point, now >= last.started, animation?.contains(now) == true {
            previous?.sample = sample
            return
        }
        defer {
            pending = 0
            pendingGaps = 0
            pendingLongGaps = 0
            peak = Gap()
            previous = (point, vehicle, sample, now)
        }
        guard let last = previous, last.vehicle == vehicle, sample > last.sample else {
            clearDraw()
            return
        }
        let elapsed = now - last.started
        guard (0.035...0.65).contains(elapsed),
              abs(point.x - last.point.x) + abs(point.z - last.point.z) > 0.002,
              !SceneMotion.jumped(from: last.point, to: point, vehicle: vehicle != nil,
                                  elapsed: elapsed) else {
            clearDraw()
            return
        }
        if vehicle == nil {
            walking.add(frames: pending, seconds: elapsed, gap: peak, gaps: pendingGaps, longGaps: pendingLongGaps)
        } else {
            riding.add(frames: pending, seconds: elapsed, gap: peak, gaps: pendingGaps, longGaps: pendingLongGaps)
        }
    }
}

// The origin tracks the observer. Each actor separately tracks actual
// changes in world space, even if several packets repeat its coordinates.
struct ActorMotion {
    private(set) var position = SIMD3<Float>.zero
    private(set) var duration: TimeInterval = 0
    private(set) var jumped = false
    private(set) var poseChanged = false
    private var changedAt: TimeInterval?
    private var lastHeading: Float?
    // Heading-only updates must not discard an unfinished translation.
    private var moveEnd: TimeInterval = 0
    private var travelCarry = TravelCarry()

    // Even on an unchanged pose, refresh the interpolation clock used
    // by passengers. Only the SceneKit transform transaction can be skipped.
    @discardableResult
    mutating func observe(position target: SIMD3<Float>, time: TimeInterval,
                          scene: SceneMotion, vehicle: Bool, localCar: Bool = false,
                          heading: Float? = nil) -> Bool {
        let elapsed = time - (changedAt ?? time)
        let first = changedAt == nil
        jumped = !first && SceneMotion.jumped(from: position, to: target,
                                              vehicle: vehicle, elapsed: elapsed)
        let reset = scene.reset || first || jumped || elapsed < 0
        let moved = target != position
        let needsPose = reset || moved || heading != lastHeading
        poseChanged = needsPose
        let delta = SIMD2(target.x - position.x, target.z - position.z)
        lastHeading = heading
        let horizontal = delta != .zero
        if reset || horizontal { changedAt = time }
        if reset || moved { position = target }
        if reset || localCar {
            // Keep the turn and the surrounding map on the same clock.
            duration = reset ? 0 : scene.mapDuration
            moveEnd = time
            travelCarry = TravelCarry()
        } else if moved && !horizontal {
            // SceneKit replaces the entire position animation when only Y
            // changes. Finish the active stride at its original time.
            duration = moveEnd > time ? moveEnd - time : (scene.interval ?? 0.20)
        } else if moved && elapsed > 0 && elapsed <= 0.55 {
            let matched = vehicle && scene.vehicleStep?.matches(delta, over: elapsed) == true
            if elapsed >= 0.035 {
                duration = travelCarry.duration(delta, elapsed: elapsed, remaining: moveEnd - time)
            } else {
                travelCarry = TravelCarry()
                duration = scene.interval ?? 0.20
            }
            // Preserve independent world positions and headings. Equal motion
            // must not stretch a convoy just because only the camera caps at 280 ms.
            if matched { duration = scene.mapDuration }
            moveEnd = elapsed >= 0.035 || matched ? time + duration : time
        } else {
            duration = scene.interval ?? 0.20
            if moved {
                moveEnd = time
                travelCarry = TravelCarry()
            }
        }
        return needsPose
    }
}

struct GPSWaypoint: Decodable, Equatable {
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

    func ringRadius(pointsPerMetre: Double) -> Double {
        // Keep the ring visible around the ten-point player arrow on arrival.
        min(18, max(inside ? 13 : 4, radius * pointsPerMetre))
    }

    func distance(from world: WorldSnapshot) -> Double? {
        guard radius.isFinite, radius > 0 else { return nil }
        return waypoint.distance(from: world)
    }
}

// The parent already moves with the observer. Recheck visibility on every
// snapshot, but do not rebuild identical torus geometry while driving.
struct SceneMarkers: Equatable {
    struct Ring: Equatable {
        let position: SIMD3<Float>
        let radius, thickness: Double

        init?(_ checkpoint: GameCheckpoint?, in world: WorldSnapshot) {
            guard let checkpoint, checkpoint.radius.isFinite, checkpoint.radius > 0,
                  checkpoint.radius <= 2 * LocalWorldPoint.visibleRadius,
                  LocalWorldPoint(waypoint: checkpoint.waypoint, relativeTo: world) != nil else { return nil }
            position = SceneMotion.position(x: checkpoint.x, y: checkpoint.y, z: checkpoint.z)
            radius = checkpoint.radius
            thickness = min(checkpoint.inside ? 0.18 : 0.09, checkpoint.radius / 3)
        }
    }

    var gps: SIMD3<Float>?
    var checkpoint, race: Ring?

    init() {}

    init(_ world: WorldSnapshot) {
        if let point = world.visibleGPS, LocalWorldPoint(waypoint: point, relativeTo: world) != nil {
            gps = SceneMotion.position(x: point.x, y: point.y, z: point.z + 0.6)
        }
        checkpoint = Ring(world.checkpoint, in: world)
        race = Ring(world.raceCheckpoint, in: world)
    }
}

// Same north-up world extent as forum/static/map.js and the 12x12 radar tiles.
struct BastionMapProjection {
    static let minimum = -3000.0
    static let maximum = 3000.0
    static let extent = maximum - minimum

    // Clip the whole ray at the first radar edge so a distant marker keeps its bearing.
    static func radarOffset(dx: Double, dy: Double, halfWidth: Double, halfHeight: Double)
        -> (x: Double, y: Double) {
        guard halfWidth > 0, halfHeight > 0, dx.isFinite, dy.isFinite else { return (0, 0) }
        let divisor = max(1, abs(dx) / halfWidth, abs(dy) / halfHeight)
        return (dx / divisor, dy / divisor)
    }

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
    let driverTarget, passengerTarget: Int?

    func target(for command: String) -> Int? {
        switch command {
        case "enter": return driverTarget
        case "enter_passenger": return passengerTarget
        default: return nil
        }
    }
    let canEnterPassenger: Bool?
    let seat: Int?
    let canEnter: Bool
    let vehicleID: Int?
    let canControl: Bool
}

// Read-only state polling uses monotonic time. Never catch up with a burst after
// a slow reply. Mutation and recovery requests have their own timing rules.
struct WorldPollClock {
    private var started: TimeInterval?
    private var finished: TimeInterval?
    private var success = false

    mutating func record(start: TimeInterval, end: TimeInterval, accepted: Bool) {
        started = start
        finished = end
        success = accepted
    }

    func due(interval: TimeInterval, now: TimeInterval) -> Bool {
        guard let started, let finished else { return true }
        guard success && interval < 1 else { return now >= finished + interval }
        return now >= max(started + interval, finished + 0.04)
    }
}

// One immutable list per accepted response. Camera gestures must not re-sort
// the population, change model priority or expose hidden radar markers.
struct WorldStream {
    let sampledAt = ProcessInfo.processInfo.systemUptime
    struct Peer {
        let player: NearbyPlayer
        let key: String
        let point: LocalWorldPoint
        let distanceSquared: Double
        var labelRow = 0
    }
    let peers: [Peer]
    let carPoints: [Int: LocalWorldPoint]
    let currentCar: NearbyVehicle?
    // Peace reports the seat independently of the nearest 48 vehicles.
    // Losing the reference disables pedals, not the seat or the exit action.
    let waitingForVehicle: Bool
    let regionKey: MapRegionKey?
    let companions: [String]
    var companionSummary: String? {
        guard let first = companions.first else { return nil }
        return companions.count == 1 ? first : first + "  +" + String(companions.count - 1)
    }

    // Only the visible vehicle selected by the server can move the camera.
    // The local passenger's own position may trail that vehicle by a packet.
    func observer(in world: WorldSnapshot) -> SIMD3<Double> {
        if let car = currentCar { return SIMD3(car.x, car.y, car.z) }
        return SIMD3(world.x, world.y, world.z)
    }

    let peerKeys: Set<String>
    let cars: [NearbyVehicle]
    let carIDs: Set<Int>
    let models: [StreamedModel]
    let markerCount: Int

    init(_ snapshot: WorldSnapshot? = nil) {
        guard let world = snapshot, world.spawned else {
            peers = []; peerKeys = []; cars = []; carIDs = []; models = []; markerCount = 0
            carPoints = [:]; currentCar = nil; waitingForVehicle = false; regionKey = nil; companions = []
            return
        }
        var seen = Set<String>()
        let nearest = world.nearestVehicles
        currentCar = world.vehicleControl?.vehicleID.flatMap { id in nearest.first { $0.id == id } }
        waitingForVehicle = currentCar == nil && world.drive?.vehicleID != nil &&
            MovementContext(world).mode == .buttons
        regionKey = MapRegionKey(world, observer: currentCar)
        let origin = currentCar.flatMap { LocalWorldPoint(vehicle: $0, relativeTo: world) }
        var points = [Int: LocalWorldPoint](minimumCapacity: nearest.count)
        for car in nearest {
            points[car.id] = LocalWorldPoint(vehicle: car, relativeTo: world)?.relative(to: origin)
        }
        carPoints = points
        var visible = [Peer]()
        for player in world.nearby {
            let key = player.sceneKey
            guard let raw = LocalWorldPoint(player: player, relativeTo: world),
                  seen.insert(key).inserted else { continue }
            let point = player.vehicleID.flatMap { points[$0] } ?? raw.relative(to: origin)
            let dx = Double(point.x), dy = Double(point.y), dz = Double(point.z)
            visible.append(Peer(player: player, key: key, point: point,
                                distanceSquared: dx * dx + dy * dy + dz * dz))
        }
        visible.sort { a, b in
            a.distanceSquared == b.distanceSquared ? a.key < b.key : a.distanceSquared < b.distanceSquared
        }
        // Passengers share a car anchor. Assign stable name rows once
        // per snapshot instead of re-sorting on every camera gesture.
        var rows = [Int: Int]()
        for i in visible.indices {
            if let id = visible[i].player.vehicleID, points[id] != nil, !visible[i].player.name.isEmpty {
                visible[i].labelRow = rows[id, default: 0]
                rows[id, default: 0] += 1
            }
        }
        // Preserve the server's nametag filter. Never infer a name from
        // a marker, a vehicle ID or a previous seat assignment.
        if let ownID = currentCar?.id {
            companions = visible.filter {
                $0.player.vehicleID == ownID && !$0.player.name.isEmpty
            }.sorted {
                let a = $0.player.seat ?? Int.max, b = $1.player.seat ?? Int.max
                return a == b ? $0.key < $1.key : a < b
            }.map { String($0.player.displayName.prefix(32)) }
        } else { companions = [] }
        peers = visible
        peerKeys = seen
        markerCount = visible.lazy.filter { $0.player.showsMarker }.count
        cars = nearest
        carIDs = Set(nearest.map(\.id))
        var skins = Set<Int>()
        if let skin = world.skin { skins.insert(skin) }
        // A passenger is hidden while their vehicle mesh is present.
        // Keep spare skins for exits, after filling the visible slots.
        for seated in [false, true] {
            for item in visible {
                if skins.count >= 8 { break }
                guard let skin = item.player.skin else { continue }
                let hidden = item.player.vehicleID.map { points[$0] != nil } ?? false
                if hidden == seated { skins.insert(skin) }
            }
        }
        var vehicles = Set<Int>()
        if let currentCar { vehicles.insert(currentCar.model) }
        for car in world.prioritized(nearest) {
            if vehicles.count >= 8 { break }
            vehicles.insert(car.model)
        }
        models = skins.sorted().map(StreamedModel.pedestrian) + vehicles.sorted().map(StreamedModel.vehicle)
    }
}

enum StreamedModel: Hashable {
    case vehicle(Int)
    case pedestrian(Int)
}

// A virtual world is a server instance. Its static geometry is chosen by
// interior, but a change of either dimension must invalidate the old scene.
struct MapRegionKey: Hashable {
    let x, y, z: Int
    let virtualWorld: Int
    let interior: UInt8

    init?(_ world: WorldSnapshot?, observer: NearbyVehicle? = nil) {
        guard let world, world.spawned,
              let instance = world.virtualWorld, instance >= 0,
              let area = world.interior, let layer = UInt8(exactly: area) else { return nil }
        let east = observer?.x ?? world.x, north = observer?.y ?? world.y, height = observer?.z ?? world.z
        guard [east, north, height].allSatisfy({ $0.isFinite && abs($0) <= 100_000 }) else { return nil }
        x = Int(floor(east / 64))
        y = Int(floor(north / 64))
        z = Int(floor(height / 32))
        virtualWorld = instance
        interior = layer
    }

    // No installed map or no usable coordinates means schematic mode.
    // Neighbouring cells can continue displaying the previous region.
    static func needsLoading(_ requested: Self?, installed: Bool, loaded: Self?) -> Bool {
        guard installed, let requested else { return false }
        return loaded.map { !requested.overlaps($0) } ?? true
    }

    func overlaps(_ other: Self) -> Bool {
        virtualWorld == other.virtualWorld && interior == other.interior &&
        abs(x - other.x) <= 1 && abs(y - other.y) <= 1 && abs(z - other.z) <= 1
    }
}

struct WorldSnapshot: Decodable {
    let nick: String
    let spawned: Bool
    private(set) var x, y, z: Double
    let dialog: GameDialog?
    let messages: [String]
    let messageStyles: [ChatLine.Style?]?

    var chatHistory: [ChatLine] {
        let styles = messageStyles?.count == messages.count ? messageStyles : nil
        return messages.enumerated().compactMap { index, text in
            let line = ChatLine(text, style: styles?[index])
            return line.runs.isEmpty ? nil : line
        }
    }
    let nearby: [NearbyPlayer]
    let sequence: Int
    let networkChanges: Int?
    let nameTagLOS: Bool?
    let canKey: Bool?
    let canMove: Bool?
    let testWalking: Bool?
    var walkingAvailable: Bool { canMove ?? testWalking ?? false }
    let money: Int?
    let health, armour: Double?
    let vehicles: [NearbyVehicle]?
    let gps: GPSWaypoint?
    let checkpoint, raceCheckpoint: GameCheckpoint?
    let virtualWorld, interior: Int?
    let drive: VehicleControlState?
    let testDrive: VehicleControlState?
    var vehicleControl: VehicleControlState? { drive ?? testDrive }
    var pollInterval: TimeInterval {
        guard spawned, dialog == nil else { return 1 }
        if !nearby.isEmpty || vehicleControl?.vehicleID != nil { return 0.25 }
        // A driver can be outside the player stream while the bus is visible.
        if vehicles?.contains(where: { $0.occupied == true && $0.distance(from: self) != nil }) == true {
            return 0.25
        }
        return 1
    }
    private(set) var heading: Double?
    let skin: Int?

    // Display-only copy. Keep the original sequence, visibility rules,
    // movement commands and network coordinates on the accepted snapshot.
    func navigation(in stream: WorldStream) -> Self {
        guard let car = stream.currentCar, car.id == vehicleControl?.vehicleID else { return self }
        var reference = self
        reference.x = car.x
        reference.y = car.y
        reference.z = car.z
        reference.heading = car.angle
        return reference
    }

    // Slot 99 carries coordinates but no interior identifier. Never compute
    // an outdoor bearing from a player position inside a building.
    var visibleGPS: GPSWaypoint? {
        guard spawned, usesOutdoorMap, let gps, gps.distance(from: self) != nil,
              BastionMapProjection.normalized(x: gps.x, y: gps.y) != nil else { return nil }
        return gps
    }

    // A car can travel more than ten metres between polls. Only use the
    // renderer’s jump threshold for consecutive on-foot samples.
    func startsNewView(after previous: WorldSnapshot) -> Bool {
        guard spawned && previous.spawned else { return spawned != previous.spawned }
        if virtualWorld != previous.virtualWorld || interior != previous.interior { return true }
        guard vehicleControl?.vehicleID == nil, previous.vehicleControl?.vehicleID == nil else { return false }
        return hypot(hypot(x - previous.x, y - previous.y), z - previous.z) > 10
    }

    var usesOutdoorMap: Bool {
        // Outdoor copies use the same geography. Peer visibility comes from the server.
        (virtualWorld ?? -1) >= 0 && interior == 0 && BastionMapProjection.normalized(x: x, y: y) != nil
    }

    enum BoardingRole: String {
        case driver = "За руль"
        case passenger = "Пассажиром"
        case both = "За руль или пассажиром"
    }

    func boardingRole(for id: Int) -> BoardingRole? {
        guard spawned, dialog == nil, let control = vehicleControl, control.vehicleID == nil else { return nil }
        let driver = control.canEnter && control.driverTarget == id
        let passenger = control.canEnterPassenger == true && control.passengerTarget == id
        if driver && passenger { return .both }
        if driver { return .driver }
        return passenger ? .passenger : nil
    }

    // Keep eligible cars in the menu and model budget even across a row of locked cars.
    var boardingPriority: [NearbyVehicle] {
        prioritized(nearestVehicles)
    }

    func prioritized(_ cars: [NearbyVehicle]) -> [NearbyVehicle] {
        let targets = cars.filter { boardingRole(for: $0.id) != nil }
        if targets.isEmpty { return cars }
        return targets + cars.filter { boardingRole(for: $0.id) == nil }
    }

    var visibleModels: [StreamedModel] { WorldStream(self).models }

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

/// Inline SA-MP colors apply until the next marker, never across messages.
struct ChatLine: Equatable {
    struct Style: Decodable, Equatable {
        let rgb: UInt32
        let nickOnly: Bool
    }

    struct Run: Equatable {
        let text: String
        let rgb: UInt32?
    }

    let runs: [Run]
    var plain: String { runs.map(\.text).joined() }

    init(_ source: String, style: Style? = nil) {
        var parts: [Run] = []
        var color: UInt32?
        var body = source[...]
        if let style, style.rgb <= 0xffffff {
            if !style.nickOnly {
                color = style.rgb
            } else if let delimiter = source.range(of: ": "), delimiter.lowerBound != source.startIndex {
                parts.append(Run(text: String(source[..<delimiter.lowerBound]), rgb: style.rgb))
                body = source[delimiter.lowerBound...]
            }
        }
        let bytes = Array(body.utf8)
        var start = 0
        var index = 0
        while index + 8 <= bytes.count {
            defer { index += 1 }
            guard bytes[index] == 123, bytes[index + 7] == 125 else { continue }
            let digits = bytes[(index + 1)..<(index + 7)]
            guard digits.allSatisfy({ (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0) }),
                  let value = UInt32(String(decoding: digits, as: UTF8.self), radix: 16) else { continue }
            if start < index {
                parts.append(Run(text: String(decoding: bytes[start..<index], as: UTF8.self), rgb: color))
            }
            color = value
            start = index + 8
            index += 7
        }
        if start < bytes.count {
            parts.append(Run(text: String(decoding: bytes[start...], as: UTF8.self), rgb: color))
        }
        runs = parts
    }
}

// The server sends a rolling window without message IDs. Pin the visible
// rows when reading older messages so an eviction cannot shift the text.
struct ChatWindow {
    private var pinned: [ChatLine]?
    var readingHistory: Bool { pinned != nil }

    func rows(_ history: [ChatLine], limit: Int) -> [ChatLine] {
        pinned ?? Array(history.suffix(min(20, max(1, limit))))
    }

    func hasUpdates(_ history: [ChatLine], limit: Int) -> Bool {
        guard let pinned else { return false }
        return !history.suffix(min(20, max(1, limit))).elementsEqual(pinned)
    }

    mutating func pin(_ visible: [ChatLine]) {
        guard !visible.isEmpty, pinned == nil else { return }
        pinned = visible
    }

    // A short flick can finish before SwiftUI delivers its first layout change.
    // Retain the user's direction until the transcript moves or is relaid out.
    private var seekingOlder = false
    mutating func drag(vertical: Double, horizontal: Double) {
        if vertical > 4 && vertical > abs(horizontal) { seekingOlder = true }
        else if vertical < -4 { seekingOlder = false }
    }

    mutating func layoutChanged() { seekingOlder = false }

    mutating func scrolled(gap: Double, scrollable: Bool, rows: [ChatLine]) {
        if gap <= 2 || !scrollable {
            follow()
        } else if gap > 16 && seekingOlder {
            seekingOlder = false
            pin(rows)
        }
    }

    mutating func follow() {
        seekingOlder = false
        pinned = nil
    }
}

// A state poll can resynchronise the action counter but cannot prove delivery.
// Confirmation belongs to one edit. Duplicate detection follows the actual
// outgoing text, even after retyping. Keep no command arguments or persistent IDs.
struct ChatAttempt {
    let revision: UUID
    let fingerprint: Int?

    init(_ revision: UUID, _ input: String) {
        self.revision = revision
        fingerprint = ChatRequest.message(input)?.hashValue
    }
}

struct ChatDelivery {
    private var uncertain: [Int] = []

    static func ambiguous(_ error: Error) -> Bool {
        guard let failure = error as? GameFailure else { return true }
        return failure.code == 408 || failure.code >= 500
    }

    mutating func lostReply(for attempt: ChatAttempt) {
        guard let key = attempt.fingerprint else { return }
        uncertain.removeAll { $0 == key }
        uncertain.append(key)
        if uncertain.count > 16 { uncertain.removeFirst() }
    }

    func needsConfirmation(for attempt: ChatAttempt) -> Bool {
        guard let key = attempt.fingerprint else { return false }
        return uncertain.contains(key)
    }

    func permits(_ attempt: ChatAttempt, confirmation: UUID?) -> Bool {
        guard attempt.fingerprint != nil else { return false }
        if let confirmation { return confirmation == attempt.revision && needsConfirmation(for: attempt) }
        return !needsConfirmation(for: attempt)
    }

    mutating func accepted(_ attempt: ChatAttempt) {
        guard let key = attempt.fingerprint else { return }
        uncertain.removeAll { $0 == key }
    }
}

// Outgoing chat only, separate from the server transcript and password dialogs.
struct SentChatHistory {
    private(set) var messages: [String] = []

    mutating func record(_ input: String) {
        guard let message = ChatRequest.message(input), message != messages.first else { return }
        // Unrecognised commands and command arguments can contain credentials.
        if message.hasPrefix("/") && RoleplayShortcut(rawValue: message.lowercased()) == nil { return }
        messages.insert(message, at: 0)
        if messages.count > 10 { messages.removeLast() }
    }
}

struct ChatComposition {
    private struct Recall {
        let messages: [String]
        let original: String
        let selection: NSRange
        var position = -1
    }
    private var recall: Recall?
    var browsing: Bool { recall != nil }

    func canRecallOlder(_ history: SentChatHistory) -> Bool {
        guard let recall else { return !history.messages.isEmpty }
        return recall.position + 1 < recall.messages.count
    }

    mutating func older(_ history: SentChatHistory) {
        guard canRecallOlder(history) else { return }
        var state = recall ?? Recall(messages: history.messages, original: text, selection: selection)
        state.position += 1
        text = state.messages[state.position]
        revision = UUID()
        recall = state
    }

    mutating func newer() {
        guard var state = recall else { return }
        state.position -= 1
        if state.position < 0 {
            text = state.original
            select(state.selection)
            recall = nil
        } else {
            text = state.messages[state.position]
            recall = state
        }
        revision = UUID()
    }

    // A reply may clear its original text, but must never dismiss a chat
    // opened later, even when the player did not touch the draft again.
    private(set) var presentation = UUID()
    mutating func opened() { presentation = UUID() }

    var attempt: ChatAttempt { ChatAttempt(revision, text) }

    private(set) var revision = UUID()
    var russian = true
    var symbols = false

    var keyboardRows: [String] {
        if symbols { return ["1234567890", "@#$%\"*()-_?!", ":;+=<>[]&'"] }
        if russian { return ["йцукенгшщзхъ", "фывапролджэ", "ячсмитьбюё"] }
        return ["qwertyuiop", "asdfghjkl", "zxcvbnm"]
    }

    private(set) var selection = NSRange(location: 0, length: 0)
    var text = "" {
        didSet {
            if !text.utf16.elementsEqual(oldValue.utf16) {
                revision = UUID()
                recall = nil
            }
            selection = NSRange(location: text.utf16.count, length: 0)
        }
    }

    // UIKit reports offsets in UTF-16. Only edit at whole character boundaries.
    mutating func select(_ range: NSRange) {
        guard let bounds = Range(range, in: text),
              bounds.lowerBound == text.endIndex || text.indices.contains(bounds.lowerBound),
              bounds.upperBound == text.endIndex || text.indices.contains(bounds.upperBound) else { return }
        selection = range
    }

    mutating func moveCursor(left: Bool) {
        guard let range = Range(selection, in: text) else { return }
        var cursor = left ? range.lowerBound : range.upperBound
        if range.isEmpty {
            if left, cursor > text.startIndex { cursor = text.index(before: cursor) }
            if !left, cursor < text.endIndex { cursor = text.index(after: cursor) }
        }
        selection = NSRange(cursor..<cursor, in: text)
    }

    mutating func replaceSelection(with insertion: String) {
        guard let range = Range(selection, in: text) else { return }
        let offset = selection.location + insertion.utf16.count
        text.replaceSubrange(range, with: insertion)
        select(NSRange(location: offset, length: 0))
    }

    mutating func eraseBackward() {
        if selection.length == 0 {
            guard let cursor = Range(selection, in: text)?.lowerBound, cursor > text.startIndex else { return }
            selection = NSRange(text.index(before: cursor)..<cursor, in: text)
        }
        replaceSelection(with: "")
    }

    // Only the exact submitted revision belongs to an asynchronous acknowledgement.
    mutating func acknowledge(_ submitted: UUID) -> Bool {
        guard revision == submitted else { return false }
        text = ""
        return true
    }

    var suggestions: [RoleplayShortcut] {
        guard text.first == "/", text.utf8.count <= 12 else { return [] }
        let prefix = text.lowercased()
        return RoleplayShortcut.allCases.filter { $0.rawValue.hasPrefix(prefix) && $0.rawValue != prefix }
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
    case jobs = "/jobs"
    case skills = "/skills"
    case rules = "/rules"
    case time = "/time"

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
        case .jobs: return "Профессии"
        case .skills: return "Навыки тира"
        case .rules: return "Правила"
        case .time: return "Время"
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
        case .jobs: return "briefcase"
        case .skills: return "target"
        case .rules: return "book.closed"
        case .time: return "clock"
        }
    }
}

struct JoinRequest: Encodable {
    let nick, serverPassword, installation: String
    #if canImport(CryptoKit)
    let signedRequests = true
    #endif
}
struct EmptyRequest: Encodable { }
struct DialogRequest: Encodable {
    let id, revision, sequence, row: Int
    let accepted: Bool
    let text: String

    static func response(to shown: GameDialog, current: GameDialog?, sequence: Int,
                         accepted: Bool, row: Int, text: String) -> Self? {
        guard let current, shown.id == current.id, shown.revision == current.revision,
              shown.style == current.style, (-1...32766).contains(row) else { return nil }
        // Only list dialogs use the selected caption on a right-button action.
        let value = current.questWindow != nil ? "" : ((accepted || current.isList) ? text : "")
        guard !accepted || current.inputWarning(value) == nil,
              SharedDialogPayload.validResponse(button: accepted ? 1 : 0, row: row, text: value, dialog: current)
        else { return nil }
        return Self(id: current.id, revision: current.revision, sequence: sequence,
                    row: row, accepted: accepted, text: value)
    }
}
enum InteractionKey: String, Encodable, CaseIterable {
    case alt = "Alt", horn = "H", secondary = "F", yes = "Y", no = "N"

    static func shortcut(in world: WorldSnapshot) -> InteractionKey? {
        if WorldAction.key(.alt).available(in: world) { return .alt }
        if WorldAction.key(.horn).available(in: world) { return .horn }
        return nil
    }

    var title: String {
        switch self {
        case .alt: return "Взаимодействие · Alt"
        case .horn: return "Сигнал · H"
        case .secondary: return "Клавиша F"
        case .yes: return "Да · Y"
        case .no: return "Нет · N"
        }
    }
}

struct QuickCommand: Identifiable {
    let id = UUID()
    enum Kind { case shortcut(RoleplayShortcut), engine }
    let kind: Kind
    let cycle: UUID
    private let worldID, interior, car, seat: Int?

    init(_ kind: Kind, world: WorldSnapshot, cycle: UUID) {
        self.kind = kind
        self.cycle = cycle
        worldID = world.virtualWorld
        interior = world.interior
        car = world.vehicleControl?.vehicleID
        seat = world.vehicleControl?.seat
    }

    var text: String {
        switch kind {
        case .shortcut(let item): return item.rawValue
        case .engine: return "/engine"
        }
    }

    var attempt: ChatAttempt { ChatAttempt(id, text) }

    func valid(in world: WorldSnapshot) -> Bool {
        guard world.spawned, world.dialog == nil, worldID == world.virtualWorld,
              interior == world.interior, car == world.vehicleControl?.vehicleID,
              seat == world.vehicleControl?.seat else { return false }
        if case .engine = kind { return WorldAction.engine.available(in: world) }
        return true
    }
}

enum WorldAction: Equatable {
    case key(InteractionKey), enter, passenger, exit, engine

    var driveCommand: String? {
        switch self {
        case .enter: return "enter"
        case .passenger: return "enter_passenger"
        case .exit: return "exit"
        case .key, .engine: return nil
        }
    }

    func available(in world: WorldSnapshot) -> Bool {
        guard world.spawned, world.dialog == nil else { return false }
        let car = world.vehicleControl
        let onFoot = car?.vehicleID == nil
        let driver = !onFoot && car?.canControl == true && (car?.seat ?? 0) == 0
        switch self {
        case .key(let key):
            guard world.canKey == true else { return false }
            switch key {
            case .alt: return onFoot
            case .horn: return driver
            default: return true
            }
        case .enter: return onFoot && car?.canEnter == true
        case .passenger: return onFoot && car?.canEnterPassenger == true
        case .exit: return !onFoot
        case .engine: return driver
        }
    }
}

// Keep at most one tap while a movement request is in flight. Consume it
// before sending so a lost response never causes an automatic retry.
struct WorldActionQueue {
    private struct Tap {
        let action: WorldAction
        let target: Int?
        let world, interior, vehicle, seat: Int?
        let expires: TimeInterval
    }
    private var tap: Tap?
    var pending: Bool { tap != nil }

    func blocksMovement(sending: WorldAction?) -> Bool {
        tap?.action.driveCommand != nil || sending?.driveCommand != nil
    }

    mutating func enqueue(_ action: WorldAction, in world: WorldSnapshot,
                          now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        guard tap == nil, action.available(in: world) else { return }
        tap = Tap(action: action, target: world.vehicleControl?.target(for: action.driveCommand ?? ""),
                  world: world.virtualWorld, interior: world.interior,
                  vehicle: world.vehicleControl?.vehicleID, seat: world.vehicleControl?.seat,
                  expires: now + 0.9)
    }

    mutating func take(in world: WorldSnapshot,
                       now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> WorldAction? {
        defer { cancel() }
        guard let tap, now < tap.expires, tap.world == world.virtualWorld, tap.interior == world.interior,
              tap.vehicle == world.vehicleControl?.vehicleID, tap.seat == world.vehicleControl?.seat,
              tap.target == world.vehicleControl?.target(for: tap.action.driveCommand ?? ""),
              tap.action.available(in: world) else { return nil }
        return tap.action
    }

    mutating func cancel() { tap = nil }
}

struct KeyRequest: Encodable { let key: InteractionKey; let sequence: Int }
struct ChatRequest: Encodable {
    let text: String
    let sequence: Int

    static let limit = 128

    // Match gameText in server/ios/text.hpp. Foundation's legacy encoders
    // differ across platforms. Each accepted scalar occupies one game byte.
    private static let extra = Set("ЂЃ‚ѓ„…†‡€‰Љ‹ЊЌЋЏђ‘’“”•–—™љ›њќћџЎўЈ¤Ґ¦§Ё©Є«¬®Ї°±Ііґµ¶·ё№є»јЅѕї\u{a0}\u{ad}".unicodeScalars)

    static func supports(_ scalar: Unicode.Scalar) -> Bool {
        (32...126).contains(scalar.value) || (0x410...0x44f).contains(scalar.value) || extra.contains(scalar)
    }

    struct Draft {
        let count: Int
        let warning: String?
        let message: String?

        init(_ input: String) {
            let text = input.trimmingCharacters(in: .whitespacesAndNewlines).precomposedStringWithCanonicalMapping
            count = text.unicodeScalars.count
            if count > ChatRequest.limit {
                warning = "Сократи сообщение на \(count - ChatRequest.limit) симв."
            } else if let invalid = text.unicodeScalars.first(where: { !ChatRequest.supports($0) }) {
                if CharacterSet.newlines.contains(invalid) || invalid.value == 9 {
                    warning = "Убери переносы строк и табуляцию."
                } else if CharacterSet.controlCharacters.contains(invalid) || invalid.properties.isDefaultIgnorableCodePoint {
                    warning = "В тексте есть скрытый символ. Удали его перед отправкой."
                } else {
                    warning = "Сервер не поддерживает символ «\(invalid)». Замени его."
                }
            } else {
                warning = nil
            }
            message = warning == nil && !text.isEmpty ? text : nil
        }
    }

    static func message(_ input: String) -> String? {
        Draft(input).message
    }
}
// The last button pressed wins until released. Lifting a finger from
// another button must not cancel the one still held.
// Position and heading change continuously. Only a change of scene or
// control authority should invalidate held touches.
struct MovementContext: Hashable {
    enum Mode: Hashable { case walk, buttons, stick, none }
    let world, interior, vehicle, seat: Int?
    let mode: Mode

    init(_ snapshot: WorldSnapshot) {
        world = snapshot.virtualWorld
        interior = snapshot.interior
        vehicle = snapshot.vehicleControl?.vehicleID
        seat = snapshot.vehicleControl?.seat
        if !snapshot.spawned || snapshot.dialog != nil || (seat ?? 0) > 0 {
            mode = .none
        } else if snapshot.vehicleControl?.canControl == true {
            mode = snapshot.drive == nil ? .stick : .buttons
        } else {
            mode = vehicle == nil && snapshot.walkingAvailable ? .walk : .none
        }
    }

    func accepts(_ current: WorldSnapshot?, playing: Bool) -> Bool {
        guard playing, mode != .none, let current else { return false }
        return self == MovementContext(current)
    }
}

// A refresh can finish inside one await, before SwiftUI renders the disabled
// controls. Keep the reset pending until the game loop clears its input queue.
struct ControlCycle {
    private(set) var id = UUID()
    private(set) var pendingReset = false

    mutating func invalidate() {
        pendingReset = true
    }

    mutating func finishReset() {
        guard pendingReset else { return }
        id = UUID()
        pendingReset = false
    }

    func accepts(_ source: UUID) -> Bool {
        !pendingReset && source == id
    }
}

// Keep only the need for a neutral packet. A lost reply must not preserve
// steering, throttle or a walking direction across a state refresh.
// Single-flight input. Keep the existing spacing on fast links, but
// count time spent waiting for a move/step reply toward a 130 ms cycle.
// There is never a backlog to replay after a stall.
enum MovementPacing {
    static func delay(start: TimeInterval, end: TimeInterval, driving: Bool) -> TimeInterval {
        let normal = driving ? 0.080 : 0.090
        guard start.isFinite, end.isFinite, end >= start else { return normal }
        return min(normal, max(0.025, 0.130 - (end - start)))
    }
}

struct MovementRelease {
    private var source: MovementContext?
    var pending: Bool { source != nil }

    // A drag through the dead zone may resume before the previous request returns.
    // Replace only an unsent stop for the same player and control mode.
    mutating func updateStick(_ context: MovementContext, from previous: WalkIntent?, to next: WalkIntent?) {
        guard context.mode == .walk || context.mode == .stick else { return }
        if next != nil {
            if source == context { cancel() }
        } else if previous != nil {
            schedule(context)
        }
    }

    mutating func schedule(_ context: MovementContext?) {
        guard let context, context.mode != .none else { return }
        source = context
    }

    mutating func cancel() { source = nil }

    mutating func take(in world: WorldSnapshot?, busy: Bool, needsRefresh: Bool) -> SessionResume.Stop? {
        guard let source, !busy, !needsRefresh else { return nil }
        self.source = nil
        guard let world, source == MovementContext(world) else { return nil }
        switch source.mode {
        case .walk: return .walk
        case .buttons, .stick: return .drive
        case .none: return nil
        }
    }
}

// In the source model +Y is forward. The pivot is not necessarily
// halfway between the front and rear bumpers.
struct RoadFootprint: Equatable {
    let half: SIMD2<Double>
    let offset: Double

    init?(minimum: SIMD2<Double>, maximum: SIMD2<Double>) {
        guard minimum.x < 0, maximum.x > 0, minimum.y < 0, maximum.y > 0,
              minimum.x.isFinite, minimum.y.isFinite, maximum.x.isFinite, maximum.y.isFinite else { return nil }
        half = SIMD2(max(-minimum.x, maximum.x), (maximum.y - minimum.y) * 0.5)
        offset = (maximum.y + minimum.y) * 0.5
        guard (0.1...2.6).contains(half.x), (0.4...10).contains(half.y),
              abs(offset) <= 0.7 * half.y else { return nil }
    }

    #if canImport(SceneKit)
    // Scan the vehicle on the asset reader before publishing it. The root
    // rotation converts Z-up to Y-up, so only apply the child transforms.
    init?(prototype: SCNNode) {
        var low = SIMD2<Float>(repeating: .infinity)
        var high = -low
        var valid = true
        func visit(_ node: SCNNode, _ transform: simd_float4x4) {
            if let source = node.geometry?.sources(for: .vertex).first {
                guard source.usesFloatComponents, source.bytesPerComponent == 4,
                      source.componentsPerVector == 3, source.dataStride == 12, source.dataOffset == 0,
                      source.vectorCount <= source.data.count / 12 else { valid = false; return }
                source.data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
                    for i in 0..<source.vectorCount {
                        let x = bytes.loadUnaligned(fromByteOffset: i * 12, as: Float.self)
                        let y = bytes.loadUnaligned(fromByteOffset: i * 12 + 4, as: Float.self)
                        let z = bytes.loadUnaligned(fromByteOffset: i * 12 + 8, as: Float.self)
                        let p = transform * SIMD4<Float>(x, y, z, 1)
                        guard p.x.isFinite, p.y.isFinite else { valid = false; return }
                        low = simd_min(low, SIMD2(p.x, p.y))
                        high = simd_max(high, SIMD2(p.x, p.y))
                    }
                }
            }
            for child in node.childNodes { visit(child, transform * child.simdTransform) }
        }
        visit(prototype, matrix_identity_float4x4)
        guard valid else { return nil }
        self.init(minimum: SIMD2(Double(low.x), Double(low.y)),
                  maximum: SIMD2(Double(high.x), Double(high.y)))
    }
    #endif
}

// Ground vehicles share their footprint with the pedestrian sweep.
extension VehicleSilhouette {
    var roadHalfSize: SIMD2<Double>? {
        switch self {
        case .sedan, .sports: return SIMD2(0.9, 1.9)
        case .motorcycle: return SIMD2(0.23, 1.09)
        case .truck: return SIMD2(1.25, 3)
        case .bus: return SIMD2(1.25, 5)
        case .boat, .aircraft: return nil
        }
    }
}

// Derived only from confirmed vehicle positions. Do not carry velocity
// across a seat change, a long pause or reuse of a vehicle ID.
struct RoadSpeed {
    static let maxSample: TimeInterval = 0.65
    private var previous: NearbyVehicle?
    private var time: TimeInterval?
    private var positionTime: TimeInterval?
    private(set) var metresPerSecond: Double?
    private var direction: Double?
    // Derive direction from confirmed movement, never from the pedal.
    var rollingSpeed: Double? {
        guard let speed = metresPerSecond, speed > 0, let direction else { return nil }
        return speed * direction
    }
    // The next drive command is based on the previous reply. Track the
    // whole interval (including the input loop sleep), not just network RTT.
    private(set) var sampleInterval: TimeInterval = 0.18

    mutating func observe(_ car: NearbyVehicle?, at now: TimeInterval) {
        guard let car, car.isValid, now.isFinite else { self = Self(); return }
        // A quick release reply may include the next 20 ms server tick.
        // Merge a plausible displacement into the next speed sample. Steering
        // and collision tests still use the latest car from the live stream.
        if let old = previous, let time, (0..<0.035).contains(now - time),
           old.id == car.id, old.model == car.model,
           abs(old.z - car.z) < 4,
           hypot(car.x - old.x, car.y - old.y) <= 55 * (now - time) + 0.01 { return }
        let originTime = positionTime
        positionTime = now
        defer { previous = car; time = now }
        guard let old = previous, old.id == car.id, old.model == car.model,
              let originTime, let time, now - time >= 0.035 else {
            sampleInterval = 0.18
            metresPerSecond = nil
            return
        }
        // A stale speed sample is still evidence of a slow connection.
        // Only a new car or a broken clock should restore the initial cadence.
        sampleInterval = min(Self.maxSample, max(now - time, sampleInterval * 0.95))
        guard now - time <= Self.maxSample else { metresPerSecond = nil; return }
        guard abs(car.z - old.z) < 4 else { metresPerSecond = nil; return }
        let elapsed = now - originTime
        let distance = hypot(car.x - old.x, car.y - old.y)
        // Polls can repeat an in-flight server tick. Do not momentarily
        // switch to parking steering, or time the next displacement from
        // the last duplicate. The braking horizon still uses poll cadence.
        if distance == 0 {
            // Keep the baseline even before the first velocity estimate
            // and after the displayed speed settles to zero.
            if elapsed <= 0.35 {
                positionTime = originTime
                if elapsed < 0.18, (metresPerSecond ?? 0) > 0 { return }
            }
            metresPerSecond = 0
            return
        }
        let speed = distance / elapsed
        guard speed <= 55 else { metresPerSecond = nil; return }
        if speed < 0.2 { metresPerSecond = 0; return }
        let yaw = Double(car.heading)
        let forward = (car.y - old.y) * cos(yaw) - (car.x - old.x) * sin(yaw)
        // Reject sideways corrections. A real gear change must pass
        // through zero rather than carrying smoothing from the old gear.
        let sign: Double? = abs(forward) >= distance * 0.5 ? (forward > 0 ? 1 : -1) : nil
        let last = direction == sign ? (metresPerSecond ?? speed) : speed
        direction = sign
        metresPerSecond = last + (speed - last) * min(1, elapsed / 0.22)
    }

    func constrained(_ car: NearbyVehicle, steer raw: Double, pedal: Double,
                     movingTraffic: Bool, footprint: RoadFootprint?,
                     contact: (RoadPath) -> Double?) -> (steer: Double, pedal: Double) {
        var steer = RoadPath.steering(raw, speed: metresPerSecond)
        var speed = metresPerSecond
        // Peace keeps turning in the current gear until the car stops.
        // Confirm both paths with braking timing, including moving obstacles.
        func brakingSteer(_ signed: Double, through reach: Double = .infinity) -> Double? {
            let gear = signed < 0 ? -1.0 : 1.0
            guard steer != 0,
                  let turn = RoadPath(car, pedal: gear, steer: steer, speed: abs(signed),
                                      movingTraffic: movingTraffic, footprint: footprint, braking: true),
                  let hit = contact(turn), hit <= reach,
                  let straight = RoadPath(car, pedal: gear, speed: abs(signed),
                                          movingTraffic: movingTraffic, footprint: footprint, braking: true)
            else { return nil }
            return contact(straight) == nil ? 0 : steer
        }
        if let signed = rollingSpeed, signed * pedal <= 0 {
            if let safe = brakingSteer(signed) { steer = safe }
            // A request in the opposite direction starts from rest.
            speed = 0
        }
        guard let path = RoadPath(car, pedal: pedal, sampleInterval: sampleInterval,
                                  steer: steer, speed: speed, movingTraffic: movingTraffic,
                                  footprint: footprint) else { return (steer, 0) }
        guard let gap = contact(path) else { return (steer, pedal) }
        let limited = path.limitedPedal(pedal, gap: gap)
        if let signed = rollingSpeed, signed * pedal > 0, steer != 0 {
            // A distant obstruction can force deceleration, bending the
            // bumper into a second obstacle missed by the cruising arc.
            let immediate = gap <= signed * signed / 28
            let reach = immediate ? Double.infinity : path.tighteningDistance(speed: signed, pedal: limited)
            if reach > 0, let safe = brakingSteer(signed, through: reach) {
                return (safe, 0)
            }
        }
        return (steer, limited)
    }
}

// Only the driver's confirmed stream contributes to the short prediction.
// Track positions in world space so the observer's motion is not counted twice.
struct RoadTraffic {
    private enum Key: Hashable {
        case car(Int, Int)
        case person(Int, String)
    }

    private struct Track {
        var point: SIMD2<Double>
        var height: Double
        var changed: TimeInterval
        // Keep the latest distinct point for turns and duplicates, but measure
        // speed over at least 40 ms even if several packets arrive in a burst.
        var baseline: SIMD2<Double>
        var started: TimeInterval
        var velocity = SIMD2<Double>.zero
        var expires: TimeInterval = 0

        init(_ previous: Track?, point: SIMD2<Double>, height: Double,
             time: TimeInterval, maxSpeed: Double) {
            self.point = point
            self.height = height
            changed = time
            baseline = point
            started = time
            guard let previous, abs(previous.height - height) < 1.5 else { return }
            let elapsed = time - previous.changed
            guard elapsed >= 0 && elapsed <= 0.55 else { return }
            let delta = point - previous.point
            let distance = hypot(delta.x, delta.y)
            if distance < 0.01 {
                // A faster local poll may repeat the remote player's last
                // position. Keep the last distinct timestamp only briefly.
                if time <= previous.expires {
                    self = previous
                } else if elapsed <= 0.35 {
                    // Even a new track can repeat before the first move.
                    // Keep the baseline, without projecting an idle actor.
                    self = previous
                    velocity = .zero
                }
                return
            }
            guard elapsed > 0, distance <= maxSpeed * elapsed + 1e-8 else { return }
            let minimum = 0.04 - 1e-9
            let span: TimeInterval
            if elapsed < minimum {
                func aligned(with direction: SIMD2<Double>) -> Bool {
                    if direction == .zero { return true }
                    let along = delta.x * direction.x + delta.y * direction.y
                    let across = delta.x * direction.y - delta.y * direction.x
                    return along > 0 && abs(across) <= along
                }
                guard aligned(with: previous.velocity),
                      aligned(with: previous.point - previous.baseline) else { return }
                span = time - previous.started
                if span < minimum {
                    baseline = previous.baseline
                    started = previous.started
                    if time <= previous.expires {
                        velocity = previous.velocity
                        expires = previous.expires
                    }
                    return
                }
                velocity = (point - previous.baseline) / span
            } else {
                span = elapsed
                velocity = delta / elapsed
            }
            expires = time + min(0.35, max(0.16, span * 1.4))
        }
    }

    private var context: MovementContext?
    private var driverModel: Int?
    private var tracks: [Key: Track] = [:]
    private var fresh: [Key: Track] = [:]
    private var motionUntil: TimeInterval?
    var hasMotion: Bool { motionUntil != nil }

    // A press may arrive long after the last observation. Avoid building
    // a timed sweep when all the individual predictions have expired.
    func hasMotion(at time: TimeInterval) -> Bool {
        guard let motionUntil else { return false }
        return time <= motionUntil
    }

    mutating func observe(_ world: WorldSnapshot?, stream: WorldStream, at time: TimeInterval) {
        guard let own = stream.currentCar, time.isFinite,
              let current = world.map(MovementContext.init), current.mode == .buttons, let world else {
            if context != nil { self = Self() }
            return
        }
        if current != context || driverModel != own.model {
            tracks.removeAll(keepingCapacity: true)
            context = current
            driverModel = own.model
        }
        // Reuse storage sized by actual drivers and walkers, not parked cars.
        motionUntil = nil
        for car in stream.cars where car.id != own.id && car.occupied == true {
            let key = Key.car(car.id, car.model)
            let sample = Track(tracks[key], point: SIMD2(car.x, car.y), height: car.z,
                               time: time, maxSpeed: 55)
            fresh[key] = sample
            if sample.velocity != .zero { motionUntil = max(motionUntil ?? sample.expires, sample.expires) }
        }
        for item in stream.peers {
            let player = item.player
            guard player.vehicleID == nil, let id = player.id else { continue }
            let key = Key.person(id, player.name)
            let sample = Track(tracks[key], point: SIMD2(player.x, player.y), height: player.z ?? world.z,
                               time: time, maxSpeed: 9)
            fresh[key] = sample
            if sample.velocity != .zero { motionUntil = max(motionUntil ?? sample.expires, sample.expires) }
        }
        swap(&tracks, &fresh)
        fresh.removeAll(keepingCapacity: true)
    }

    private func velocity(_ key: Key, at time: TimeInterval) -> SIMD2<Double> {
        guard hasMotion(at: time), let track = tracks[key], time >= track.changed,
              time <= track.expires else { return .zero }
        return track.velocity
    }

    func velocity(of car: NearbyVehicle, at time: TimeInterval) -> SIMD2<Double> {
        guard car.occupied == true else { return .zero }
        return velocity(.car(car.id, car.model), at: time)
    }

    func velocity(of person: NearbyPlayer, at time: TimeInterval) -> SIMD2<Double> {
        guard person.vehicleID == nil, let id = person.id else { return .zero }
        return velocity(.person(id, person.name), at: time)
    }
}

// The server drives the car. Reduce requested thrust before an obstacle,
// never send invented positions or apply reverse as an automatic brake.
struct RoadPath {
    let car: NearbyVehicle
    let half, right, direction: SIMD2<Double>
    let reverse: Bool
    let horizon: Double
    private let commandInterval: TimeInterval
    private static let inputTimeout: TimeInterval = 0.38
    private struct Pose {
        let center, right, direction: SIMD2<Double>
        let travel: Double
        var seconds: Double = 0
    }
    private let course, timedCourse: [Pose]
    private static let prediction = 0.75
    private let curvature, arc, lead, pivotOffset, turnAngle: Double
    private let brakingTurn: Bool

    init?(_ car: NearbyVehicle, pedal: Double, sampleInterval: TimeInterval = 0.18,
          steer: Double = 0, speed: Double? = nil, movingTraffic: Bool = true,
          footprint: RoadFootprint? = nil, braking: Bool = false) {
        guard pedal.isFinite, pedal != 0, car.isValid,
              let size = VehicleSilhouette(model: car.model).roadHalfSize else { return nil }
        self.car = car
        half = footprint?.half ?? size
        reverse = pedal < 0
        pivotOffset = (footprint?.offset ?? 0) * (pedal < 0 ? -1.0 : 1.0)
        let yaw = Double(car.heading)
        right = SIMD2(cos(yaw), sin(yaw))
        direction = SIMD2(-right.y, right.x) * (pedal < 0 ? -1.0 : 1.0)
        // Close to a stop, g[n+1] ≈ g[n] - (T/R)*g[n-1] because one
        // earlier pedal command is still being applied. R >= 4*T keeps
        // the roots real. A fast link can miss two updates back to back.
        // Scan far enough for the full input lifetime even before a spike.
        let interval = sampleInterval.isFinite ? sampleInterval : 0.18
        commandInterval = min(RoadSpeed.maxSample, max(0, interval + 0.03))
        let scanTime = 4 * max(Self.inputTimeout, commandInterval)
        let top = pedal < 0 ? 5.0 : 20.0
        let velocity = min(top, max(0, speed ?? 0))
        guard !braking || velocity >= 0.2 else { return nil }
        // The stopping sweep ends at zero speed. A speed cap should
        // never prevent an emergency brake or stop a later reversal.
        horizon = braking ? velocity * velocity / 28 : ceil(0.20 + top * scanTime + top * top / 28)

        // Peace driveTick changes yaw by up to 8 degrees per metre,
        // capped at 60 degrees per second. Reverse flips the travel axis.
        let input = steer.isFinite ? min(1, max(-1, steer)) : 0
        let k = input * min(8, 60 / max(7.5, velocity)) * Double.pi / 180
        curvature = abs(k) > 0.001 ? k : 0
        // Predict only the nearby bend. Do not extrapolate a held turn
        // across the entire braking distance or around a full circle.
        arc = curvature == 0 ? 0 : min(horizon, 0.46 / abs(k), max(3, velocity * 0.38))
        // driveTick turns before translating. Approximate a right-endpoint
        // sum by adding half of a 20 ms reference step times the change
        // in direction. No offset along a straight or at rest.
        lead = arc == 0 ? 0 : velocity * 0.01
        brakingTurn = braking && velocity > 7.5 && arc > 0
        let center = SIMD2(car.x, car.y) + direction * pivotOffset
        var poses = [Pose(center: center, right: right, direction: direction, travel: 0)]
        var turned = 0.0
        if arc > 0 {
            let count = Int(ceil(arc / 0.4))
            poses.reserveCapacity(count + 2)
            for i in 1...count {
                let s = arc * Double(i) / Double(count)
                if brakingTurn {
                    // Above 7.5 m/s Peace caps the yaw rate per second.
                    // As v drops by 14 m/s², the turn tightens per metre.
                    let a = poses[i - 1]
                    let ds = s - a.travel
                    let speed = sqrt(max(0, velocity * velocity - 14 * (a.travel + s)))
                    let delta = input * min(8, 60 / max(7.5, speed)) * Double.pi / 180 * ds
                    let angle = max(-0.46 - turned, min(0.46 - turned, delta))
                    turned += angle
                    let c = cos(angle), t = sin(angle)
                    let next = a.direction * c + a.right * t
                    let displacement = (a.direction + next) * (ds * 0.5)
                    let shift = (next - a.direction) * (speed * 0.01 + pivotOffset)
                    poses.append(Pose(center: a.center + displacement + shift,
                                      right: a.right * c - a.direction * t, direction: next, travel: s))
                    continue
                }
                let c = cos(k * s), t = sin(k * s)
                // The offset between the pivot and the box rotates with the vehicle.
                let forward = t / k + (lead + pivotOffset) * (c - 1)
                let lateral = (1 - c) / k + (lead + pivotOffset) * t
                let offset = direction * forward + right * lateral
                poses.append(Pose(center: poses[0].center + offset, right: right * c - direction * t,
                                  direction: direction * c + right * t, travel: s))
            }
        }
        turnAngle = brakingTurn ? abs(turned) : abs(curvature) * arc
        let last = poses[poses.count - 1]
        poses.append(Pose(center: last.center + last.direction * (horizon - last.travel),
                          right: last.right, direction: last.direction, travel: horizon))
        course = poses
        timedCourse = movingTraffic ? Self.timed(poses, speed: velocity, top: top, braking: braking) : []
    }

    // One timing pass for all moving obstacles. Project at constant observed
    // velocity for at most 750 ms, then hold the endpoint. Split the long
    // tangent as well as the bend, including acceleration from a standstill.
    private static func timed(_ poses: [Pose], speed: Double, top: Double, braking: Bool) -> [Pose] {
        let ramp = (top - speed) / 6
        let rampLength = (top + speed) * ramp / 2
        func distance(_ time: Double) -> Double {
            if braking {
                let t = min(time, speed / 14)
                return (speed - 7 * t) * t
            }
            let t = min(time, ramp)
            return (speed + 3 * t) * t + top * (time - t)
        }
        func seconds(_ travel: Double) -> Double {
            if braking {
                let remaining = sqrt(max(0, speed * speed - 28 * travel))
                return min(prediction, 2 * travel / (speed + remaining))
            }
            let time = travel < rampLength ? (sqrt(speed * speed + 12 * travel) - speed) / 6
                : ramp + (travel - rampLength) / top
            return min(prediction, time)
        }
        var result = [poses[0]]
        result.reserveCapacity(poses.count + 6)
        var sample = 1
        for index in 1..<poses.count {
            let a = poses[index - 1]
            var b = poses[index]
            b.seconds = seconds(b.travel)
            while sample <= 6 {
                let t = prediction * Double(sample) / 6
                let s = distance(t)
                if s >= b.travel { break }
                sample += 1
                guard s > a.travel else { continue }
                let f = (s - a.travel) / (b.travel - a.travel)
                result.append(Pose(center: a.center + (b.center - a.center) * f,
                                   right: a.right + (b.right - a.right) * f,
                                   direction: a.direction + (b.direction - a.direction) * f,
                                   travel: s, seconds: t))
            }
            result.append(b)
        }
        return result
    }

    func bumper(side: Double) -> SIMD2<Double> {
        course[0].center + direction * half.y + right * (half.x * side)
    }

    private func dot(_ a: SIMD2<Double>, _ b: SIMD2<Double>) -> Double {
        a.x * b.x + a.y * b.y
    }

    // Clip the travel interval against a separating axis at both ends
    // of each short chord. The straight case remains an exact box sweep.
    private func gap(center: SIMD2<Double>, across: SIMD2<Double>?, size: SIMD2<Double>,
                     velocity: SIMD2<Double>) -> Double? {
        let moving = !timedCourse.isEmpty && velocity != .zero && velocity.x.isFinite && velocity.y.isFinite
        let path = moving ? timedCourse : course
        let speed = moving ? hypot(velocity.x, velocity.y) : 0
        let offset = center - path[0].center
        let along = dot(offset, direction)
        let side = abs(dot(offset, right))
        let reachOffset = brakingTurn ? max(abs(lead + pivotOffset), abs(pivotOffset)) : abs(lead + pivotOffset)
        let radius = half.x + half.y + size.x + size.y + reachOffset * turnAngle
        let reach = radius + speed * Self.prediction
        guard along > -reach, along < horizon + reach,
              side < reach + horizon * min(1, turnAngle) else { return nil }
        let forward = across.map { SIMD2(-$0.y, $0.x) }
        let distanceSquared = dot(offset, offset)
        func extent(_ axis: SIMD2<Double>) -> Double {
            guard let across, let forward else { return size.x } // Pedestrian radius.
            return size.x * abs(dot(across, axis)) + size.y * abs(dot(forward, axis))
        }
        // A diagonal bus can reach across the front bumper even with its
        // centre behind the driver. Keep the full projected length during
        // both the cheap rejection and the relative first-contact check.
        let behind = arc == 0 && along <= 0.00001
        let rearLimit = behind ? min(0.00001, half.y - extent(direction)) : 0
        if behind {
            let advance = moving ? max(0, dot(velocity, direction)) * Self.prediction : 0
            if along + advance <= rearLimit { return nil }
        }
        for index in 1..<path.count {
            let a = path[index - 1], b = path[index]
            let range = radius + b.travel + speed * b.seconds
            if distanceSquared > range * range { continue }
            let start = moving ? center + velocity * a.seconds - a.center : center - a.center
            let end = moving ? center + velocity * b.seconds - b.center : center - b.center
            var entry = 0.0, exit = 1.0
            func clip(_ start: Double, _ end: Double) -> Bool {
                if start >= 0 && end >= 0 { return false }
                if start >= 0 { entry = max(entry, start / (start - end)) }
                if end >= 0 { exit = min(exit, start / (start - end)) }
                return entry < exit
            }
            func overlaps(_ axis: SIMD2<Double>) -> Bool {
                let other = extent(axis)
                let r0 = other + half.x * abs(dot(a.right, axis)) + half.y * abs(dot(a.direction, axis))
                let r1 = other + half.x * abs(dot(b.right, axis)) + half.y * abs(dot(b.direction, axis))
                let p = dot(start, axis), q = dot(end, axis)
                return clip(p - r0, q - r1) && clip(-p - r0, -q - r1)
            }
            guard overlaps(a.right), overlaps(a.direction) else { continue }
            if let across, let forward, !(overlaps(across) && overlaps(forward)) { continue }
            if a.right != b.right && !(overlaps(b.right) && overlaps(b.direction)) { continue }
            // Don't brake for a rear impact or trap a car escaping an
            // initial overlap. Test the relative position at first contact.
            if behind && dot(start + (end - start) * entry, direction) <= rearLimit { return nil }
            if index == 1 && entry == 0 && along <= 0.00001 { return nil }
            let contact = a.travel + (b.travel - a.travel) * entry
            if moving, a.seconds >= Self.prediction, a.right == b.right {
                // After the forecast window the target is normally held in
                // place. Don't leave a phantom obstacle on the tangent if it
                // is already crossing OUT of the lane and will clear it even
                // before our earliest arrival at top speed. Keep a margin
                // for network jitter and don't extrapolate another turn.
                let sideNow = dot(start, a.right)
                let lateral = dot(velocity, a.right)
                if sideNow * lateral > 0 {
                    // A car leaving sideways can still be coming towards
                    // us. Bound arrival by the axial gap and closing speed,
                    // not the later contact with a frozen diagonal box.
                    let clearance = half.x + extent(a.right)
                    let axialGap = max(0, dot(start, a.direction) - half.y - extent(a.direction))
                    let top = reverse ? 5.0 : 20.0
                    let closing = top + max(0, -dot(velocity, a.direction))
                    var earliest = axialGap / closing
                    if let across, let forward {
                        // Both boxes must overlap on the other car's axes
                        // too. A diagonal corner may still be far away when
                        // the projections along our lane already touch.
                        for raw in [across, forward] {
                            let along = dot(a.direction, raw)
                            guard abs(along) > 0.000001 else { continue }
                            let axis = along > 0 ? raw : -raw
                            let halfSpan = half.x * abs(dot(a.right, axis)) + half.y * abs(along)
                            let separation = dot(start, axis) - halfSpan - extent(axis)
                            guard separation > 0 else { continue }
                            let rate = top * abs(along) + max(0, -dot(velocity, axis))
                            earliest = max(earliest, separation / rate)
                        }
                    }
                    if abs(sideNow) + abs(lateral) * min(0.35, earliest) > clearance + 0.12 { return nil }
                }
            }
            return contact
        }
        return nil
    }

    func gap(to other: NearbyVehicle, velocity: SIMD2<Double> = .zero,
             footprint: RoadFootprint? = nil) -> Double? {
        guard other.id != car.id, abs(other.z - car.z) < 1.8,
              other.isValid, let size = VehicleSilhouette(model: other.model).roadHalfSize else { return nil }
        let yaw = Double(other.heading)
        let across = SIMD2(cos(yaw), sin(yaw))
        let center = SIMD2(other.x, other.y) + SIMD2(-across.y, across.x) * (footprint?.offset ?? 0)
        return gap(center: center, across: across, size: footprint?.half ?? size, velocity: velocity)
    }

    func gap(to player: NearbyPlayer, velocity: SIMD2<Double> = .zero) -> Double? {
        guard player.vehicleID == nil, abs((player.z ?? car.z) - car.z) < 1.8 else { return nil }
        return gap(center: SIMD2(player.x, player.y), across: nil, size: SIMD2(repeating: 0.25),
                   velocity: velocity)
    }

    func covers(_ path: RoadPath) -> Bool {
        reverse == path.reverse && horizon >= path.horizon && curvature == path.curvature && arc == path.arc
            && brakingTurn == path.brakingTurn
            && lead == path.lead && half == path.half && pivotOffset == path.pivotOffset
            && car.id == path.car.id && car.model == path.car.model && car.x == path.car.x
            && car.y == path.car.y && car.z == path.car.z && car.angle == path.car.angle
    }

    // Translate a hit on a bumper chord back to distance travelled by
    // the centre. Probe near sections first and stop beyond the nearest hit.
    func wallGap(extraStraight: Double = 0, hit: (SIMD2<Double>, SIMD2<Double>) -> Double?) -> Double? {
        let extra = arc == 0 ? max(0, extraStraight) : 0
        var best: Double?
        func probe(_ a: Pose, _ b: Pose, side: Double, tail: Bool = false) {
            let along = tail ? -half.y : half.y
            let pad = !tail && a.travel == 0 ? 0.35 : 0
            let from = a.center + a.direction * (along - pad) + a.right * side
            let to = b.center + b.direction * (along + extra) + b.right * side
            let start = a.travel - pad
            let limit = min(b.travel + extra, best ?? (horizon + extra))
            guard limit > start else { return }
            let end = from + (to - from) * ((limit - start) / (b.travel + extra - start))
            guard let fraction = hit(from, end), (0...1).contains(fraction) else { return }
            best = max(0, start + fraction * (limit - start))
        }
        let bend = course.count - 2
        if bend > 0 {
            let edge = (curvature > 0 ? -1.0 : 1.0) * half.x * 0.98
            let rear = max(1, Int((Double(bend) * min(1, (half.y - pivotOffset) / arc)).rounded()))
            // On a tight turn a single chord cuts inside the tail swing
            // and can miss a short wall beside the rear quarter. Use the
            // spare probe on short bends (six front rays instead of nine).
            let split = arc <= 3.5 ? rear / 2 : 0
            if split > 0 { probe(course[0], course[split], side: edge, tail: true) }
            probe(course[split], course[rear], side: edge, tail: true)
        }
        var start = 0
        while start < course.count - 1 {
            let end = start == bend ? bend + 1 : (start == 0 && arc > 3.5 ? bend / 2 : bend)
            for offset in [0.0, -0.98, 0.98] {
                let side = half.x * offset
                // A single chord cuts inside the outer bumper by over 25 cm
                // at full lock. Isolate the initial padded section and split
                // the rest. Short bends have two spare rays in the ten-ray
                // budget. Skip nearly straight arcs (sagitta below ~5 cm).
                if start == 0, end == bend, bend >= 4, offset * curvature < 0,
                   arc * turnAngle > 0.40 {
                    let middle = (bend + 1) / 2
                    probe(course[0], course[1], side: side)
                    probe(course[1], course[middle], side: side)
                    probe(course[middle], course[end], side: side)
                } else {
                    probe(course[start], course[end], side: side)
                }
                if best == 0 { return 0 }
            }
            if let best, best <= course[end].travel { break }
            start = end
        }
        return best
    }

    // Cache only the static map. Each update still sweeps the current
    // vehicles and pedestrians. Keep the original ray origin so successive
    // small lateral changes cannot accumulate into an untested lane.
    struct WallScan {
        private var original: RoadPath?
        private var reach: Double = 0
        private var contact: Double?

        private func advance(from a: RoadPath, to b: RoadPath) -> Double? {
            guard a.arc == 0, b.arc == 0, a.reverse == b.reverse,
                  a.car.id == b.car.id, a.car.model == b.car.model,
                  a.car.angle == b.car.angle, a.car.z == b.car.z,
                  a.half == b.half, a.pivotOffset == b.pivotOffset else { return nil }
            let delta = SIMD2(b.car.x - a.car.x, b.car.y - a.car.y)
            let travel = a.dot(delta, a.direction)
            guard travel >= 0, abs(a.dot(delta, a.right)) <= 0.00001 else { return nil }
            return travel
        }

        mutating func distance(_ path: RoadPath, hit: (SIMD2<Double>, SIMD2<Double>) -> Double?) -> Double? {
            if let original {
                if original.covers(path) {
                    return contact.flatMap { $0 <= path.horizon ? $0 : nil }
                }
                if let offset = advance(from: original, to: path) {
                    if let contact, offset < contact {
                        let remaining = contact - offset
                        return remaining <= path.horizon ? remaining : nil
                    }
                    if contact == nil && offset + path.horizon <= reach { return nil }
                }
            }
            // Look ahead two fifths of a second at top speed. Do not use a
            // hit beyond the current braking horizon to slow the vehicle.
            let extra: Double = path.arc == 0 ? (path.reverse ? 2 : 8) : 0
            original = path
            reach = path.horizon + extra
            contact = path.wallGap(extraStraight: extra, hit: hit)
            return contact.flatMap { $0 <= path.horizon ? $0 : nil }
        }
    }

    // At or below 7.5 m/s the turning angle per metre is already constant.
    // Only rely on the braking arc until the command expires or its new
    // target speed is reached. Reverse never exceeds 5 m/s.
    func tighteningDistance(speed: Double, pedal: Double) -> Double {
        let initial = min(20, speed)
        let target = max(0, pedal * 20)
        guard arc > 0, !reverse, initial > 7.5, target < initial else { return 0 }
        let duration = min(Self.inputTimeout, (initial - target) / 14)
        return duration * (initial - 7 * duration)
    }

    func limitedPedal(_ pedal: Double, gap: Double) -> Double {
        guard gap.isFinite else { return pedal }
        // Peace driveTick decelerates at 14 m/s². Leave 20 cm at the bumper.
        let margin = max(0, gap - 0.20)
        guard margin > 0 else { return 0 }
        // Ease the reserve from 380 to 250 ms over the last 13 metres
        // for parking. At 10 ms/m the requested speed remains monotone
        // even at 20 m/s (4 * 0.01 * 20 < 1). Never shorten a slow sample.
        let reserve = min(Self.inputTimeout, 0.25 + 0.01 * gap)
        let reaction = 14.0 * 4 * max(commandInterval, reserve)
        let limit = sqrt(reaction * reaction + 28 * margin) - reaction
        return reverse ? max(pedal, -limit / 5) : min(pedal, limit / 20)
    }

    static func steering(_ input: Double, speed: Double?) -> Double {
        let speed = speed ?? 0
        // Preserve full lock for parking. Reduce abrupt corrections once
        // the server reaches the maximum yaw rate at 7.5 m/s.
        let t = min(1, max(0, (speed - 7.5) / 12.5))
        return input * (1 - 0.35 * t * t * (3 - 2 * t))
    }
}

struct DriveInput {
    enum Button { case left, right, brake, gas }
    private var held: [Button] = []

    mutating func stopIfMissing(_ stream: WorldStream, source: MovementContext?, release: inout MovementRelease) {
        guard stream.waitingForVehicle, !idle else { return }
        held.removeAll()
        release.schedule(source)
    }

    mutating func set(_ button: Button, pressed: Bool) {
        if !pressed { held.removeAll { $0 == button } }
        else if !held.contains(button) { held.append(button) }
    }

    private func axis(_ negative: Button, _ positive: Button) -> Double {
        guard let last = held.last(where: { $0 == negative || $0 == positive }) else { return 0 }
        return last == negative ? -1 : 1
    }

    func packet(playing: Bool) -> (steer: Double, pedal: Double)? {
        guard playing, !idle else { return nil }
        return (steering, throttle)
    }

    var steering: Double { axis(.left, .right) }
    var throttle: Double { axis(.brake, .gas) }
    var idle: Bool { held.isEmpty }
}

struct BoardingState {
    struct Step: Equatable {
        let entering: Bool
        let east, up, south: Double
        var duration: Double { min(0.55, 0.30 + hypot(east, south) * 0.09) }
    }

    private var previous: (x: Double, y: Double, z: Double, vehicle: Int?, visible: Bool)?
    // A transfer can skip the on-foot packet, or the vehicle can enter
    // the stream later. Never blend between two unrelated car anchors.
    private(set) var anchorChanged = false

    mutating func update(x: Double, y: Double, z: Double, vehicle: Int?,
                         visible: Bool, reset: Bool) -> Step? {
        let oldAnchor = previous.flatMap { $0.visible ? $0.vehicle : nil }
        anchorChanged = reset || oldAnchor != (visible ? vehicle : nil)
        guard x.isFinite, y.isFinite, z.isFinite else {
            previous = nil
            anchorChanged = true
            return nil
        }
        defer { previous = (x, y, z, vehicle, visible) }
        guard !reset, let p = previous, (vehicle == nil) != (p.vehicle == nil),
              (vehicle == nil ? p.visible : visible) else { return nil }
        let offset = Step(entering: vehicle != nil, east: p.x - x, up: p.z - z, south: y - p.y)
        // The server permits entry within 3 m. Do not animate teleports or
        // a vehicle appearing late in the streamed set as a door crossing.
        guard abs(offset.up) <= 1.25, hypot(hypot(offset.east, offset.south), offset.up) <= 3.05 else { return nil }
        return offset
    }
}

// One list of placement offsets per horizontal cell. Large or unknown
// bounds stay in a small shared list instead of filling the entire grid.
struct FloorCells {
    private struct Key: Hashable {
        let x, y: Int

        init?(_ x: Float, _ y: Float) {
            guard abs(x) <= 1_000_000, abs(y) <= 1_000_000 else { return nil }
            self.x = Int(floor(x / 8))
            self.y = Int(floor(y / 8))
        }

        init(column: Int, row: Int) { x = column; y = row }
    }

    private var cells: [Key: [Int]] = [:]
    private var shared: [Int] = []

    mutating func add(_ id: Int, low: SIMD3<Float>, high: SIMD3<Float>) {
        guard let a = Key(low.x, low.y), let b = Key(high.x, high.y),
              a.x <= b.x, a.y <= b.y, (b.x - a.x + 1) * (b.y - a.y + 1) <= 128 else {
            shared.append(id)
            return
        }
        for y in a.y...b.y {
            for x in a.x...b.x {
                cells[Key(column: x, row: y), default: []].append(id)
            }
        }
    }

    // Merge the two sorted lists without allocating on the frame path.
    // Preserve the loader's tie order when two surfaces are equally close.
    func visit(x: Float, y: Float, _ body: (Int) -> Void) {
        let local = Key(x, y).flatMap { cells[$0] } ?? []
        var cursor = 0
        for id in local {
            while cursor < shared.count && shared[cursor] < id {
                body(shared[cursor])
                cursor += 1
            }
            body(id)
        }
        while cursor < shared.count {
            body(shared[cursor])
            cursor += 1
        }
    }

    // A sight line only needs a yes/no answer, unlike floor and bumper
    // probes. Visit a placement once even when it spans several cells.
    // Return nil for a query outside the small local neighbourhood.
    func blocked(low: SIMD3<Float>, high: SIMD3<Float>, by hit: (Int) -> Bool) -> Bool? {
        guard let a = Key(low.x, low.y), let b = Key(high.x, high.y),
              a.x <= b.x, a.y <= b.y, (b.x - a.x + 1) * (b.y - a.y + 1) <= 16 else { return nil }
        if shared.contains(where: hit) { return true }
        if a == b { return cells[a]?.contains(where: hit) ?? false }
        var seen = Set<Int>()
        for y in a.y...b.y {
            for x in a.x...b.x {
                guard let ids = cells[Key(column: x, row: y)] else { continue }
                for id in ids where seen.insert(id).inserted {
                    if hit(id) { return true }
                }
            }
        }
        return false
    }
}

#if canImport(SceneKit)
// An immutable region consists of placed models, each with its own
// transformed frame hierarchy. Build this on the reader before publication.
// Never index the moving floating origin or cull by model pivot alone.
final class MapFloors {
    struct Result {
        let height: Double?
        let candidates: Int
        let examined: Int
    }
    private struct Placement {
        let node: SCNNode
        var low = SIMD3<Float>(repeating: -.infinity)
        var high = SIMD3<Float>(repeating: .infinity)

        private static func finite(_ p: SIMD3<Float>) -> Bool {
            p.x.isFinite && p.y.isFinite && p.z.isFinite
        }

        init(_ node: SCNNode) {
            self.node = node
            let box = node.boundingBox
            let a = SIMD3(Float(box.min.x), Float(box.min.y), Float(box.min.z))
            let b = SIMD3(Float(box.max.x), Float(box.max.y), Float(box.max.z))
            // Unknown or degenerate bounds must never suppress a hit.
            guard a.x <= b.x, a.y <= b.y, a.z <= b.z, a != b,
                  Self.finite(a), Self.finite(b) else { return }
            let m = node.simdTransform
            let mid = (a + b) * 0.5
            let transformed = m * SIMD4<Float>(mid, 1)
            let center = SIMD3(transformed.x, transformed.y, transformed.z)
            let half = (b - a) * 0.5
            func extent(_ axis: SIMD4<Float>) -> SIMD3<Float> {
                SIMD3(abs(axis.x), abs(axis.y), abs(axis.z))
            }
            let u = extent(m.columns.0) * half.x
            let v = extent(m.columns.1) * half.y
            let span = u + v + extent(m.columns.2) * half.z
            let radius = span + SIMD3<Float>(repeating: 0.04)
            guard Self.finite(center), Self.finite(radius) else { return }
            low = center - radius
            high = center + radius
        }

        func intersects(_ x: Float, _ y: Float, _ bottom: Float, _ top: Float) -> Bool {
            x >= low.x && x <= high.x && y >= low.y && y <= high.y && top >= low.z && bottom <= high.z
        }
    }

    private let entries: [Placement]
    private let cells: FloorCells
    let region: SCNNode
    private static let options: [String: Any] = [
        SCNHitTestOption.backFaceCulling.rawValue: false,
        SCNHitTestOption.searchMode.rawValue: SCNHitTestSearchMode.all.rawValue
    ]

    init(_ region: SCNNode) {
        self.region = region
        let placements = region.childNodes.map(Placement.init)
        var grid = FloorCells()
        for (i, item) in placements.enumerated() {
            grid.add(i, low: item.low, high: item.high)
        }
        entries = placements
        cells = grid
    }

    // Coordinates here are in the region frame, just like floor queries.
    // The boxes only reject distant objects. SceneKit checks actual triangles.
    func blocked(from start: SCNVector3, to end: SCNVector3) -> Bool {
        let a = SIMD3(Float(start.x), Float(start.y), Float(start.z))
        let b = SIMD3(Float(end.x), Float(end.y), Float(end.z))
        let low = simd_min(a, b), high = simd_max(a, b)
        if region.geometry == nil, !entries.isEmpty,
           let result = cells.blocked(low: low, high: high, by: { id in
               let item = entries[id]
               guard high.x >= item.low.x, low.x <= item.high.x,
                     high.y >= item.low.y, low.y <= item.high.y,
                     high.z >= item.low.z, low.z <= item.high.z else { return false }
               let node = item.node
               return MapWall.blocked(in: node, from: node.convertPosition(start, from: region),
                                     to: node.convertPosition(end, from: region))
           }) { return result }
        return MapWall.blocked(in: region, from: start, to: end)
    }

    func probe(x: Double, y: Double, center: Double, reach: Double, indexed: Bool = true) -> Result {
        let px = Float(x), py = Float(y)
        let top = Float(center + reach), bottom = Float(center - reach)
        let start = SCNVector3(px, py, top)
        let end = SCNVector3(px, py, bottom)
        var best: Double?
        var tested = 0
        func search(_ node: SCNNode, _ a: SCNVector3, _ b: SCNVector3) {
            for hit in node.hitTestWithSegment(from: a, to: b, options: Self.options) {
                let n = region.convertVector(hit.localNormal, from: hit.node)
                guard GroundTrack.walkable(normal: SIMD3(Float(n.x), Float(n.y), Float(n.z))) else { continue }
                let h = Double(region.convertPosition(hit.localCoordinates, from: hit.node).z)
                if best.map({ abs(h - center) < abs($0 - center) }) ?? true { best = h }
            }
        }
        var examined = 0
        if indexed && region.geometry == nil && !entries.isEmpty {
            cells.visit(x: px, y: py) { id in
                examined += 1
                let item = entries[id]
                guard item.intersects(px, py, bottom, top) else { return }
                tested += 1
                let node = item.node
                search(node, node.convertPosition(start, from: region), node.convertPosition(end, from: region))
            }
        } else {
            tested = entries.count
            examined = entries.count
            search(region, start, end)
        }
        return Result(height: best, candidates: tested, examined: examined)
    }
}

// Query in the static region's own Z-up coordinates. The parent may be
// rotating or interpolating relative to a moving driver.
enum MapWall {
    private static let anyHit: [String: Any] = [
        SCNHitTestOption.backFaceCulling.rawValue: false,
        SCNHitTestOption.searchMode.rawValue: SCNHitTestSearchMode.any.rawValue
    ]

    static func blocked(in region: SCNNode, from start: SCNVector3, to end: SCNVector3) -> Bool {
        !region.hitTestWithSegment(from: start, to: end, options: anyHit).isEmpty
    }

    private static let closest: [String: Any] = [
        SCNHitTestOption.backFaceCulling.rawValue: false,
        SCNHitTestOption.searchMode.rawValue: SCNHitTestSearchMode.closest.rawValue
    ]
    private static let all: [String: Any] = [
        SCNHitTestOption.backFaceCulling.rawValue: false,
        SCNHitTestOption.searchMode.rawValue: SCNHitTestSearchMode.all.rawValue
    ]

    // Billboard coordinates in metres. Only consider a raised baseline if
    // the camera can see the actor and both revised lower corners.
    static func namePlacement(_ fit: NameplateFit, in region: SCNNode, at base: SIMD3<Float>,
                              eye: SIMD3<Float>, right: SIMD3<Float>, floors: MapFloors? = nil) -> SIMD2<Float> {
        guard fit.shift == 0, fit.half <= 1.16 else { return SIMD2(fit.shift, 0) }
        func local(_ point: SIMD3<Float>) -> SCNVector3 {
            let p = region.simdConvertPosition(point, from: nil)
            return SCNVector3(x: .init(p.x), y: .init(p.y), z: .init(p.z))
        }
        let camera = local(eye)
        let center = base + SIMD3<Float>(0, 0.09, 0)
        func unobstructed(_ point: SIMD3<Float>) -> Bool {
            let target = local(point)
            if let floors, floors.region === region { return !floors.blocked(from: camera, to: target) }
            return !blocked(in: region, from: camera, to: target)
        }
        let side = right * fit.half
        func corners(_ at: SIMD3<Float>) -> Bool {
            let bottom = at - SIMD3<Float>(0, 0.04, 0)
            return unobstructed(bottom - side) && unobstructed(bottom + side)
        }
        // A projecting sill can cover the lower edge but miss the entire
        // horizontal centre segment. A walkable top still occludes text.
        let clipped = !corners(base)
        if clipped {
            guard unobstructed(base - SIMD3<Float>(0, 0.45, 0)) else { return .zero }
            // From an oblique angle the station sill can still cover the
            // right edge at 30 cm. Prefer the lowest clear baseline, and
            // never move a hidden player's label above the obstruction.
            func fits(at height: Float) -> Bool {
                let raised = base + SIMD3<Float>(0, height, 0)
                return corners(raised) && unobstructed(raised)
            }
            if fits(at: 0.30) { return SIMD2(0, 0.30) }
            if fits(at: 0.55) { return SIMD2(0, 0.55) }
        }
        let shift = fit.avoidingWall { reach in
            let side = right * reach
            guard let hit = contact(in: region, from: local(center - side), to: local(center + side)) else { return nil }
            return Float(hit.distance) - reach
        } visible: {
            clipped || unobstructed(base - SIMD3<Float>(0, 0.45, 0))
        } clear: { offset in
            unobstructed(center + right * offset)
        }
        return SIMD2(shift, 0)
    }

    static func contact(in region: SCNNode, from start: SCNVector3, to end: SCNVector3) -> WalkIntent.Contact? {
        guard let first = region.hitTestWithSegment(from: start, to: end, options: closest).first else {
            return nil
        }
        func wall(_ hit: SCNHitTestResult) -> WalkIntent.Contact? {
            let n = region.convertVector(hit.localNormal, from: hit.node)
            guard !GroundTrack.walkable(normal: SIMD3(Float(n.x), Float(n.y), Float(n.z))) else { return nil }
            let p = region.convertPosition(hit.localCoordinates, from: hit.node)
            let distance = hypot(Double(p.x - start.x), Double(p.y - start.y))
            guard distance.isFinite else { return nil }
            return WalkIntent.Contact(distance: distance, normal: SIMD3(Double(n.x), Double(n.y), Double(n.z)))
        }
        if let contact = wall(first) { return contact }
        // The closest face was walkable. A wall can meet a ramp at exactly
        // the same point, so do not step past the ramp to restart the ray.
        var best: WalkIntent.Contact?
        for hit in region.hitTestWithSegment(from: start, to: end, options: all) {
            if let candidate = wall(hit), candidate.distance < (best?.distance ?? .infinity) {
                best = candidate
            }
        }
        return best
    }
}
#endif

// RenderWare pedestrians are anchored one metre above the sole. Follow
// short changes in support, never search the entire column below a bridge.
struct GroundTrack {
    private var last: SIMD3<Double>?
    private var misses = 0.0
    private(set) var height: Double?

    mutating func resolve(x: Double, y: Double, z: Double,
                          probe: (Double, Double) -> Double?) -> Double {
        let point = SIMD3(x, y, z)
        guard x.isFinite, y.isFinite, z.isFinite else { self = Self(); return z }
        if point == last { return height ?? z }
        let travel = last.map { hypot(x - $0.x, y - $0.y) } ?? 0
        if travel > 1.8 || abs(z - (last?.z ?? z)) > 1.2 { self = Self() }
        defer { last = point }
        let base = height ?? z
        let reach = height == nil ? 0.48 : min(1.05, 0.31 + travel * 0.65)
        if let floor = probe(base - 1, reach), floor.isFinite,
           abs(floor + 1 - base) <= reach, abs(floor + 1 - z) <= 4 {
            height = floor + 1
            misses = 0
        } else {
            // Bridge a narrow mesh seam, but never invent a long invisible floor.
            misses += travel
            if misses > 0.48 || abs(base - z) > 4 { height = nil }
        }
        return height ?? z
    }

    func sampled(x: Double, y: Double, z: Double) -> Bool {
        last == SIMD3(x, y, z)
    }

    // A stationary peer has a valid cached support even when three
    // other players come closer. Only moving peers consume the ray budget.
    mutating func peerHeight(x: Double, y: Double, z: Double, budget: inout Int,
                             probe: (Double, Double) -> Double?) -> Double {
        if let last {
            if last == SIMD3(x, y, z) { return height ?? z }
            if budget == 0 {
                // A deferred ray isn't a hole in the mesh. A runner can
                // cover two steps (56 cm) per reply. Keep a confirmed
                // support for up to half the 1.8 m continuity distance.
                // Actual misses still obey the shorter mesh-seam limit.
                let hold = height != nil && misses == 0 ? 0.90 : 0.48
                guard hypot(x - last.x, y - last.y) <= hold, abs(z - last.z) <= 0.3 else {
                    self = Self()
                    return z
                }
                return height ?? z
            }
        }
        guard budget > 0 else { return z }
        budget -= 1
        return resolve(x: x, y: y, z: z, probe: probe)
    }

    static func walkable(normal: SIMD3<Float>) -> Bool {
        let squared = normal.x * normal.x + normal.y * normal.y + normal.z * normal.z
        return squared.isFinite && squared > 0 && normal.z * normal.z >= 0.5 * squared
    }
}

// A busy stairway must not give every snapshot's three floor probes
// to the same three players. The stream is already ordered by distance.
struct PeerGround {
    private struct Entry {
        var track = GroundTrack()
        var lastProbe = 0
        var height: Double?
    }

    private var entries: [String: Entry] = [:]
    private var lastSample: TimeInterval?
    private var serial = 0

    func height(for key: String) -> Double? { entries[key]?.height }
    func sampled(_ key: String) -> Bool { (entries[key]?.lastProbe ?? 0) > 0 }

    mutating func update(_ stream: WorldStream, defaultZ: Double,
                         probe: (NearbyPlayer, Double, Double) -> Double?) {
        guard stream.sampledAt != lastSample else { return }
        lastSample = stream.sampledAt
        if stream.peers.isEmpty {
            if !entries.isEmpty { entries.removeAll(keepingCapacity: true) }
            return
        }
        for key in entries.keys where !stream.peerKeys.contains(key) {
            entries.removeValue(forKey: key)
        }
        // Keep just the oldest three requests, breaking ties by distance.
        // A stationary pedestrian already has a result and takes no slot.
        var chosen: [(index: Int, order: Int)] = []
        for (index, peer) in stream.peers.enumerated() {
            let p = peer.player
            guard peer.distanceSquared <= 196, p.vehicleID == nil else {
                entries.removeValue(forKey: peer.key)
                continue
            }
            let entry = entries[peer.key]
            if entry?.track.sampled(x: p.x, y: p.y, z: p.z ?? defaultZ) == true { continue }
            let order = entry?.lastProbe ?? 0
            let slot = chosen.firstIndex { $0.order > order } ?? chosen.count
            if slot < 3 {
                if chosen.count == 3 { chosen.removeLast() }
                chosen.insert((index, order), at: slot)
            }
        }
        guard !chosen.isEmpty else { return }
        for (index, peer) in stream.peers.enumerated() where peer.distanceSquared <= 196 {
            let p = peer.player
            guard p.vehicleID == nil else { continue }
            var entry = entries[peer.key] ?? Entry()
            let z = p.z ?? defaultZ
            if entry.track.sampled(x: p.x, y: p.y, z: z) { continue }
            let slot = chosen.firstIndex { $0.index == index }
            var budget = slot == nil ? 0 : 1
            // Keep service order independent of distance changes in the next snapshot.
            if let slot { entry.lastProbe = serial + slot + 1 }
            entry.height = entry.track.peerHeight(x: p.x, y: p.y, z: z, budget: &budget) { center, reach in
                probe(p, center, reach)
            }
            entries[peer.key] = entry
        }
        serial += chosen.count
    }
}

struct WalkingPhase {
    enum Change: Equatable { case stand, step(Double) }
    private var previous: (Double, Double, Double)?
    private var phase = 0.0
    private var lastMotion: TimeInterval?
    private var riding = false
    private(set) var previousBlend = 0.0
    private(set) var settleDelay = 0.32
    private(set) var runBlend = 0.0
    private(set) var advance = 0.0
    private var playback = 0.0
    private var initialStrength = 0.0
    static let fadeDuration = 0.16
    private(set) var duration = 0.10

    // Sample absolute coordinates. Camera drags and movement of the observer
    // can refresh the scene without the player taking a step.
    mutating func update(x: Double, y: Double, reset: Bool,
                         inVehicle: Bool = false,
                         elevation: Double = 0,
                         travelTime: TimeInterval? = nil,
                         now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Change? {
        guard x.isFinite, y.isFinite, now.isFinite else { self = Self(); return .stand }
        guard elevation.isFinite else { self = Self(); return .stand }
        defer { previous = (x, y, elevation) }
        // The offset between a seat and the door is not a stride.
        guard !reset, !inVehicle, !riding, let last = previous else {
            let alreadySeated = riding && inVehicle && !reset
            self = Self()
            riding = inVehicle
            lastMotion = now
            if alreadySeated { return nil }
            return .stand
        }
        let distance = hypot(x - last.0, y - last.1)
        // Do not turn vertical corrections into a sprint or a step in place.
        let rise = min(abs(elevation - last.2), distance * 0.8)
        guard distance <= 2.5 else { self = Self(); lastMotion = now; return .stand }
        guard distance > 0.002 else { return nil }
        let elapsed = now - (lastMotion ?? now)
        lastMotion = now
        // Ignore camera-only refreshes and avoid classifying a delayed snapshot as a sprint.
        // An early snapshot replaces the active SceneKit action. Resume
        // from the displayed phase and blend, retaining the distance owed.
        let interrupted = elapsed >= 0 && elapsed < duration && playback > 0
        let progress = interrupted ? elapsed / duration : 1
        let remaining = playback * (1 - progress)
        // Preserve the actual envelope if another update interrupts the
        // first few frames or the return to idle.
        initialStrength = playback == 0 || elapsed < 0 ? 0 : amplitude(at: elapsed)
        previousBlend = sample(fraction: progress).blend
        if elapsed >= 0.035 && elapsed <= 0.55 {
            settleDelay = min(0.55, max(0.32, elapsed + 0.08))
            let target = min(1, max(0, (distance / elapsed - 1.65) / 0.85))
            runBlend += (target - runBlend) * min(1, elapsed / 0.20)
            duration = min(0.20, elapsed)
        } else if elapsed > 0.55 || elapsed < 0 {
            previousBlend = 0
            runBlend = 0
            duration = 0.10
            settleDelay = 0.32
        }
        if let travelTime, travelTime.isFinite, travelTime > 0 {
            duration = min(0.32, travelTime)
            settleDelay = max(settleDelay, duration + 0.06)
        }
        // The walking ankle covers 62 cm in half a cycle. Running has a shorter contact phase.
        advance = hypot(distance, rise) / (1.24 + 0.76 * runBlend)
        // A large correction can exceed one cycle. Advance the end pose
        // by exactly what will play, or the first frame skips ahead.
        let played = min(1, advance)
        playback = played + remaining
        phase = (phase + played).truncatingRemainder(dividingBy: 1)
        return .step(phase)
    }

    func sample(fraction: Double) -> (phase: Double, blend: Double) {
        let t = min(1, max(0, fraction))
        // Preserve the full step at low update rates. For a large network
        // correction animate at most one cycle, ending at the observed phase.
        let start = phase - playback * (1 - t)
        let ease = t * t * (3 - 2 * t)
        return (start - floor(start), previousBlend + (runBlend - previousBlend) * ease)
    }

    func amplitude(at seconds: TimeInterval) -> Double {
        if seconds >= settleDelay {
            let t = min(1, (seconds - settleDelay) / Self.fadeDuration)
            return 1 - t * t * (3 - 2 * t)
        }
        let t = min(1, max(0, seconds / min(duration, 0.075)))
        return initialStrength + (1 - initialStrength) * t * t * (3 - 2 * t)
    }

    // Only the two neighbouring poses in each active gait can contribute.
    static func poseMask(phase: Double, blend: Double) -> Int {
        let i = Int(phase * 8) & 7
        let pair = (1 << i) | (1 << ((i + 1) & 7))
        return (blend < 1 ? pair : 0) | (blend > 0 ? pair << 8 : 0)
    }

    static func weight(_ index: Int, phase: Double, runBlend: Double = 0) -> Double {
        guard (0..<16).contains(index) else { return 0 }
        let gap = abs(Double(index % 8) - phase * 8)
        let share = index < 8 ? 1 - runBlend : runBlend
        return share * max(0, 1 - min(gap, 8 - gap))
    }
}

// Screen stick uses x right / z down; open.mp uses x east / y north.
struct WalkIntent: Equatable {
    // open.mp faces north at zero and turns counterclockwise.
    var facingDegrees: Double { atan2(-dx, dy) * 180 / .pi }

    let dx, dy: Double
    init?(x: Double, down: Double, cameraHeading: Double = 0) {
        let magnitude = hypot(x,down)
        guard magnitude.isFinite, magnitude > 0.12, cameraHeading.isFinite else { return nil }
        let divisor = max(1,magnitude)
        let yaw = cameraHeading.truncatingRemainder(dividingBy: 360) * .pi / 180
        let right = x / divisor
        let forward = -down / divisor
        dx = right * cos(yaw) - forward * sin(yaw)
        dy = right * sin(yaw) + forward * cos(yaw)
    }

    // SceneKit +Z is south. The screen-right axis remains usable even
    // when the camera is looking straight down at the map.
    func projected(rightX: Double, rightZ: Double) -> Self? {
        guard rightX.isFinite, rightZ.isFinite, hypot(rightX, rightZ) > 0.0001 else { return nil }
        return Self(x: dx, down: -dy, cameraHeading: atan2(-rightZ, rightX) * 180 / .pi)
    }

    // At 3 m/s the server can keep a direction for 380 ms, plus a final
    // 50 ms tick. Reserve the player's radius even if the stop packet is late.
    private static let travel = 3.0 * (0.38 + 0.05)
    private static let clearance = 0.25
    var probeLength: Double { Self.clearance + Self.travel * hypot(dx, dy) }

    struct Contact {
        let distance: Double
        let normal: SIMD3<Double>
    }

    // Sweep the pedestrian centre through a vehicle's horizontal footprint.
    // The local axes match the renderer, with positive heading turning west.
    func vehicleContact(_ car: NearbyVehicle, x: Double, y: Double, z: Double,
                        footprint: RoadFootprint? = nil) -> Contact? {
        let east = x - car.x, north = y - car.y
        let reach = footprint.map { $0.half.x + $0.half.y + abs($0.offset) + probeLength + Self.clearance } ?? 8
        guard abs(z - car.z) < 1.65, east * east + north * north < reach * reach, car.isValid else { return nil }
        guard let size = VehicleSilhouette(model: car.model).roadHalfSize else { return nil }
        let extent = (footprint?.half ?? size) + SIMD2(repeating: Self.clearance)
        let yaw = Double(car.heading)
        let c = cos(yaw), s = sin(yaw)
        let point = SIMD2(east * c + north * s, north * c - east * s - (footprint?.offset ?? 0))
        let direction = SIMD2(dx * c + dy * s, dy * c - dx * s) / hypot(dx, dy)
        let margin = extent - SIMD2(abs(point.x), abs(point.y))
        let epsilon = 0.000001
        var enter = -Double.infinity, exit = probeLength - Self.clearance
        var axis = 0
        if margin.x >= -epsilon && margin.y >= -epsilon {
            // A car can move over the player or leave them inside the
            // clearance after exit. Always allow an escape or a tangent.
            axis = margin.x <= margin.y ? 0 : 1
            guard point[axis] * direction[axis] < -epsilon else { return nil }
            enter = 0
        } else {
            for i in 0..<2 {
                if abs(direction[i]) < epsilon {
                    if margin[i] <= epsilon { return nil }
                    continue
                }
                let a = (-extent[i] - point[i]) / direction[i]
                let b = (extent[i] - point[i]) / direction[i]
                if min(a, b) > enter { enter = min(a, b); axis = i }
                exit = min(exit, max(a, b))
            }
            guard enter >= 0, enter + epsilon < exit else { return nil }
        }
        let normal = axis == 0 ? SIMD3(c, s, 0) : SIMD3(-s, c, 0)
        // approachingWall already subtracts clearance from the contact.
        return Contact(distance: enter + Self.clearance, normal: normal)
    }

    func constrained(by probe: (Self) -> Contact?) -> Self? {
        guard let hit = probe(self) else { return self }
        if let step = approachingWall(at: hit.distance) { return step }
        // Keep only the component parallel to a wall. The mesh can be
        // double-sided, so this must work with either normal orientation.
        let n = hit.normal
        let width = hypot(n.x, n.y)
        guard hit.distance.isFinite, hit.distance >= 0, width.isFinite,
              width > 0.0001, abs(n.z) <= width else { return nil }
        let tx = -n.y / width, ty = n.x / width
        let along = dx * tx + dy * ty
        guard let slide = Self(x: along * tx, down: -along * ty) else { return nil }
        // Probe the new direction once. Never bounce around an inside corner.
        guard let corner = probe(slide) else { return slide }
        return slide.approachingWall(at: corner.distance)
    }

    func approachingWall(at distance: Double) -> Self? {
        guard distance.isFinite, distance > Self.clearance else { return nil }
        let fraction = min(1, (distance - Self.clearance) / (probeLength - Self.clearance))
        return Self(x: dx * fraction, down: -dy * fraction)
    }
}

// Coordinates in the vertical plane through the requested camera heading.
// Check each candidate from its own look-at point.
struct FollowCameraOffset: Equatable {
    let back: Float
    let up: Float
    let focusHeight: Float

    init(back: Float, up: Float, focusHeight: Float = 0.5) {
        self.back = back
        self.up = up
        self.focusHeight = focusHeight
    }

    var distance: Float { hypot(back, up) }

    struct Contact {
        let distance: Float
        let normalY: Float

        init(_ distance: Float, normalY: Float = 0) {
            self.distance = distance
            self.normalY = normalY
        }
    }

    func resolved(driving: Bool, contact: (Self) -> Contact?) -> Self {
        func clipped(_ ray: Self, hit: Float) -> Self {
            let length = ray.distance
            let clearance = min(0.25, hit * 0.5)
            let ratio = min(1, max(0.001, hit - clearance) / length)
            return Self(back: ray.back * ratio, up: ray.up * ratio, focusHeight: ray.focusHeight)
        }
        guard distance.isFinite, distance > 0, let hit = contact(self),
              hit.distance.isFinite, hit.distance >= 0 else { return self }
        let direct = clipped(self, hit: hit.distance)
        let minimum: Float = driving ? 3.8 : 2.15
        var best = direct
        func consider(_ ray: Self) {
            let candidate: Self
            if let obstacle = contact(ray) {
                guard obstacle.distance.isFinite, obstacle.distance >= 0 else { return }
                candidate = clipped(ray, hit: obstacle.distance)
            } else {
                candidate = ray
            }
            if candidate.distance > best.distance { best = candidate }
        }
        // When the shoulder is enclosed, save the third probe for a lower
        // focus point. A ray from the same enclosed origin rarely helps.
        if direct.distance >= 0.5, up > 0, hit.normalY.isFinite, abs(hit.normalY) >= 0.8 {
            // Both sides of a canopy can be hit. Keep the requested radius
            // and yaw under its underside, then test for a wall in that path.
            let ceiling = up * min(1, hit.distance / distance)
            let rise = ceiling - min(0.25, ceiling * 0.5)
            consider(Self(back: sqrt(max(0, distance * distance - rise * rise)),
                          up: rise, focusHeight: focusHeight))
        }
        guard best.distance < minimum else { return best }
        // A wall behind a canopy may cut off the flatter ray while leaving
        // room above the player. Preserve the original wall avoidance path.
        let lift = sqrt(max(0, minimum * minimum - direct.distance * direct.distance))
        consider(Self(back: max(0.01, direct.back), up: hypot(direct.up, lift), focusHeight: focusHeight))
        if best.distance < 0.5 {
            consider(Self(back: minimum, up: 0, focusHeight: 0))
        }
        return best
    }
}

// SceneKit looks along local -Z. Derive the entire basis from yaw and the
// resolved camera arm, independent of previous frames or avatar animation.
struct LevelCameraFrame {
    let right, up, backward: SIMD3<Float>

    // Project world-up onto the camera plane. Dividing by pitch alone would
    // misclassify an upside-down camera as level. At the pole roll is undefined.
    static func rollDegrees(rightY: Float, upY: Float) -> Float? {
        guard rightY.isFinite, upY.isFinite, hypot(rightY, upY) > 0.0001 else { return nil }
        return atan2(rightY, upY) * 180 / .pi
    }

    init(yaw: Float, arm: FollowCameraOffset) {
        let angle: Float = yaw.isFinite ? yaw : 0
        let s = sin(angle), c = cos(angle)
        let length = arm.distance
        let usable = length.isFinite && length > 0 && arm.back >= 0
        let horizontal: Float = usable ? arm.back / length : 1
        let vertical: Float = usable ? arm.up / length : 0
        right = SIMD3(c, 0, -s)
        up = SIMD3(-s * vertical, horizontal, -c * vertical)
        backward = SIMD3(s * horizontal, vertical, c * horizontal)
    }
}

#if DEBUG
struct CameraRollSamples {
    private(set) var yawDegrees: Float = 0
    private(set) var horizontalDistance: Float = 0
    private(set) var count = 0
    private(set) var peak: Float = 0
    private(set) var firstFailure: Int?
    private(set) var undefinedCount = 0
    private(set) var skinFrames = 0
    private(set) var firstSkinFailure: Int?
    private(set) var turnFrames = 0
    private(set) var turnError: Float = 0

    mutating func recordTurn(error: Float) {
        turnError = error.isFinite ? max(turnError, error) : .infinity
        // The fixture only sends multiples of four degrees. Count actual
        // interpolated frames, not repeated samples of packet endpoints.
        if yawDegrees > -12 && yawDegrees < 28 && abs(yawDegrees.remainder(dividingBy: 4)) > 0.05 {
            turnFrames += 1
        }
    }

    // In the station fixture all three actors are standing. The model's
    // original +Z axis must be world +Y even during a heading transition.
    mutating func recordSkins(_ axes: [SIMD3<Float>]) {
        guard axes.count == 3 else { return }
        skinFrames += 1
        for axis in axes {
            let length = hypot(hypot(axis.x, axis.y), axis.z)
            if !length.isFinite || length < 0.0001 || axis.y / length < 0.999 {
                if firstSkinFailure == nil { firstSkinFailure = count }
                return
            }
        }
    }

    // Measure the presented transform. The observed actor stays at x=z=0.
    mutating func recordPose(right: SIMD4<Float>, up: SIMD4<Float>, position: SIMD4<Float>) {
        yawDegrees = atan2(-right.z, right.x) * 180 / .pi
        horizontalDistance = hypot(position.x, position.z)
        record(rightY: right.y, upY: up.y)
    }

    mutating func record(rightY: Float, upY: Float) {
        count += 1
        guard let roll = LevelCameraFrame.rollDegrees(rightY: rightY, upY: upY) else {
            undefinedCount += 1
            if firstFailure == nil { firstFailure = count }
            return
        }
        peak = max(peak, abs(roll))
        if abs(roll) >= 0.5 && firstFailure == nil { firstFailure = count }
    }
}
#endif

#if canImport(SceneKit)
extension FollowCameraOffset {
    // The local vehicle pivots at the scene origin. In follow mode inherit
    // its actual animated yaw, including any interrupted turn. Manual orbit
    // and walking are in world space. Collision queries stay in world space.
    func placeCamera(_ camera: SCNNode, root: SCNNode, vehicle: SCNNode?, yaw: Float) {
        let parent = vehicle ?? root
        let local: Float = vehicle == nil ? yaw : 0
        SCNTransaction.begin()
        SCNTransaction.disableActions = true
        if camera.parent !== parent {
            camera.removeFromParentNode()
            parent.addChildNode(camera)
        }
        let point = SCNVector3(x: .init(back * sin(local)), y: .init(focusHeight + up), z: .init(back * cos(local)))
        LevelCameraFrame(yaw: local, arm: self).place(camera, at: point)
        SCNTransaction.commit()
    }
}

extension LevelCameraFrame {
    func place(_ camera: SCNNode, at position: SCNVector3) {
        // Interpolating two yaw/pitch orientations can introduce transient roll.
        // The caller has already resolved this frame's angle and wall clearance.
        SCNTransaction.begin()
        SCNTransaction.disableActions = true
        defer { SCNTransaction.commit() }
        camera.simdTransform = simd_float4x4(columns: (
            SIMD4(right, 0), SIMD4(up, 0), SIMD4(backward, 0),
            SIMD4(Float(position.x), Float(position.y), Float(position.z), 1)
        ))
    }
}
#endif

// Pinching changes only the desired arm. Obstructions can shorten the actual
// view without overwriting the user's distance when the path clears again.
struct FollowZoom: Equatable {
    private(set) var factor: Double = 1

    // MagnificationGesture reports an absolute scale. Consume only each
    // increment so reversing at a limit moves the camera immediately.
    struct Pinch {
        private(set) var preview: FollowZoom?
        private var previous: Double = 1

        mutating func update(_ scale: Double, from zoom: FollowZoom) {
            guard scale.isFinite, scale > 0 else { return }
            preview = (preview ?? zoom).pinched(scale / previous)
            previous = scale
        }

        func ended(_ scale: Double, from zoom: FollowZoom) -> FollowZoom {
            var final = self
            final.update(scale, from: zoom)
            return final.preview ?? zoom
        }
    }

    func pinched(_ scale: Double) -> Self {
        guard scale.isFinite, scale > 0 else { return self }
        var result = self
        result.factor = min(1.75, max(0.6, factor * scale))
        return result
    }

    func radius(driving: Bool) -> Float {
        if driving { return Float(10.5 / factor) }
        // Frame the pedestrian closer while retaining the old near/far limits.
        let distance = 3.8
        let inverse = 1 / factor
        let limit = factor > 1 ? 1.75 : 0.6
        let fraction = (inverse - 1) / (1 / limit - 1)
        return Float(distance + (4.7 / limit - distance) * fraction)
    }
}

// Hold the input context from the first touch. SwiftUI can replace the
// gesture callbacks with new ones while the same fingers remain down.
struct CameraTouch: Equatable {
    let view: UUID
    let cycle: UUID
    let vehicle: Int?

    func accepts(view: UUID, controls: ControlCycle, vehicle: Int?) -> Bool {
        self.view == view && controls.accepts(cycle) && self.vehicle == vehicle
    }
}

struct CameraOrbit: Equatable {
    // The gesture reports total translation since touch-down. Consume only
    // the new portion so clamped travel never builds up at either pole.
    struct Pan {
        private(set) var orbit: CameraOrbit
        private var previous = SIMD2<Double>.zero

        init(_ start: CameraOrbit) { orbit = start }

        mutating func update(right: Double, down: Double) {
            guard right.isFinite, down.isFinite else { return }
            let current = SIMD2(right, down)
            let delta = current - previous
            previous = current
            orbit = orbit.dragged(right: delta.x, down: delta.y)
        }
    }

    let heading: Double
    let elevation: Double

    static func defaultElevation(driving: Bool) -> Double { driving ? 20 : 16 }

    static func start(heading: Double, driving: Bool, presentedRight: SIMD4<Float>?) -> Self {
        var initial = heading
        if driving, let axis = presentedRight, axis.x.isFinite, axis.z.isFinite,
           hypot(axis.x, axis.z) > 0.0001 {
            initial = atan2(-Double(axis.z), Double(axis.x)) * 180 / .pi
        }
        return Self(heading: initial, elevation: defaultElevation(driving: driving))
    }

    init(heading: Double, elevation: Double = 16) {
        self.heading = heading.isFinite ? heading.truncatingRemainder(dividingBy: 360) : 0
        self.elevation = elevation.isFinite ? min(65, max(2, elevation)) : 16
    }

    func dragged(right: Double, down: Double) -> Self {
        Self(heading: heading - right * 0.28, elevation: elevation + down * 0.18)
    }
}

#if canImport(SceneKit)
enum PlayerRig {
    static let seatAction = "seatTransition"

    // A stride can interrupt the exit before its completion block runs.
    // Target 16 is not part of the locomotion mask and must be cleared here.
    static func finishSeatPose(_ body: SCNNode) {
        SCNTransaction.begin()
        SCNTransaction.disableActions = true
        body.position = SCNVector3Zero
        body.opacity = 1
        bend(body, weight: 0)
        SCNTransaction.commit()
    }

    static func parts(in node: SCNNode) -> [SCNNode] {
        node.childNodes(passingTest: { child, _ in
            child.name == "stride" && child.morpher != nil
        })
    }

    static func instance(of prototype: SCNNode) -> SCNNode {
        let copy = prototype.clone()
        for part in parts(in: copy) {
            guard let targets = part.morpher?.targets else { continue }
            let rig = SCNMorpher()
            rig.targets = targets
            rig.calculationMode = .normalized
            part.morpher = rig
        }
        return copy
    }

    static func bend(_ body: SCNNode, weight: CGFloat) {
        for part in parts(in: body) {
            guard let rig = part.morpher, rig.targets.count > 16 else { continue }
            rig.setWeight(weight, forTargetAt: 16)
        }
    }
}
#endif

enum PlayerOrientation {
    #if canImport(SceneKit)
    // Players share a vehicle's presentation transform, including during
    // a turn. Only the body child animates relative to it at the door.
    // The returned yaw is in world space for the door displacement.
    static func bindPeer(_ node: SCNNode, world: SCNNode, vehicle: SCNNode?,
                         target: SIMD3<Float>, heading: Float?) -> (changed: Bool, yaw: Float) {
        let parent = vehicle ?? world
        guard node.parent !== parent else {
            return (false, heading ?? (yaw(of: node) + (vehicle.map { yaw(of: $0) } ?? 0)))
        }
        let facing = heading ?? (yaw(of: node) + (node.parent.map { yaw(of: $0) } ?? 0))
        SCNTransaction.begin()
        SCNTransaction.disableActions = true
        // A previous walk interpolation uses a different coordinate space.
        // Do not remove the rig or any actions on its visual child.
        node.removeAllAnimations()
        node.removeFromParentNode()
        parent.addChildNode(node)
        node.simdPosition = vehicle == nil ? target : .zero
        turn(node, to: facing - (vehicle.map { yaw(of: $0) } ?? 0))
        SCNTransaction.commit()
        return (true, facing)
    }

    // Only the parent rotates in world space. Keep the imported child rig intact.
    static func yaw(of node: SCNNode) -> Float {
        let back = node.simdOrientation.act(SIMD3<Float>(0, 0, 1))
        return atan2(back.x, back.z)
    }

    static func turn(_ node: SCNNode, to yaw: Float) {
        guard yaw.isFinite else { return }
        let current = node.simdOrientation.vector
        var next = simd_quatf(angle: yaw, axis: SIMD3<Float>(0, 1, 0)).vector
        // q and -q represent the same pose. Use the closer endpoint at 359° → 0°.
        if simd_dot(current, next) < 0 { next = -next }
        if simd_length_squared(next - current) > 1e-12 {
            node.simdOrientation = simd_quatf(vector: next)
        }
    }
    #endif

    static func radians(_ heading: Double?) -> Float? {
        guard let heading, heading.isFinite else { return nil }
        return Float(heading.truncatingRemainder(dividingBy:360) * .pi / 180)
    }
}

struct MoveRequest: Encodable { let dx, dy: Double; let sequence: Int }
struct DriveRequest: Encodable {
    let action: String
    let dx, dy: Double
    let sequence: Int
    var expectedVehicleID: Int? = nil
}

// Keep no credentials or user commands here. Only a neutral input may be
// sent during suspension, and only a fresh server snapshot unlocks play.
enum SessionResume: Equatable {
    enum Stop: Equatable { case walk, drive }
    case playing
    case paused(Stop?)
    case checking
    case disconnected

    var pending: Bool {
        switch self {
        case .paused, .checking: return true
        case .playing, .disconnected: return false
        }
    }

    mutating func pause(world: WorldSnapshot, moving: Bool) {
        guard self == .playing || self == .checking else { return }
        let stop: Stop?
        if !moving || !world.spawned || world.dialog != nil { stop = nil }
        else if world.vehicleControl?.canControl == true { stop = .drive }
        else if world.walkingAvailable { stop = .walk }
        else { stop = nil }
        self = .paused(stop)
    }

    mutating func takeStop() -> Stop? {
        guard case .paused(let stop?) = self else { return nil }
        self = .paused(nil)
        return stop
    }

    mutating func activate() {
        if case .paused = self { self = .checking }
    }

    @discardableResult
    mutating func confirm(sequence: Int, previous: Int) -> Bool {
        guard sequence >= previous, self == .playing || self == .checking else { return false }
        if self == .checking { self = .playing }
        return true
    }
}

struct GameLogin: Decodable {
    let token: String
    let signingKey: String?
    let state: WorldSnapshot
}
struct EmptyResponse: Decodable { }
struct GameFailure: Error, LocalizedError {
    let code: Int
    let text: String
    let reason: String?
    var addressChanged: Bool { code == 401 && reason == "address_changed" }

    // A seat can disappear without a replacement (403), or the nearest
    // vehicle can change (409). Both invalidate the displayed controls.
    func invalidatesState(operation: String) -> Bool {
        code == 409 || (operation == "drive" && code == 403)
    }
    var errorDescription: String? { text }
}

private final class SameServer: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

actor RoleplayAPI {
    let endpoint: RoleplayEndpoint
    private let session: URLSession
    #if canImport(Network) && canImport(Security)
    private let peace: PeaceChannel?
    #endif
    #if canImport(CryptoKit)
    private var signingKey: SymmetricKey?
    private var counter: UInt64 = 0
    #endif
    init(_ endpoint: RoleplayEndpoint) {
        self.endpoint = endpoint
        #if canImport(Network) && canImport(Security)
        peace = endpoint.url.absoluteString == PeaceHTTP.origin ? PeaceChannel() : nil
        #endif
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForRequest = 8
        config.timeoutIntervalForResource = 12
        session = URLSession(configuration: config, delegate: SameServer(), delegateQueue: nil)
    }
    deinit { session.invalidateAndCancel() }

    func join(_ request: JoinRequest) async throws -> GameLogin {
        let login = try await post("join", body: request, as: GameLogin.self)
        #if canImport(CryptoKit)
        signingKey = login.signingKey.map { SymmetricKey(data: Data($0.utf8)) }
        counter = 0
        #endif
        return login
    }

    func post<Body: Encodable, Output: Decodable>(_ operation: String, token: String? = nil,
                                                  body: Body, as: Output.Type) async throws -> Output {
        let base = endpoint.url.appendingPathComponent("bastion/v1")
        var request = URLRequest(url: base.appendingPathComponent(operation))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let token { request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
        let payload = try JSONEncoder().encode(body)
        request.httpBody = payload
        #if canImport(CryptoKit)
        if token != nil, let signingKey {
            counter += 1
            var data = Data("bastion/v1/\(operation)\n\(counter)\n".utf8)
            data.append(payload)
            let mac = HMAC<SHA256>.authenticationCode(for: data, using: signingKey)
            let hex = mac.map { String(format: "%02x", $0) }.joined()
            request.setValue("\(counter).\(hex)", forHTTPHeaderField: "X-Bastion-Proof")
        }
        #endif
        #if canImport(Network) && canImport(Security)
        if let peace {
            let reply = try await peace.send(request)
            return try decode(reply.body, status: reply.status, as: Output.self)
        }
        #endif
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
        return try decode(data, status: http.statusCode, as: Output.self)
    }

    private func decode<Output: Decodable>(_ data: Data, status: Int, as: Output.Type) throws -> Output {
        guard status == 200 else {
            let result = try? JSONDecoder().decode([String:String].self, from: data)
            throw GameFailure(code: status,
                              text: result?["error"] ?? "Сервер вернул HTTP \(status).",
                              reason: result?["reason"])
        }
        return try JSONDecoder().decode(Output.self, from: data)
    }
}

// Position labels in screen points. A hidden label never hides the underlying dot.
struct MapLabelLayout {
    // The radar arrow covers the first ten points. Mark a nearby vehicle by
    // direction only, without shifting its actual map coordinates.
    static func boardingBearing(east: Double, north: Double) -> Double? {
        guard east.isFinite, north.isFinite, hypot(east, north) > 0.05 else { return nil }
        return atan2(-north, east)
    }

    private let bounds: CGRect
    private var occupied: [CGRect] = []

    init(size: CGSize) {
        bounds = CGRect(origin: .zero, size: size)
    }

    mutating func reserve(_ point: CGPoint, radius: CGFloat) {
        guard point.x.isFinite, point.y.isFinite, radius.isFinite, radius > 0 else { return }
        let rect = CGRect(x: point.x - radius, y: point.y - radius,
                          width: 2 * radius, height: 2 * radius)
        if bounds.intersects(rect) { occupied.append(rect) }
    }

    mutating func place(at point: CGPoint, text: CGSize) -> CGRect? {
        let w = ceil(text.width) + 10, h = ceil(text.height) + 4
        let safe = bounds.insetBy(dx: 8, dy: 8)
        guard bounds.contains(point), text.width > 0, text.height > 0,
              w <= safe.width, h <= safe.height else { return nil }
        let x = min(max(point.x - w / 2, safe.minX), safe.maxX - w)
        let y = min(max(point.y - h / 2, safe.minY), safe.maxY - h)
        let candidates = [
            CGPoint(x: x, y: point.y - h - 8), CGPoint(x: x, y: point.y + 8),
            CGPoint(x: point.x + 8, y: y), CGPoint(x: point.x - w - 8, y: y),
            CGPoint(x: x, y: point.y - h - 20), CGPoint(x: x, y: point.y + 20)
        ]
        for origin in candidates {
            let frame = CGRect(origin: origin, size: CGSize(width: w, height: h))
            let padded = frame.insetBy(dx: -2, dy: -2)
            guard safe.contains(frame), !occupied.contains(where: { $0.intersects(padded) }) else { continue }
            occupied.append(frame)
            return frame
        }
        return nil
    }
}

// The map and radar share a north-up projection. Span is the number of
// world metres visible along the shorter edge of the drawing area.
enum MapTarget: CaseIterable, Hashable {
    case gps, checkpoint, race

    func checkpointData(in world: WorldSnapshot) -> GameCheckpoint? {
        switch self {
        case .gps: return nil
        case .checkpoint: return world.checkpoint
        case .race: return world.raceCheckpoint
        }
    }

    func waypoint(in world: WorldSnapshot) -> GPSWaypoint? {
        if self == .gps { return world.visibleGPS }
        guard world.spawned, world.usesOutdoorMap, let point = checkpointData(in: world),
              point.distance(from: world) != nil else { return nil }
        let goal = point.waypoint
        guard BastionMapProjection.normalized(x: goal.x, y: goal.y) != nil else { return nil }
        return goal
    }
}

// The map camera can pan and zoom independently of the destination on the HUD.
struct MapGuidance: Equatable {
    // A passive GPS refresh must not override a checkpoint picked on the map.
    static func selectsGPS(_ dialog: GameDialog, accepted: Bool, row: Int,
                           before: WorldSnapshot, after: WorldSnapshot) -> Bool {
        guard accepted, before.spawned, before.usesOutdoorMap,
              before.virtualWorld == after.virtualWorld, after.dialog == nil,
              let destination = after.visibleGPS else { return false }
        if dialog.style == 0 { return dialog.first == "Метка GPS" }
        guard dialog.style == 2, dialog.rows.indices.contains(row) else { return false }
        if dialog.questWindow?.intro == 0 { return row == 0 }
        if dialog.first == "Метка", dialog.second == "Назад" {
            return dialog.rows[row].contains("—")
        }
        // Recent categories can shift the house, car and removal rows.
        return (dialog.title == "GPS" || dialog.title.hasPrefix("GPS {")) &&
            before.visibleGPS != destination
    }

    let target: MapTarget
    private let dimension: Int?

    init(_ target: MapTarget, in world: WorldSnapshot) {
        self.target = target
        dimension = world.virtualWorld
    }

    func active(in world: WorldSnapshot?) -> MapTarget? {
        guard let world, world.spawned, world.virtualWorld == dimension,
              target.waypoint(in: world) != nil else { return nil }
        return target
    }
}

enum MapFocus: Equatable {
    case player(span: Double? = nil)
    case route(MapTarget)
    case manual(MapViewport)

    var target: MapTarget? {
        if case .route(let target) = self { return target }
        return nil
    }

    mutating func removeMissingTarget(in world: WorldSnapshot) {
        if let target, target.waypoint(in: world) == nil { self = .player() }
    }

    func viewport(for world: WorldSnapshot, in size: CGSize) -> MapViewport {
        let start = MapViewport.initial(for: world)
        switch self {
        case .player(let span):
            return MapViewport(center: start.center, span: span ?? start.span).bounded(in: size)
        case .route(let target):
            return MapViewport.route(for: world, in: size, target: target) ?? start.bounded(in: size)
        case .manual(let map):
            return map.bounded(in: size)
        }
    }

    func zoomed(from map: MapViewport, factor: Double, in size: CGSize) -> Self {
        guard factor.isFinite, factor > 0 else { return self }
        let next = MapViewport(center: map.center, span: map.span / factor)
        if case .player = self { return .player(span: next.span) }
        return .manual(next.bounded(in: size))
    }
}

// Keep the most recent map even when SwiftUI has not yet rendered the
// preceding touch event. Changes in finger count only establish a new anchor.
struct MapTouchTrack {
    private var latest: MapViewport?
    private var anchor: (point: CGPoint, distance: CGFloat, count: Int, size: CGSize)?

    mutating func update(_ points: [CGPoint], size: CGSize, displayed: MapViewport) -> MapViewport? {
        guard !points.isEmpty else { self = Self(); return nil }
        guard points.count <= 2, size.width.isFinite, size.height.isFinite,
              size.width > 0, size.height > 0,
              points.allSatisfy({ $0.x.isFinite && $0.y.isFinite }) else {
            anchor = nil
            return nil
        }
        let a = points[0], b = points[points.count - 1]
        let center = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
        let distance: CGFloat = points.count == 1 ? 1 : hypot(a.x - b.x, a.y - b.y)
        guard distance >= 1, distance.isFinite else { anchor = nil; return nil }
        let previous = anchor
        if let previous, previous.size != size { latest = nil }
        anchor = (center, distance, points.count, size)
        guard let previous, previous.count == points.count, previous.size == size else { return nil }
        let current = latest ?? displayed
        let result = current.moved(in: size, from: previous.point, to: center,
                                   zoom: distance / previous.distance)
        guard result != current else { return nil }
        latest = result
        return result
    }
}

struct MapViewport: Equatable {
    // Reserve room for the player arrow and checkpoint rings even when
    // the whole 6 km world is visible. Use this same rect for pinch and pan.
    static func drawingSize(in canvas: CGSize) -> CGSize {
        let edge = min(canvas.width, canvas.height)
        guard edge.isFinite, edge > 0 else { return .zero }
        let margin = min(20, edge / 6)
        return CGSize(width: canvas.width - 2 * margin, height: canvas.height - 2 * margin)
    }

    static let minimumSpan = 80.0
    static let overview = Self(center: .zero, span: BastionMapProjection.extent)

    let center: CGPoint
    let span: Double

    init(center: CGPoint, span: Double) {
        self.center = center.x.isFinite && center.y.isFinite ? center : .zero
        self.span = span.isFinite ? min(BastionMapProjection.extent, max(Self.minimumSpan, span))
                                  : BastionMapProjection.extent
    }

    var scaleTitle: String {
        let metres = Int(span.rounded())
        return metres % 1000 == 0 ? "\(metres / 1000) км" : "\(metres) м"
    }

    static func initial(for world: WorldSnapshot) -> Self {
        guard world.usesOutdoorMap else { return .overview }
        return Self(center: CGPoint(x: world.x, y: world.y), span: 400)
    }

    // The full map uses the short drawing axis for both world coordinates.
    // Accept a finger-sized hit area but never capture a marker off the canvas.
    func marker(at point: CGPoint, in canvas: CGSize, world: WorldSnapshot) -> MapTarget? {
        let bounds = CGRect(origin: .zero, size: canvas)
        let drawing = Self.drawingSize(in: canvas)
        let scale = min(drawing.width, drawing.height) / CGFloat(span)
        guard scale.isFinite, scale > 0, bounds.contains(point) else { return nil }
        var best: MapTarget?
        var closest: CGFloat = 22
        for target in MapTarget.allCases {
            guard let goal = target.waypoint(in: world) else { continue }
            let projected = CGPoint(x: bounds.midX + (CGFloat(goal.x) - center.x) * scale,
                                    y: bounds.midY - (CGFloat(goal.y) - center.y) * scale)
            guard bounds.contains(projected) else { continue }
            let distance = hypot(point.x - projected.x, point.y - projected.y)
            // Later rings are drawn above earlier markers at the same position.
            if distance <= closest { best = target; closest = distance }
        }
        return best
    }

    static func route(for world: WorldSnapshot, in size: CGSize, target: MapTarget = .gps) -> Self? {
        guard let goal = target.waypoint(in: world), let delta = goal.offset(from: world),
              size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0 else { return nil }
        let edge = min(size.width, size.height)
        let inset = min(24, edge / 8)
        let scale = max(abs(delta.east) / Double(size.width - 2 * inset),
                        abs(delta.north) / Double(size.height - 2 * inset))
        let midpoint = CGPoint(x: world.x + delta.east / 2, y: world.y + delta.north / 2)
        return Self(center: midpoint, span: scale * Double(edge)).bounded(in: size)
    }

    func bounded(in size: CGSize) -> Self {
        let edge = min(size.width, size.height)
        guard edge.isFinite, edge > 0 else { return self }
        let scale = CGFloat(span) / edge
        func clamp(_ coordinate: CGFloat, _ length: CGFloat) -> CGFloat {
            let limit = max(0, CGFloat(BastionMapProjection.maximum) - length * scale / 2)
            return min(limit, max(-limit, coordinate))
        }
        let point = CGPoint(x: clamp(center.x, size.width), y: clamp(center.y, size.height))
        return Self(center: point, span: span)
    }

    // Keep the original world point under the moving midpoint of both fingers.
    // Use the effective zoom so reaching a limit does not cause a jump.
    func moved(in size: CGSize, from start: CGPoint, to end: CGPoint, zoom: CGFloat = 1) -> Self {
        let edge = min(size.width, size.height)
        guard edge.isFinite, edge > 0, zoom.isFinite, zoom > 0,
              start.x.isFinite, start.y.isFinite, end.x.isFinite, end.y.isFinite else { return self }
        let current = bounded(in: size)
        let next = min(BastionMapProjection.extent, max(Self.minimumSpan, span / Double(zoom)))
        let oldScale = CGFloat(span) / edge
        let scale = CGFloat(next) / edge
        let dx = (start.x - size.width / 2) * oldScale - (end.x - size.width / 2) * scale
        let dy = (start.y - size.height / 2) * oldScale - (end.y - size.height / 2) * scale
        return Self(center: CGPoint(x: current.center.x + dx, y: current.center.y - dy),
                    span: next).bounded(in: size)
    }
}
