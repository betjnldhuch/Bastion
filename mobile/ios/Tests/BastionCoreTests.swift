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
    func testNameplateTracksEdgesAndRestoresAfterRotation() throws {
        func fit(_ x: Float, _ aspect: Float, width: Float = 6) -> NameplateFit? {
            NameplateFit(x: x, depth: 4, aspect: aspect, verticalFOV: 90, width: width)
        }
        let left = try XCTUnwrap(fit(-1.9, 0.5))
        let right = try XCTUnwrap(fit(1.9, 0.5))
        XCTAssertGreaterThan(left.shift, 0)
        XCTAssertEqual(left.shift, -right.shift, accuracy: 0.0001)
        XCTAssertLessThan(1.9 + right.shift + 3 * right.scale, 2)
        let wide = try XCTUnwrap(fit(1.9, 2))
        XCTAssertEqual(wide.shift, 0)
        XCTAssertEqual(wide.scale, 0.28)
        let long = try XCTUnwrap(fit(0, 0.5, width: 30))
        XCTAssertLessThan(long.scale * 30, 4)
        XCTAssertNil(fit(-2.1, 0.5))
        XCTAssertNil(fit(2.1, 0.5))
        XCTAssertNil(fit(.nan, 1))
        XCTAssertNil(fit(0, 0))
        XCTAssertNil(NameplateFit(x: 0, depth: -1, aspect: 1, verticalFOV: 65, width: 5))
    }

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

    func testLauncherAddressWithPastedPort() {
        XCTAssertEqual(ServerEndpoint(input: " 192.168.1.10:25015 ", separatePort: "7777")?.address, "192.168.1.10:25015")
        XCTAssertEqual(ServerEndpoint(input: " Test.LOCAL ", separatePort: "7777")?.address, "test.local:7777")
        XCTAssertEqual(ServerEndpoint(input: "Test.LOCAL:65535", separatePort: "")?.address, "test.local:65535")
        for input in ["host:", ":7777", "host:0", "host:65536", "host:port", "host:1:2",
                      "https://example.org:7777", "192.168.1.256:1", "host:7777/path"] {
            XCTAssertNil(ServerEndpoint(input: input, separatePort: "7777"), input)
        }
        XCTAssertNil(ServerEndpoint(host: "test.local:25015", port: "7777"))
    }

    func testNicknameFeedbackPreservesAccountIdentity() {
        for nick in ["Ivan_Petrov", "Ab_Cde", "Alexandrov_Alexandrovich"] {
            XCTAssertNil(Catalog.nicknameFeedback(nick), nick)
        }
        for nick in ["ivan_petrov", "IVAN PETROV", "iVAn PeTROv"] {
            XCTAssertFalse(Catalog.validNickname(nick))
            XCTAssertEqual(Catalog.nicknameFeedback(nick), .suggestion("Ivan_Petrov"))
        }
        for nick in ["", "I_Petrov", "Aa_Bb", "Alexandrov_Alexandrovicha", "Иван_Петров",
                     "Ivan__Petrov", "Ivan  Petrov", "IvanPetrov", "Ivan_123", "Ivan_Petrov\n"] {
            guard case .hint(let message)? = Catalog.nicknameFeedback(nick) else {
                XCTFail("Expected a hint without renaming \(nick)")
                continue
            }
            XCTAssertFalse(message.isEmpty)
        }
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

    func testRegistrationWindowsKeepOriginalServerRows() throws {
        func sample(_ title: String, _ style: Int, _ body: String) -> GameDialog {
            GameDialog(id: 17, revision: 4, style: style, title: title, body: body,
                       first: "Далее", second: "Пропустить")
        }
        let rules = sample("[ui:rules]", 0, #"{"rules":[["Общение","Без рекламы"],["Игра","Веди себя как житель города"]]}"#)
        XCTAssertEqual(rules.nativePresentation.body, "1. Общение\nБез рекламы\n\n2. Игра\nВеди себя как житель города")
        let friend = sample("[ui:referral]", 1, #"{"error":"Игрок не найден"}"#)
        XCTAssertTrue(friend.nativePresentation.body.contains("Игрок не найден"))
        let skip = try XCTUnwrap(DialogRequest.response(to: friend, current: friend, sequence: 6,
                                                        accepted: false, row: -1, text: "Ivan_Petrov"))
        XCTAssertEqual(skip.text, "")
        let gender = sample("[ui:gender]", 2, "{\"items\":[\n\"Мужской\",\n\"Женский\"]}")
        XCTAssertEqual(gender.nativePresentation.rows, ["Мужской", "Женский"])
        for row in 0...1 {
            let caption = gender.nativePresentation.cells(at: row).first
            let answer = try XCTUnwrap(DialogRequest.response(to: gender, current: gender, sequence: 7,
                                                               accepted: true, row: row, text: caption ?? ""))
            XCTAssertEqual(answer.row, row)
            XCTAssertEqual(answer.text, row == 0 ? "Мужской" : "Женский")
        }
        XCTAssertNil(DialogRequest.response(to: gender, current: gender, sequence: 7,
                                            accepted: true, row: 2, text: ""))
        XCTAssertEqual(sample("Где появиться?", 2, "Обычное место появления\nВокзал").nativePresentation.rows.last, "Вокзал")
    }

    func testAccountWindowsUseServerLimitsAndKeepPasswordOutOfCancellation() throws {
        func sample(_ title: String, _ body: String, style: Int = 3) -> GameDialog {
            GameDialog(id: 8, revision: 1, style: style, title: title, body: body, first: "Войти", second: "Выход")
        }
        let json = #"{"name":"Ivan_Petrov","min":4,"max":8,"error":"Попробуй ещё раз"}"#
        let dialog = sample("[ui:register]", json)
        let account = try XCTUnwrap(AccountWindow(dialog))
        XCTAssertEqual(account.name, "Ivan_Petrov")
        XCTAssertEqual(account.error, "Попробуй ещё раз")
        XCTAssertEqual(account.limits, 4...8)
        XCTAssertFalse(SharedDialogPayload.canPresent(dialog))
        for value in ["", "abc", "123456789", "абв🙂"] {
            XCTAssertNil(DialogRequest.response(to: dialog, current: dialog, sequence: 2,
                                                accepted: true, row: -1, text: value))
            let cancel = try XCTUnwrap(DialogRequest.response(to: dialog, current: dialog, sequence: 2,
                                                               accepted: false, row: -1, text: value))
            XCTAssertEqual(cancel.text, "")
        }
        for value in [" ёж ", "12345678"] {
            XCTAssertEqual(DialogRequest.response(to: dialog, current: dialog, sequence: 2,
                                                   accepted: true, row: -1, text: value)?.text, value)
        }
        let login = sample("[ui:login]", json)
        XCTAssertNil(login.inputWarning("abc"))
        XCTAssertNotNil(login.inputWarning(""))
        XCTAssertNil(AccountWindow(sample("Вход", json)))
        XCTAssertNil(AccountWindow(sample("[ui:login]", json, style: 1)))
        XCTAssertNil(AccountWindow(sample("[ui:register]", "broken"))?.name)
        XCTAssertNil(AccountWindow(sample("[ui:register]", #"{"name":"X","min":8,"max":1}"#))?.limits)
    }

    func testDialogCancelDoesNotSendInputAndStaleAnswersAreDropped() throws {
        func sample(id: Int = 7, revision: Int = 2, style: Int = 3) -> GameDialog {
            GameDialog(id: id, revision: revision, style: style, title: "Вход", body: "", first: "OK", second: "Назад")
        }
        let password = sample()
        for dialog in [password, sample(style: 1)] {
            let cancelled = try XCTUnwrap(DialogRequest.response(to: dialog, current: dialog, sequence: 10,
                                                                accepted: false, row: -1, text: "sample-input"))
            XCTAssertFalse(cancelled.accepted)
            XCTAssertTrue(cancelled.text.isEmpty)
            let json = String(decoding: try JSONEncoder().encode(cancelled), as: UTF8.self)
            XCTAssertFalse(json.contains("sample-input"))
            let exact = "  Пароль  "
            let answer = try XCTUnwrap(DialogRequest.response(to: dialog, current: dialog, sequence: 10,
                                                             accepted: true, row: -1, text: exact))
            XCTAssertEqual(answer.text, exact)
            XCTAssertEqual(answer.sequence, 10)
            XCTAssertNil(dialog.inputWarning(String(repeating: "я", count: 128)))
            for invalid in [String(repeating: "я", count: 129), "🐾", "перенос\n", "a\u{0}b"] {
                let warning = try XCTUnwrap(dialog.inputWarning(invalid))
                XCTAssertFalse(warning.contains(invalid))
                XCTAssertNil(DialogRequest.response(to: dialog, current: dialog, sequence: 10,
                                                    accepted: true, row: -1, text: invalid))
            }
        }
        let stale: [GameDialog?] = [nil, sample(id: 8), sample(revision: 3), sample(style: 1)]
        for current in stale {
            XCTAssertNil(DialogRequest.response(to: password, current: current, sequence: 10,
                                                accepted: true, row: -1, text: "sample"))
        }
    }

    func testDialogWindowsLineEndingsAndEmptySelection() throws {
        let dialog = GameDialog(id: 1, revision: 3, style: 5, title: "Выбор",
                                body: "Место\tЦена\r\nПорт\t5\r\nДом\t10\r\n", first: "OK", second: "Назад")
        XCTAssertEqual(dialog.columns, ["Место", "Цена"])
        XCTAssertEqual(dialog.rows, ["Порт\t5", "Дом\t10"])
        XCTAssertEqual(dialog.cells(at: 1), ["Дом", "10"])
        XCTAssertNil(DialogRequest.response(to: dialog, current: dialog, sequence: 4, accepted: true, row: 2, text: ""))
        let empty = GameDialog(id: 2, revision: 4, style: 2, title: "Список", body: "", first: "OK", second: "Назад")
        XCTAssertNil(DialogRequest.response(to: empty, current: empty, sequence: 5, accepted: true, row: 0, text: ""))
        XCTAssertNotNil(DialogRequest.response(to: empty, current: empty, sequence: 5, accepted: false, row: -1, text: ""))
    }

    func testEmptyRulesSearchDismissesWithoutAcceptingHiddenRow() throws {
        let header = "Нарушение\tНаказание\tКоманда"
        let lines = (1...15).map { "Строка \($0)\tШтраф\t/test" }
        func table(_ first: String, _ second: String) -> GameDialog {
            GameDialog(id: 8, revision: 3, style: 5, title: "Правила и наказания",
                       body: ([header] + lines).joined(separator: "\n"), first: first, second: second)
        }
        let rules = table("Закрыть", "")
        XCTAssertTrue(rules.canDismissWithoutSelection)
        XCTAssertFalse(table("Выбрать", "").canDismissWithoutSelection)
        XCTAssertFalse(table("Закрыть", "Назад").canDismissWithoutSelection)
        let empty = DialogList(rules, query: "нет совпадений")
        XCTAssertTrue(empty.indices.isEmpty)
        let row = empty.selected(3)
        XCTAssertEqual(row, -1)
        let response = try XCTUnwrap(DialogRequest.response(to: rules, current: rules, sequence: 4,
                                                            accepted: false, row: row, text: ""))
        XCTAssertFalse(response.accepted)
        XCTAssertEqual(response.row, -1)
        XCTAssertEqual(response.text, "")
        XCTAssertNil(DialogRequest.response(to: rules, current: rules, sequence: 4,
                                            accepted: true, row: row, text: ""))
        XCTAssertEqual(DialogList(rules, query: "").selected(row), 0)
    }

    func testNativeSearchReturnsOriginalServerRow() throws {
        let rows = (0..<13).map { "{FF8800}Работа \($0)\t\tГород \($0)" }
        let table = GameDialog(id: 5, revision: 7, style: 5, title: "Работы",
            body: (["Место\tГород"] + rows).joined(separator: "\r\n"), first: "OK", second: "Назад")
        let filtered = DialogList(table, query: "  ГОРОД 1 ")
        XCTAssertTrue(filtered.searchable)
        XCTAssertEqual(filtered.indices, [1, 10, 11, 12])
        XCTAssertEqual(filtered.selected(0), 1)
        XCTAssertEqual(filtered.selected(11), 11)
        let item = DialogList(table, query: "работа 12 город")
        let index = item.selected(1)
        XCTAssertEqual(index, 12)
        let reply = try XCTUnwrap(DialogRequest.response(to: table, current: table, sequence: 3,
                                                        accepted: true, row: index, text: "Работа 12"))
        XCTAssertEqual(reply.row, 12)
        XCTAssertEqual(DialogList(table, query: "FF8800").selected(index), -1)
        XCTAssertEqual(DialogList(table, query: "").selected(-1), 0)
        let short = GameDialog(id: 6, revision: 8, style: 2, title: "Список",
            body: rows.prefix(12).joined(separator: "\n"), first: "OK", second: "")
        XCTAssertFalse(DialogList(short, query: "").searchable)
    }

    func testQuestOptionsUseActionRowsAndConfirmOnlyDestructiveChoices() throws {
        func quest(_ intro: Int, _ cur: Int) -> GameDialog {
            let json = #"{"intro":\#(intro),"cur":\#(cur),"cnt":0,"need":0,"sum":300,"steps":[["passport","Паспорт","Мэрия",100],["food","Обед","Кафе",200]]}"#
            return GameDialog(id: 12, revision: 4, style: 2, title: "[ui:quest]", body: json,
                              first: "Метка GPS", second: "Закрыть")
        }
        let dialog = quest(0, 1)
        XCTAssertEqual(dialog.questWindow?.steps.last?.title, "Обед")
        XCTAssertEqual(dialog.rows.count, 3)
        XCTAssertNil(dialog.questConfirmation(row: 0))
        XCTAssertNotNil(dialog.questConfirmation(row: 1))
        XCTAssertNotNil(dialog.questConfirmation(row: 2))
        XCTAssertTrue(quest(0, 2).rows.isEmpty)
        XCTAssertEqual(quest(1, 0).rows.count, 1)
        for row in 0...2 {
            let result = try XCTUnwrap(DialogRequest.response(to: dialog, current: dialog, sequence: 2,
                                                               accepted: true, row: row, text: dialog.rows[row]))
            XCTAssertEqual(result.row, row)
            XCTAssertEqual(result.text, "")
        }
        let more = GameDialog(id: 13, revision: 5, style: 2, title: "Первые шаги",
                              body: "Пропустить это задание (без награды)\nОтказаться от всех заданий",
                              first: "Выбрать", second: "Назад")
        XCTAssertFalse(SharedDialogPayload.canPresent(more))
        XCTAssertEqual(more.questConfirmation(row: 0), dialog.questConfirmation(row: 1))
        XCTAssertEqual(more.questConfirmation(row: 1), dialog.questConfirmation(row: 2))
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

    func testMarkersAndGridStayAlignedAcrossCellsInBothDirections() {
        let marker = SceneMotion.position(x: 1745, y: -1860, z: 14)
        let first = -SceneMotion.position(x: 1742.25, y: -1862.75, z: 13.5)
        let second = -SceneMotion.position(x: 1742.75, y: -1862.25, z: 14)
        XCTAssertEqual(first + marker, SIMD3<Float>(2.75, 0.5, -2.75))
        XCTAssertEqual(second + marker, SIMD3<Float>(2.25, 0, -2.25))
        let a = SceneMotion.gridCenter(x: 1742.25, y: -1862.75)
        let b = SceneMotion.gridCenter(x: 1742.75, y: -1862.25)
        XCTAssertEqual(b - a, SIMD3<Float>(5, 0, -5))
        // The same intersection shifts from an adjacent grid line to the centre.
        for fraction: Float in [0, 0.25, 0.5, 0.75, 1] {
            let origin = first + (second - first) * fraction
            let crossing = origin + a + SIMD3<Float>(5, 0, -5)
            XCTAssertEqual(crossing, origin + b)
            XCTAssertEqual(crossing.x, (origin + marker).x)
            XCTAssertEqual(crossing.z, (origin + marker).z)
        }
    }

    func testMotionMatchesStreetAndSnapsAcrossDiscontinuities() {
        let walking = SceneMotion(originMoved: true, reset: false)
        XCTAssertEqual(walking.actorDuration(new: false, jump: false), walking.mapDuration)
        let idle = SceneMotion(originMoved: false, reset: false)
        XCTAssertEqual(idle.actorDuration(new: false, jump: false), 0.20)
        let replaced = SceneMotion(originMoved: true, reset: true)
        XCTAssertEqual(replaced.mapDuration, 0)
        XCTAssertEqual(replaced.actorDuration(new: false, jump: false), 0)
        XCTAssertEqual(idle.actorDuration(new: true, jump: false), 0)
        XCTAssertEqual(idle.actorDuration(new: false, jump: true), 0)
        XCTAssertEqual(walking.actorDuration(new: false, jump: false, boarding: true), 0)
        XCTAssertFalse(SceneMotion.jumped(from: .zero, to: SIMD3(6, 8, 0)))
        XCTAssertTrue(SceneMotion.jumped(from: .zero, to: SIMD3(6, 8, 1)))
    }

    func testVisibleOccupiedBusRefreshesWithoutNearbyPlayer() throws {
        func interval(_ x: Int, _ occupied: Bool) throws -> TimeInterval {
            let json = """
            {"nick":"Ivan_Petrov","spawned":true,"x":0,"y":0,"z":0,"sequence":0,
             "nearby":[],"messages":[],"vehicles":[
             {"id":5,"model":431,"x":\(x),"y":0,"z":0,"angle":0,"occupied":\(occupied)}]}
            """
            return try JSONDecoder().decode(WorldSnapshot.self, from: Data(json.utf8)).pollInterval
        }
        XCTAssertEqual(try interval(80, true), 0.25)
        XCTAssertEqual(try interval(82, true), 1)
        XCTAssertEqual(try interval(3, false), 1)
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

    func testPeerVisibilityDoesNotChangeSceneIdentity() throws {
        let payload = #"""
        [{"id":7,"name":"Ivan_Petrov","x":0,"y":1,"markerVisible":false,"rgb":16744448},
         {"id":7,"name":"","x":1,"y":1,"markerVisible":true,"rgb":0},
         {"id":8,"name":"","x":2,"y":1,"markerVisible":false},
         {"name":"Old_Client","x":2,"y":2}]
        """#
        let peers = try JSONDecoder().decode([NearbyPlayer].self, from: Data(payload.utf8))
        XCTAssertEqual(peers.map(\.showsMarker), [false, true, false, true])
        XCTAssertEqual(peers.map(\.displayName), ["Ivan_Petrov [7]", "", "", "Old_Client"])
        XCTAssertEqual(peers[0].sceneKey, peers[1].sceneKey)
        XCTAssertNotEqual(peers[1].sceneKey, peers[2].sceneKey)
        XCTAssertEqual(peers[0].rgb, 0xff8000)
        XCTAssertEqual(peers[1].rgb, 0)
        XCTAssertNil(peers[3].rgb)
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

    func testSwipeRightLooksEastAndStickFollowsView() throws {
        for sign in [-1.0, 1.0] {
            let camera = CameraOrbit(heading: 0).dragged(right: sign * 90 / 0.28, down: 0)
            let forward = try XCTUnwrap(WalkIntent(x: 0, down: -1, cameraHeading: camera.heading))
            XCTAssertEqual(forward.dx, sign, accuracy: 0.001)
            XCTAssertEqual(forward.dy, 0, accuracy: 0.001)
            XCTAssertEqual(forward.facingDegrees, -sign * 90, accuracy: 0.001)
            let right = try XCTUnwrap(WalkIntent(x: 1, down: 0, cameraHeading: camera.heading))
            XCTAssertEqual(right.dy, -sign, accuracy: 0.001)
        }
    }

    func testOrbitAndStickShareAnOrientation() throws {
        let camera = CameraOrbit(heading: 118).dragged(right: 100, down: 1000)
        XCTAssertEqual(camera.heading, 90, accuracy: 0.001)
        XCTAssertEqual(camera.elevation, 65)
        let forward = try XCTUnwrap(WalkIntent(x: 0, down: -1, cameraHeading: camera.heading))
        XCTAssertEqual(forward.dx, -1, accuracy: 0.001)
        XCTAssertEqual(forward.dy, 0, accuracy: 0.001)
        XCTAssertEqual(camera.dragged(right: 0, down: -1000).elevation, 2)
        XCTAssertEqual(CameraOrbit(heading: .nan).heading, 0)
    }

    func testSlidingAlongWallKeepsAnalogSpeedAndChecksCorner() throws {
        let walk = try XCTUnwrap(WalkIntent(x: 0.6, down: -0.8))
        for sign: Double in [-1, 1] {
            var probes = [WalkIntent]()
            let slide = walk.constrained { step in
                probes.append(step)
                return probes.count == 1 ? .init(distance: 0.22, normal: SIMD3(sign, 0, 0)) : nil
            }
            let result = try XCTUnwrap(slide)
            XCTAssertEqual(result.dx, 0, accuracy: 1e-8)
            XCTAssertEqual(result.dy, 0.8, accuracy: 1e-8)
            XCTAssertEqual(probes, [walk, result])
        }
        var checks = 0
        XCTAssertNil(walk.constrained { _ in
            checks += 1
            return .init(distance: 0.2, normal: checks == 1 ? SIMD3(1, 0, 0) : SIMD3(0, 1, 0))
        })
        XCTAssertEqual(checks, 2)
        let clipped = try XCTUnwrap(walk.constrained { step in
            step == walk ? .init(distance: 0.2, normal: SIMD3(1, 0, 0))
                         : .init(distance: 0.7, normal: SIMD3(0, 1, 0))
        })
        XCTAssertEqual(clipped.probeLength, 0.7, accuracy: 1e-6)
    }

    func testHeadOnOrInvalidContactNeverAddsSidewaysMovement() throws {
        let walk = try XCTUnwrap(WalkIntent(x: 1, down: 0))
        for normal: SIMD3<Double> in [SIMD3(1, 0, 0), SIMD3(0, 0, 1), SIMD3(0, 0.1, 1), SIMD3(.nan, 1, 0)] {
            var checks = 0
            XCTAssertNil(walk.constrained { _ in
                checks += 1
                return .init(distance: 0.1, normal: normal)
            })
            XCTAssertEqual(checks, 1)
        }
        XCTAssertEqual(walk.constrained { _ in nil }, walk)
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
        XCTAssertFalse(MapRegionKey.needsLoading(nil, installed: true, loaded: nil))
        XCTAssertFalse(MapRegionKey.needsLoading(room, installed: false, loaded: nil))
        XCTAssertTrue(MapRegionKey.needsLoading(room, installed: true, loaded: nil))
        XCTAssertFalse(MapRegionKey.needsLoading(room, installed: true, loaded: room))
        XCTAssertFalse(MapRegionKey.needsLoading(try key(51, 2, 2562), installed: true, loaded: room))
        XCTAssertTrue(MapRegionKey.needsLoading(try key(51, 2, 2750), installed: true, loaded: room))
        XCTAssertTrue(MapRegionKey.needsLoading(try key(0, 2), installed: true, loaded: room))
        XCTAssertTrue(MapRegionKey.needsLoading(try key(51, 0), installed: true, loaded: room))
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

    func testTrainingPedalsAndSteering() {
        var world = PortWorld()
        var buttons = DriveInput()
        for _ in 0..<16 where !world.canUseVehicle {
            world.move(input: PortPoint(x: 1, z: 0.73), seconds: 0.05)
        }
        XCTAssertTrue(world.toggleVehicle())
        buttons.set(.right, pressed: true)
        world.drive(buttons: buttons, seconds: 0.05)
        XCTAssertEqual(world.vehicleYaw, 0)
        buttons.set(.gas, pressed: true)
        let start = world.position
        for _ in 0..<10 { world.drive(buttons: buttons, seconds: 0.05) }
        XCTAssertGreaterThan(world.position.x, start.x)
        XCTAssertLessThan(world.position.z, start.z)
        XCTAssertFalse(world.toggleVehicle())
        buttons.set(.gas, pressed: false)
        buttons.set(.brake, pressed: true)
        for _ in 0..<4 { world.drive(buttons: buttons, seconds: 0.05) }
        XCTAssertEqual(world.vehicleSpeed, 0, accuracy: 0.001)
        let stopped = world.position
        let yaw = world.vehicleYaw
        for _ in 0..<10 { world.drive(buttons: buttons, seconds: 0.05) }
        XCTAssertGreaterThan(world.position.z, stopped.z)
        XCTAssertGreaterThan(world.vehicleYaw, yaw)
        XCTAssertFalse(world.toggleVehicle())
        buttons = DriveInput()
        for _ in 0..<10 { world.drive(buttons: buttons, seconds: 0.05) }
        XCTAssertTrue(world.toggleVehicle())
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
import simd
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

final class PlayerTurnTests: XCTestCase {
    func testClonedMultipartPlayersKeepIndependentPosesAndVerticalAxis() throws {
        let prototype = SCNNode()
        prototype.simdOrientation = simd_quatf(angle: -.pi / 2, axis: SIMD3(1, 0, 0))
        let joint = SCNNode()
        prototype.addChildNode(joint)
        for parent in [prototype, joint] {
            let mesh = SCNBox(width: 0.4, height: 0.3, length: 1.8, chamferRadius: 0)
            let part = SCNNode(geometry: mesh)
            part.name = "stride"
            let rig = SCNMorpher()
            rig.targets = Array(repeating: mesh as SCNGeometry, count: 17)
            part.morpher = rig
            parent.addChildNode(part)
        }
        let local = PlayerRig.instance(of: prototype)
        let peer = PlayerRig.instance(of: prototype)
        let root = SCNNode()
        root.addChildNode(peer)
        PlayerOrientation.turn(root, to: .pi / 2)
        SCNTransaction.begin()
        SCNTransaction.disableActions = true
        defer { SCNTransaction.commit() }
        PlayerRig.bend(peer, weight: 0.75)
        for model in [prototype, local, peer] {
            let parts = PlayerRig.parts(in: model)
            XCTAssertEqual(parts.count, 2)
            for part in parts {
                let rig = try XCTUnwrap(part.morpher)
                XCTAssertEqual(rig.weight(forTargetAt: 16), model === peer ? 0.75 : 0, accuracy: 0.001)
                let up = part.simdWorldOrientation.act(SIMD3<Float>(0, 0, 1))
                XCTAssertLessThan(simd_length(up - SIMD3<Float>(0, 1, 0)), 0.00001)
            }
        }
    }

    func testTurnsKeepRigUprightAcrossNorthAndPreservePosition() throws {
        let parent = SCNNode(), rig = SCNNode()
        parent.simdPosition = SIMD3(3, 5, 7)
        rig.simdOrientation = simd_quatf(angle: -.pi / 2, axis: SIMD3(1, 0, 0))
        parent.addChildNode(rig)
        let vertical = SIMD3<Float>(0, 1, 0)
        for degrees in [0, 90, 179, 181, 270, 359, 0, 1, 359, 270, 180, 90, 0] {
            let previous = parent.simdOrientation
            let angle = try XCTUnwrap(PlayerOrientation.radians(Double(degrees)))
            PlayerOrientation.turn(parent, to: angle)
            let current = parent.simdOrientation
            XCTAssertGreaterThanOrEqual(simd_dot(previous.vector, current.vector), 0)
            let midway = simd_slerp(previous, current, 0.5)
            XCTAssertLessThan(simd_length(midway.act(vertical) - vertical), 0.00001)
            let up = rig.simdWorldOrientation.act(SIMD3<Float>(0, 0, 1))
            XCTAssertLessThan(simd_length(up - vertical), 0.00001)
            XCTAssertEqual(cos(PlayerOrientation.yaw(of: parent) - angle), 1, accuracy: 0.00001)
            XCTAssertEqual(parent.simdPosition, SIMD3<Float>(3, 5, 7))
        }
        let before = parent.simdOrientation.vector
        PlayerOrientation.turn(parent, to: .nan)
        XCTAssertEqual(before, parent.simdOrientation.vector)
    }
}

final class NameplateTests: XCTestCase {
    func testServerDepthChangesOnExistingPlateAndLegacyFallback() throws {
        func snapshot(_ flag: Bool?) throws -> WorldSnapshot {
            var fields: [String: Any] = ["nick": "Ivan_Petrov", "spawned": true, "sequence": 0,
                                         "x": 0, "y": 0, "z": 0, "messages": [], "nearby": []]
            fields["nameTagLOS"] = flag
            return try JSONDecoder().decode(WorldSnapshot.self, from: JSONSerialization.data(withJSONObject: fields))
        }
        let text = SCNText(string: "Ivan_Petrov", extrusionDepth: 0)
        let material = SCNMaterial()
        text.materials = [material]
        let plate = SCNNode(geometry: text)
        let background = SCNNode(geometry: SCNPlane(width: 4, height: 1))
        let shade = SCNMaterial()
        background.geometry?.materials = [shade]
        background.name = "nameBackground"
        plate.addChildNode(background)
        for flag in [nil, false, true, false, nil] as [Bool?] {
            try snapshot(flag).configureNameplate(plate)
            XCTAssertEqual(material.readsFromDepthBuffer, flag ?? true)
            XCTAssertFalse(material.writesToDepthBuffer)
            XCTAssertGreaterThan(plate.renderingOrder, 0)
            XCTAssertEqual(shade.readsFromDepthBuffer, flag ?? true)
            XCTAssertFalse(shade.writesToDepthBuffer)
            XCTAssertLessThan(background.renderingOrder, plate.renderingOrder)
        }
    }
}

final class VehicleMaterialTests: XCTestCase {
    func testRepaintPreservesMotionLabelAndOriginalTextureTint() throws {
        let bus = VehicleVisual(model: 431)
        let blue = VehiclePaint(2, 137)
        XCTAssertTrue(bus.update(prototype: nil, paint: blue) { SCNNode() })
        let label = SCNNode()
        bus.node.addChildNode(label)
        bus.node.simdPosition = SIMD3(7, 2, 9)
        let mesh = SCNBox(width: 2, height: 3, length: 9, chamferRadius: 0)
        let panel = SCNMaterial()
        panel.name = "paint.primary"
        #if canImport(UIKit)
        panel.diffuse.contents = UIImage()
        #else
        panel.diffuse.contents = NSImage(size: NSSize(width: 2, height: 2))
        #endif
        panel.multiply.contents = VehicleTint.gray
        panel.transparency = 0.8
        mesh.materials = [panel]
        let prototype = SCNNode(geometry: mesh)
        XCTAssertTrue(bus.update(prototype: prototype, paint: blue) { XCTFail(); return SCNNode() })
        let body = try XCTUnwrap(bus.body)
        let material = try XCTUnwrap(body.geometry?.firstMaterial)
        XCTAssertEqual(material.multiply.contents as? VehicleTint, VehiclePaint.paintColor(0x2A77A1))
        XCTAssertFalse(bus.update(prototype: prototype, paint: VehiclePaint(137, 2)) { XCTFail(); return SCNNode() })
        XCTAssertEqual(material.multiply.contents as? VehicleTint, VehiclePaint.paintColor(0x35963A))
        XCTAssertFalse(bus.update(prototype: prototype, paint: VehiclePaint(nil, nil)) { XCTFail(); return SCNNode() })
        XCTAssertTrue(bus.body === body)
        XCTAssertTrue(bus.body?.geometry?.firstMaterial === material)
        XCTAssertTrue(label.parent === bus.node)
        XCTAssertEqual(bus.node.simdPosition, SIMD3(7, 2, 9))
        XCTAssertEqual(material.multiply.contents as? VehicleTint, VehicleTint.gray)
        XCTAssertEqual(panel.multiply.contents as? VehicleTint, VehicleTint.gray)
        XCTAssertEqual(material.transparency, 0.8, accuracy: 0.000001)
    }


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
