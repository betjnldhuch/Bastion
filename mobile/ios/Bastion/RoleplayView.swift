import SwiftUI
import SceneKit
import simd
import UIKit
import WebKit
import ImageIO

@MainActor
final class RoleplaySession: ObservableObject {
    @Published var state: WorldSnapshot?
    @Published var message = ""
    @Published private(set) var busy = false
    @Published private(set) var recovery = SessionResume.playing
    private(set) var active = false
    private var api: RoleplayAPI?
    private var token: String?
    private var generation = UUID()
    @Published private(set) var needsRefresh = false
    @Published private(set) var chatDelivery = ChatDelivery()

    #if DEBUG && targetEnvironment(simulator)
    init() {
        if let snapshot = ProcessInfo.processInfo.environment["BASTION_UI_WORLD"] {
            state = try? JSONDecoder().decode(WorldSnapshot.self, from: Data(snapshot.utf8))
        }
    }
    #endif

    func join(_ endpoint: RoleplayEndpoint, nick: String, password: String) async {
        guard active, !busy, token == nil, !Task.isCancelled else { return }
        let id = UUID()
        generation = id
        needsRefresh = false
        chatDelivery = ChatDelivery()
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
            recovery = .playing
            state = reply.state
        } catch { if id == generation { show(error) } }
        if id == generation { busy = false }
    }

    func pause(moving: Bool, background: Bool) {
        active = false
        guard let state, state.spawned, token != nil else {
            if background && (busy || token != nil) {
                leave()
                message = "Вход прерван. Подключись ещё раз."
            }
            return
        }
        // A pre-pause poll must never unlock the controls after activation.
        // Let an in-flight mutation finish before assigning the next sequence.
        if !busy { generation = UUID() }
        recovery.pause(world: state, moving: moving)
    }

    func stopWhilePaused() async {
        guard !active, !busy, !needsRefresh, let state, state.spawned, state.dialog == nil,
              let stop = recovery.takeStop() else { return }
        switch stop {
        case .walk where state.walkingAvailable:
            await act("move", MoveRequest(dx: 0, dy: 0, sequence: state.sequence + 1), neutral: true)
        case .drive where state.vehicleControl?.canControl == true:
            await act("drive", DriveRequest(action: "step", dx: 0, dy: 0, sequence: state.sequence + 1), neutral: true)
        default: break
        }
    }

    func activate() {
        active = true
        recovery.activate()
        if recovery == .checking { message = "" }
    }

    func poll() async {
        guard active, !busy, let api, let token else { return }
        if case .paused = recovery { return }
        let id = generation
        do {
            let result = try await api.post("state", token: token, body: EmptyRequest(), as: WorldSnapshot.self)
            if id == generation && !busy && result.sequence >= (state?.sequence ?? 0) {
                if recovery == .checking {
                    recovery.confirm(sequence: result.sequence, previous: state?.sequence ?? 0)
                    message = ""
                }
                state = result
                if needsRefresh {
                    needsRefresh = false
                    message = ""
                }
            }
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
    @discardableResult
    func chat(_ input: String, revision: UUID? = nil, confirmation: UUID? = nil) async -> Bool {
        guard let state, state.spawned, state.dialog == nil,
              let text = ChatRequest.message(input) else { return false }
        if let revision, !chatDelivery.permits(revision, confirmation: confirmation) { return false }
        return await act("chat", ChatRequest(text: text, sequence: state.sequence + 1), chatRevision: revision)
    }
    private var nextAction: ContinuousClock.Instant?
    var readyForAction: Bool { !busy && (nextAction.map { $0 <= .now } ?? true) }

    func perform(_ action: WorldAction) async -> Bool {
        guard let state, action.available(in: state) else { return false }
        if let command = action.driveCommand { return await drive(command) }
        if action == .engine { return await chat("/engine") }
        guard case .key(let key) = action else { return false }
        return await act("key", KeyRequest(key: key, sequence: state.sequence + 1))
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
    private func act<Body: Encodable>(_ name: String, _ body: Body, neutral: Bool = false, chatRevision: UUID? = nil) async -> Bool {
        guard !busy, let api, let token, (active && recovery == .playing) || neutral else { return false }
        // A lost response can leave the server one sequence ahead. A different
        // action must never reuse that sequence and appear to have succeeded.
        if needsRefresh {
            await poll()
            return false
        }
        let id = UUID()
        generation = id // Invalidate an older poll that might still be in flight.
        busy = true
        message = ""
        if name != "move" && (body as? DriveRequest)?.action != "step" {
            nextAction = ContinuousClock.now.advanced(by: .milliseconds(150))
        }
        do {
            let result = try await api.post(name, token: token, body: body, as: WorldSnapshot.self)
            guard generation == id else { return false }
            state = result
            if let chatRevision { chatDelivery.accepted(chatRevision) }
            busy = false
            return true
        } catch {
            guard generation == id else { return false }
            if let chatRevision, ChatDelivery.ambiguous(error) {
                chatDelivery.lostReply(for: chatRevision)
            }
            await handleFailure(error, operation: name, id: id)
            return false
        }
    }

    private func handleFailure(_ error: Error, operation: String, id: UUID) async {
        defer { if generation == id { busy = false } }
        if ChatDelivery.ambiguous(error) || (error as? GameFailure)?.code == 409 {
            needsRefresh = true
        }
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
                guard active, generation == id, !Task.isCancelled else { return }
                let fresh = try await api.post("state", token: token, body: EmptyRequest(), as: WorldSnapshot.self)
                guard active, generation == id, !Task.isCancelled else { return }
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
            if failure.code == 401 {
                api = nil; token = nil; state = nil
                recovery = .disconnected
            }
        } else if let failure = error as? URLError {
            switch failure.code {
            case .cancelled: return
            case .timedOut: message = "Игровой сервер не ответил вовремя. Попробуй ещё раз."
            case .serverCertificateHasBadDate:
                message = "Проверь дату на телефоне и обнови клиент. Срок действия сертификата сервера не совпадает с текущей датой."
            case .serverCertificateUntrusted, .serverCertificateHasUnknownRoot,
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
        active = false
        recovery = .disconnected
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
    private enum Panel { case world, menu, map, chat }
    @State private var panel = Panel.world
    @State private var chat = ChatComposition()
    @State private var latestLine: String?
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @State private var orbit: CameraOrbit?
    @State private var freeCamera = FreeCameraView()
    @State private var dragStart: CameraOrbit?
    @AppStorage("ios.followCamera") private var followCamera = true
    @AppStorage("ios.controls") private var controlSize = 1
    @ObservedObject private var localMap: LocalMapSession
    private let automaticEndpoint: RoleplayEndpoint?
    private let requiresPassword: Bool
    @State private var triedAutomaticJoin = false
    @State private var driveInput = DriveInput()
    @State private var heldContext: MovementContext?
    @State private var driveStop = false
    @State private var stopPending = false
    @State private var gestureHeading: Double?
    @State private var walkingIntent: WalkIntent?
    @State private var actions = WorldActionQueue()
    @State private var actionInFlight = false
    @State private var feedback: String?
    @AppStorage("ios.sharedDialogs") private var sharedDialogs = true
    @StateObject private var session = RoleplaySession()
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    private let key: String

    init(server: GameServer, nick: String, published: RoleplayEndpoint?, requiresPassword: Bool, map: LocalMapSession) {
        self.server = server; self.nick = nick
        self.localMap = map
        self.requiresPassword = requiresPassword
        automaticEndpoint = requiresPassword ? nil : published
        let key = "roleplay.endpoint." + server.id
        self.key = key
        _address = State(initialValue: published?.url.absoluteString ?? UserDefaults.standard.string(forKey: key) ?? "")
    }

    private var inGame: Bool {
        session.recovery == .playing && session.state?.spawned == true &&
            session.state?.dialog == nil && panel == .world
    }

    private var modelRequest: ModelRequest {
        ModelRequest(version: localMap.version, models: session.state?.visibleModels ?? [])
    }

    private func setDriveButton(_ button: DriveInput.Button, _ pressed: Bool, _ source: MovementContext) {
        guard source.mode == .buttons, source.accepts(session.state, playing: phase == .active && inGame) else { return }
        heldContext = source
        let wasIdle = driveInput.idle
        driveInput.set(button, pressed: pressed)
        if !wasIdle || !driveInput.idle { driveStop = driveInput.idle }
    }

    private func resetControls() {
        actions.cancel()
        feedback = nil
        if walkingIntent != nil { stopPending = true }
        if !driveInput.idle { driveStop = true }
        gestureHeading = nil
        walkingIntent = nil
        driveInput = DriveInput()
    }

    private func request(_ action: WorldAction) {
        guard phase == .active, inGame, !actionInFlight, !actions.pending,
              let world = session.state else { return }
        if action.driveCommand != nil { resetControls() }
        feedback = nil
        actions.enqueue(action, in: world)
    }

    @MainActor private func sendPendingAction() async {
        guard phase == .active, inGame, let world = session.state else {
            actions.cancel()
            return
        }
        guard let action = actions.take(in: world) else {
            feedback = "Действие устарело"
            return
        }
        actionInFlight = true
        defer { actionInFlight = false }
        let accepted = await session.perform(action)
        guard phase == .active, inGame else { return }
        if !accepted {
            feedback = session.message.isEmpty ? "Действие не подтверждено" : session.message
        } else if case .key(let key) = action {
            feedback = "Клавиша \(key.rawValue) отправлена"
        }
    }

    private func updateStick(x: Double, down: Double, source: MovementContext) {
        guard source.accepts(session.state, playing: phase == .active && inGame) else { return }
        heldContext = source
        // Follow mode keeps a fixed basis as the character turns. Free mode
        // retains the screen input until the next movement packet.
        let heading = source.mode == .stick ? 0 : (gestureHeading ?? (followCamera ? orbit?.heading ?? session.state?.heading ?? 0 : 0))
        let intent = WalkIntent(x: x, down: down, cameraHeading: heading)
        if intent == nil && walkingIntent != nil {
            stopPending = true
        }
        gestureHeading = intent == nil || source.mode == .stick ? nil : heading
        walkingIntent = intent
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
            ZStack {
                if session.recovery.pending {
                    VStack(spacing: 12) {
                        ProgressView("Проверяем соединение с сервером…")
                        if !session.message.isEmpty {
                            Text(session.message).font(.footnote).foregroundStyle(.orange)
                        }
                    }.padding().accessibilityIdentifier("resumingOnline")
                } else if let dialog = session.state?.dialog {
                    serverDialog(dialog).id(dialog.revision)
                } else if let world = session.state, world.spawned {
                    switch panel {
                    case .world: playfield(world)
                    case .menu: menu
                    case .map: WorldMapView(world: world)
                    case .chat:
                        GameChat(session: session, composition: $chat) {
                            if panel == .chat { panel = .world }
                        }
                    }
                } else {
                    menu
                }
            }
            .navigationTitle(panel == .map ? "Карта" : panel == .chat ? "Чат" : "Bastion RP")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(inGame ? .hidden : .visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Выйти") { dismiss() } }
                if session.recovery == .playing, let dialog = session.state?.dialog, SharedDialogPayload.canPresent(dialog) {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(sharedDialogs ? "Вид iOS" : "Вид ПК") { sharedDialogs.toggle() }
                    }
                } else if session.recovery == .playing && session.state?.spawned == true && session.state?.dialog == nil && panel != .world {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("К игре") { panel = .world }.accessibilityIdentifier("resumeOnline")
                    }
                }
            }
            .onChange(of: inGame) { playing in
                if !playing { resetControls(); dragStart = nil }
            }
            .onChange(of: session.state?.spawned) { spawned in
                if spawned != true { panel = .world; orbit = nil; chat = ChatComposition() }
            }
            .onChange(of: session.state?.dialog?.revision) { revision in
                if revision != nil { panel = .world }
            }
            .onChange(of: followCamera) { _ in orbit = nil }
            .onChange(of: orbit) { value in
                guard let intent = walkingIntent, let previous = gestureHeading, followCamera else { return }
                let next = value?.heading ?? session.state?.heading ?? 0
                // Rotate only by the user's camera change, never by the returning server heading.
                walkingIntent = WalkIntent(x: intent.dx, down: -intent.dy, cameraHeading: next - previous)
                gestureHeading = next
            }
            .task(id: feedback) {
                guard feedback != nil else { return }
                do { try await Task.sleep(nanoseconds: 1_800_000_000) } catch { return }
                feedback = nil
            }
            .task(id: session.state?.messages) {
                latestLine = session.state?.messages.last
                #if DEBUG && targetEnvironment(simulator)
                // A fixed UI snapshot has no incoming messages. Hold its line for the tap test.
                if ProcessInfo.processInfo.environment["BASTION_UI_WORLD"] != nil { return }
                #endif
                do { try await Task.sleep(nanoseconds: 7_000_000_000) } catch { return }
                latestLine = nil
            }
            .task {
                // The cover can appear before the app becomes active. Do not
                // consume the single automatic join while iOS is interrupted.
                while !session.active {
                    do { try await Task.sleep(nanoseconds: 80_000_000) } catch { return }
                }
                if !triedAutomaticJoin, session.state == nil, !localMap.opening,
                   localMap.assets?.ready == true, let endpoint = automaticEndpoint {
                    triedAutomaticJoin = true
                    await session.join(endpoint, nick: nick, password: "")
                }
                await runSession()
            }
            .task(id: modelRequest) { [modelRequest] in await localMap.showModels(modelRequest.models) }
            .task(id: MapRequest(version: localMap.version, region: MapRegionKey(session.state))) {
                await localMap.show(MapRegionKey(session.state))
            }
            .onChange(of: session.state.map(MovementContext.init)) { _ in
                resetControls()
                dragStart = nil
                heldContext = nil
                stopPending = false
                driveStop = false
            }
            .onAppear {
                if phase == .active { session.activate() }
                else { session.pause(moving: false, background: phase == .background) }
            }
            .onChange(of: phase) { phase in
                if phase == .active {
                    session.activate()
                } else {
                    let moving = walkingIntent != nil || !driveInput.idle || stopPending || driveStop
                    resetControls()
                    dragStart = nil
                    stopPending = false
                    driveStop = false
                    if phase == .background { serverPassword = "" }
                    session.pause(moving: moving, background: phase == .background)
                    if moving { Task { await session.stopWhilePaused() } }
                }
            }
            .onDisappear {
                resetControls()
                session.leave()
                localMap.releaseScene()
            }
        }
    }

    // SceneKit segment endpoints are local to the region (original Z-up coordinates).
    // Don't walk through the first wall while the installed region is loading.
    private func walkStep(_ intent: WalkIntent, in world: WorldSnapshot) -> WalkIntent? {
        guard localMap.assets != nil, MapRegionKey(world) != nil else { return intent }
        guard let region = localMap.visibleRegion(for: world) else { return nil }
        guard region.drawn > 0 else { return intent }
        let length = hypot(intent.dx, intent.dy)
        guard length > 0 else { return nil }
        let dx = Float(intent.dx / length), dy = Float(intent.dy / length)
        let reach = Float(intent.probeLength)
        var nearest = reach
        let options: [String: Any] = [
            SCNHitTestOption.backFaceCulling.rawValue: false,
            SCNHitTestOption.searchMode.rawValue: SCNHitTestSearchMode.closest.rawValue
        ]
        for side: Float in [0, -0.18, 0.18] {
            let start = SCNVector3(Float(world.x) - dy * side, Float(world.y) + dx * side, Float(world.z))
            let end = SCNVector3(start.x + dx * reach, start.y + dy * reach, start.z)
            if let hit = region.node.hitTestWithSegment(from: start, to: end, options: options).first {
                let point = region.node.convertPosition(hit.worldCoordinates, from: nil)
                nearest = min(nearest, hypot(point.x - start.x, point.y - start.y))
            }
        }
        return nearest < reach ? intent.approachingWall(at: Double(nearest)) : intent
    }

    @MainActor private func runSession() async {
        var lastPoll = Date.distantPast
        var stoppedForRegion = false
        while !Task.isCancelled {
            // A network response can arrive before SwiftUI delivers onChange.
            if let held = heldContext, session.state.map(MovementContext.init) != held {
                resetControls()
                heldContext = nil
                stopPending = false
                driveStop = false
                stoppedForRegion = false
            }
            if !session.active || session.recovery.pending {
                stoppedForRegion = false
                if case .paused(.some) = session.recovery {
                    await session.stopWhilePaused()
                } else if session.active, session.recovery == .checking, !session.busy {
                    // This is the only request allowed on wake. Never resend a
                    // chat message, dialog response or a held control.
                    await session.poll()
                    lastPoll = Date()
                }
                let retry = session.recovery == .checking && !session.busy
                do { try await Task.sleep(nanoseconds: retry ? 1_000_000_000 : 80_000_000) } catch { return }
            } else if actions.pending && session.readyForAction {
                await sendPendingAction()
            } else if let world = session.state, MovementContext(world).mode == .buttons,
                      let packet = driveInput.packet(playing: inGame, stopping: driveStop) {
                if !session.busy {
                    driveStop = false
                    if !(await session.drive("step", dx: packet.steer, dy: packet.pedal)) {
                        if !driveInput.idle { driveStop = true }
                        driveInput = DriveInput()
                    }
                }
                do { try await Task.sleep(nanoseconds: 80_000_000) } catch { return }
            } else if stopPending && !session.busy {
                stopPending = false
                stoppedForRegion = false
                if let world = session.state, MovementContext(world).mode == .stick {
                    _ = await session.drive("step", dx: 0, dy: 0)
                } else {
                    _ = await session.move(dx: 0, dy: 0)
                }
            } else if inGame, let intent = walkingIntent, let snapshot = session.state,
                      [MovementContext.Mode.walk, .stick].contains(MovementContext(snapshot).mode) {
                if !session.busy {
                    let ok: Bool
                    if session.state?.vehicleControl?.canControl == true {
                        ok = await session.drive("step", dx: intent.dx, dy: intent.dy)
                    } else if let world = session.state, localMap.assets != nil,
                              MapRegionKey(world) != nil, localMap.visibleRegion(for: world) == nil {
                        // Pause once while the next cell loads. Keep a held stick until release.
                        if !stoppedForRegion && world.canMove == true {
                            stoppedForRegion = true
                            if !(await session.move(dx: 0, dy: 0)) { resetControls() }
                        } else if Date().timeIntervalSince(lastPoll) >= world.pollInterval {
                            await session.poll()
                            lastPoll = Date()
                        }
                        do { try await Task.sleep(nanoseconds: 90_000_000) } catch { return }
                        continue
                    } else {
                        stoppedForRegion = false
                        let movement = followCamera ? intent : freeCamera.movement(intent)
                        guard let world = session.state, let movement,
                              let step = walkStep(movement, in: world) else {
                            resetControls()
                            continue
                        }
                        ok = await session.move(dx: step.dx, dy: step.dy)
                    }
                    if !ok { resetControls() }
                }
                let walking = session.state?.canMove == true && session.state?.vehicleControl?.canControl != true
                do { try await Task.sleep(nanoseconds: walking ? 90_000_000 : 300_000_000) } catch { return }
            } else {
                if walkingIntent != nil { resetControls() }
                let interval = session.state?.pollInterval ?? 1
                if Date().timeIntervalSince(lastPoll) >= interval {
                    await session.poll()
                    lastPoll = Date()
                }
                do { try await Task.sleep(nanoseconds: 40_000_000) } catch { return }
            }
        }
    }

    private func serverDialog(_ dialog: GameDialog) -> some View {
        VStack(spacing: 0) {
            if sharedDialogs && SharedDialogPayload.canPresent(dialog) {
                // Let the shared page use its landscape media queries and own the scrolling.
                SharedDialogWebView(dialog: dialog, busy: session.busy) { accepted, row, text in
                    Task { await session.answer(dialog, accepted: accepted, row: row, text: text) }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    ServerDialogForm(dialog: dialog, busy: session.busy) { accepted, row, text in
                        Task { await session.answer(dialog, accepted: accepted, row: row, text: text) }
                    }.frame(maxWidth: 720, alignment: .leading).padding()
                }.scrollDismissesKeyboard(.interactively)
            }
            if !session.message.isEmpty {
                Text(session.message).font(.footnote).foregroundStyle(.orange).padding(6)
            }
        }
    }

    private var menu: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 15) {
                if let world = session.state {
                    Text("\(world.nick) · \(server.name)").font(.headline)
                    if !world.spawned {
                        HStack { ProgressView(); Text("Сервер готовит персонажа…") }
                    }
                    if world.spawned {
                        RoleplayHUD(world: world)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 92), spacing: 8)], spacing: 8) {
                            ForEach(RoleplayShortcut.allCases, id: \.rawValue) { shortcut in
                                Button {
                                    Task {
                                        if await session.chat(shortcut.rawValue), panel == .menu { panel = .world }
                                    }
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
                        Toggle("Камера за персонажем", isOn: $followCamera)
                        HStack {
                            Button { panel = .map } label: {
                                Label("Карта", systemImage: "map.fill").frame(maxWidth: .infinity, minHeight: 36)
                            }
                            Button { panel = .chat } label: {
                                Label("Чат", systemImage: "bubble.left.fill").frame(maxWidth: .infinity, minHeight: 36)
                            }
                        }.buttonStyle(.bordered)
                        DisclosureGroup("Сведения о карте") {
                            if let region = localMap.visibleRegion(for: world) {
                                Text("Объекты рядом: \(region.drawn) из \(region.nearby). Без текстуры: \(region.missingTextures) материалов.")
                            }
                            Text("Координаты  \(Int(world.x))   \(Int(world.y))   \(Int(world.z))")
                        }.font(.caption).foregroundStyle(.secondary)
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
                            }.font(.subheadline)
                        }
                        if let gps = world.gps, let distance = gps.distance(from: world) {
                            HStack {
                                Image(systemName: gps.bearing(from: world) == nil ? "circle.fill" : "arrow.up")
                                    .foregroundStyle(.green)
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
                        #if DEBUG && targetEnvironment(simulator)
                        if let changes = world.networkChanges {
                            Text("Смен IP за сеанс — \(changes) · Действий — \(world.sequence)")
                                .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                        }
                        #endif
                    }
                } else {
                    connection
                }
                MapFilesButton(map: localMap, location: .game)
                    .disabled(session.state == nil && session.busy)
                if !session.message.isEmpty { Text(session.message).font(.callout).foregroundStyle(.orange) }
            }.frame(maxWidth: 640, alignment: .leading).padding().frame(maxWidth: .infinity)
        }.scrollDismissesKeyboard(.interactively)
    }

    private var connection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(server.name, systemImage: "server.rack").font(.title2.bold())
            Text(nick).font(.headline).foregroundStyle(.secondary)
            if session.busy {
                HStack { ProgressView(); Text("Подключаемся к серверу…") }
            } else {
                if localMap.assets?.ready != true {
                    Label("Без полного кэша игры часть объектов может отображаться схематично.",
                          systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(.orange)
                }
                TextField("HTTPS-адрес игрового модуля", text: $address)
                    .accessibilityIdentifier("onlineAddress")
                    .textContentType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    .keyboardType(.URL).textFieldStyle(.roundedBorder)
                if address.isEmpty {
                    Text("Укажи адрес модуля iOS, который выдал владелец сервера.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if requiresPassword {
                    Label("Для входа нужен пароль сервера.", systemImage: "lock.fill")
                        .font(.footnote).foregroundStyle(.orange)
                }
                SecureField(requiresPassword ? "Пароль сервера" : "Пароль закрытого сервера (если задан)", text: $serverPassword)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityIdentifier("serverPassword")
                Button {
                    guard let endpoint = RoleplayEndpoint(address), !requiresPassword || !serverPassword.isEmpty else { return }
                    UserDefaults.standard.set(endpoint.url.absoluteString, forKey: key)
                    let pwd = serverPassword
                    serverPassword = ""
                    Task { await session.join(endpoint, nick: nick, password: pwd) }
                } label: {
                    Label("Подключиться", systemImage: "network").frame(maxWidth: .infinity, minHeight: 32)
                }.buttonStyle(.borderedProminent)
                    .disabled(localMap.opening || RoleplayEndpoint(address) == nil || (requiresPassword && serverPassword.isEmpty))
                    .accessibilityIdentifier("connectOnline")
            }
        }
    }

    private var cameraPan: some Gesture {
        DragGesture(minimumDistance: 8)
            .onChanged { value in
                guard followCamera else { return }
                let initial = dragStart ?? orbit ?? CameraOrbit(heading: gestureHeading ?? session.state?.heading ?? 0)
                dragStart = initial
                orbit = initial.dragged(right: Double(value.translation.width), down: Double(value.translation.height))
            }
            .onEnded { _ in dragStart = nil }
    }

    private func playfield(_ world: WorldSnapshot) -> some View {
        let source = MovementContext(world)
        return ZStack {
            OnlineWorldViewport(world: world, freeCamera: freeCamera, followCamera: followCamera, gestureHeading: gestureHeading,
                                orbit: orbit, region: localMap.visibleRegion(for: world), models: localMap.models)
                .ignoresSafeArea()
                .gesture(cameraPan, including: followCamera ? .all : .subviews)
            VStack(spacing: 6) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 5) {
                        Button { panel = .map } label: {
                            Radar(world: world, span: 160)
                                .frame(width: 88, height: 88)
                                .overlay(RoundedRectangle(cornerRadius: 12).stroke(.white.opacity(0.35)))
                        }.buttonStyle(.plain).accessibilityLabel("Открыть карту").accessibilityIdentifier("openWorldMap")
                        if let gps = world.gps, let distance = gps.distance(from: world) {
                            Text("GPS \(distance, specifier: "%.0f") м")
                                .font(.caption.bold().monospacedDigit()).foregroundStyle(.green)
                                .padding(4).background(.black.opacity(0.68), in: Capsule())
                        }
                    }
                    if verticalSizeClass == .compact {
                        feed(world).frame(maxWidth: .infinity)
                    } else { Spacer(minLength: 0) }
                    VStack(alignment: .trailing, spacing: 5) {
                        RoleplayHUD(world: world).frame(width: 148)
                        HStack(spacing: 5) {
                            if orbit != nil {
                                Button { orbit = nil } label: { Image(systemName: "viewfinder") }
                                    .accessibilityLabel("Камера за персонажем")
                            }
                            Button { panel = .chat } label: {
                                Image(systemName: "bubble.left.fill").frame(width: 44, height: 44)
                                    .contentShape(Rectangle())
                            }
                                .accessibilityLabel("Чат").accessibilityIdentifier("onlineChat")
                            Button { panel = .menu } label: {
                                Label("Меню", systemImage: "line.3.horizontal")
                                    .frame(minWidth: 90, minHeight: 44)
                                    .contentShape(Rectangle())
                            }.accessibilityIdentifier("onlineMenu")
                        }.buttonStyle(WorldButtonStyle())
                    }
                }
                if verticalSizeClass != .compact { feed(world) }
                Spacer(minLength: 0)
                HStack(alignment: .bottom, spacing: 8) {
                    if source.mode == .walk || source.mode == .stick {
                        WalkStick(size: controlSize == 0 ? 96 : controlSize == 2 ? 128 : 112) { x, down in
                            updateStick(x: x, down: down, source: source)
                        }
                    } else if source.mode == .buttons {
                        HStack(spacing: 4) {
                            DriveButton("◀", label: "Руль влево") { setDriveButton(.left, $0, source) }
                            DriveButton("▶", label: "Руль вправо") { setDriveButton(.right, $0, source) }
                        }
                    }
                    Spacer(minLength: 0)
                    interactions(world, source: source)
                        .controlSize(controlSize == 0 ? .small : controlSize == 2 ? .large : .regular)
                }.id(source)
            }
            .padding(12)
            .foregroundStyle(.white)
            .font(.subheadline.weight(.semibold))
        }
    }

    @ViewBuilder private func feed(_ world: WorldSnapshot) -> some View {
        VStack(spacing: 2) {
            if !session.message.isEmpty {
                Text(session.message).foregroundStyle(.orange).lineLimit(2)
            } else if let feedback {
                Text(feedback).lineLimit(2).accessibilityIdentifier("actionFeedback")
            } else if localMap.assets == nil {
                Text("Режим схемы · подключи карту в меню").foregroundStyle(.orange)
            } else if localMap.visibleRegion(for: world)?.drawn == 0 {
                Text("В папке нет объектов для этой области").foregroundStyle(.orange)
            } else if localMap.visibleRegion(for: world) == nil {
                Text("Загрузка окружения…")
            }
            if let line = latestLine {
                Text(visibleText(line)).lineLimit(1).accessibilityIdentifier("lastMessage")
            }
        }
        .font(.caption.weight(.medium)).padding(.horizontal, 9).padding(.vertical, 4)
        .background(.black.opacity(latestLine == nil && feedback == nil && session.message.isEmpty &&
                                    (localMap.visibleRegion(for: world)?.drawn ?? 0) > 0 ? 0 : 0.64),
                    in: RoundedRectangle(cornerRadius: 8))
        .allowsHitTesting(false)
    }

    private func interactions(_ world: WorldSnapshot, source: MovementContext) -> some View {
        VStack(alignment: .trailing, spacing: 6) {
            if let drive = world.vehicleControl {
                if drive.vehicleID != nil {
                    HStack {
                        if let seat = drive.seat, seat > 0 { Text("Место \(seat)") }
                        Button("Выйти из машины") { request(.exit) }
                            .disabled(actions.pending || actionInFlight)
                    }
                    if source.mode == .buttons {
                        HStack(spacing: 4) {
                            DriveButton("Тормоз", label: "Тормоз и задний ход") { setDriveButton(.brake, $0, source) }
                            DriveButton("Газ", label: "Газ") { setDriveButton(.gas, $0, source) }
                        }
                    }
                } else {
                    if drive.canEnter {
                        Button("За руль") { request(.enter) }
                            .disabled(actions.pending || actionInFlight)
                    }
                    if drive.canEnterPassenger == true {
                        Button("Пассажиром · G") { request(.passenger) }
                            .disabled(actions.pending || actionInFlight)
                    }
                }
            }
            if world.canKey == true || WorldAction.engine.available(in: world) {
                Menu {
                    if WorldAction.engine.available(in: world) {
                        Button("Двигатель") { request(.engine) }
                    }
                    ForEach(InteractionKey.allCases, id: \.self) { key in
                        if WorldAction.key(key).available(in: world) {
                            Button(key.title) { request(.key(key)) }
                        }
                    }
                } label: {
                    Label("Действия", systemImage: "hand.tap")
                }.disabled(actions.pending || actionInFlight)
                .accessibilityIdentifier("worldActions")
            }
        }
        .buttonStyle(.borderedProminent)
        .tint(Color(white: 0.18))
    }

}

private struct WorldButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(minWidth: 44, minHeight: 44)
            .background(.black.opacity(configuration.isPressed ? 0.9 : 0.70), in: RoundedRectangle(cornerRadius: 9))
            .contentShape(Rectangle())
    }
}

private struct GameChat: View {
    @ObservedObject var session: RoleplaySession
    @Binding var composition: ChatComposition
    @State private var retryRevision: UUID?
    let close: () -> Void
    @AppStorage("ios.chatLines") private var chatLines = 10
    @AppStorage("ios.chatKeyboard") private var keyboard = 0
    @FocusState private var composing: Bool
    @State private var russian = true
    @State private var symbols = false
    @State private var sending = false

    private var lines: [String] {
        Array((session.state?.messages ?? []).suffix(min(20, max(1, chatLines))))
    }

    var body: some View {
        let input = ChatRequest.Draft(composition.text)
        let suggestions = composition.suggestions
        VStack(spacing: 8) {
            ScrollViewReader { reader in
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                            Text(visibleText(line)).font(.callout).frame(maxWidth: .infinity, alignment: .leading)
                        }
                        Color.clear.frame(height: 1).id("bottom")
                    }
                }.onAppear { reader.scrollTo("bottom", anchor: .bottom) }
                 .onChange(of: lines) { _ in reader.scrollTo("bottom", anchor: .bottom) }
                 .scrollDismissesKeyboard(.interactively)
            }
            if !suggestions.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(suggestions, id: \.rawValue) { option in
                            Button {
                                composition.text = option.rawValue
                            } label: {
                                HStack(spacing: 5) {
                                    Text(option.rawValue).bold().foregroundStyle(.orange)
                                    Text(option.title).foregroundStyle(.white)
                                }
                                .font(.subheadline).padding(.horizontal, 10)
                                .frame(height: 34)
                                .background(Color.white.opacity(0.12), in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("chatSuggestion" + option.rawValue)
                            .accessibilityHint("Подставить команду без отправки")
                        }
                    }
                }.frame(height: 36)
            }
            if let warning = input.warning {
                Text(warning).font(.footnote).foregroundStyle(.orange)
                    .accessibilityIdentifier("chatWarning")
            } else if session.chatDelivery.needsConfirmation(for: composition.revision) {
                Text(session.needsRefresh ? "Нет подтверждения. Проверяем связь с сервером…" :
                     "Ответ потерян. Перед повтором проверь чат или результат команды.")
                    .font(.footnote).foregroundStyle(.orange)
                    .accessibilityIdentifier("chatUnconfirmed")
            } else if !session.message.isEmpty {
                Text(session.message).font(.footnote).foregroundStyle(.orange)
            }
            HStack {
                if keyboard == 0 {
                    Button { composing.toggle() } label: {
                        Image(systemName: composing ? "keyboard.chevron.compact.down" : "keyboard")
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .accessibilityLabel(composing ? "Вернуться к клавиатуре Bastion" : "Клавиатура телефона")
                    .accessibilityIdentifier("switchChatKeyboard")
                }
                TextField("Сообщение или /команда", text: $composition.text)
                    .focused($composing).textFieldStyle(.roundedBorder)
                    .submitLabel(.send).onSubmit { send() }.autocorrectionDisabled()
                    .textInputAutocapitalization(.never).accessibilityIdentifier("chatInput")
                Text("\(input.count)/\(ChatRequest.limit)").font(.caption.monospacedDigit())
                    .foregroundStyle(input.warning == nil ? Color.secondary : Color.red)
                    .accessibilityIdentifier("chatCount")
                Button(action: send) { Image(systemName: "paperplane.fill") }
                    .buttonStyle(.borderedProminent).accessibilityLabel("Отправить")
                    .disabled(session.busy || session.needsRefresh || sending || input.message == nil)
            }
            if keyboard == 0 && !composing {
                GameKeyboard(draft: $composition.text, russian: $russian, symbols: $symbols)
            }
        }.padding(.horizontal, 8).padding(.bottom, 8)
            .onAppear { composing = keyboard != 0 }
            .alert("Отправить ещё раз?", isPresented: Binding(
                get: { retryRevision != nil },
                set: { if !$0 { retryRevision = nil } }
            ), presenting: retryRevision) { revision in
                Button("Отправить повторно") { submit(confirmation: revision) }
                Button("Оставить черновик", role: .cancel) {}
            } message: { _ in
                Text("Сервер мог уже принять сообщение или выполнить команду. Повтор может продублировать действие.")
            }
    }

    private func send() {
        guard retryRevision == nil, !session.needsRefresh else { return }
        if session.chatDelivery.needsConfirmation(for: composition.revision) {
            retryRevision = composition.revision
            return
        }
        submit(confirmation: nil)
    }

    private func submit(confirmation: UUID?) {
        guard !sending, !session.busy, !session.needsRefresh,
              session.chatDelivery.permits(composition.revision, confirmation: confirmation),
              let text = ChatRequest.message(composition.text) else { return }
        let submitted = composition.revision
        sending = true
        Task {
            defer { sending = false }
            if await session.chat(text, revision: submitted, confirmation: confirmation), composition.acknowledge(submitted) {
                close()
            }
        }
    }
}

// Only for game chat. Tapping the text field still offers the system editor
// for selection, paste and other languages. Password fields always use iOS.
private struct GameKeyboard: View {
    @Binding var draft: String
    @Binding var russian: Bool
    @Binding var symbols: Bool
    @State private var uppercase = false
    @Environment(\.verticalSizeClass) private var vertical

    private var rows: [String] {
        if symbols { return ["1234567890", "-_+=:;()?!", "@#%&*[]'\""] }
        if russian { return ["йцукенгшщзхъ", "фывапролджэ", "ячсмитьбюё"] }
        return ["qwertyuiop", "asdfghjkl", "zxcvbnm"]
    }

    var body: some View {
        VStack(spacing: 4) {
            ForEach(rows, id: \.self) { row in
                HStack(spacing: 3) {
                    ForEach(Array(row), id: \.self) { character in
                        let label = uppercase ? String(character).uppercased() : String(character)
                        key(label) { append(label) }
                    }
                }
            }
            HStack(spacing: 3) {
                key(russian ? "EN" : "РУ") { russian.toggle(); symbols = false }
                key(symbols ? (russian ? "АБВ" : "ABC") : "123") { symbols.toggle() }
                key("⇧", active: uppercase) { uppercase.toggle() }.accessibilityLabel("Верхний регистр")
                key("/") { append("/") }
                key("Пробел", width: 75) { append(" ") }
                key(",") { append(",") }
                key(".") { append(".") }
                key("⌫", width: 42) { if !draft.isEmpty { draft.removeLast() } }
                    .accessibilityLabel("Стереть символ")
            }
        }.frame(maxWidth: 800)
    }

    private func key(_ title: String, active: Bool = false, width: CGFloat = 0,
                     action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.body.weight(.medium)).lineLimit(1).minimumScaleFactor(0.65)
                .frame(minWidth: width, maxWidth: .infinity, minHeight: vertical == .compact ? 34 : 43)
                .background(active ? Color.orange : Color.white.opacity(0.16), in: RoundedRectangle(cornerRadius: 5))
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
            .accessibilityIdentifier("chatKey_" + title.lowercased())
    }

    private func append(_ text: String) {
        draft += text
        uppercase = false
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
        Text(title).padding(.horizontal, 12).frame(minWidth: 48, minHeight: 48)
            .background(pressed ? Color.orange : Color.black.opacity(0.65))
            .cornerRadius(8).accessibilityLabel(label)
            .gesture(DragGesture(minimumDistance: 0).updating($pressed) { _, state, _ in state = true })
            .onChange(of: pressed) { changed($0) }
            .onDisappear { if pressed { changed(false) } }
    }
}

private struct WalkStick: View {
    let size: CGFloat
    let changed: (Double, Double) -> Void
    @GestureState private var touch: CGSize = .zero
    var body: some View {
        ZStack {
            Circle().fill(.black.opacity(0.32)).overlay(Circle().strokeBorder(.orange, lineWidth: 2))
            Circle().fill(.orange).frame(width: 36,height: 36)
                .offset(x: touch.width * size * 0.27, y: touch.height * size * 0.27)
        }.frame(width: size, height: size)
            .contentShape(Circle())
            .gesture(DragGesture(minimumDistance: 0)
                .updating($touch) { value, state, _ in
                    let x = 2 * value.location.x / size - 1
                    let y = 2 * value.location.y / size - 1
                    let scale = max(1,hypot(x,y))
                    state = CGSize(width:x/scale,height:y/scale)
                })
            .onChange(of: touch) { value in
                changed(Double(value.width), Double(value.height))
            }
            .onDisappear { changed(0, 0) }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Джойстик движения")
            .accessibilityIdentifier("onlineStick")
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
    private static let icons: [String: UIImage] = {
        var images: [String: UIImage] = [:]
        for icon in ["cash", "hp", "armor"] {
            if let path = Bundle.main.path(forResource: icon, ofType: "png", inDirectory: "ui/hud") {
                images[icon] = UIImage(contentsOfFile: path)
            }
        }
        return images
    }()

    var body: some View {
        VStack(spacing: 0) {
            meter("Здоровье", icon: "hp", fallback: "❤️", amount: world.health,
                  tint: Color(red: 229/255, green: 72/255, blue: 77/255))
            if let armour = world.armour, armour.isFinite, armour > 0 {
                meter("Броня", icon: "armor", fallback: "🛡️", amount: armour,
                      tint: Color(red: 110/255, green: 168/255, blue: 1))
            }
            if let money = world.money {
                HStack(spacing: 8) {
                    iconImage("cash", fallback: "💵")
                    Text("$\(money.formatted(.number.locale(Locale(identifier: "ru_RU"))))")
                        .monospacedDigit().foregroundStyle(money < 0 ? Color.red : Color.green)
                        .lineLimit(1).minimumScaleFactor(0.7)
                    Spacer(minLength: 0)
                }.frame(height: 22)
            }
        }.padding(10).foregroundStyle(.white)
            .background(Color(red: 0.11, green: 0.12, blue: 0.15), in: RoundedRectangle(cornerRadius: 12))
    }

    private func iconImage(_ icon: String, fallback: String) -> some View {
        Group {
            if let image = Self.icons[icon] {
                Image(uiImage: image).resizable().scaledToFit()
            } else {
                Text(fallback).font(.system(size: 13))
            }
        }.frame(width: 18, height: 18)
    }

    private func meter(_ title: String, icon: String, fallback: String, amount: Double?, tint: Color) -> some View {
        let value = amount.flatMap { $0.isFinite ? $0 : nil }
        let number = value.map { String(format: "%.0f", $0) } ?? "—"
        return HStack(spacing: 8) {
            iconImage(icon, fallback: fallback)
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

private struct WorldMapView: View {
    let world: WorldSnapshot

    var body: some View {
        // Interior coordinates and outdoor coordinates are different spaces.
        // Discard both the camera and any active gesture when switching spaces.
        InteractiveWorldMap(world: world).id(world.usesOutdoorMap)
    }
}

private struct InteractiveWorldMap: View {
    let world: WorldSnapshot
    @State private var focus = MapFocus.player()
    @State private var detail: UIImage?

    var body: some View {
        GeometryReader { proxy in
            let bar = min(50, proxy.size.height * 0.4)
            let note: CGFloat = world.usesOutdoorMap ? 0 : min(24, proxy.size.height * 0.15)
            let size = CGSize(width: max(1, proxy.size.width),
                              height: max(1, proxy.size.height - bar - note))
            let drawing = MapViewport.drawingSize(in: size)
            let map = focus.viewport(for: world, in: drawing)
            VStack(spacing: 0) {
                if !world.usesOutdoorMap {
                    Text("Обзор мира · позиция в помещении скрыта")
                        .font(.caption).lineLimit(1).minimumScaleFactor(0.65)
                        .frame(width: size.width, height: note)
                }
                Radar(world: world, span: map.span, focus: map.center, detail: detail)
                    .frame(width: size.width, height: size.height)
                    .clipped()
                    .overlay {
                        MapGestures(viewport: map) { focus = .manual($0) }
                            .frame(width: drawing.width, height: drawing.height)
                    }
                controls(map, in: drawing, height: bar)
                    .frame(width: size.width, height: bar)
                    .background(.ultraThinMaterial)
            }
        }
        .task {
            // Keep the 3072 px image only while the full map is on screen.
            guard detail == nil else { return }
            let image = await Task.detached(priority: .userInitiated) {
                Radar.loadArtwork(maxPixels: 3072)
            }.value
            if !Task.isCancelled { detail = image }
        }
        .onDisappear { detail = nil }
    }

    private func zoom(_ map: MapViewport, factor: Double, in size: CGSize) {
        focus = focus.zoomed(from: map, factor: factor, in: size)
    }

    private func controls(_ map: MapViewport, in size: CGSize, height: CGFloat) -> some View {
        let side = min(44, height, size.width / 7)
        let wide = size.width >= 380
        return HStack(spacing: 0) {
            Button { zoom(map, factor: 0.5, in: size) } label: {
                Image(systemName: "minus").frame(width: side, height: side)
            }
            .accessibilityLabel("Отдалить")
            .disabled(map.span >= BastionMapProjection.extent)
            Text(map.scaleTitle)
                .font(.caption.monospacedDigit())
                .frame(minWidth: side * 1.4)
                .accessibilityIdentifier("mapSpan")
            Button { zoom(map, factor: 2, in: size) } label: {
                Image(systemName: "plus").frame(width: side, height: side)
            }
            .accessibilityLabel("Приблизить")
            .disabled(map.span <= MapViewport.minimumSpan)
            Spacer(minLength: 0)
            Button { focus = .manual(.overview) } label: {
                if wide {
                    Text("Весь мир").padding(.horizontal, 8).frame(height: side)
                } else {
                    Image(systemName: "globe").frame(width: side, height: side)
                }
            }
            .accessibilityLabel("Весь мир")
            if MapViewport.route(for: world, in: size) != nil {
                Button { focus = .route } label: {
                    if size.width >= 600 {
                        Label("Показать цель GPS", systemImage: "flag.fill")
                            .padding(.horizontal, 8).frame(height: side)
                    } else {
                        Image(systemName: "flag.fill").frame(width: side, height: side)
                    }
                }
                .accessibilityLabel("Показать цель GPS")
            }
            if world.usesOutdoorMap {
                Button {
                    focus = .player()
                } label: {
                    Image(systemName: "location.fill").frame(width: side, height: side)
                }
                .accessibilityLabel("К персонажу")
            }
        }
        .buttonStyle(.borderless)
        .font(.subheadline)
        .lineLimit(1)
        .minimumScaleFactor(0.65)
    }
}

// iOS 16's MagnificationGesture does not expose the pinch midpoint.
private struct MapGestures: UIViewRepresentable {
    let viewport: MapViewport
    let changed: (MapViewport) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UIView {
        let surface = UIView()
        surface.isMultipleTouchEnabled = true
        let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.move(_:)))
        pan.maximumNumberOfTouches = 1
        let pinch = UIPinchGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.move(_:)))
        pan.delegate = context.coordinator
        pinch.delegate = context.coordinator
        surface.addGestureRecognizer(pan)
        surface.addGestureRecognizer(pinch)
        return surface
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.parent = self
    }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: MapGestures
        private var start: (map: MapViewport, point: CGPoint, size: CGSize)?
        private weak var active: UIGestureRecognizer?

        init(_ parent: MapGestures) { self.parent = parent }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            gestureRecognizer.view === other.view
        }

        @objc func move(_ gesture: UIGestureRecognizer) {
            guard let surface = gesture.view else { return }
            let size = surface.bounds.size
            let pinch = gesture as? UIPinchGestureRecognizer
            let point = gesture.location(in: surface)
            switch gesture.state {
            case .began:
                if active is UIPinchGestureRecognizer && pinch == nil { return }
                active = gesture
                start = (parent.viewport, point, size)
                pinch?.scale = 1
            case .changed:
                guard active === gesture, let start, size == start.size,
                      gesture.numberOfTouches == (pinch == nil ? 1 : 2) else { return }
                let map = start.map.moved(in: size, from: start.point, to: point, zoom: pinch?.scale ?? 1)
                parent.changed(map)
            default:
                // A lifting finger changes the midpoint. Keep the last two-finger sample.
                if active === gesture {
                    active = nil
                    start = nil
                }
            }
        }
    }
}

private struct Radar: View {
    let world: WorldSnapshot
    let span: Double
    var focus: CGPoint? = nil

    var detail: UIImage? = nil
    fileprivate static let artwork = loadArtwork(maxPixels: 2048)

    nonisolated static func loadArtwork(maxPixels: Int) -> UIImage? {
        guard let url = Bundle.main.url(forResource: "preview", withExtension: "png"),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0,
                  [kCGImageSourceCreateThumbnailFromImageAlways: true,
                   kCGImageSourceThumbnailMaxPixelSize: maxPixels,
                   kCGImageSourceShouldCacheImmediately: true] as CFDictionary),
              thumbnail.width == thumbnail.height else { return nil }
        return UIImage(cgImage: thumbnail)
    }

    var body: some View {
        Canvas { ctx, size in
            let screenCenter = CGPoint(x: size.width/2, y: size.height/2)
            let drawing = focus == nil ? size : MapViewport.drawingSize(in: size)
            let scale = min(drawing.width, drawing.height) / CGFloat(span)
            guard scale.isFinite, scale > 0 else { return }
            let image = detail ?? Self.artwork
            let showMap = (world.usesOutdoorMap || focus != nil) && image != nil
            let focusX = focus.map { Double($0.x) } ?? world.x
            let focusY = focus.map { Double($0.y) } ?? world.y
            func project(_ x: Double, _ y: Double) -> CGPoint {
                CGPoint(x:screenCenter.x+CGFloat(x-focusX)*scale,
                        y:screenCenter.y-CGFloat(y-focusY)*scale)
            }
            let center = project(world.x,world.y)
            let step = scale * 20
            if showMap, let artwork = image {
                let origin = project(BastionMapProjection.minimum,BastionMapProjection.maximum)
                let side = CGFloat(BastionMapProjection.extent)*scale
                ctx.draw(Image(uiImage: artwork), in: CGRect(x:origin.x,y:origin.y,width:side,height:side))
            }
            // Interior coordinates are unrelated to the outdoor map.
            if focus != nil && !world.usesOutdoorMap { return }
            let gridStep = min(size.width,size.height)/8
            for i in -4...4 {
                let d = CGFloat(i)*gridStep
                var grid = Path()
                grid.move(to: CGPoint(x: center.x+d,y: 0)); grid.addLine(to: CGPoint(x: center.x+d,y: size.height))
                grid.move(to: CGPoint(x: 0,y: center.y+d)); grid.addLine(to: CGPoint(x: size.width,y: center.y+d))
                if !showMap { ctx.stroke(grid, with: .color(.white.opacity(0.12))) }
            }
            let showNames = focus != nil && span <= 600
            var layout = MapLabelLayout(size: size)
            var labels: [(name: String, point: CGPoint)] = []
            if showNames {
                layout.reserve(center, radius: 11)
                layout.reserve(CGPoint(x: screenCenter.x, y: 12), radius: 12)
            }
            for vehicle in world.nearestVehicles {
                guard let point = LocalWorldPoint(vehicle: vehicle, relativeTo: world) else { continue }
                let px = center.x + CGFloat(point.x)*step/20
                let py = center.y + CGFloat(point.z)*step/20
                if showNames { layout.reserve(CGPoint(x: px, y: py), radius: 5) }
                ctx.fill(Path(roundedRect: CGRect(x:px-4,y:py-3,width:8,height:6),cornerRadius:1),with:.color(.yellow))
            }
            for other in world.nearby {
                guard LocalWorldPoint(player: other, relativeTo: world) != nil else { continue }
                let px = center.x + CGFloat(other.x - world.x)*step/20
                let py = center.y - CGFloat(other.y - world.y)*step/20
                ctx.fill(Path(ellipseIn: CGRect(x:px-3,y:py-3,width:6,height:6)),with:.color(.cyan))
                if showNames {
                    let point = CGPoint(x: px, y: py)
                    layout.reserve(point, radius: 4)
                    if CGRect(origin: .zero, size: size).contains(point) {
                        labels.append((other.displayName, point))
                    }
                }
            }
            func marker(_ offset: (east: Double, north: Double)) -> CGPoint {
                let dx = offset.east * Double(scale), dy = -offset.north * Double(scale)
                // A panned map has a different origin. Let the canvas clip the true line.
                if focus != nil { return CGPoint(x: center.x + CGFloat(dx), y: center.y + CGFloat(dy)) }
                let delta = BastionMapProjection.radarOffset(dx: dx, dy: dy,
                    halfWidth: Double(screenCenter.x) - 10, halfHeight: Double(screenCenter.y) - 10)
                return CGPoint(x: center.x + CGFloat(delta.x), y: center.y + CGFloat(delta.y))
            }
            if let gps = world.gps, let offset = gps.offset(from: world) {
                let target = marker(offset)
                if showNames { layout.reserve(target, radius: 6) }
                var path = Path()
                path.move(to: center); path.addLine(to: target)
                ctx.stroke(path, with: .color(.green.opacity(0.7)), style: StrokeStyle(lineWidth: 1.5, dash: [4,4]))
                ctx.fill(Path(ellipseIn: CGRect(x:target.x-5,y:target.y-5,width:10,height:10)),with:.color(.green))
            }
            for checkpoint in [world.checkpoint, world.raceCheckpoint].compactMap({ $0 }) {
                guard let delta = checkpoint.waypoint.offset(from: world),
                      checkpoint.distance(from: world) != nil else { continue }
                let target = marker(delta)
                let radius = min(18,max(4,CGFloat(checkpoint.radius)*step/20))
                if showNames { layout.reserve(target, radius: radius + 1) }
                ctx.stroke(Path(ellipseIn: CGRect(x:target.x-radius,y:target.y-radius,width:radius*2,height:radius*2)),
                           with:.color(.red),lineWidth:2)
            }
            if let yaw = PlayerOrientation.radians(world.heading) {
                let forward = CGPoint(x: -CGFloat(sin(yaw)), y: -CGFloat(cos(yaw)))
                func arrowPoint(_ distance: CGFloat, _ side: CGFloat) -> CGPoint {
                    CGPoint(x: center.x + forward.x * distance - forward.y * side,
                            y: center.y + forward.y * distance + forward.x * side)
                }
                var arrow = Path()
                arrow.move(to: arrowPoint(10, 0))
                arrow.addLine(to: arrowPoint(-7, 7))
                arrow.addLine(to: arrowPoint(-4, 0))
                arrow.addLine(to: arrowPoint(-7, -7))
                arrow.closeSubpath()
                ctx.fill(arrow, with: .color(.orange))
                ctx.stroke(arrow, with: .color(.white), lineWidth: 1.5)
            } else {
                ctx.fill(Path(ellipseIn: CGRect(x:center.x-5,y:center.y-5,width:10,height:10)),with:.color(.orange))
            }
            for label in labels {
                let text = ctx.resolve(Text(label.name).font(.caption2.bold()).foregroundColor(.white))
                let measured = text.measure(in: CGSize(width: 4096, height: 256))
                guard let frame = layout.place(at: label.point, text: measured) else { continue }
                ctx.fill(Path(roundedRect: frame, cornerRadius: 5), with: .color(.black.opacity(0.76)))
                ctx.draw(text, at: CGPoint(x: frame.midX, y: frame.midY))
            }
            ctx.draw(Text("С").font(.caption.bold()).foregroundColor(.white),at:CGPoint(x:screenCenter.x,y:12))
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
private final class FreeCameraView {
    weak var view: SCNView?

    @MainActor func movement(_ input: WalkIntent) -> WalkIntent? {
        guard let camera = view?.pointOfView else { return nil }
        let right = camera.presentation.simdWorldTransform.columns.0
        return input.projected(rightX: Double(right.x), rightZ: Double(right.z))
    }
}

private struct OnlineWorldViewport: UIViewRepresentable {
    let world: WorldSnapshot
    let freeCamera: FreeCameraView
    let followCamera: Bool
    let gestureHeading: Double?
    let orbit: CameraOrbit?
    let region: BastionMapRegion?
    let models: [StreamedModel: SCNNode]

    var rendering = RenderSettings()

    func makeCoordinator() -> SceneModel { SceneModel(followCamera: followCamera) }

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView()
        view.scene = context.coordinator.scene
        view.pointOfView = context.coordinator.camera
        view.backgroundColor = UIColor(red: 0.08, green: 0.10, blue: 0.13, alpha: 1)
        rendering.apply(to: view)
        view.allowsCameraControl = !followCamera
        if !followCamera { freeCamera.view = view }
        view.defaultCameraController.interactionMode = .orbitTurntable
        view.defaultCameraController.target = SCNVector3(0, 0, 0)
        view.accessibilityLabel = "Игроки, транспорт и цели на трёхмерной схеме"
        view.accessibilityIdentifier = "onlineWorld3D"
        return view
    }

    func updateUIView(_ uiView: SCNView, context: Context) {
        rendering.apply(to: uiView)
        context.coordinator.update(world, gestureHeading: gestureHeading, orbit: orbit, region: region, models: models)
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
        private var carSources: [Int: SCNNode] = [:]
        private var carPaint: [Int: VehiclePaint] = [:]
        private var playerSources: [ObjectIdentifier: SCNNode] = [:]
        private var strides: [ObjectIdentifier: WalkingPhase] = [:]
        private var boarding: [ObjectIdentifier: BoardingState] = [:]
        private var previousWorld: Int?
        private var previousInterior: Int?
        private var previousDriver: Int?
        private var previousPosition: (Double, Double, Double)?

        private let followCamera: Bool

        init(followCamera: Bool) {
            self.followCamera = followCamera
            scene.background.contents = UIColor(red: 0.08, green: 0.10, blue: 0.13, alpha: 1)
            camera.camera = SCNCamera()
            camera.camera?.usesOrthographicProjection = !followCamera
            camera.camera?.fieldOfView = 65
            if followCamera { camera.camera?.zNear = 0.05 }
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

        private func cameraContact(from focus: SCNVector3, to desired: SCNVector3) -> Float? {
            guard let geometry = placedModels else { return nil }
            let start = geometry.convertPosition(focus, from: scene.rootNode)
            let end = geometry.convertPosition(desired, from: scene.rootNode)
            let options: [String: Any] = [
                SCNHitTestOption.backFaceCulling.rawValue: false,
                SCNHitTestOption.searchMode.rawValue: SCNHitTestSearchMode.closest.rawValue
            ]
            guard let hit = geometry.hitTestWithSegment(from: start, to: end, options: options).first else {
                return nil
            }
            let contact = hit.worldCoordinates
            return simd_length(SIMD3<Float>(contact.x - focus.x, contact.y - focus.y, contact.z - focus.z))
        }

        func update(_ world: WorldSnapshot, gestureHeading: Double?, orbit: CameraOrbit?, region: BastionMapRegion?, models: [StreamedModel: SCNNode]) {
            let gps = world.gps.flatMap { LocalWorldPoint(waypoint: $0, relativeTo: world) }
            gpsMarker.isHidden = gps == nil
            if let gps { gpsMarker.position = SCNVector3(gps.x, gps.y + 0.6, gps.z) }
            updateRing(checkpointRing, world.checkpoint, world: world)
            updateRing(raceRing, world.raceCheckpoint, world: world)
            guard world.x.isFinite, world.y.isFinite, world.z.isFinite else { return }
            let selected = (region?.drawn ?? 0) > 0 ? region?.node : nil
            if placedModels !== selected {
                placedModels?.removeFromParentNode()
                placedModels = selected
                if let selected { scene.rootNode.addChildNode(selected) }
            }
            let sceneChanged = previousInterior != world.interior || previousWorld != world.virtualWorld
            let teleported = sceneChanged || previousDriver != world.vehicleControl?.vehicleID || (previousPosition.map {
                hypot(hypot(world.x - $0.0, world.y - $0.1), world.z - $0.2) > 10
            } ?? true)
            previousWorld = world.virtualWorld
            previousInterior = world.interior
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
            if let heading = PlayerOrientation.radians(world.heading) {
                let delta = heading - own.eulerAngles.y
                own.eulerAngles.y += atan2(sin(delta), cos(delta))
            }
            SCNTransaction.commit()
            let streamedIDs = Set(world.nearestVehicles.map(\.id))
            let driving = world.vehicleControl?.vehicleID.map { streamedIDs.contains($0) } ?? false
            if followCamera {
                let yaw = PlayerOrientation.radians(orbit?.heading ?? gestureHeading) ?? own.eulerAngles.y
                let angle = Float(orbit?.elevation ?? (driving ? 20 : 16)) * .pi / 180
                let radius: Float = driving ? 10.5 : 4.7
                let distance = radius * cos(angle)
                func position(_ offset: FollowCameraOffset) -> SCNVector3 {
                    SCNVector3(offset.back * sin(yaw), offset.focusHeight + offset.up, offset.back * cos(yaw))
                }
                let desired = FollowCameraOffset(back: distance, up: radius * sin(angle))
                let resolved = desired.resolved(driving: driving) { ray in
                    cameraContact(from: SCNVector3(0, ray.focusHeight, 0), to: position(ray))
                }
                camera.position = position(resolved)
                camera.look(at: SCNVector3(0, resolved.focusHeight, 0))
            }
            setBody(own, prototype: world.skin.flatMap { models[.pedestrian($0)] }, local: true)
            walk(own, x: world.x, y: world.y, reset: teleported, inVehicle: world.vehicleControl?.vehicleID != nil)
            updateBody(own, x: world.x, y: world.y, z: world.z, vehicle: world.vehicleControl?.vehicleID,
                       inside: driving, reset: sceneChanged, yaw: own.eulerAngles.y)
            var seen = Set<String>()
            for player in world.nearby {
                guard let point = LocalWorldPoint(player: player, relativeTo: world),
                      seen.insert(player.displayName).inserted else { continue }
                let target = SCNVector3(point.x, point.y, point.z)
                let existing = others[player.displayName]
                let node = existing ?? SCNNode()
                if existing == nil {
                    let plate = nameplate(player.displayName)
                    plate.name = "plate"
                    node.addChildNode(plate)
                    scene.rootNode.addChildNode(node)
                    others[player.displayName] = node
                }
                setBody(node, prototype: player.skin.flatMap { models[.pedestrian($0)] }, local: false)
                let insideCar = player.vehicleID.map { streamedIDs.contains($0) } ?? false
                walk(node, x: player.x, y: player.y, reset: teleported, inVehicle: player.vehicleID != nil)
                let crossing = updateBody(node, x: player.x, y: player.y, z: player.z ?? world.z,
                                          vehicle: player.vehicleID, inside: insideCar, reset: sceneChanged,
                                          yaw: PlayerOrientation.radians(player.heading) ?? node.eulerAngles.y)
                SCNTransaction.begin()
                SCNTransaction.animationDuration = teleported || existing == nil || crossing ? 0 : 0.20
                node.position = target
                if let heading = PlayerOrientation.radians(player.heading) {
                    let delta = heading-node.eulerAngles.y
                    node.eulerAngles.y += atan2(sin(delta),cos(delta))
                }
                node.childNode(withName:"plate",recursively:false)?.position.y = insideCar ? 2.2 : 1.05
                SCNTransaction.commit()
            }
            for name in Array(others.keys) where !seen.contains(name) {
                if let node = others.removeValue(forKey: name) {
                    playerSources.removeValue(forKey: ObjectIdentifier(node))
                    strides.removeValue(forKey: ObjectIdentifier(node))
                    boarding.removeValue(forKey: ObjectIdentifier(node))
                    node.removeFromParentNode()
                }
            }
            var visibleCars = Set<Int>()
            for car in world.nearestVehicles {
                guard let p = LocalWorldPoint(vehicle: car, relativeTo: world),
                      visibleCars.insert(car.id).inserted else { continue }
                // Pool IDs can be reused after a vehicle is destroyed.
                let paint = car.paint
                if let old = cars[car.id], (old.name != String(car.model) || carSources[car.id] !== models[.vehicle(car.model)] || carPaint[car.id] != paint) {
                    old.removeFromParentNode()
                    cars.removeValue(forKey: car.id)
                }
                let existing = cars[car.id]
                let node: SCNNode
                if let existing { node = existing }
                else if let prototype = models[.vehicle(car.model)] {
                    node = SCNNode()
                    node.name = String(car.model)
                    let body = prototype.clone()
                    paint.apply(to: body)
                    node.addChildNode(body)
                } else { node = vehicleModel(model: car.model, primary: paint.primary) }
                if existing == nil {
                    carPaint[car.id] = paint
                    scene.rootNode.addChildNode(node)
                    carSources[car.id] = models[.vehicle(car.model)]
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
                carSources.removeValue(forKey: id)
                carPaint.removeValue(forKey: id)
                cars.removeValue(forKey: id)?.removeFromParentNode()
            }
        }

        @discardableResult
        private func updateBody(_ node: SCNNode, x: Double, y: Double, z: Double,
                                vehicle: Int?, inside: Bool, reset: Bool, yaw: Float) -> Bool {
            let key = ObjectIdentifier(node)
            let step = boarding[key, default: BoardingState()].update(
                x: x, y: y, z: z, vehicle: vehicle, visible: inside, reset: reset)
            guard let body = node.childNode(withName: "body", recursively: false) else { return false }
            let actionKey = "seatTransition"
            let active = body.action(forKey: actionKey) != nil
            if !reset && step == nil && active && inside == (vehicle != nil) { return false }
            if active { body.removeAction(forKey: actionKey) }
            body.isHidden = inside && step == nil
            guard let step else {
                if active {
                    body.position = SCNVector3Zero
                    body.opacity = 1
                    if let morph = body.childNode(withName: "stride", recursively: true)?.morpher,
                       morph.targets.count > 16 { morph.setWeight(0, forTargetAt: 16) }
                }
                return false
            }

            // Animate the visual child only. Keep the network origin, camera
            // and nameplate attached to the confirmed server position.
            let delta = SCNVector3(Float(step.east), Float(step.up), Float(step.south))
            // The new peer heading may not have been applied to its node yet.
            let start = SCNVector3(cos(yaw) * delta.x - sin(yaw) * delta.z, delta.y,
                                   sin(yaw) * delta.x + cos(yaw) * delta.z)
            body.position = start
            body.opacity = step.entering ? 1 : 0
            let pose = SCNAction.customAction(duration: step.duration) { target, elapsed in
                let t = min(1, Double(elapsed) / step.duration)
                let progress = t * t * (3 - 2 * t)
                let bend = step.entering ? progress : 1 - progress
                let remaining = Float(1 - progress)
                SCNTransaction.begin()
                SCNTransaction.disableActions = true
                target.position = SCNVector3(start.x * remaining, start.y * remaining, start.z * remaining)
                target.opacity = CGFloat(min(1, (1 - bend) * 3))
                if let rig = target.childNode(withName: "stride", recursively: true)?.morpher,
                   rig.targets.count > 16 {
                    rig.setWeight(CGFloat(bend), forTargetAt: 16)
                }
                SCNTransaction.commit()
            }
            body.runAction(.sequence([pose, .run { target in
                target.isHidden = step.entering
                target.position = SCNVector3Zero
                target.opacity = 1
                if let rig = target.childNode(withName: "stride", recursively: true)?.morpher,
                   rig.targets.count > 16 { rig.setWeight(0, forTargetAt: 16) }
            }]), forKey: actionKey)
            return true
        }

        private func walk(_ node: SCNNode, x: Double, y: Double, reset: Bool, inVehicle: Bool) {
            let key = ObjectIdentifier(node)
            guard let change = strides[key, default: WalkingPhase()].update(x: x, y: y, reset: reset, inVehicle: inVehicle),
                  let part = node.childNode(withName: "stride", recursively: true),
                  let morph = part.morpher else { return }
            if !inVehicle, let body = node.childNode(withName: "body", recursively: false),
               body.action(forKey: "seatTransition") != nil {
                body.removeAction(forKey: "seatTransition")
                body.position = SCNVector3Zero
                body.opacity = 1
            }
            part.removeAction(forKey: "settle")
            let count = morph.targets.count
            guard case .step = change, let gait = strides[key] else {
                SCNTransaction.begin()
                SCNTransaction.disableActions = true
                for i in 0..<count { morph.setWeight(0, forTargetAt: i) }
                SCNTransaction.commit()
                return
            }
            // Traverse intermediate poses even when a remote snapshot spans half a stride.
            let step = SCNAction.customAction(duration: gait.duration) { target, elapsed in
                guard let rig = target.morpher else { return }
                let sample = gait.sample(fraction: Double(elapsed) / gait.duration)
                let blend = count >= 16 ? sample.blend : 0
                SCNTransaction.begin()
                SCNTransaction.disableActions = true
                for i in 0..<count {
                    let weight = WalkingPhase.weight(i, phase: sample.phase, runBlend: blend)
                    if rig.weight(forTargetAt: i) != CGFloat(weight) {
                        rig.setWeight(CGFloat(weight), forTargetAt: i)
                    }
                }
                SCNTransaction.commit()
            }
            part.runAction(.sequence([step, .wait(duration: gait.settleDelay - gait.duration), .run { target in
                SCNTransaction.begin()
                SCNTransaction.animationDuration = 0.16
                for i in 0..<count { target.morpher?.setWeight(0, forTargetAt: i) }
                SCNTransaction.commit()
            }]), forKey: "settle")
        }

        private func setBody(_ node: SCNNode, prototype: SCNNode?, local: Bool) {
            let key = ObjectIdentifier(node)
            let old = node.childNode(withName: "body", recursively: false)
            guard old == nil || playerSources[key] !== prototype else { return }
            let color = local ? UIColor(red: 0.79, green: 0.64, blue: 0.29, alpha: 1)
                              : UIColor(red: 0.22, green: 0.72, blue: 0.82, alpha: 1)
            let body = SCNNode()
            body.addChildNode(prototype?.clone() ?? avatar(color: color))
            // SceneKit clones may share geometry. Keep player weights independent.
            if let part = body.childNode(withName: "stride", recursively: true),
               let targets = part.morpher?.targets {
                let morph = SCNMorpher()
                morph.targets = targets
                morph.calculationMode = .normalized
                part.morpher = morph
            }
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

        private func vehicleModel(model: Int, primary: UInt32?) -> SCNNode {
            let root = SCNNode()
            root.name = String(model)
            let kind = VehicleSilhouette(model: model)
            let paint = primary.map(VehiclePaint.paintColor) ?? UIColor(red: 0.73, green: 0.54, blue: 0.24, alpha: 1)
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
