import SwiftUI
import SceneKit
import simd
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
            let reply = try await api.post("join", body: JoinRequest(nick: nick, serverPassword: password, installation: device), as: GameLogin.self)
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
        } catch { if id == generation && !Task.isCancelled { show(error) } }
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
    @discardableResult
    func drive(_ action: String, dx: Double = 0, dy: Double = 0) async -> Bool {
        guard let state, let drive = state.testDrive, state.spawned, state.dialog == nil,
              (action == "enter" ? drive.canEnter : drive.canControl) else { return false }
        return await act("drive", DriveRequest(action: action, dx: dx, dy: dy, sequence: state.sequence + 1))
    }

    @discardableResult
    func move(dx: Double, dy: Double) async -> Bool {
        guard let state, state.testWalking == true, state.spawned, state.dialog == nil else { return false }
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
            if generation == id { show(error); busy = false }
            return false
        }
    }
    private func show(_ error: Error) {
        if let failure = error as? GameFailure {
            message = failure.text
            if failure.code == 401 { token = nil; state = nil }
        } else if (error as? URLError)?.code == .cancelled {
            return
        } else {
            message = "Связь с игровым модулем недоступна. Проверь HTTPS-адрес и подключение."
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
    let cachePackage: CachePackage?
    @State private var address: String
    @State private var serverPassword = ""
    @State private var chat = ""
    @State private var viewMode = 0
    @State private var followCamera = true
    @State private var showingMenu = false
    @StateObject private var localMap: LocalMapSession
    @State private var selectingMap = false
    @State private var mapPickerError = ""
    @State private var cacheInstallation: Task<Void, Never>?
    @State private var mapZoom = 1.0
    @State private var walkingIntent: WalkIntent?
    @State private var gestureHeading = 0.0
    @AppStorage("ios.sharedDialogs") private var sharedDialogs = true
    @StateObject private var session = RoleplaySession()
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    private let key: String

    init(server: GameServer, nick: String, published: RoleplayEndpoint?, cachePackage: CachePackage? = nil) {
        self.cachePackage = cachePackage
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

    private var modelRequest: ModelRequest {
        let nearby = viewMode == 0 ? session.state?.nearestVehicles ?? [] : []
        var seen = Set<Int>()
        let models = nearby.map(\.model).filter { seen.insert($0).inserted }.prefix(8)
        var skins = Set<Int>()
        let world = viewMode == 0 ? session.state : nil
        let visible = (world?.nearby ?? []).compactMap(\.skin)
        let selected = ([world?.skin].compactMap { $0 } + visible).filter { skins.insert($0).inserted }.prefix(8)
        return ModelRequest(version: localMap.version, models: models.sorted().map(StreamedModel.vehicle)
                            + selected.sorted().map(StreamedModel.pedestrian))
    }

    private func updateStick(x: Double, down: Double) {
        if walkingIntent == nil {
            gestureHeading = viewMode == 0 && followCamera ? (session.state?.heading ?? 0) : 0
        }
        walkingIntent = WalkIntent(x: x, down: down, cameraHeading: gestureHeading)
    }

    private func installCache(file: URL? = nil, package: CachePackage? = nil) {
        guard cacheInstallation == nil else { return }
        cacheInstallation = Task { @MainActor in
            defer { cacheInstallation = nil }
            await localMap.install(file: file, package: package)
        }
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
                        if world.spawned && showingMenu {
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
                                                    gestureHeading: walkingIntent == nil ? nil : gestureHeading,
                                                    region: localMap.visibleRegion(for: world),
                                                    models: localMap.models)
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
                            if world.testWalking == true && world.dialog == nil && world.testDrive?.canEnter != true {
                                VStack(spacing: 8) {
                                    Text("Локальная тестовая ходьба").font(.caption.bold())
                                    TestWalkStick(changed: updateStick)
                                    Text("Удерживай направление для шагов").font(.caption2)
                                    Text("Тестовая ходьба · границы участка задаёт сервер")
                                        .font(.caption2).foregroundStyle(.secondary)
                                }.frame(maxWidth: .infinity)
                            }
                            if let drive = world.testDrive, drive.canEnter || drive.vehicleID != nil {
                                VStack(spacing: 8) {
                                    Text("Изолированный тест транспорта").font(.caption.bold())
                                    if drive.vehicleID != nil {
                                        TestWalkStick(changed: updateStick)
                                        Button("Выйти из тестовой машины") {
                                            walkingIntent = nil
                                            Task { await session.drive("exit") }
                                        }.disabled(session.busy || !drive.canControl)
                                    } else {
                                        Button("Сесть в тестовую машину") {
                                            walkingIntent = nil
                                            Task { await session.drive("enter") }
                                        }.disabled(session.busy)
                                    }
                                    Text("Полигон 8 м · только серверные шаги, без дорожной физики")
                                        .font(.caption2).foregroundStyle(.secondary)
                                }.frame(maxWidth: .infinity)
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
                        if let cachePackage, localMap.installedDigest != cachePackage.sha256 {
                            Button(localMap.installedDigest == nil ? "Скачать и установить карту" : "Обновить карту") {
                                mapPickerError = ""
                                installCache(package: cachePackage)
                            }.disabled(localMap.opening)
                        }
                        if localMap.opening {
                            HStack {
                                ProgressView()
                                if let cacheInstallation {
                                    Button("Отменить установку") { cacheInstallation.cancel() }
                                }
                            }
                        }
                        Button {
                            mapPickerError = ""
                            selectingMap = true
                        } label: { Label("Выбрать папку или ZIP", systemImage: "folder") }
                        .disabled(localMap.opening)
                        .accessibilityIdentifier("selectGameMap")
                        Text(mapPickerError.isEmpty ? (localMap.message.isEmpty
                             ? "Выбери мобильный ZIP игры или папку с распакованной картой." : localMap.message) : mapPickerError)
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    if !session.message.isEmpty { Text(session.message).font(.callout).foregroundStyle(.orange) }
                }.frame(maxWidth: 640, alignment: .leading).padding().frame(maxWidth: .infinity)
            }.scrollDismissesKeyboard(.interactively)
            .navigationTitle("Bastion RP").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Выйти") { dismiss() } } }
            .overlay {
                if let world = session.state, world.spawned, world.dialog == nil, !showingMenu {
                    ZStack {
                        OnlineWorldViewport(world: world, followCamera: followCamera,
                                            gestureHeading: walkingIntent == nil ? nil : gestureHeading,
                                            region: localMap.visibleRegion(for: world), models: localMap.models)
                            .id(followCamera)
                            .ignoresSafeArea()
                        VStack {
                            HStack {
                                Text(world.nick).font(.headline)
                                Spacer()
                                Button("Меню") { walkingIntent = nil; showingMenu = true }
                            }
                            Spacer()
                            HStack(alignment: .bottom) {
                                if world.testWalking == true || world.testDrive?.canControl == true {
                                    TestWalkStick(changed: updateStick)
                                }
                                Spacer()
                                if let drive = world.testDrive, drive.canEnter || drive.canControl {
                                    Button(drive.canControl ? "Выйти из машины" : "За руль") {
                                        walkingIntent = nil
                                        Task { await session.drive(drive.canControl ? "exit" : "enter") }
                                    }.disabled(session.busy)
                                }
                            }
                        }.padding().foregroundStyle(.white).shadow(radius: 2)
                    }
                }
            }
            .toolbar {
                if showingMenu && session.state?.spawned == true {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("В игру") { viewMode = 0; showingMenu = false }
                    }
                }
            }
            .toolbar(session.state?.spawned == true && session.state?.dialog == nil && !showingMenu ? .hidden : .visible,
                     for: .navigationBar)
            .task {
                var lastPoll = Date.distantPast
                while !Task.isCancelled {
                    if phase == .active, let intent = walkingIntent,
                       (session.state?.testWalking == true || session.state?.testDrive?.canControl == true),
                       session.state?.dialog == nil {
                        if !session.busy {
                            let ok: Bool
                            if session.state?.testDrive?.canControl == true {
                                ok = await session.drive("step", dx: intent.dx, dy: intent.dy)
                            } else {
                                ok = await session.move(dx: intent.dx, dy: intent.dy)
                            }
                            if !ok { walkingIntent = nil }
                        }
                        do { try await Task.sleep(nanoseconds: 300_000_000) } catch { return }
                    } else {
                        walkingIntent = nil
                        if Date().timeIntervalSince(lastPoll) >= 1 {
                            lastPoll = Date()
                            await session.poll()
                        }
                        // Wake more quickly when the test stick is being used.
                        do { try await Task.sleep(nanoseconds: 300_000_000) } catch { return }
                    }
                }
            }
            .fileImporter(isPresented: $selectingMap, allowedContentTypes: [.folder, .zip]) { result in
                switch result {
                case .success(let url):
                    if !url.hasDirectoryPath && url.pathExtension.lowercased() == "zip" {
                        installCache(file: url)
                    } else {
                        Task { await localMap.open(url) }
                    }
                case .failure(let error):
                    if (error as NSError).code != NSUserCancelledError { mapPickerError = error.localizedDescription }
                }
            }
            .task { await localMap.restore() }
            .task(id: modelRequest) {
                await localMap.showModels(modelRequest.models)
            }
            .task(id: MapRequest(version: localMap.version, region: viewMode == 0 ? MapRegionKey(session.state) : nil)) {
                await localMap.show(viewMode == 0 ? MapRegionKey(session.state) : nil)
            }
            .onChange(of: phase) { if $0 != .active { walkingIntent = nil }; if $0 == .background { session.leave() } }
            .onDisappear { cacheInstallation?.cancel(); walkingIntent = nil; session.leave() }
        }
    }

}

private struct TestWalkStick: View {
    let changed: (Double, Double) -> Void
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
                changed(Double(value.width), Double(value.height))
            }
            .onDisappear { changed(0, 0) }
            .accessibilityLabel("Тестовый джойстик")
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


private struct ModelRequest: Hashable {
    let version: Int
    let models: [StreamedModel]
}

private struct MapRequest: Hashable {
    let version: Int
    let region: MapRegionKey?
}
struct StationMapView: View {
    @StateObject private var map: LocalMapSession
    @State private var loading = true
    @State private var followCamera = true

    // Outdoor registration spawn in server/gamemodes/bastion/config.inc.
    private let spawn = WorldSnapshot(nick: "", spawned: true, x: 1743, y: -1862, z: 13.58,
        dialog: nil, messages: [], nearby: [], sequence: 0, testWalking: nil,
        health: nil, armour: nil, vehicles: nil, gps: nil, checkpoint: nil, raceCheckpoint: nil,
        virtualWorld: 0, interior: 0, testDrive: nil, vehicleID: nil, seat: nil, heading: 0, skin: 7)

    init(server: String) {
        _map = StateObject(wrappedValue: LocalMapSession(server: server))
    }

    var body: some View {
        Group {
            if let region = map.visibleRegion(for: spawn), region.drawn > 0 {
                OnlineWorldViewport(world: spawn, followCamera: followCamera, gestureHeading: nil,
                                    region: region, models: map.models)
                    .id(followCamera)
                    .toolbar {
                        Button(followCamera ? "Осмотреться" : "За персонажем") { followCamera.toggle() }
                    }
            } else if loading {
                ProgressView("Загружаю карту вокзала…")
            } else {
                Text("Для просмотра вокзала открой вход на RP-сервер и установи игровой кэш.")
                    .padding()
            }
        }
        .navigationTitle("Вокзал").navigationBarTitleDisplayMode(.inline)
        .task {
            await map.restore()
            await map.showModels([.pedestrian(7)])
            await map.show(MapRegionKey(spawn))
            loading = false
        }
    }
}

private struct OnlineWorldViewport: UIViewRepresentable {
    let world: WorldSnapshot
    let followCamera: Bool
    let gestureHeading: Double?
    let region: BastionMapRegion?
    let models: [StreamedModel: SCNNode]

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
        view.isAccessibilityElement = true
        return view
    }

    func updateUIView(_ uiView: SCNView, context: Context) {
        context.coordinator.update(world, gestureHeading: gestureHeading, region: region, models: models)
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
        private var playerSources: [ObjectIdentifier: SCNNode] = [:]
        private var carSources: [Int: SCNNode] = [:]
        private var cars: [Int: SCNNode] = [:]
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

            scene.rootNode.addChildNode(own)
            for (marker, color) in [(gpsMarker, UIColor.systemYellow), (checkpointRing, .systemOrange), (raceRing, .systemTeal)] {
                marker.geometry?.firstMaterial?.diffuse.contents = color
                marker.geometry?.firstMaterial?.lightingModel = .constant
                marker.isHidden = true
                scene.rootNode.addChildNode(marker)
            }
        }

        private func unobstructedCamera(from focus: SCNVector3, to desired: SCNVector3) -> SCNVector3 {
            guard let geometry = placedModels else { return desired }
            let start = geometry.convertPosition(focus, from: scene.rootNode)
            let end = geometry.convertPosition(desired, from: scene.rootNode)
            let options: [SCNHitTestOption: Any] = [
                .backFaceCulling: false,
                .searchMode: SCNHitTestSearchMode.closest.rawValue
            ]
            guard let hit = geometry.hitTestWithSegment(from: start, to: end, options: options).first else {
                return desired
            }
            let delta = SIMD3<Float>(desired.x - focus.x, desired.y - focus.y, desired.z - focus.z)
            let contact = hit.worldCoordinates
            let length = simd_length(SIMD3<Float>(contact.x - focus.x, contact.y - focus.y, contact.z - focus.z))
            let offset = simd_normalize(delta) * max(0.05, length - 0.25)
            return SCNVector3(focus.x + offset.x, focus.y + offset.y, focus.z + offset.z)
        }

        func update(_ world: WorldSnapshot, gestureHeading: Double?, region: BastionMapRegion?, models: [StreamedModel: SCNNode]) {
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
            placedModels?.position = SCNVector3(Float(-world.x), Float(-world.z), Float(world.y))
            map.isHidden = placedModels != nil || !world.usesOutdoorMap || map.geometry == nil
            grid.isHidden = placedModels != nil || !map.isHidden
            if !map.isHidden { map.position = SCNVector3(Float(-world.x), -0.97, Float(world.y)) }
            // Anchor the local avatar at the origin while the grid and peers follow actual coordinates.
            grid.position = SCNVector3(Float(-world.x.truncatingRemainder(dividingBy: 5)),
                                       -0.9, Float(world.y.truncatingRemainder(dividingBy: 5)))
            if let heading = PlayerOrientation.radians(world.heading) { own.eulerAngles.y = heading }
            let streamedIDs = Set(world.nearestVehicles.map(\.id))
            let ownVehicle = world.vehicleID ?? world.testDrive?.vehicleID
            let riding = ownVehicle.map { streamedIDs.contains($0) } ?? false
            if followCamera || previousPosition == nil {
                let yaw = PlayerOrientation.radians(gestureHeading) ?? own.eulerAngles.y
                let distance: Float = followCamera ? (riding ? 10 : 4.5) : 24
                let height: Float = followCamera ? (riding ? 4 : 1.8) : 18
                let focus = SCNVector3(0, 0.5, 0)
                let desired = SCNVector3(distance * sin(yaw), height, distance * cos(yaw))
                camera.position = unobstructedCamera(from: focus, to: desired)
                camera.look(at: focus)
                if !followCamera {
                    let p = camera.position
                    camera.camera?.orthographicScale = Double(max(2, 15 * hypot(p.x, p.z) / distance))
                }
            }
            setBody(own, prototype: world.skin.flatMap { models[.pedestrian($0)] }, local: true)
            own.isHidden = riding
            var seen = Set<String>()
            let teleported = previousPosition.map {
                hypot(hypot(world.x - $0.0, world.y - $0.1), world.z - $0.2) > 10
            } ?? true
            previousPosition = (world.x, world.y, world.z)
            for player in world.nearby {
                guard let point = LocalWorldPoint(player: player, relativeTo: world),
                      seen.insert(player.name).inserted else { continue }
                let target = SCNVector3(point.x, point.y, point.z)
                let existing = others[player.name]
                let node = existing ?? SCNNode()
                if existing == nil {
                    let plate = nameplate(player.name)
                    plate.name = "plate"
                    node.addChildNode(plate)
                    scene.rootNode.addChildNode(node)
                    others[player.name] = node
                }
                setBody(node, prototype: player.skin.flatMap { models[.pedestrian($0)] }, local: false)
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
                if let node = others.removeValue(forKey: name) {
                    playerSources.removeValue(forKey: ObjectIdentifier(node))
                    node.removeFromParentNode()
                }
            }
            var visibleCars = Set<Int>()
            for car in world.nearestVehicles {
                guard let p = LocalWorldPoint(vehicle: car, relativeTo: world),
                      visibleCars.insert(car.id).inserted else { continue }
                // Pool IDs can be reused after a vehicle is destroyed.
                if let old = cars[car.id], (old.name != String(car.model) || carSources[car.id] !== models[.vehicle(car.model)]) {
                    old.removeFromParentNode()
                    cars.removeValue(forKey: car.id)
                }
                let existing = cars[car.id]
                let node: SCNNode
                if let existing { node = existing }
                else if let prototype = models[.vehicle(car.model)] {
                    node = SCNNode()
                    node.name = String(car.model)
                    node.addChildNode(prototype.clone())
                } else { node = vehicleModel(model: car.model) }
                if existing == nil {
                    scene.rootNode.addChildNode(node)
                    carSources[car.id] = models[.vehicle(car.model)]
                    cars[car.id] = node
                }
                SCNTransaction.begin()
                SCNTransaction.animationDuration = teleported || existing == nil ? 0 : 0.20
                node.position = SCNVector3(p.x, p.y, p.z)
                let delta = car.heading - node.eulerAngles.y
                node.eulerAngles.y += atan2(sin(delta), cos(delta))
                SCNTransaction.commit()
            }
            for id in Array(cars.keys) where !visibleCars.contains(id) {
                carSources.removeValue(forKey: id)
                cars.removeValue(forKey: id)?.removeFromParentNode()
            }
        }

        private func setBody(_ node: SCNNode, prototype: SCNNode?, local: Bool) {
            let key = ObjectIdentifier(node)
            let old = node.childNode(withName: "body", recursively: false)
            guard old == nil || playerSources[key] !== prototype else { return }
            let color = local ? UIColor(red: 0.79, green: 0.64, blue: 0.29, alpha: 1)
                              : UIColor(red: 0.22, green: 0.72, blue: 0.82, alpha: 1)
            let body = prototype?.clone() ?? avatar(color: color)
            body.name = "body"
            old?.removeFromParentNode()
            node.addChildNode(body)
            playerSources[key] = prototype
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
