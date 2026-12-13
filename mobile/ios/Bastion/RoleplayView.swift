import SwiftUI
import SceneKit
import UIKit
import WebKit
import ImageIO
import UniformTypeIdentifiers

@MainActor
final class RoleplaySession: ObservableObject {
    @Published var state: WorldSnapshot?
    @Published var message = ""
    @Published private(set) var busy = false
    private var api: RoleplayAPI?
    private var token: String?
    private var generation = UUID()

    func join(_ endpoint: RoleplayEndpoint, nick: String, password: String) async {
        guard !busy, token == nil else { return }
        let id = UUID()
        generation = id
        busy = true
        message = ""
        let api = RoleplayAPI(endpoint)
        self.api = api
        let installKey = "roleplay.installation." + endpoint.url.absoluteString
        let device = UserDefaults.standard.string(forKey: installKey) ?? UUID().uuidString
        UserDefaults.standard.set(device, forKey: installKey)
        do {
            let reply = try await api.join(JoinRequest(nick: nick, serverPassword: password, installation: device))
            guard id == generation else {
                _ = try? await api.post("leave", token: reply.token, body: EmptyRequest(), as: EmptyResponse.self)
                return
            }
            token = reply.token
            state = reply.state
        } catch { if id == generation { show(error) } }
        if id == generation { busy = false }
    }

    func poll() async {
        guard !busy, let api, let token else { return }
        let id = generation
        do {
            let result = try await api.post("state", token: token, body: EmptyRequest(), as: WorldSnapshot.self)
            if id == generation && !busy && result.sequence >= (state?.sequence ?? 0) { state = result }
        } catch {
            guard id == generation, !Task.isCancelled else { return }
            await handleFailure(error, operation: "state", id: id)
        }
    }

    func answer(_ dialog: GameDialog, accepted: Bool, row: Int, text: String) async {
        guard let state else { return }
        await act("dialog", DialogRequest(id: dialog.id, revision: dialog.revision, sequence: state.sequence + 1,
                                          row: row, accepted: accepted, text: text))
    }
    func chat(_ text: String) async {
        guard let state else { return }
        await act("chat", ChatRequest(text: text, sequence: state.sequence + 1))
    }
    private var lastKey = ContinuousClock.now
    func press(_ key: InteractionKey) async {
        guard !busy, let state, state.canKey == true,
              lastKey.duration(to: .now) >= .milliseconds(150) else { return }
        lastKey = .now
        await act("key", KeyRequest(key: key, sequence: state.sequence + 1))
    }

    @discardableResult
    func drive(_ action: String, dx: Double = 0, dy: Double = 0) async -> Bool {
        guard let state, let drive = state.vehicleControl, state.spawned, state.dialog == nil else { return false }
        switch action {
        case "enter": guard drive.canEnter else { return false }
        case "enter_passenger": guard drive.canEnterPassenger == true else { return false }
        case "exit": guard drive.vehicleID != nil else { return false }
        default: guard drive.canControl else { return false }
        }
        return await act("drive", DriveRequest(action: action, dx: dx, dy: dy, sequence: state.sequence + 1))
    }

    @discardableResult
    func move(dx: Double, dy: Double) async -> Bool {
        guard let state, state.walkingAvailable, state.spawned, state.dialog == nil else { return false }
        return await act("move", MoveRequest(dx: dx, dy: dy, sequence: state.sequence + 1))
    }

    @discardableResult
    private func act<Body: Encodable>(_ name: String, _ body: Body) async -> Bool {
        guard !busy, let api, let token else { return false }
        let id = UUID()
        generation = id // Invalidate an older poll that might still be in flight.
        busy = true
        message = ""
        do {
            let result = try await api.post(name, token: token, body: body, as: WorldSnapshot.self)
            guard generation == id else { return false }
            state = result
            busy = false
            return true
        } catch {
            guard generation == id else { return false }
            await handleFailure(error, operation: name, id: id)
            return false
        }
    }

    private func handleFailure(_ error: Error, operation: String, id: UUID) async {
        defer { if generation == id { busy = false } }
        guard let failure = error as? GameFailure, let api, let token,
              failure.addressChanged || (operation == "move" && failure.code == 403) else {
            show(error)
            return
        }

        // A state refresh may restore the session, but cannot confirm the rejected action.
        busy = true
        var delay = failure.addressChanged ? 1 : 0
        while true {
            do {
                if delay > 0 {
                    message = "Изменилась сеть. Проверяем подключение…"
                    try await Task.sleep(nanoseconds: UInt64(delay) * 1_000_000_000)
                }
                guard generation == id, !Task.isCancelled else { return }
                let fresh = try await api.post("state", token: token, body: EmptyRequest(), as: WorldSnapshot.self)
                guard generation == id, !Task.isCancelled else { return }
                if fresh.sequence >= (state?.sequence ?? 0) { state = fresh }
                message = operation == "state" || operation == "move" ? "" : "Действие отклонено. Повтори его при необходимости."
                return
            } catch {
                guard generation == id, !Task.isCancelled else { return }
                guard let next = error as? GameFailure, next.addressChanged, delay < 4 else {
                    show(error)
                    return
                }
                delay = max(1, delay * 2)
            }
        }
    }

    private func show(_ error: Error) {
        if let failure = error as? GameFailure {
            message = failure.text
            if failure.code == 401 { api = nil; token = nil; state = nil }
        } else if let failure = error as? URLError {
            switch failure.code {
            case .cancelled: return
            case .timedOut: message = "Игровой сервер не ответил вовремя. Попробуй ещё раз."
            case .serverCertificateUntrusted, .serverCertificateHasUnknownRoot, .serverCertificateHasBadDate,
                 .serverCertificateNotYetValid, .secureConnectionFailed:
                message = "Не удалось подтвердить защищённое соединение с игровым сервером."
            case .notConnectedToInternet, .networkConnectionLost:
                message = "Пропала связь с сетью. Проверь подключение."
            default: message = "Не удалось подключиться к игровому серверу."
            }
            #if DEBUG && targetEnvironment(simulator)
            message += " (URL \(failure.errorCode))"
            #endif
        } else {
            message = "Не удалось обработать ответ игрового сервера."
        }
    }
    func leave() {
        let previous = api, secret = token
        generation = UUID()
        api = nil; token = nil; state = nil; busy = false
        if let previous, let secret {
            Task { _ = try? await previous.post("leave", token: secret, body: EmptyRequest(), as: EmptyResponse.self) }
        }
    }
}

private func visibleText(_ text: String) -> String {
    text.replacingOccurrences(of: #"\{[0-9a-fA-F]{6}\}"#, with: "", options: .regularExpression)
}

struct RoleplayView: View {
    let server: GameServer
    let nick: String
    @State private var address: String
    @State private var serverPassword = ""
    @State private var chat = ""
    @State private var viewMode = 0
    @State private var followCamera = true
    @StateObject private var localMap: LocalMapSession
    @State private var selectingMap = false
    @State private var mapPickerError = ""
    @State private var mapZoom = 1.0
    @State private var steering = 0.0
    @State private var throttle = 0.0
    @State private var driveStop = false
    @State private var stopPending = false
    @State private var walkingIntent: WalkIntent?
    @AppStorage("ios.sharedDialogs") private var sharedDialogs = true
    @StateObject private var session = RoleplaySession()
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    private let key: String

    init(server: GameServer, nick: String, published: RoleplayEndpoint?) {
        self.server = server; self.nick = nick
        _localMap = StateObject(wrappedValue: LocalMapSession(server: server.id))
        let key = "roleplay.endpoint." + server.id
        self.key = key
        _address = State(initialValue: published?.url.absoluteString ?? UserDefaults.standard.string(forKey: key) ?? "")
    }

    private func checkpointIndicator(_ title: String, _ checkpoint: GameCheckpoint, world: WorldSnapshot) -> some View {
        HStack {
            Image(systemName: checkpoint.inside ? "checkmark.circle.fill" : "flag.checkered")
                .foregroundStyle(.orange)
            Text(title).font(.subheadline)
            Spacer()
            if let distance = checkpoint.distance(from: world) {
                Text(checkpoint.inside ? "В зоне" : String(format: "%.0f м", distance))
                    .font(.caption.monospacedDigit())
            }
        }.accessibilityIdentifier(title == "Контрольная точка" ? "onlineCheckpoint" : "onlineRaceCheckpoint")
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 15) {
                    if let world = session.state {
                        Text("\(world.nick) · \(server.name)").font(.headline)
                        if let dialog = world.dialog {
                            VStack(alignment: .leading, spacing: 8) {
                                if SharedDialogPayload.canPresent(dialog) {
                                    Toggle("Интерфейс Android / ПК", isOn: $sharedDialogs)
                                        .font(.caption)
                                }
                                if sharedDialogs && SharedDialogPayload.canPresent(dialog) {
                                    SharedDialogWebView(dialog: dialog, busy: session.busy) { accepted, row, text in
                                        Task { await session.answer(dialog, accepted: accepted, row: row, text: text) }
                                    }.frame(height: 440)
                                        .clipShape(RoundedRectangle(cornerRadius: 12))
                                } else {
                                    ServerDialogForm(dialog: dialog, busy: session.busy) { accepted, row, text in
                                        Task { await session.answer(dialog, accepted: accepted, row: row, text: text) }
                                    }
                                }
                            }.id(dialog.revision)
                        } else if !world.spawned {
                            HStack { ProgressView(); Text("Сервер готовит персонажа…") }
                        }
                        if world.spawned {
                            RoleplayHUD(world: world)
                            if world.dialog == nil {
                                LazyVGrid(columns: [GridItem(.adaptive(minimum: 92), spacing: 8)], spacing: 8) {
                                    ForEach(RoleplayShortcut.allCases, id: \.rawValue) { shortcut in
                                        Button {
                                            Task { await session.chat(shortcut.rawValue) }
                                        } label: {
                                            VStack(spacing: 5) {
                                                Image(systemName: shortcut.icon).font(.title3)
                                                Text(shortcut.title).font(.caption2.weight(.semibold))
                                            }.frame(maxWidth: .infinity, minHeight: 44)
                                        }
                                        .buttonStyle(.bordered)
                                        .accessibilityIdentifier("rpShortcut_" + String(shortcut.rawValue.dropFirst()))
                                    }
                                }.disabled(session.busy)
                            }
                            Picker("Вид", selection: $viewMode) {
                                Text("3D").tag(0)
                                Text("Радар").tag(1)
                                Text("Карта").tag(2)
                            }.pickerStyle(.segmented)
                            if viewMode == 0 {
                                Toggle("Камера за персонажем", isOn: $followCamera)
                                OnlineWorldViewport(world: world, followCamera: followCamera,
                                                    region: MapRegionKey(world) == localMap.regionKey ? localMap.region : nil)
                                    .id(followCamera)
                                    .frame(height: 280)
                                    .clipShape(RoundedRectangle(cornerRadius: 12))
                                if let region = localMap.region, MapRegionKey(world) == localMap.regionKey {
                                    Text("Объекты рядом: \(region.drawn) из \(region.nearby). Без текстуры: \(region.missingTextures) материалов.")
                                        .font(.caption2).foregroundStyle(.secondary)
                                }
                            } else if viewMode == 1 {
                                Radar(world: world, span: 400).frame(height: 230)
                                Text("Север сверху · 400 м по короткой стороне")
                                    .font(.caption2).foregroundStyle(.secondary)
                            } else {
                                Radar(world: world, span: BastionMapProjection.extent / mapZoom,
                                      overview: true).aspectRatio(1, contentMode: .fit)
                                HStack {
                                    Text("Масштаб").font(.caption)
                                    Slider(value: $mapZoom, in: 1...8, step: 0.5)
                                    Text("\(mapZoom, specifier: "%.1f")×").font(.caption.monospacedDigit())
                                }
                            }
                            if viewMode != 0 && !world.usesOutdoorMap {
                                Text("Внутренний или отдельный мир · используется координатная сетка")
                                    .font(.caption2).foregroundStyle(.secondary)
                            }
                            if !world.nearestVehicles.isEmpty {
                                DisclosureGroup("Транспорт рядом") {
                                    ForEach(Array(world.nearestVehicles.prefix(5)), id: \.id) { car in
                                        HStack {
                                            Image(systemName: "car.fill").foregroundStyle(.orange)
                                            VStack(alignment: .leading) {
                                                Text("ID \(car.id) · модель \(car.model)").font(.caption.bold())
                                                if let occupied = car.occupied {
                                                    Text(occupied ? "Занят" : "Свободен").font(.caption2)
                                                }
                                            }
                                            Spacer()
                                            if let distance = car.distance(from: world) {
                                                Text("\(distance, specifier: "%.1f") м").font(.caption.monospacedDigit())
                                            }
                                        }.padding(.vertical, 3)
                                    }
                                    Text("Просмотр транспорта — посадка и управление пока недоступны.")
                                        .font(.caption2).foregroundStyle(.secondary)
                                }.font(.subheadline)
                            }
                            if let gps = world.gps, let distance = gps.distance(from: world) {
                                HStack {
                                    Image(systemName: "location.fill").foregroundStyle(.green)
                                        .rotationEffect(.degrees(gps.bearing(from: world) ?? 0))
                                    Text("GPS · \(distance, specifier: "%.0f") м")
                                        .font(.subheadline.monospacedDigit())
                                    Spacer()
                                    if let bearing = gps.bearing(from: world) {
                                        Text("\(bearing, specifier: "%.0f")°").font(.caption.monospacedDigit())
                                    }
                                }.accessibilityIdentifier("onlineGPS")
                            }
                            if let checkpoint = world.checkpoint {
                                checkpointIndicator("Контрольная точка", checkpoint, world: world)
                            }
                            if let checkpoint = world.raceCheckpoint {
                                checkpointIndicator("Гоночная точка", checkpoint, world: world)
                            }
                            Text("Координаты  \(Int(world.x))   \(Int(world.y))   \(Int(world.z))")
                                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            #if DEBUG && targetEnvironment(simulator)
                            if let changes = world.networkChanges {
                                Text("Смен IP за сеанс — \(changes) · Действий — \(world.sequence)")
                                    .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                            }
                            #endif
                            if world.walkingAvailable && world.dialog == nil {
                                VStack(spacing: 8) {
                                    Text("Ходьба").font(.caption.bold())
                                    TestWalkStick { intent in
                                        if intent == nil && walkingIntent != nil && world.canMove == true {
                                            stopPending = true
                                        }
                                        walkingIntent = intent
                                    }
                                    Text("Удерживай направление для шагов").font(.caption2)
                                }.frame(maxWidth: .infinity)
                            }
                            if let drive = world.vehicleControl, drive.canEnter || drive.canEnterPassenger == true || drive.vehicleID != nil {
                                VStack(spacing: 8) {
                                    Text("Транспорт").font(.caption.bold())
                                    if drive.vehicleID != nil {
                                        if (drive.seat ?? 0) > 0 {
                                            Text("Пассажир · место \(drive.seat ?? 1)")
                                        } else if world.drive != nil {
                                            HStack {
                                                DriveButton("◀", label: "Руль влево") { steering = $0 ? -1 : 0 }
                                                DriveButton("▶", label: "Руль вправо") { steering = $0 ? 1 : 0 }
                                                DriveButton("Тормоз / R", label: "Тормоз и задний ход") { throttle = $0 ? -1 : 0 }
                                                DriveButton("Газ", label: "Газ") { throttle = $0 ? 1 : 0 }
                                            }
                                            .onChange(of: steering) { _ in driveStop = steering == 0 && throttle == 0 }
                                            .onChange(of: throttle) { _ in driveStop = steering == 0 && throttle == 0 }
                                        } else {
                                            TestWalkStick { walkingIntent = $0 }
                                        }
                                        Button("Выйти из машины") {
                                            walkingIntent = nil
                                            Task { await session.drive("exit") }
                                        }.disabled(session.busy)
                                    } else {
                                        Button("Сесть в машину") {
                                            walkingIntent = nil
                                            Task { await session.drive("enter") }
                                        }.disabled(session.busy || !drive.canEnter)
                                        if drive.canEnterPassenger == true {
                                            Button("Сесть пассажиром") { Task { await session.drive("enter_passenger") } }
                                                .disabled(session.busy)
                                        }
                                    }
                                }.frame(maxWidth: .infinity)
                            }
                            if world.canKey == true {
                                HStack {
                                    ForEach(InteractionKey.allCases, id: \.self) { key in
                                        Button(key.rawValue) { Task { await session.press(key) } }
                                    }
                                }.buttonStyle(.bordered).disabled(session.busy)
                            }
                            Text("Игровой чат").font(.headline)
                            ForEach(Array(world.messages.suffix(12).enumerated()), id: \.offset) { _, line in
                                Text(visibleText(line)).font(.callout).frame(maxWidth: .infinity, alignment: .leading)
                            }
                            HStack {
                                TextField("Сообщение или /команда", text: $chat).textFieldStyle(.roundedBorder)
                                Button("Отправить") {
                                    let text = chat
                                    chat = ""
                                    Task { await session.chat(text) }
                                }.disabled(session.busy || chat.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            }
                        }
                    } else {
                        Text("Вход в \(server.name)").font(.title2.bold())
                        Text(nick).font(.headline)
                        TextField("HTTPS-адрес игрового модуля", text: $address)
                            .accessibilityIdentifier("onlineAddress")
                            .textContentType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                            .keyboardType(.URL).textFieldStyle(.roundedBorder)
                        if address.isEmpty {
                            Text("Адрес задаёт владелец сервера. Он появится здесь, когда будет опубликован в списке Bastion.")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                        SecureField("Пароль закрытого сервера (если задан)", text: $serverPassword)
                            .textFieldStyle(.roundedBorder)
                        Button {
                            guard let endpoint = RoleplayEndpoint(address) else { return }
                            UserDefaults.standard.set(endpoint.url.absoluteString, forKey: key)
                            let pwd = serverPassword
                            serverPassword = ""
                            Task { await session.join(endpoint, nick: nick, password: pwd) }
                        } label: {
                            Label(session.busy ? "Подключение…" : "Подключиться", systemImage: "network")
                        }.buttonStyle(.borderedProminent).disabled(session.busy || RoleplayEndpoint(address) == nil)
                    }
                    if session.state?.dialog == nil {
                        Button {
                            mapPickerError = ""
                            selectingMap = true
                        } label: { Label("Подключить папку карты", systemImage: "folder") }
                        .disabled(localMap.opening)
                        .accessibilityIdentifier("selectGameMap")
                        Text(mapPickerError.isEmpty ? (localMap.message.isEmpty
                             ? "В «Файлах» распакуй архив игры и выбери его папку." : localMap.message) : mapPickerError)
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    if !session.message.isEmpty { Text(session.message).font(.callout).foregroundStyle(.orange) }
                }.frame(maxWidth: 640, alignment: .leading).padding().frame(maxWidth: .infinity)
            }.scrollDismissesKeyboard(.interactively)
            .navigationTitle("Bastion RP").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Выйти") { dismiss() } } }
            .task {
                var lastPoll = Date.distantPast
                while !Task.isCancelled {
                    if phase == .active, session.state?.drive?.canControl == true,
                       steering != 0 || throttle != 0 || driveStop {
                        if !session.busy {
                            driveStop = false
                            if !(await session.drive("step", dx: steering, dy: throttle)) {
                                steering = 0
                                throttle = 0
                            }
                        }
                        do { try await Task.sleep(nanoseconds: 80_000_000) } catch { return }
                    } else if stopPending && !session.busy {
                        stopPending = false
                        _ = await session.move(dx: 0, dy: 0)
                    } else if phase == .active, let intent = walkingIntent,
                       (session.state?.walkingAvailable == true || session.state?.vehicleControl?.canControl == true),
                       session.state?.dialog == nil {
                        if !session.busy {
                            let ok: Bool
                            if session.state?.vehicleControl?.canControl == true {
                                ok = await session.drive("step", dx: intent.dx, dy: intent.dy)
                            } else {
                                ok = await session.move(dx: intent.dx, dy: intent.dy)
                            }
                            if !ok { walkingIntent = nil }
                        }
                        do { try await Task.sleep(nanoseconds: session.state?.canMove == true && session.state?.vehicleControl?.canControl != true ? 90_000_000 : 300_000_000) } catch { return }
                    } else {
                        walkingIntent = nil
                        if Date().timeIntervalSince(lastPoll) >= 1 {
                            lastPoll = Date()
                            await session.poll()
                        }
                        // Wake more quickly when the test stick is being used.
                        do { try await Task.sleep(nanoseconds: 40_000_000) } catch { return }
                    }
                }
            }
            .fileImporter(isPresented: $selectingMap, allowedContentTypes: [.folder]) { result in
                switch result {
                case .success(let url): Task { await localMap.open(url) }
                case .failure(let error):
                    if (error as NSError).code != NSUserCancelledError { mapPickerError = error.localizedDescription }
                }
            }
            .task { await localMap.restore() }
            .task(id: MapRequest(version: localMap.version, region: viewMode == 0 ? MapRegionKey(session.state) : nil)) {
                await localMap.show(viewMode == 0 ? MapRegionKey(session.state) : nil)
            }
            .onChange(of: session.state?.vehicleControl?.vehicleID) { _ in
                steering = 0; throttle = 0; driveStop = false; walkingIntent = nil
            }
            .onChange(of: phase) { if $0 != .active { walkingIntent = nil; steering = 0; throttle = 0 }; if $0 == .background { session.leave() } }
            .onDisappear { walkingIntent = nil; session.leave() }
        }
    }

}

private struct DriveButton: View {
    let title: String
    let label: String
    let changed: (Bool) -> Void
    @GestureState private var pressed = false

    init(_ title: String, label: String, changed: @escaping (Bool) -> Void) {
        self.title = title
        self.label = label
        self.changed = changed
    }

    var body: some View {
        Text(title).padding(10).background(pressed ? Color.orange : Color.gray.opacity(0.3))
            .cornerRadius(8).accessibilityLabel(label)
            .gesture(DragGesture(minimumDistance: 0).updating($pressed) { _, state, _ in state = true })
            .onChange(of: pressed) { changed($0) }
            .onDisappear { if pressed { changed(false) } }
    }
}

private struct TestWalkStick: View {
    let changed: (WalkIntent?) -> Void
    @GestureState private var touch: CGSize = .zero
    var body: some View {
        ZStack {
            Circle().fill(.black.opacity(0.32)).overlay(Circle().strokeBorder(.orange, lineWidth: 2))
            Circle().fill(.orange).frame(width: 36,height: 36)
                .offset(x: touch.width * 30,y: touch.height * 30)
        }.frame(width: 112,height: 112)
            .contentShape(Circle())
            .gesture(DragGesture(minimumDistance: 0)
                .updating($touch) { value, state, _ in
                    let x = (value.location.x-56)/56
                    let y = (value.location.y-56)/56
                    let scale = max(1,hypot(x,y))
                    state = CGSize(width:x/scale,height:y/scale)
                })
            .onChange(of: touch) { value in
                changed(WalkIntent(x:Double(value.width),down:Double(value.height)))
            }
            .onDisappear { changed(nil) }
            .accessibilityLabel("Джойстик движения")
    }
}

// Bundle-only WebKit adapter for the existing Bastion Android/PC dialog renderer.
private struct SharedDialogWebView: UIViewRepresentable {
    let dialog: GameDialog
    let busy: Bool
    let send: (Bool, Int, String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let controller = config.userContentController
        controller.add(context.coordinator, name: "bastionResponse")
        controller.addUserScript(WKUserScript(source: """
            window.BastionNative = Object.freeze({
                platform: 'ios',
                respond: function(button, row, text) {
                    window.webkit.messageHandlers.bastionResponse.postMessage({
                        button: Number(button), row: Number(row), text: String(text || '')
                    });
                }
            });
            """, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        let web = WKWebView(frame: .zero, configuration: config)
        web.navigationDelegate = context.coordinator
        web.isOpaque = false
        web.backgroundColor = .clear
        web.scrollView.isScrollEnabled = false
        if let page = Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "ui") {
            context.coordinator.page = page
            // Block remote subresources as well as navigation. Fail closed if
            // the content rule cannot be compiled; the native toggle remains.
            let rules = #"[{"trigger":{"url-filter":"^https?://"},"action":{"type":"block"}},{"trigger":{"url-filter":"^wss?://"},"action":{"type":"block"}}]"#
            WKContentRuleListStore.default().compileContentRuleList(
                forIdentifier: "BastionLocalDialogs", encodedContentRuleList: rules
            ) { [weak web, weak coordinator = context.coordinator] list, _ in
                guard let web, let coordinator, let list, coordinator.page == page else { return }
                web.configuration.userContentController.add(list)
                web.loadFileURL(page, allowingReadAccessTo: page.deletingLastPathComponent().deletingLastPathComponent())
            }
        }
        return web
    }

    func updateUIView(_ web: WKWebView, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        if busy { coordinator.sawBusy = true }
        if !busy && coordinator.sawBusy {
            coordinator.sawBusy = false
            coordinator.presented = nil
            coordinator.responded = false
        }
        coordinator.render(web)
    }

    static func dismantleUIView(_ web: WKWebView, coordinator: Coordinator) {
        coordinator.page = nil
        web.stopLoading()
        web.navigationDelegate = nil
        web.configuration.userContentController.removeScriptMessageHandler(forName: "bastionResponse")
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        var parent: SharedDialogWebView
        var page: URL?
        var ready = false
        var presented: Int?
        var responded = false
        var sawBusy = false

        init(_ parent: SharedDialogWebView) { self.parent = parent }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            decisionHandler(action.targetFrame?.isMainFrame == true &&
                action.request.url?.standardizedFileURL == page?.standardizedFileURL &&
                page != nil ? .allow : .cancel)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            guard webView.url?.standardizedFileURL == page?.standardizedFileURL, page != nil else { return }
            ready = true
            render(webView)
        }

        func render(_ web: WKWebView) {
            guard ready, !parent.busy, !responded, presented != parent.dialog.revision,
                  let bytes = try? JSONEncoder().encode(SharedDialogPayload(parent.dialog)),
                  let payload = String(data: bytes, encoding: .utf8) else { return }
            presented = parent.dialog.revision
            web.evaluateJavaScript("window.BastionUI.open(" + payload + ")")
        }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.name == "bastionResponse", message.frameInfo.isMainFrame,
                  message.frameInfo.request.url?.standardizedFileURL == page?.standardizedFileURL,
                  page != nil, ready, !responded, !parent.busy,
                  presented == parent.dialog.revision,
                  let data = message.body as? [String: Any],
                  let button = data["button"] as? Int, let row = data["row"] as? Int,
                  let text = data["text"] as? String,
                  SharedDialogPayload.validResponse(button: button, row: row, text: text, dialog: parent.dialog)
            else { return }
            responded = true
            parent.send(button == 1, row, text)
        }
    }
}

private struct ServerDialogForm: View {
    let dialog: GameDialog
    let busy: Bool
    let send: (Bool, Int, String) -> Void
    @State private var text = ""
    @State private var row = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(visibleText(dialog.title)).font(.title3.bold())
            if dialog.isInventory {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 125), spacing: 8)], spacing: 8) {
                    ForEach(Array(dialog.rows.enumerated()), id: \.offset) { index, _ in
                        let cells = dialog.cells(at: index).map(visibleText)
                        Button { row = index } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                HStack {
                                    SharedInventoryArtwork(name: cells.first ?? "")
                                    Spacer()
                                    Text(cells.count > 1 ? cells[1] : "").font(.caption.monospacedDigit())
                                }
                                Text(cells.first ?? "").font(.caption.bold())
                                if cells.count > 2 {
                                    Text(cells[2]).font(.caption2).foregroundStyle(.secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }.frame(maxWidth: .infinity, minHeight: 85, alignment: .topLeading)
                                .padding(10)
                                .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
                                .overlay(RoundedRectangle(cornerRadius: 10)
                                    .strokeBorder(row == index ? Color.orange : Color.clear, lineWidth: 2))
                        }.buttonStyle(.plain).disabled(busy)
                            .accessibilityIdentifier("inventoryRow_\(index)")
                            .accessibilityAddTraits(row == index ? .isSelected : [])
                    }
                }
            } else if dialog.isList {
                if dialog.isTable && !dialog.columns.isEmpty {
                    HStack(alignment: .top, spacing: 8) {
                        Color.clear.frame(width: 20, height: 1)
                        ForEach(Array(dialog.columns.prefix(8).enumerated()), id: \.offset) { _, cell in
                            Text(visibleText(cell)).font(.caption2.bold())
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                ForEach(Array(dialog.rows.enumerated()), id: \.offset) { index, line in
                    Button {
                        row = index
                    } label: {
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: row == index ? "checkmark.circle.fill" : "circle")
                                .frame(width: 20)
                                .foregroundStyle(row == index ? Color.orange : Color.secondary)
                            if dialog.isTable {
                                ForEach(Array(dialog.cells(at: index).prefix(8).enumerated()), id: \.offset) { _, cell in
                                    Text(visibleText(cell)).font(.caption)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                            } else {
                                Text(visibleText(line)).frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }.padding(.vertical, 8).padding(.horizontal, 4)
                            .background(row == index ? Color.orange.opacity(0.13) : Color.clear,
                                        in: RoundedRectangle(cornerRadius: 8))
                    }.buttonStyle(.plain).disabled(busy)
                }
            } else {
                Text(visibleText(dialog.body))
                if dialog.style == 3 {
                    SecureField("Пароль персонажа", text: $text).textContentType(.password).textFieldStyle(.roundedBorder)
                } else if dialog.style == 1 {
                    TextField("Ответ", text: $text).textInputAutocapitalization(.never).autocorrectionDisabled().textFieldStyle(.roundedBorder)
                }
            }
            HStack {
                Button(visibleText(dialog.first.isEmpty ? "Готово" : dialog.first)) { respond(true) }.buttonStyle(.borderedProminent)
                    .disabled(dialog.isList && !dialog.rows.indices.contains(row))
                if !dialog.second.isEmpty { Button(visibleText(dialog.second)) { respond(false) }.buttonStyle(.bordered) }
            }.disabled(busy)
        }.padding(14).background(.white.opacity(0.075), in: RoundedRectangle(cornerRadius: 12))
    }
    private func respond(_ accepted: Bool) {
        let value = dialog.isList && dialog.rows.indices.contains(row) ? visibleText(dialog.rows[row]).components(separatedBy: "\t").first ?? "" : text
        text = ""
        send(accepted, dialog.isList ? row : -1, value)
    }
}

private struct SharedInventoryArtwork: View {
    let name: String
    private static let cache = NSCache<NSString, UIImage>()

    private var artwork: UIImage? {
        guard let asset = InventoryIcon.asset(for: name) else { return nil }
        if let image = Self.cache.object(forKey: asset as NSString) { return image }
        guard let url = Bundle.main.url(forResource: asset, withExtension: "png", subdirectory: "ui/items"),
              let image = UIImage(contentsOfFile: url.path) else { return nil }
        Self.cache.countLimit = 24
        Self.cache.totalCostLimit = 24 * 1024 * 1024
        Self.cache.setObject(image, forKey: asset as NSString,
                             cost: Int(image.size.width * image.size.height * image.scale * image.scale * 4))
        return image
    }

    var body: some View {
        Group {
            if let artwork {
                Image(uiImage: artwork).resizable().scaledToFit()
            } else {
                Image(systemName: InventoryIcon.symbol(for: name))
                    .font(.title2).foregroundStyle(.orange)
            }
        }.frame(width: 48, height: 48).accessibilityHidden(true)
    }
}

private struct RoleplayHUD: View {
    let world: WorldSnapshot
    var body: some View {
        VStack(spacing: 0) {
            meter("Здоровье", icon: "hp", fallback: "❤️", amount: world.health,
                  tint: Color(red: 229/255, green: 72/255, blue: 77/255))
            if let armour = world.armour, armour.isFinite, armour > 0 {
                meter("Броня", icon: "armor", fallback: "🛡️", amount: armour,
                      tint: Color(red: 110/255, green: 168/255, blue: 1))
            }
        }.padding(12)
            .background(Color(red: 0.11, green: 0.12, blue: 0.15), in: RoundedRectangle(cornerRadius: 12))
    }

    private func meter(_ title: String, icon: String, fallback: String, amount: Double?, tint: Color) -> some View {
        let value = amount.flatMap { $0.isFinite ? $0 : nil }
        let number = value.map { String(format: "%.0f", $0) } ?? "—"
        return HStack(spacing: 8) {
            Group {
                if let path = Bundle.main.path(forResource: icon, ofType: "png", inDirectory: "ui/hud"),
                   let image = UIImage(contentsOfFile: path) {
                    Image(uiImage: image).resizable().scaledToFit()
                } else {
                    Text(fallback).font(.system(size: 13))
                }
            }.frame(width: 18, height: 18)
            GeometryReader { bounds in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.08))
                    Capsule().fill(tint).frame(width: bounds.size.width * CGFloat(min(100, max(0, value ?? 0)) / 100))
                }
            }.frame(height: 6)
            Text(verbatim: number).font(.system(size: 12).monospacedDigit())
                .frame(minWidth: 30, alignment: .trailing)
        }.frame(height: 22)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(title))
            .accessibilityValue(Text(verbatim: number))
    }
}

private struct Radar: View {
    let world: WorldSnapshot
    let span: Double
    var overview = false

    // Shared project map, downsampled once rather than decoding on every snapshot.
    fileprivate static let artwork: UIImage? = {
        guard let url = Bundle.main.url(forResource: "preview", withExtension: "png"),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0,
                  [kCGImageSourceCreateThumbnailFromImageAlways: true,
                   kCGImageSourceThumbnailMaxPixelSize: 2048,
                   kCGImageSourceShouldCacheImmediately: true] as CFDictionary),
              thumbnail.width == thumbnail.height else { return nil }
        return UIImage(cgImage: thumbnail)
    }()

    var body: some View {
        Canvas { ctx, size in
            let screenCenter = CGPoint(x: size.width/2, y: size.height/2)
            let scale = min(size.width, size.height) / CGFloat(span)
            guard scale.isFinite, scale > 0 else { return }
            let showMap = world.usesOutdoorMap && Self.artwork != nil
            let global = overview && span >= BastionMapProjection.extent && showMap
            let focusX = global ? 0 : world.x
            let focusY = global ? 0 : world.y
            func project(_ x: Double, _ y: Double) -> CGPoint {
                CGPoint(x:screenCenter.x+CGFloat(x-focusX)*scale,
                        y:screenCenter.y-CGFloat(y-focusY)*scale)
            }
            let center = project(world.x,world.y)
            let step = scale * 20
            if showMap, let artwork = Self.artwork {
                let origin = project(BastionMapProjection.minimum,BastionMapProjection.maximum)
                let side = CGFloat(BastionMapProjection.extent)*scale
                ctx.draw(Image(uiImage: artwork), in: CGRect(x:origin.x,y:origin.y,width:side,height:side))
            }
            let gridStep = min(size.width,size.height)/8
            for i in -4...4 {
                let d = CGFloat(i)*gridStep
                var grid = Path()
                grid.move(to: CGPoint(x: center.x+d,y: 0)); grid.addLine(to: CGPoint(x: center.x+d,y: size.height))
                grid.move(to: CGPoint(x: 0,y: center.y+d)); grid.addLine(to: CGPoint(x: size.width,y: center.y+d))
                if !showMap { ctx.stroke(grid, with: .color(.white.opacity(0.12))) }
            }
            for vehicle in world.nearestVehicles {
                guard let point = LocalWorldPoint(vehicle: vehicle, relativeTo: world) else { continue }
                let px = center.x + CGFloat(point.x)*step/20
                let py = center.y + CGFloat(point.z)*step/20
                ctx.fill(Path(roundedRect: CGRect(x:px-4,y:py-3,width:8,height:6),cornerRadius:1),with:.color(.yellow))
            }
            for other in world.nearby {
                guard LocalWorldPoint(player: other, relativeTo: world) != nil else { continue }
                let px = center.x + CGFloat(other.x - world.x)*step/20
                let py = center.y - CGFloat(other.y - world.y)*step/20
                ctx.fill(Path(ellipseIn: CGRect(x:px-3,y:py-3,width:6,height:6)),with:.color(.cyan))
                ctx.draw(Text(other.name).font(.caption2).foregroundColor(.white), at:CGPoint(x:px,y:py-10))
            }
            if let gps = world.gps, let offset = gps.offset(from: world) {
                let dx = CGFloat(offset.east)*step/20, dy = -CGFloat(offset.north)*step/20
                // Keep distant markers on the edge rather than drawing outside the radar.
                let target = CGPoint(x:min(max(10,center.x+dx),max(10,size.width-10)),
                                     y:min(max(10,center.y+dy),max(10,size.height-10)))
                var path = Path()
                path.move(to: center); path.addLine(to: target)
                ctx.stroke(path, with: .color(.green.opacity(0.7)), style: StrokeStyle(lineWidth: 1.5, dash: [4,4]))
                ctx.fill(Path(ellipseIn: CGRect(x:target.x-5,y:target.y-5,width:10,height:10)),with:.color(.green))
            }
            for checkpoint in [world.checkpoint, world.raceCheckpoint].compactMap({ $0 }) {
                guard let delta = checkpoint.waypoint.offset(from: world),
                      checkpoint.distance(from: world) != nil else { continue }
                let dx = CGFloat(delta.east)*step/20, dy = -CGFloat(delta.north)*step/20
                let target = CGPoint(x:min(max(10,center.x+dx),max(10,size.width-10)),
                                     y:min(max(10,center.y+dy),max(10,size.height-10)))
                let radius = min(18,max(4,CGFloat(checkpoint.radius)*step/20))
                ctx.stroke(Path(ellipseIn: CGRect(x:target.x-radius,y:target.y-radius,width:radius*2,height:radius*2)),
                           with:.color(.red),lineWidth:2)
            }
            ctx.fill(Path(ellipseIn: CGRect(x:center.x-5,y:center.y-5,width:10,height:10)),with:.color(.orange))
            ctx.draw(Text("С").font(.caption.bold()).foregroundColor(.white),at:CGPoint(x:center.x,y:12))
        }
        .background(Color(red:0.10,green:0.15,blue:0.16),in: RoundedRectangle(cornerRadius:12))
        .clipShape(RoundedRectangle(cornerRadius:12))
        .accessibilityLabel("Рядом игроков: \(world.nearby.count), транспорт: \(world.vehicles?.count ?? 0)")
    }
}


private struct MapRequest: Hashable {
    let version: Int
    let region: MapRegionKey?
}
private struct OnlineWorldViewport: UIViewRepresentable {
    let world: WorldSnapshot
    let followCamera: Bool
    let region: BastionMapRegion?

    func makeCoordinator() -> SceneModel { SceneModel(followCamera: followCamera) }

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView()
        view.scene = context.coordinator.scene
        view.pointOfView = context.coordinator.camera
        view.backgroundColor = UIColor(red: 0.08, green: 0.10, blue: 0.13, alpha: 1)
        view.antialiasingMode = .multisampling2X
        view.preferredFramesPerSecond = 30
        view.allowsCameraControl = !followCamera
        view.defaultCameraController.interactionMode = .orbitTurntable
        view.defaultCameraController.target = SCNVector3(0, 0, 0)
        view.accessibilityLabel = "Игроки, транспорт и цели на трёхмерной схеме"
        view.accessibilityIdentifier = "onlineWorld3D"
        return view
    }

    func updateUIView(_ uiView: SCNView, context: Context) {
        context.coordinator.update(world, region: region)
    }

    final class SceneModel {
        private let map = SCNNode()
        private var placedModels: SCNNode?
        let scene = SCNScene()
        let camera = SCNNode()
        private let grid = SCNNode()
        private let own = SCNNode()
        private let gpsMarker = SCNNode(geometry: SCNCone(topRadius: 0.42, bottomRadius: 0, height: 1.2))
        private let checkpointRing = SCNNode(geometry: SCNTorus(ringRadius: 1, pipeRadius: 0.09))
        private let raceRing = SCNNode(geometry: SCNTorus(ringRadius: 1, pipeRadius: 0.14))
        private var others: [String: SCNNode] = [:]
        private var cars: [Int: SCNNode] = [:]
        private var previousDriver: Int?
        private var previousPosition: (Double, Double, Double)?

        private let followCamera: Bool

        init(followCamera: Bool) {
            self.followCamera = followCamera
            scene.background.contents = UIColor(red: 0.08, green: 0.10, blue: 0.13, alpha: 1)
            camera.camera = SCNCamera()
            camera.camera?.usesOrthographicProjection = !followCamera
            camera.camera?.fieldOfView = 65
            camera.camera?.orthographicScale = 15
            camera.camera?.zFar = 250
            camera.position = SCNVector3(0, 18, 24)
            camera.look(at: SCNVector3(0, 0, 0))
            scene.rootNode.addChildNode(camera)
            let ambient = SCNNode()
            ambient.light = SCNLight()
            ambient.light?.type = .ambient
            ambient.light?.intensity = 650
            scene.rootNode.addChildNode(ambient)
            let light = SCNNode()
            light.light = SCNLight()
            light.light?.type = .directional
            light.light?.intensity = 850
            light.eulerAngles = SCNVector3(-0.9, -0.5, 0)
            scene.rootNode.addChildNode(light)

            if let artwork = Radar.artwork {
                let size = CGFloat(BastionMapProjection.extent)
                let plane = SCNPlane(width: size, height: size)
                plane.firstMaterial?.diffuse.contents = artwork
                plane.firstMaterial?.lightingModel = .constant
                map.geometry = plane
                map.eulerAngles.x = -.pi / 2
                map.isHidden = true
                scene.rootNode.addChildNode(map)
            }
            scene.rootNode.addChildNode(grid)
            let lineColor = UIColor(red: 0.20, green: 0.25, blue: 0.30, alpha: 1)
            for i in -17...17 {
                let p = Float(i) * 5
                addBox(width: 170, height: 0.015, length: 0.035,
                       at: SCNVector3(0, -0.06, p), color: lineColor, to: grid)
                addBox(width: 0.035, height: 0.015, length: 170,
                       at: SCNVector3(p, -0.06, 0), color: lineColor, to: grid)
            }
            own.addChildNode(avatar(color: UIColor(red: 0.79, green: 0.64, blue: 0.29, alpha: 1)))
            scene.rootNode.addChildNode(own)
            for (marker, color) in [(gpsMarker, UIColor.systemYellow), (checkpointRing, .systemOrange), (raceRing, .systemTeal)] {
                marker.geometry?.firstMaterial?.diffuse.contents = color
                marker.geometry?.firstMaterial?.lightingModel = .constant
                marker.isHidden = true
                scene.rootNode.addChildNode(marker)
            }
        }

        func update(_ world: WorldSnapshot, region: BastionMapRegion?) {
            let gps = world.gps.flatMap { LocalWorldPoint(waypoint: $0, relativeTo: world) }
            gpsMarker.isHidden = gps == nil
            if let gps { gpsMarker.position = SCNVector3(gps.x, gps.y + 0.6, gps.z) }
            updateRing(checkpointRing, world.checkpoint, world: world)
            updateRing(raceRing, world.raceCheckpoint, world: world)
            guard world.x.isFinite, world.y.isFinite, world.z.isFinite else { return }
            let selected = world.usesOutdoorMap && (region?.drawn ?? 0) > 0 ? region?.node : nil
            if placedModels !== selected {
                placedModels?.removeFromParentNode()
                placedModels = selected
                if let selected { scene.rootNode.addChildNode(selected) }
            }
            let teleported = previousDriver != world.vehicleControl?.vehicleID || (previousPosition.map {
                hypot(hypot(world.x - $0.0, world.y - $0.1), world.z - $0.2) > 10
            } ?? true)
            previousDriver = world.vehicleControl?.vehicleID
            previousPosition = (world.x, world.y, world.z)
            SCNTransaction.begin()
            SCNTransaction.animationDuration = teleported ? 0 : 0.10
            placedModels?.position = SCNVector3(Float(-world.x), Float(-world.z), Float(world.y))
            map.isHidden = placedModels != nil || !world.usesOutdoorMap || map.geometry == nil
            grid.isHidden = placedModels != nil || !map.isHidden
            if !map.isHidden { map.position = SCNVector3(Float(-world.x), -0.97, Float(world.y)) }
            // Anchor the local avatar at the origin while the grid and peers follow actual coordinates.
            grid.position = SCNVector3(Float(-world.x.truncatingRemainder(dividingBy: 5)),
                                       -0.9, Float(world.y.truncatingRemainder(dividingBy: 5)))
            if let heading = PlayerOrientation.radians(world.heading) { own.eulerAngles.y = heading }
            SCNTransaction.commit()
            if followCamera {
                let yaw = own.eulerAngles.y
                let driving = world.vehicleControl?.vehicleID != nil
                let distance: Float = driving ? 10 : 4.5
                camera.position = SCNVector3(distance * sin(yaw), driving ? 4 : 1.8, distance * cos(yaw))
                camera.look(at: SCNVector3(0, 0.5, 0))
            }
            own.isHidden = world.vehicleControl?.vehicleID != nil
            let streamedIDs = Set(world.nearestVehicles.map(\.id))
            var seen = Set<String>()
            for player in world.nearby {
                guard let point = LocalWorldPoint(player: player, relativeTo: world),
                      seen.insert(player.name).inserted else { continue }
                let target = SCNVector3(point.x, point.y, point.z)
                let existing = others[player.name]
                let node = existing ?? SCNNode()
                if existing == nil {
                    let body = avatar(color: UIColor(red: 0.22, green: 0.72, blue: 0.82, alpha: 1))
                    body.name = "body"
                    node.addChildNode(body)
                    let plate = nameplate(player.name)
                    plate.name = "plate"
                    node.addChildNode(plate)
                    scene.rootNode.addChildNode(node)
                    others[player.name] = node
                }
                let insideCar = player.vehicleID.map { streamedIDs.contains($0) } ?? false
                SCNTransaction.begin()
                SCNTransaction.animationDuration = teleported || existing == nil ? 0 : 0.20
                node.position = target
                if let heading = PlayerOrientation.radians(player.heading) {
                    let delta = heading-node.eulerAngles.y
                    node.eulerAngles.y += atan2(sin(delta),cos(delta))
                }
                node.childNode(withName:"body",recursively:false)?.isHidden = insideCar
                node.childNode(withName:"plate",recursively:false)?.position.y = insideCar ? 2.2 : 1.05
                SCNTransaction.commit()
            }
            for name in Array(others.keys) where !seen.contains(name) {
                others.removeValue(forKey: name)?.removeFromParentNode()
            }
            var visibleCars = Set<Int>()
            for car in world.nearestVehicles {
                guard let p = LocalWorldPoint(vehicle: car, relativeTo: world),
                      visibleCars.insert(car.id).inserted else { continue }
                // Pool IDs can be reused after a vehicle is destroyed.
                if let old = cars[car.id], old.name != String(car.model) {
                    old.removeFromParentNode()
                    cars.removeValue(forKey: car.id)
                }
                let existing = cars[car.id]
                let node = existing ?? vehicleModel(model: car.model)
                if existing == nil {
                    scene.rootNode.addChildNode(node)
                    cars[car.id] = node
                }
                let offset = SCNVector3(node.position.x-p.x, node.position.y-p.y, node.position.z-p.z)
                let jumped = offset.x*offset.x + offset.y*offset.y + offset.z*offset.z > 100
                SCNTransaction.begin()
                SCNTransaction.animationDuration = teleported || jumped || existing == nil ? 0 : 0.20
                node.position = SCNVector3(p.x, p.y, p.z)
                let delta = car.heading - node.eulerAngles.y
                node.eulerAngles.y += atan2(sin(delta), cos(delta))
                SCNTransaction.commit()
            }
            for id in Array(cars.keys) where !visibleCars.contains(id) {
                cars.removeValue(forKey: id)?.removeFromParentNode()
            }
        }

        private func updateRing(_ node: SCNNode, _ checkpoint: GameCheckpoint?, world: WorldSnapshot) {
            guard let checkpoint, checkpoint.radius.isFinite, checkpoint.radius > 0,
                  checkpoint.radius <= 2 * LocalWorldPoint.visibleRadius,
                  let point = LocalWorldPoint(waypoint: checkpoint.waypoint, relativeTo: world),
                  let ring = node.geometry as? SCNTorus else {
                node.isHidden = true
                return
            }
            ring.ringRadius = CGFloat(checkpoint.radius)
            ring.pipeRadius = min(checkpoint.inside ? 0.18 : 0.09, ring.ringRadius / 3)
            node.position = SCNVector3(point.x, point.y, point.z)
            node.isHidden = false
        }

        private func addBox(width: CGFloat, height: CGFloat, length: CGFloat,
                            at position: SCNVector3, color: UIColor, to parent: SCNNode) {
            let box = SCNBox(width: width, height: height, length: length, chamferRadius: 0)
            box.firstMaterial?.diffuse.contents = color
            let node = SCNNode(geometry: box)
            node.position = position
            parent.addChildNode(node)
        }

        private func vehicleModel(model: Int) -> SCNNode {
            let root = SCNNode()
            root.name = String(model)
            let kind = VehicleSilhouette(model: model)
            let paint = UIColor(red: 0.73, green: 0.54, blue: 0.24, alpha: 1)
            if kind == .motorcycle {
                addBox(width: 0.4, height: 0.45, length: 1.65,
                       at: SCNVector3(0,0.12,0), color: paint, to: root)
                addBox(width: 0.45, height: 0.12, length: 0.55,
                       at: SCNVector3(0,0.42,0.3), color: .darkGray, to: root)
                for z: Float in [-0.78,0.78] {
                    let wheel = SCNNode(geometry: SCNCylinder(radius: 0.31, height: 0.15))
                    wheel.geometry?.firstMaterial?.diffuse.contents = UIColor.black
                    wheel.eulerAngles.z = .pi / 2
                    wheel.position = SCNVector3(0,-0.25,z)
                    root.addChildNode(wheel)
                }
                return root
            }
            if kind == .boat {
                addBox(width: 2.1, height: 0.55, length: 4.8,
                       at: SCNVector3(0,-0.1,0), color: paint, to: root)
                addBox(width: 1.5, height: 0.65, length: 1.8,
                       at: SCNVector3(0,0.4,0.5), color: .white, to: root)
                return root
            }
            if kind == .aircraft {
                addBox(width: 1.3, height: 1.1, length: 5.2,
                       at: SCNVector3(0,0,0), color: paint, to: root)
                addBox(width: 7.5, height: 0.16, length: 1.4,
                       at: SCNVector3(0,0,0), color: .lightGray, to: root)
                addBox(width: 0.18, height: 1.2, length: 0.9,
                       at: SCNVector3(0,0.65,2.1), color: paint, to: root)
                return root
            }
            if kind == .truck || kind == .bus {
                let length: Float = kind == .bus ? 10 : 6
                addBox(width: 2.5, height: 1.5, length: CGFloat(length),
                       at: SCNVector3(0,0.15,0), color: paint, to: root)
                if kind == .truck {
                    addBox(width: 2.35, height: 1.2, length: 1.9,
                           at: SCNVector3(0,1.3,-1.8), color: .darkGray, to: root)
                } else {
                    addBox(width: 2.52, height: 0.7, length: CGFloat(length-0.8),
                           at: SCNVector3(0,1.12,0), color: .darkGray, to: root)
                }
                for x: Float in [-1.17,1.17] {
                    for z in [-length*0.32,length*0.32] {
                        let wheel = SCNNode(geometry: SCNCylinder(radius: 0.5, height: 0.3))
                        wheel.geometry?.firstMaterial?.diffuse.contents = UIColor.black
                        wheel.eulerAngles.z = .pi / 2
                        wheel.position = SCNVector3(x,-0.62,z)
                        root.addChildNode(wheel)
                    }
                }
                return root
            }
            addBox(width: 1.8, height: 0.6, length: 3.8,
                   at: SCNVector3(0, -0.05, 0), color: paint, to: root)
            addBox(width: 1.55, height: kind == .sports ? 0.38 : 0.6, length: 1.8,
                   at: SCNVector3(0, kind == .sports ? 0.36 : 0.5, 0.2), color: .darkGray, to: root)
            for x: Float in [-0.84, 0.84] {
                for z: Float in [-1.22, 1.22] {
                    let wheel = SCNNode(geometry: SCNCylinder(radius: 0.36, height: 0.25))
                    wheel.geometry?.firstMaterial?.diffuse.contents = UIColor.black
                    wheel.eulerAngles.z = .pi / 2
                    wheel.position = SCNVector3(x, -0.52, z)
                    root.addChildNode(wheel)
                }
                addBox(width: 0.35, height: 0.15, length: 0.04,
                       at: SCNVector3(x*0.8, 0, -1.92), color: .white, to: root)
            }
            return root
        }

        private func avatar(color: UIColor) -> SCNNode {
            let root = SCNNode()
            addBox(width: 0.52, height: 0.62, length: 0.30,
                   at: SCNVector3(0, 0.13, 0), color: color, to: root)
            addBox(width: 0.34, height: 0.34, length: 0.34,
                   at: SCNVector3(0, 0.62, 0), color: UIColor(red: 0.72, green: 0.59, blue: 0.48, alpha: 1), to: root)
            for side: Float in [-1, 1] {
                addBox(width: 0.19, height: 0.65, length: 0.23,
                       at: SCNVector3(side * 0.14, -0.52, 0), color: .darkGray, to: root)
                addBox(width: 0.16, height: 0.52, length: 0.22,
                       at: SCNVector3(side * 0.34, 0.12, 0), color: color, to: root)
            }
            return root
        }

        private func nameplate(_ name: String) -> SCNNode {
            let text = SCNText(string: String(name.prefix(24)), extrusionDepth: 0)
            text.font = UIFont.systemFont(ofSize: 1, weight: .semibold)
            text.flatness = 0.2
            text.firstMaterial?.diffuse.contents = UIColor.white
            text.firstMaterial?.lightingModel = .constant
            let node = SCNNode(geometry: text)
            let bounds = node.boundingBox
            node.pivot = SCNMatrix4MakeTranslation((bounds.min.x + bounds.max.x) / 2, bounds.min.y, 0)
            node.scale = SCNVector3(0.28, 0.28, 0.28)
            node.position = SCNVector3(0, 1.05, 0)
            node.constraints = [SCNBillboardConstraint()]
            return node
        }
    }
}
