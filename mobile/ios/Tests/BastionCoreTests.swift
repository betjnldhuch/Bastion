import XCTest
@testable import BastionCore
#if canImport(Darwin)
import Darwin
#if os(macOS)
import Security
#endif
#else
import FoundationNetworking
import Glibc
#endif

final class BastionCoreTests: XCTestCase {
    func testDistantRadarMarkersPreserveBearing() {
        let east = BastionMapProjection.radarOffset(dx: 800, dy: -100, halfWidth: 80, halfHeight: 50)
        XCTAssertEqual(east.x, 80)
        XCTAssertEqual(east.y, -10)
        let south = BastionMapProjection.radarOffset(dx: -200, dy: 500, halfWidth: 80, halfHeight: 50)
        XCTAssertEqual(south.x, -20)
        XCTAssertEqual(south.y, 50)
        let near = BastionMapProjection.radarOffset(dx: 0, dy: -25, halfWidth: 80, halfHeight: 50)
        XCTAssertEqual(near.x, 0)
        XCTAssertEqual(near.y, -25)
    }

    func testProjectCatalogAndNickname() {
        let text = "\u{feff}; конфигурация\r\nserver = Мир | 127.0.0.1 | 7777 | Тест\r\n" +
            "link = Форум | https://example.org\nserver = Повтор | 127.0.0.1 | 7777\nserver = Ошибка | host | 70000"
        XCTAssertEqual(Catalog.servers(text).map(\.name), ["Мир"])
        XCTAssertEqual(Catalog.servers(text).first?.id, "127.0.0.1:7777")
        XCTAssertEqual(Catalog.news("03.11 | Порт | Ящик | груз").first?.body, "Ящик | груз")
        XCTAssertTrue(Catalog.validNickname("Ivan_Petrov"))
        for nick in ["", "ivan_petrov", "Ivan_Petrov\n", "Игрок_Петров", "Aa_Bb", "Alex_123"] {
            XCTAssertFalse(Catalog.validNickname(nick), nick)
        }
        XCTAssertNil(ServerEndpoint(host: "127.0.0.999", port: "7777"))
        XCTAssertNil(ServerEndpoint(host: "some/host", port: "7777"))
        XCTAssertNotNil(ServerEndpoint(host: "test.local", port: "65535"))
    }

    private static func answer(_ header: [UInt8], passwordFlag: UInt8 = 0) -> [UInt8] {
        var reply = header + [passwordFlag, 2, 0, 50, 0]
        for text in ["Bastion Peace", "Roleplay", "Russian"] {
            let b = Array(text.utf8)
            reply += [UInt8(b.count), 0, 0, 0] + b
        }
        return reply
    }

    func testRoleplayEndpointUsesOnlyTheConfiguredHTTPSOrigin() {
        let text = "server = Город | 127.0.0.1 | 7777\nios = 127.0.0.1:7777 | https://rp.example:8443/"
        XCTAssertEqual(RoleplayEndpoint.catalog(text)["127.0.0.1:7777"]?.url.absoluteString, "https://rp.example:8443")
        for value in ["http://rp.example", "https://user:pass@rp.example", "https://rp.example/redirect", "https://rp.example/?token=x"] {
            XCTAssertNil(RoleplayEndpoint(value))
        }
    }

    func testPeaceRequestsAreBoundToOneOriginAndKeepBodyBytes() throws {
        let data = Data(#"{"text":"Вокзал"}"#.utf8)
        var request = URLRequest(url: try XCTUnwrap(URL(string: PeaceHTTP.origin + "/bastion/v1/chat")))
        request.httpMethod = "POST"
        request.httpBody = data
        request.setValue("1.abc", forHTTPHeaderField: "X-Bastion-Proof")
        let bytes = try PeaceHTTP.encode(request)
        XCTAssertEqual(bytes.suffix(data.count), data)
        let header = String(decoding: bytes.dropLast(data.count), as: UTF8.self)
        XCTAssertTrue(header.contains("Content-Length: \(data.count)\r\n"))
        XCTAssertTrue(header.contains("X-Bastion-Proof: 1.abc\r\n"))
        for origin in ["https://46.174.52.245:25015", "https://example.org:25016", "http://46.174.52.245:25016"] {
            request.url = URL(string: origin + "/bastion/v1/chat")
            XCTAssertThrowsError(try PeaceHTTP.encode(request))
        }
    }

    func testPeaceReadsSplitRepliesAndRejectsAmbiguousFrames() throws {
        var parser = PeaceHTTP()
        let body = Data(#"{"error":"Сессия завершена."}"#.utf8)
        let header = "HTTP/1.1 401 Unauthorized\r\nConnection: close\r\nContent-Length: \(body.count)\r\n\r\n"
        for byte in Data(header.utf8) + body.dropLast() {
            XCTAssertNil(try parser.receive(Data([byte])))
        }
        let reply = try XCTUnwrap(parser.receive(Data(body.suffix(1))))
        XCTAssertTrue(reply.close)
        XCTAssertEqual(reply.status, 401)
        XCTAssertEqual(reply.body, body)
        for invalid in ["302 Redirect\r\nContent-Length: 2", "200 OK\r\nContent-Length: 99999999",
                        "200 OK\r\nContent-Length: 2\r\nContent-Length: 3",
                        "200 OK\r\nTransfer-Encoding: chunked", "200 OK\r\nContent-Length: 2\r\nContent-Encoding: gzip"] {
            var broken = PeaceHTTP()
            XCTAssertThrowsError(try broken.receive(Data("HTTP/1.1 \(invalid)\r\n\r\n{}".utf8)))
        }
    }

    #if DEBUG && os(macOS)
    func testLivePeaceHandshake() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["BASTION_TEST_PEACE"] == "1")
        let api = RoleplayAPI(try XCTUnwrap(RoleplayEndpoint(PeaceHTTP.origin)))
        // The server closes a rejected connection. Exercise the next handshake too.
        for _ in 0..<2 {
            do {
                _ = try await api.post("state", body: EmptyRequest(), as: EmptyResponse.self)
                XCTFail("Anonymous state must be rejected")
            } catch let failure as GameFailure {
                XCTAssertEqual(failure.code, 401)
            }
        }
    }

    func testPeaceCertificateMatchesOnlyThePinnedServer() throws {
        // Public leaf served by Bastion Peace. This test never contacts the server.
        let fixture = """
        MIID0TCCAjmgAwIBAgIUIrfg4uy1+QDbbBwowrVWb+D2mQkwDQYJKoZIhvcNAQEL
        BQAwIzEhMB8GA1UEAwwYQmFzdGlvbiBSUCBpT1MgVGVzdCBSb290MB4XDTI2MTIw
        NDA3MTcxMFoXDTI3MDMwNDA3MTcxMFowGDEWMBQGA1UEAwwNNDYuMTc0LjUyLjI0
        NTCCASIwDQYJKoZIhvcNAQEBBQADggEPADCCAQoCggEBAN82E3w+XUIP7Y02qc8T
        dJUxjViZWwbMa0MZP+ytWcXQGfNhXCZp6wlt+AfkqDqH0cBdDKIS0Bj41VmnZDwx
        44kXJ99SjBDjMS+/IkCLlPQLizPs6Z3Dg7kkAT1XK1ey+11/mH8vczVh+G1j55xy
        rMvY9ePELlOHz4ZZh561UQdyD9lehZV+g7MhpiInjbMA0tv/WjP3LlV0p7F4+3F/
        85nm5be/2U/2w0ARYMd/DNoMt9xfyofMzgrv5GGm3uBczSqiuOYV4PjVqIb+S+OI
        7QSdPSHW3zcLw7u/r3Ltf7UYEMcMA6dCbJjcxJ+X4GATh8WJAnI5YTfM/JeWpA+m
        Rm0CAwEAAaOBhzCBhDAMBgNVHRMBAf8EAjAAMA4GA1UdDwEB/wQEAwIFoDATBgNV
        HSUEDDAKBggrBgEFBQcDATAPBgNVHREECDAGhwQurjT1MB0GA1UdDgQWBBQ6MR2s
        Obl5RC3qIUXYmU2DvqkyLTAfBgNVHSMEGDAWgBTlojjwMWWhnnEnH+9adk7zZt0q
        rDANBgkqhkiG9w0BAQsFAAOCAYEAL3ZBLcoYX/6i04MBLDloa0WL1SnJpbbEqkeL
        6+NX8DrPeGaAp53rT8FDeijKYyBUs40c0mQD0gIveviUPrmZF+ivQzZrL9Zj/aHx
        aLwzMVpofpNiVTFKlmmiUz4kR6dJAYnRXeekcYjGes5TjkqrO9Gif4oL/eNf8A/8
        sHiJ4iGF2F2+57SDCr6mDBt96fbKXsojmWVkEV3Boyf3BNPD8UY8c2CM3rtFwePT
        J9eoxuyu8GJg6jOy5nBnSTGO4IVfrw0gFPQ7uA9mdGJF7m/r694DKXL/624mtZ+9
        RviGZzOrL/7lq0cEsikFCXCSGCVKni7SFrhUkwR+AAQzmU28O8SvqizY89mbW60g
        2MEJ4THonQznB0v6prBv0UvsGkkpUD5iBcIZmKswdfwIkdrGwq+U4l5hQ0ijVJmr
        9fm0ZwhGjp3mnnzs+wLdW+85V9i+XlJZOZC+7qgnHwTmKBj0CMqytyaXLuR9PIKA
        uz1iSRwk/Y81S+/B/A0x95WWBVe2
        """
        let der = try XCTUnwrap(Data(base64Encoded: fixture, options: .ignoreUnknownCharacters))
        func evaluate(_ data: Data, host: String = PeaceHTTP.host, time: TimeInterval = 1_797_000_000) throws -> Bool {
            let leaf = try XCTUnwrap(SecCertificateCreateWithData(nil, data as CFData))
            var pending: SecTrust?
            let policy = SecPolicyCreateSSL(true, host as CFString)
            XCTAssertEqual(SecTrustCreateWithCertificates(leaf, policy, &pending), errSecSuccess)
            let trust = try XCTUnwrap(pending)
            XCTAssertEqual(SecTrustSetNetworkFetchAllowed(trust, false), errSecSuccess)
            XCTAssertEqual(SecTrustSetVerifyDate(trust, Date(timeIntervalSince1970: time) as CFDate), errSecSuccess)
            return PeaceTrust.evaluate(trust)
        }
        XCTAssertTrue(try evaluate(der))
        XCTAssertFalse(try evaluate(der, host: "rp.example"))
        XCTAssertFalse(try evaluate(der, time: 1_804_144_631))
        var other = der
        other[other.count - 1] ^= 1
        XCTAssertFalse(try evaluate(other))
    }
    #endif

    func testServerDialogRowsAndAuthoritativeWorld() throws {
        let payload = #"{"nick":"Ivan_Petrov","spawned":false,"x":0,"y":0,"z":0,"sequence":1,"nearby":[],"messages":["Привет"],"dialog":{"id":7,"revision":3,"style":5,"title":"Куда?","body":"Место\tЦена\nВокзал\t0\nДом\t10\n","first":"Войти","second":"Назад"}}"#
        let state = try JSONDecoder().decode(WorldSnapshot.self, from: Data(payload.utf8))
        XCTAssertFalse(state.walkingAvailable)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(payload.utf8)) as? [String: Any])
        XCTAssertNil(state.networkChanges)
        object["networkChanges"] = 2
        XCTAssertEqual(try JSONDecoder().decode(WorldSnapshot.self, from: JSONSerialization.data(withJSONObject: object)).networkChanges, 2)
        object["testWalking"] = true
        func decodeWalking() throws -> Bool {
            try JSONDecoder().decode(WorldSnapshot.self, from: JSONSerialization.data(withJSONObject: object)).walkingAvailable
        }
        XCTAssertTrue(try decodeWalking())
        object["canMove"] = false
        XCTAssertFalse(try decodeWalking())
        object["canMove"] = true
        XCTAssertTrue(try decodeWalking())
        XCTAssertFalse(state.spawned)
        XCTAssertEqual(state.dialog?.listHeader, "Место\tЦена")
        XCTAssertEqual(state.dialog?.rows, ["Вокзал\t0", "Дом\t10"])
    }

    func testSharedDialogProtocol() throws {
        let dialog = GameDialog(id: 1, revision: 2, style: 5, title: "Работы",
            body: "Работа\tОплата\nТакси\t100\nПорт\t200", first: "Выбрать", second: "Назад")
        XCTAssertTrue(SharedDialogPayload.canPresent(dialog))
        let bytes = try JSONEncoder().encode(SharedDialogPayload(dialog))
        let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        XCTAssertEqual(payload["window"] as? String, "samp")
        XCTAssertEqual((payload["data"] as? [String: Any])?["text"] as? String, dialog.body)
        XCTAssertTrue(SharedDialogPayload.validResponse(button: 1, row: 1, text: "Порт", dialog: dialog))
        XCTAssertFalse(SharedDialogPayload.validResponse(button: 1, row: 2, text: "", dialog: dialog))
        XCTAssertFalse(SharedDialogPayload.validResponse(button: 2, row: 0, text: "", dialog: dialog))
        XCTAssertTrue(SharedDialogPayload.validResponse(button: 0, row: -1, text: "", dialog: dialog))
        XCTAssertFalse(SharedDialogPayload.canPresent(GameDialog(id: 2, revision: 3, style: 3,
            title: "Вход", body: "", first: "OK", second: "")))
    }

    func testNativeInventoryDialogAndHUD() throws {
        let payload = #"""
        {"nick":"Ivan_Petrov","spawned":true,"x":1,"y":2,"z":3,"sequence":5,
        "health":83.5,"armour":25,"nearby":[],"messages":[],
        "dialog":{"id":12,"revision":3,"style":5,"title":"Сумка",
        "body":"Вещь\tКоличество\tОписание\nВода\t2/5\tПить\nПаспорт\t1/1\tДокумент\n",
        "first":"Выбрать","second":"Закрыть"}}
        """#
        let world = try JSONDecoder().decode(WorldSnapshot.self, from: Data(payload.utf8))
        let dialog = try XCTUnwrap(world.dialog)
        XCTAssertEqual(world.health, 83.5)
        XCTAssertEqual(world.armour, 25)
        XCTAssertTrue(dialog.isTable)
        XCTAssertEqual(dialog.columns, ["Вещь", "Количество", "Описание"])
        XCTAssertEqual(dialog.rows.count, 2)
        XCTAssertEqual(dialog.cells(at: 0), ["Вода", "2/5", "Пить"])
        XCTAssertEqual(dialog.cells(at: 1), ["Паспорт", "1/1", "Документ"])
        XCTAssertTrue(dialog.cells(at: 2).isEmpty)
        XCTAssertEqual(RoleplayShortcut.inventory.rawValue, "/invlist")
        XCTAssertEqual(RoleplayShortcut.cars.rawValue, "/cars")
        XCTAssertEqual(Set(RoleplayShortcut.allCases.map(\.rawValue)).count, RoleplayShortcut.allCases.count)
    }

    func testNearestVehicleSelectionAndOptionalStatus() throws {
        let data = #"""
        {"nick":"Ivan_Petrov","spawned":true,"x":100,"y":200,"z":10,"sequence":0,
        "nearby":[],"messages":[],"dialog":null,"vehicles":[
        {"id":5,"model":411,"x":130,"y":200,"z":10,"angle":0},
        {"id":2,"model":400,"x":103,"y":204,"z":10,"angle":0,"occupied":true,"health":925,"color1":2,"color2":137},
        {"id":1,"model":400,"x":100,"y":205,"z":10,"angle":0},
        {"id":3,"model":400,"x":500,"y":200,"z":10,"angle":0}]}
        """#
        let world = try JSONDecoder().decode(WorldSnapshot.self, from: Data(data.utf8))
        XCTAssertEqual(world.nearestVehicles.map(\.id), [1,2,5])
        XCTAssertEqual(world.nearestVehicles[1].distance(from: world), 5)
        XCTAssertEqual(world.nearestVehicles[1].occupied, true)
        XCTAssertEqual(world.nearestVehicles[1].health, 925)
        XCTAssertNil(world.nearestVehicles[0].occupied)
        XCTAssertNil(world.nearestVehicles[0].paint.primary)
        XCTAssertNil(world.nearestVehicles[0].paint.secondary)
        XCTAssertEqual(world.nearestVehicles[1].paint.primary, 0x2A77A1)
        XCTAssertEqual(world.nearestVehicles[1].paint.secondary, 0x35963A)
    }

    func testVehiclePaintLimitsAndIndependentSlots() {
        XCTAssertEqual(VehiclePaint(0, nil).primary, 0)
        XCTAssertEqual(VehiclePaint(-1, 255).secondary, 0x28344E)
        XCTAssertNil(VehiclePaint(-1, 1).primary)
        XCTAssertNil(VehiclePaint(0, 256).secondary)
        XCTAssertNotEqual(VehiclePaint(2, 137), VehiclePaint(137, 2))
        for index in 0...255 {
            XCTAssertNotNil(VehiclePaint(index, nil).primary)
        }
    }

    func testAuthoritativeCheckpointAndRaceCheckpoint() throws {
        let data = #"""
        {"nick":"Ivan_Petrov","spawned":true,"x":100,"y":200,"z":10,"sequence":0,
        "nearby":[],"messages":[],"dialog":null,
        "checkpoint":{"x":103,"y":204,"z":10,"radius":2.5,"inside":false},
        "raceCheckpoint":{"x":100,"y":200,"z":10,"radius":3,"inside":true}}
        """#
        let world = try JSONDecoder().decode(WorldSnapshot.self, from: Data(data.utf8))
        XCTAssertEqual(world.checkpoint?.distance(from: world), 5)
        XCTAssertEqual(world.checkpoint?.radius, 2.5)
        XCTAssertEqual(world.checkpoint?.inside, false)
        XCTAssertEqual(world.raceCheckpoint?.inside, true)
        XCTAssertEqual(world.raceCheckpoint?.distance(from: world), 0)
    }

    func testTestDriveSnapshotAndIntentEncoding() throws {
        let data = #"""
        {"nick":"Test_Docker","spawned":true,"x":1,"y":2,"z":3,"sequence":5,"nearby":[],"messages":[],
         "dialog":null,"testDrive":{"canEnter":false,"vehicleID":40,"canControl":true}}
        """#
        let world = try JSONDecoder().decode(WorldSnapshot.self,from:Data(data.utf8))
        XCTAssertEqual(world.testDrive?.vehicleID,40)
        XCTAssertEqual(world.vehicleControl?.canControl,true)
        let modern = data.replacingOccurrences(of: "testDrive", with: "drive")
        let current = try JSONDecoder().decode(WorldSnapshot.self, from: Data(modern.utf8))
        XCTAssertEqual(current.drive?.vehicleID,40)
        XCTAssertNil(current.canKey)
        XCTAssertNil(current.drive?.canEnterPassenger)
        let passenger = modern.replacingOccurrences(of: "\"canEnter\":false", with: "\"canEnterPassenger\":true,\"seat\":2,\"canEnter\":false")
        let riding = try JSONDecoder().decode(WorldSnapshot.self, from: Data(passenger.utf8))
        XCTAssertEqual(riding.drive?.seat,2)
        XCTAssertEqual(riding.drive?.canEnterPassenger,true)
        for key in InteractionKey.allCases {
            let bytes = try JSONEncoder().encode(KeyRequest(key:key,sequence:9))
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with:bytes) as? [String:Any])
            XCTAssertEqual(json["key"] as? String,key.rawValue)
            XCTAssertEqual(json["sequence"] as? Int,9)
        }
        XCTAssertNil(current.testDrive)
        let request = DriveRequest(action:"step",dx:0,dy:1,sequence:6)
        let encoded = try XCTUnwrap(JSONSerialization.jsonObject(with:JSONEncoder().encode(request)) as? [String:Any])
        XCTAssertEqual(encoded["action"] as? String,"step")
        XCTAssertNil(encoded["vehicleID"])
        XCTAssertNil(encoded["z"])
    }

    func testWalkingIntentAndRemoteVehicleOccupants() throws {
        XCTAssertNil(WalkIntent(x: 0, down: -1, cameraHeading: .nan))
        let west = try XCTUnwrap(WalkIntent(x: 0, down: -1, cameraHeading: 90))
        XCTAssertEqual(west.dx, -1, accuracy: 1e-6)
        XCTAssertEqual(west.dy, 0, accuracy: 1e-6)
        let south = try XCTUnwrap(WalkIntent(x: 1, down: 0, cameraHeading: -90))
        XCTAssertEqual(south.dy, -1, accuracy: 1e-6)
        XCTAssertNil(WalkIntent(x:0.02,down:0.01))
        XCTAssertNil(WalkIntent(x:.infinity,down:0))
        let intent = try XCTUnwrap(WalkIntent(x:1,down:-1))
        XCTAssertEqual(hypot(intent.dx,intent.dy),1,accuracy:0.00001)
        XCTAssertGreaterThan(intent.dy,0)
        XCTAssertEqual(try XCTUnwrap(PlayerOrientation.radians(270)),Float.pi*1.5,accuracy:0.00001)
        let payload = #"""
        {"nick":"Test_Docker","spawned":true,"x":0,"y":0,"z":0,"sequence":1,"messages":[],"dialog":null,
        "heading":270,"skin":15,"nearby":[{"name":"Ivan_Petrov","x":1,"y":2,"z":0,"heading":90,"skin":20,"vehicleID":4,"seat":0},
        {"name":"Legacy_Player","x":3,"y":4}]}
        """#
        let world = try JSONDecoder().decode(WorldSnapshot.self,from:Data(payload.utf8))
        XCTAssertEqual(world.heading,270)
        XCTAssertEqual(world.nearby.first?.vehicleID,4)
        XCTAssertEqual(world.nearby.first?.seat,0)
        XCTAssertNil(world.nearby.last?.vehicleID)
        XCTAssertNil(world.money)
        XCTAssertEqual(world.nearby.last?.displayName, "Legacy_Player")
    }

    func testSharedWorldSelectsOnlyVisibleModelsAndLocalCash() throws {
        let payload = #"""
        {"nick":"Ios_Player","spawned":true,"x":1,"y":0,"z":0,"sequence":5,"messages":[],"skin":11,
         "money":-300,"nearby":[{"id":7,"name":"Mobile_Player","skin":3,"x":2,"y":2},
         {"name":"Clone","skin":3,"x":2,"y":1},{"name":"Far","skin":5,"x":130,"y":0}],
         "vehicles":[{"id":1,"model":420,"x":1,"y":3,"z":1,"angle":0},
         {"id":2,"model":420,"x":5,"y":3,"z":1,"angle":0}]}
        """#
        let world = try JSONDecoder().decode(WorldSnapshot.self, from: Data(payload.utf8))
        XCTAssertEqual(world.money, -300)
        XCTAssertEqual(world.nearby.first?.displayName, "Mobile_Player [7]")
        XCTAssertEqual(world.visibleModels, [.pedestrian(3), .pedestrian(11), .vehicle(420)])
        XCTAssertEqual(world.pollInterval, 0.25)
    }

    func testSharedMapProjectionAndWorldIsolation() throws {
        let nw = try XCTUnwrap(BastionMapProjection.normalized(x: -3000,y: 3000))
        XCTAssertEqual(nw.u,0)
        XCTAssertEqual(nw.v,0)
        let se = try XCTUnwrap(BastionMapProjection.normalized(x: 3000,y: -3000))
        XCTAssertEqual(se.u,1)
        XCTAssertEqual(se.v,1)
        let point = try XCTUnwrap(BastionMapProjection.normalized(x: 1800,y: -1500))
        XCTAssertEqual(point.u,0.8,accuracy:0.00001)
        XCTAssertEqual(point.v,0.75,accuracy:0.00001)
        let roundTrip = try XCTUnwrap(BastionMapProjection.world(u:point.u,v:point.v))
        XCTAssertEqual(roundTrip.x,1800,accuracy:0.00001)
        XCTAssertEqual(roundTrip.y,-1500,accuracy:0.00001)
        XCTAssertNil(BastionMapProjection.normalized(x:3001,y:0))
        XCTAssertNil(BastionMapProjection.normalized(x:.nan,y:0))
        let base = #"{"nick":"Ivan_Petrov","spawned":true,"x":1800,"y":-1500,"z":10,"sequence":0,"nearby":[],"messages":[],"dialog":null"#
        for (fields, allowed) in [(",\"virtualWorld\":0,\"interior\":0",true),
            (",\"virtualWorld\":1,\"interior\":0",true),
            (",\"virtualWorld\":0,\"interior\":1",false),("",false)] {
            let world = try JSONDecoder().decode(WorldSnapshot.self, from:Data((base+fields+"}").utf8))
            XCTAssertEqual(world.usesOutdoorMap,allowed)
        }
    }

    func testCacheReadinessAndChatInput() {
        XCTAssertTrue(GameAssets(placements: 1, skins: 1, vehicles: 1, textureDatabase: true).ready)
        let partial = GameAssets(placements: 5, skins: 0, vehicles: 3, textureDatabase: false)
        XCTAssertFalse(partial.ready)
        XCTAssertEqual(partial.missing, ["скины", "текстуры GTA3"])
        XCTAssertEqual(ChatRequest.message("  /gps "), "/gps")
        XCTAssertNil(ChatRequest.message(" \n "))
        XCTAssertNil(ChatRequest.message("да\nнет"))
        let limit = String(repeating: "я", count: 128)
        XCTAssertEqual(ChatRequest.message(limit), limit)
        XCTAssertNil(ChatRequest.message(limit + "я"))
    }

    func testOrbitAndStickShareAnOrientation() throws {
        let camera = CameraOrbit(heading: 62).dragged(right: 100, down: 1000)
        XCTAssertEqual(camera.heading, 90, accuracy: 0.001)
        XCTAssertEqual(camera.elevation, 65)
        let forward = try XCTUnwrap(WalkIntent(x: 0, down: -1, cameraHeading: camera.heading))
        XCTAssertEqual(forward.dx, -1, accuracy: 0.001)
        XCTAssertEqual(forward.dy, 0, accuracy: 0.001)
        XCTAssertEqual(camera.dragged(right: 0, down: -1000).elevation, 2)
        XCTAssertEqual(CameraOrbit(heading: .nan).heading, 0)
    }

    func testWallStopsAndSlowsEvenDiagonalMovement() throws {
        let walk = try XCTUnwrap(WalkIntent(x: 1, down: -1))
        XCTAssertNil(walk.approachingWall(at: 0.25))
        XCTAssertNil(walk.approachingWall(at: .nan))
        let near = try XCTUnwrap(walk.approachingWall(at: 0.7))
        XCTAssertEqual(near.dx, near.dy, accuracy: 1e-6)
        XCTAssertEqual(near.probeLength, 0.7, accuracy: 1e-6)
        XCTAssertLessThan(near.dx, walk.dx)
        let slow = try XCTUnwrap(WalkIntent(x: 0.3, down: 0))
        XCTAssertEqual(slow.approachingWall(at: 1.6), slow)
    }

    func testInteriorAndWorldChangesDiscardPreviousMapRegion() throws {
        func key(_ instance: Int, _ area: Int, _ x: Int = 2549) throws -> MapRegionKey? {
            let json = """
            {"nick":"Tester","spawned":true,"x":\(x),"y":-1287,"z":1060,"sequence":0,
             "nearby":[],"messages":[],"virtualWorld":\(instance),"interior":\(area)}
            """
            return MapRegionKey(try JSONDecoder().decode(WorldSnapshot.self, from: Data(json.utf8)))
        }
        let room = try XCTUnwrap(key(51, 2))
        XCTAssertEqual(room.interior, 2)
        XCTAssertEqual(room.y, -21)
        XCTAssertTrue(room.overlaps(try XCTUnwrap(key(51, 2, 2562))))
        XCTAssertFalse(room.overlaps(try XCTUnwrap(key(51, 2, 2750))))
        XCTAssertFalse(room.overlaps(try XCTUnwrap(key(0, 2))))
        XCTAssertFalse(room.overlaps(try XCTUnwrap(key(51, 0))))
        XCTAssertNil(try key(0, 256))
        XCTAssertNil(try key(0, -1))
        XCTAssertNil(MapRegionKey(nil))
    }

    func testGPSWaypointAndLegacySnapshot() throws {
        let data = #"""
        {"nick":"Ivan_Petrov","spawned":true,"x":100,"y":200,"z":10,"sequence":0,
        "nearby":[],"messages":[],"dialog":null,"gps":{"x":103,"y":204,"z":22}}
        """#
        let world = try JSONDecoder().decode(WorldSnapshot.self, from: Data(data.utf8))
        let gps = try XCTUnwrap(world.gps)
        let point = try XCTUnwrap(LocalWorldPoint(waypoint: gps, relativeTo: world))
        XCTAssertEqual(point.x, 3)
        XCTAssertEqual(point.y, 12)
        XCTAssertEqual(point.z, -4)
        XCTAssertNil(LocalWorldPoint(waypoint: GPSWaypoint(x: world.x + 82, y: world.y, z: world.z), relativeTo: world))
        XCTAssertNil(LocalWorldPoint(waypoint: GPSWaypoint(x: world.x, y: world.y, z: .nan), relativeTo: world))
        XCTAssertEqual(gps.distance(from: world), 13)
        XCTAssertEqual(try XCTUnwrap(gps.bearing(from: world)), 36.86989765, accuracy: 0.001)
        let oldData = data.replacingOccurrences(of: ",\"gps\":{\"x\":103,\"y\":204,\"z\":22}", with: "")
        XCTAssertNil(try JSONDecoder().decode(WorldSnapshot.self, from: Data(oldData.utf8)).gps)
    }

    func testVehicleSilhouettes() {
        XCTAssertEqual(VehicleSilhouette(model: 411), .sports)
        XCTAssertEqual(VehicleSilhouette(model: 514), .truck)
        XCTAssertEqual(VehicleSilhouette(model: 431), .bus)
        XCTAssertEqual(VehicleSilhouette(model: 522), .motorcycle)
        XCTAssertEqual(VehicleSilhouette(model: 446), .boat)
        XCTAssertEqual(VehicleSilhouette(model: 487), .aircraft)
        XCTAssertEqual(VehicleSilhouette(model: 400), .sedan)
    }

    func testVehicleSnapshotAndInventoryIcons() throws {
        let payload = #"""
        {"nick":"Ivan_Petrov","spawned":true,"x":100,"y":200,"z":10,"sequence":3,
        "nearby":[],"messages":[],"dialog":null,
        "vehicles":[{"id":4,"model":411,"x":103,"y":204,"z":12,"angle":90},
                    {"id":5,"model":999,"x":103,"y":204,"z":12,"angle":0},
                    {"id":6,"model":400,"x":500,"y":200,"z":10,"angle":0}]}
        """#
        let world = try JSONDecoder().decode(WorldSnapshot.self, from: Data(payload.utf8))
        let vehicles = try XCTUnwrap(world.vehicles)
        let point = try XCTUnwrap(LocalWorldPoint(vehicle: vehicles[0], relativeTo: world))
        XCTAssertEqual(point.x, 3)
        XCTAssertEqual(point.y, 2)
        XCTAssertEqual(point.z, -4)
        XCTAssertEqual(vehicles[0].heading, Float.pi / 2, accuracy: 0.001)
        XCTAssertNil(LocalWorldPoint(vehicle: vehicles[1], relativeTo: world))
        XCTAssertNil(LocalWorldPoint(vehicle: vehicles[2], relativeTo: world))
        XCTAssertEqual(InventoryIcon.asset(for: "Бургер"), "burger")
        XCTAssertEqual(InventoryIcon.asset(for: "Медкарта"), "medcard")
        XCTAssertEqual(InventoryIcon.asset(for: "Одежда: скин 10"), "outfit")
        XCTAssertNil(InventoryIcon.asset(for: "Неизвестно"))
        XCTAssertEqual(InventoryIcon.symbol(for: "Вода"), "waterbottle")
        XCTAssertEqual(InventoryIcon.symbol(for: "Одежда: скин 10"), "tshirt")
        XCTAssertEqual(InventoryIcon.symbol(for: "Неизвестно"), "shippingbox")
        let dialog = GameDialog(id: 1, revision: 1, style: 5, title: "Сумка (сытость 80%)",
                                body: "Вещь\tКол-во\tЧто даёт\nВода\t2/5\tПить", first: "Выбрать", second: "Закрыть")
        XCTAssertTrue(dialog.isInventory)
    }

    func testNearbyPlayerProjectionUsesServerAltitudeAndNorthAxis() throws {
        let payload = #"""
        {"nick":"Ivan_Petrov","spawned":true,"x":1500,"y":-1700,"z":20,"sequence":2,
         "nearby":[{"name":"Alex_Smith","x":1503,"y":-1696,"z":22},
                   {"name":"Old_Client","x":1498,"y":-1701},
                   {"name":"Far_Player","x":1700,"y":-1700,"z":20}],
         "messages":[],"dialog":null}
        """#
        let world = try JSONDecoder().decode(WorldSnapshot.self, from: Data(payload.utf8))
        let first = try XCTUnwrap(LocalWorldPoint(player: world.nearby[0], relativeTo: world))
        XCTAssertEqual(first.x, 3)
        XCTAssertEqual(first.y, 2)
        XCTAssertEqual(first.z, -4)
        let old = try XCTUnwrap(LocalWorldPoint(player: world.nearby[1], relativeTo: world))
        XCTAssertEqual(old.x, -2)
        XCTAssertEqual(old.y, 0)
        XCTAssertEqual(old.z, 1)
        XCTAssertNil(LocalWorldPoint(player: world.nearby[2], relativeTo: world))
    }

    func testQueryRejectsUnrelatedAndTruncatedReplies() throws {
        let header = ServerQuery.request(address: [127, 0, 0, 1], port: 7777)
        XCTAssertEqual(header, [83,65,77,80,127,0,0,1,97,30,105])
        let valid = Self.answer(header)
        XCTAssertEqual(try ServerQuery.parse(valid, request: header, latencyMS: 8),
                       ServerInfo(players: 2, capacity: 50, name: "Bastion Peace", latencyMS: 8, hasPassword: false))
        for n in 0..<valid.count { XCTAssertThrowsError(try ServerQuery.parse(Array(valid.prefix(n)), request: header, latencyMS: 0)) }
        var stale = valid
        stale[10] = 112
        XCTAssertThrowsError(try ServerQuery.parse(stale, request: header, latencyMS: 0))
        var invalid = valid
        invalid[19] = 255
        XCTAssertThrowsError(try ServerQuery.parse(invalid, request: header, latencyMS: 0))
    }

    func testQueryPasswordFlag() throws {
        let header = ServerQuery.request(address: [127, 0, 0, 1], port: 7777)
        func parse(_ flag: UInt8) throws -> ServerInfo {
            try ServerQuery.parse(Self.answer(header, passwordFlag: flag), request: header, latencyMS: 8)
        }
        XCTAssertFalse(try parse(0).hasPassword)
        XCTAssertTrue(try parse(1).hasPassword)
        XCTAssertThrowsError(try parse(2))
    }

    func testActualUDPRoundTrip() throws {
        #if canImport(Darwin)
        let fd = socket(AF_INET, SOCK_DGRAM, 0)
        #else
        let fd = socket(AF_INET, Int32(SOCK_DGRAM.rawValue), 0)
        #endif
        XCTAssertGreaterThanOrEqual(fd, 0)
        guard fd >= 0 else { return }
        defer { _ = close(fd) }
        var local = sockaddr_in()
        local.sin_family = sa_family_t(AF_INET)
        local.sin_addr.s_addr = inet_addr("127.0.0.1")
        let length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let bound = withUnsafePointer(to: &local) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { address in
                #if canImport(Darwin)
                return Darwin.bind(fd, address, length)
                #else
                return Glibc.bind(fd, address, length)
                #endif
            }
        }
        XCTAssertEqual(bound, 0)
        guard bound == 0 else { return }
        var count = length
        let read = withUnsafeMutablePointer(to: &local) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &count) }
        }
        XCTAssertEqual(read, 0)
        let port = UInt16(bigEndian: local.sin_port)
        let sent = expectation(description: "Ответ тестового UDP-сервера")
        DispatchQueue.global().async {
            defer { sent.fulfill() }
            var watch = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            guard poll(&watch, 1, 2500) > 0 else { return }
            var peer = sockaddr_storage()
            var peerLength = socklen_t(MemoryLayout<sockaddr_storage>.size)
            var packet = [UInt8](repeating: 0, count: 128)
            withUnsafeMutablePointer(to: &peer) { p in
                p.withMemoryRebound(to: sockaddr.self, capacity: 1) { ptr in
                    let received = packet.withUnsafeMutableBytes { recvfrom(fd, $0.baseAddress, $0.count, 0, ptr, &peerLength) }
                    guard received == 11 else { return }
                    let header = Array(packet.prefix(received))
                    guard header == ServerQuery.request(address: [127,0,0,1], port: port) else { return }
                    let reply = Self.answer(header, passwordFlag: 1)
                    _ = reply.withUnsafeBytes { sendto(fd, $0.baseAddress, $0.count, 0, ptr, peerLength) }
                }
            }
        }
        let endpoint = try XCTUnwrap(ServerEndpoint(host: "127.0.0.1", port: String(port)))
        let result = try ServerQuery.read(endpoint)
        XCTAssertEqual(result.players, 2)
        XCTAssertEqual(result.capacity, 50)
        XCTAssertTrue(result.hasPassword)
        wait(for: [sent], timeout: 3)
    }

    func testExternalMeshAndTextureAssets() throws {
        let mesh = try PortMesh.roof()
        XCTAssertEqual(mesh.positions.count / 3, 14)
        XCTAssertEqual(mesh.indices.count, 18)
        XCTAssertEqual(mesh.uv.count, 28)
        let texture = try PortTexture.roof()
        XCTAssertEqual(texture.width, 16)
        XCTAssertEqual(texture.height, 16)
        XCTAssertEqual(texture.rgba.count, 1024)
        XCTAssertEqual(texture.rgba[3], 255)
        let invalid = #"{"version":1,"positions":[0,0,0,1,0,0,0,1,0],"uv":[0,0,1,0,0,1],"indices":[0,1,3]}"#
        XCTAssertThrowsError(try PortMesh.decode(Data(invalid.utf8)))
        XCTAssertThrowsError(try PortTexture.decode(Data("P3 1 1 255 256 0 0".utf8)))
        XCTAssertThrowsError(try PortTexture.decode(Data("P3 2 2 255 0 0 0".utf8)))
    }

    func testMapSectorVisibilityAndHysteresis() throws {
        let map = try PortMap.bundled()
        let index = PortStreamingIndex(map: map)
        let initial = index.visible(near: map.spawn, previous: [])
        XCTAssertFalse(initial.isEmpty)
        XCTAssertTrue(index.visible(near: PortPoint(x: 400, z: 400), previous: initial).isEmpty)
        XCTAssertEqual(PortSector(point: PortPoint(x: -0.1, z: 16)), PortSector(x: -1, z: 1))
        let origin = PortSector(x: 0, z: 0)
        XCTAssertNotNil(index.groups[origin] ?? index.groups[PortSector(x: 0, z: -1)])
        let sector = try XCTUnwrap(index.groups.keys.sorted { ($0.x, $0.z) < ($1.x, $1.z) }.first)
        let reach = index.groups[sector]!.map { Int(ceil(max($0.width, $0.depth) / 32)) }.max()!
        let border = PortPoint(x: Float(sector.x + 3 + reach) * 16 + 1, z: Float(sector.z) * 16 + 1)
        XCTAssertFalse(index.visible(near: border, previous: []).contains(sector))
        XCTAssertTrue(index.visible(near: border, previous: [sector]).contains(sector))
    }

    func testBundledMapGeometryAndCollisionAgree() throws {
        let map = try PortMap.bundled()
        XCTAssertEqual(map.objects.count, 12)
        XCTAssertEqual(map.objects.filter(\.solid).count, 3)
        XCTAssertTrue(map.isWalkable(x: map.spawn.x, z: map.spawn.z))
        for object in map.objects where object.solid {
            XCTAssertFalse(map.isWalkable(x: object.x, z: object.z))
        }
        var world = PortWorld(map: map)
        XCTAssertEqual(world.position, map.spawn)
        for _ in 0..<500 { world.move(input: PortPoint(x: 1, z: 0), seconds: 0.05) }
        XCTAssertLessThanOrEqual(world.position.x, map.halfWidth - 0.38)
    }

    func testMapRejectsUnsupportedVersionAndBlockedSpawn() throws {
        let valid = #"""
        {"version":1,"halfWidth":8,"halfDepth":10,"spawn":{"x":0,"z":0},
        "pickup":{"x":-4,"z":-3},"delivery":{"x":4,"z":4},"objects":[]}
        """#
        XCTAssertNoThrow(try PortMap.decode(Data(valid.utf8)))
        XCTAssertThrowsError(try PortMap.decode(Data(valid.replacingOccurrences(of: "\"version\":1", with: "\"version\":2").utf8)))
        let blocked = valid.replacingOccurrences(of: "\"objects\":[]", with:
            #""objects":[{"id":"block","model":"box","material":"concrete","x":0,"z":0,"baseY":0,"width":2,"depth":2,"height":2,"solid":true}]"#)
        XCTAssertThrowsError(try PortMap.decode(Data(blocked.utf8)))
        XCTAssertThrowsError(try PortMap.decode(Data(repeating: 0, count: 512 * 1024 + 1)))
    }

    func testTriangleHeightInterpolation() throws {
        let triangle = PortSurfaceTriangle(a: PortVertex(x:0,y:0,z:0),
            b: PortVertex(x:2,y:2,z:0), c: PortVertex(x:0,y:0,z:2))
        let h = try XCTUnwrap(triangle.height(x:0.5,z:0.5))
        XCTAssertEqual(h, 0.5, accuracy: 0.0001)
        XCTAssertNil(triangle.height(x:2,z:2))
    }

    func testJumpGravityAndTerrain() throws {
        let map = try PortMap.bundled()
        let ramp = try XCTUnwrap(map.ramps?.first)
        XCTAssertEqual(map.ground(x: ramp.x, z: ramp.z), ramp.height, accuracy: 0.001)
        XCTAssertEqual(map.ground(x: ramp.x, z: ramp.z + ramp.depth/2), 0, accuracy: 0.001)
        var world = PortWorld(map: map)
        XCTAssertTrue(world.jump())
        XCTAssertFalse(world.jump())
        for _ in 0..<10 { world.move(input: .zero, seconds: 0.03) }
        XCTAssertGreaterThan(world.elevation, 0.5)
        XCTAssertFalse(world.grounded)
        for _ in 0..<60 { world.move(input: .zero, seconds: 0.03) }
        XCTAssertTrue(world.grounded)
        XCTAssertEqual(world.elevation, 0, accuracy: 0.001)
        for _ in 0..<200 {
            let dx = ramp.x - world.position.x
            let dz = ramp.z + ramp.depth/2 + 0.3 - world.position.z
            if hypot(dx,dz) < 0.08 { break }
            world.move(input: PortPoint(x: dx,z: dz), seconds: 0.05)
        }
        for _ in 0..<200 {
            let dx = ramp.x - world.position.x, dz = ramp.z - world.position.z
            if hypot(dx,dz) < 0.08 { break }
            world.move(input: PortPoint(x: dx,z: dz), seconds: 0.05)
        }
        XCTAssertGreaterThan(world.elevation, 0.5)
    }

    func testVehicleEntryDrivingBrakingAndExit() {
        var world = PortWorld()
        XCTAssertFalse(world.toggleVehicle())
        for _ in 0..<120 {
            let dx = world.vehiclePosition.x - world.position.x
            let dz = world.vehiclePosition.z - world.position.z
            if hypot(dx,dz) < 1.8 { break }
            world.move(input: PortPoint(x: dx,z: dz), seconds: 0.05)
        }
        XCTAssertTrue(world.toggleVehicle())
        XCTAssertTrue(world.driving)
        XCTAssertFalse(world.jump())
        XCTAssertFalse(world.interact())
        let start = world.vehiclePosition
        for _ in 0..<12 { world.move(input: PortPoint(x: -1,z: 0), seconds: 0.05) }
        XCTAssertLessThan(world.vehiclePosition.x, start.x)
        XCTAssertGreaterThan(world.vehicleSpeed, 0.3)
        XCTAssertFalse(world.toggleVehicle())
        for _ in 0..<300 { world.move(input: PortPoint(x: -1,z: 0), seconds: 0.05) }
        XCTAssertGreaterThanOrEqual(world.vehiclePosition.x, -world.map.halfWidth + 1.2)
        for _ in 0..<40 { world.move(input: .zero, seconds: 0.05) }
        XCTAssertEqual(world.vehicleSpeed, 0, accuracy: 0.001)
        XCTAssertTrue(world.toggleVehicle())
        XCTAssertFalse(world.driving)
    }

    func testPortMovementAndDelivery() {
        var world = PortWorld()
        XCTAssertFalse(world.interact())
        func walk(to target: PortPoint) {
            for _ in 0..<600 {
                let dx = target.x - world.position.x, dz = target.z - world.position.z
                if hypot(dx, dz) < 0.1 { break }
                world.move(input: PortPoint(x: dx, z: dz), seconds: 1.0 / 30.0)
            }
        }
        walk(to: PortWorld.pickup)
        XCTAssertTrue(world.interact())
        XCTAssertTrue(world.carrying)
        XCTAssertFalse(world.interact())
        walk(to: PortWorld.delivery)
        XCTAssertTrue(world.interact())
        XCTAssertEqual(world.delivered, 1)
        XCTAssertFalse(world.carrying)
        for _ in 0..<500 { world.move(input: PortPoint(x: 1, z: 0), seconds: 0.05) }
        XCTAssertLessThanOrEqual(world.position.x, PortWorld.halfWidth - 0.38)
        walk(to: PortPoint(x: 3.65, z: 2))
        walk(to: PortPoint(x: 3.65, z: -4.5))
        XCTAssertGreaterThan(world.position.z, -4)
    }
}


#if canImport(SceneKit)
import SceneKit

final class VehicleMaterialTests: XCTestCase {
    func testTwoBusesShareMeshButNotPaint() throws {
        let prototype = SCNNode()
        let mesh = SCNBox(width: 2, height: 3, length: 9, chamferRadius: 0)
        let body = SCNMaterial()
        body.name = "paint.primary"
        body.diffuse.contents = VehicleTint.gray
        body.transparency = 0.75
        let trim = SCNMaterial()
        trim.name = "paint.secondary"
        trim.diffuse.contents = VehicleTint.white
        let tyre = SCNMaterial()
        mesh.materials = [body, trim, tyre]
        prototype.addChildNode(SCNNode(geometry: mesh))
        let first = prototype.clone()
        let second = prototype.clone()
        VehiclePaint(2, 137).apply(to: first)
        VehiclePaint(137, 2).apply(to: second)
        let a = try XCTUnwrap(first.childNodes.first?.geometry)
        let b = try XCTUnwrap(second.childNodes.first?.geometry)
        XCTAssertFalse(a === b)
        XCTAssertFalse(a.materials[0] === body)
        XCTAssertEqual(body.diffuse.contents as? VehicleTint, VehicleTint.gray)
        XCTAssertEqual(a.materials[0].diffuse.contents as? VehicleTint, VehiclePaint.paintColor(0x2A77A1))
        XCTAssertEqual(b.materials[0].diffuse.contents as? VehicleTint, VehiclePaint.paintColor(0x35963A))
        XCTAssertEqual(a.materials[1].diffuse.contents as? VehicleTint, VehiclePaint.paintColor(0x35963A))
        XCTAssertEqual(a.materials[0].transparency, 0.75)
        XCTAssertTrue(a.materials[2] === tyre)
    }
}
#endif
