import SwiftUI
import SceneKit
import simd
import UIKit
import WebKit
import ImageIO

@MainActor
final class RoleplaySession: ObservableObject {
    private(set) var stream = WorldStream()
    private(set) var roadSpeed = RoadSpeed()
    private(set) var traffic = RoadTraffic()
    private(set) var pollClock = WorldPollClock()
    private(set) var pollInterval: TimeInterval = 1
    @Published var state: WorldSnapshot? {
        didSet {
            stream = WorldStream(state)
            if oldValue?.virtualWorld != state?.virtualWorld || oldValue?.interior != state?.interior ||
                oldValue?.vehicleControl?.seat != state?.vehicleControl?.seat {
                roadSpeed = RoadSpeed()
            }
            roadSpeed.observe(stream.currentCar, at: stream.sampledAt)
            traffic.observe(active ? state : nil, stream: stream, at: stream.sampledAt)
            pollInterval = state?.pollInterval ?? 1
            if let state, let oldValue, state.startsNewView(after: oldValue) {
                controls.invalidate()
                viewID = UUID()
            }
            if state?.messages != oldValue?.messages || state?.messageStyles != oldValue?.messageStyles {
                updateChat()
            }
        }
    }
    private(set) var chatHistory: [ChatLine] = []

    private func updateChat() {
        chatHistory = state?.chatHistory ?? []
    }

    @Published var message = ""
    @Published private(set) var busy = false
    @Published private(set) var recovery = SessionResume.playing
    private(set) var active = false
    private var api: RoleplayAPI?
    private var token: String?
    private var generation = UUID()
    @Published private(set) var controls = ControlCycle()
    @Published private(set) var viewID = UUID()
    @Published private(set) var needsRefresh = false {
        didSet {
            if needsRefresh && !oldValue { controls.invalidate() }
        }
    }

    func finishControlReset() { controls.finishReset() }
    func invalidateLayoutTouches() { controls.invalidate() }
    @Published private(set) var chatDelivery = ChatDelivery()
    @Published private(set) var sentChat = SentChatHistory()

    #if DEBUG && targetEnvironment(simulator)
    // Only the offline simulator scenarios have scripted action replies. Use the
    // normal generation, delivery, draft and state handling after the request.
    private var boardingRefresh: WorldSnapshot?

    func changeBusDuringPress() {
        let env = ProcessInfo.processInfo.environment
        guard let run = env["BASTION_UI_RUN"], env["BASTION_UI_HOLD_BUS"] == run,
              env["BASTION_UI_BUS"] == run, api == nil, token == nil,
              state?.vehicleControl?.passengerTarget == 46,
              let source = env["BASTION_UI_WORLD"],
              var json = (try? JSONSerialization.jsonObject(with: Data(source.utf8))) as? [String: Any],
              var drive = json["drive"] as? [String: Any] else { return }
        drive["passengerTarget"] = 47
        json["drive"] = drive
        guard let data = try? JSONSerialization.data(withJSONObject: json),
              let updated = try? JSONDecoder().decode(WorldSnapshot.self, from: data) else { return }
        state = updated
    }

    private func boardingReply(_ command: DriveRequest) -> (() async throws -> WorldSnapshot)? {
        let env = ProcessInfo.processInfo.environment
        guard let run = env["BASTION_UI_RUN"], env["BASTION_UI_BUS"] == run,
              let state, let control = state.vehicleControl, command.sequence == state.sequence + 1,
              let snapshot = env["BASTION_UI_WORLD"],
              var json = (try? JSONSerialization.jsonObject(with: Data(snapshot.utf8))) as? [String: Any]
        else { return nil }

        let rejected = command.action == "enter_passenger" && control.passengerTarget == 46
        let riding: Bool
        switch (command.action, command.expectedVehicleID, control.vehicleID) {
        case ("enter_passenger", 46?, nil) where rejected: riding = false
        case ("enter_passenger", 47?, nil) where control.passengerTarget == 47: riding = true
        case ("exit", nil, 47?): riding = false
        default: return nil
        }
        var drive: [String: Any] = ["canEnter": false, "canEnterPassenger": !riding, "canControl": false]
        if riding {
            drive["vehicleID"] = 47
            drive["seat"] = 1
        } else {
            drive["passengerTarget"] = 47
        }
        json["drive"] = drive
        json["canMove"] = !riding
        json["sequence"] = rejected ? state.sequence : command.sequence
        guard let data = try? JSONSerialization.data(withJSONObject: json) else { return nil }
        return { [weak self] in
            try await Task.sleep(nanoseconds: 200_000_000)
            let reply = try JSONDecoder().decode(WorldSnapshot.self, from: data)
            if rejected {
                self?.boardingRefresh = reply
                throw GameFailure(code: 409, text: "Ближайшая машина изменилась. Выбери машину ещё раз.", reason: nil)
            }
            return reply
        }
    }

    // Offline straight stretch by the station. Integrate the previous
    // input in 20 ms steps, as on Peace, including one command in flight.
    // The real drive loop and map probes decide which pedal value to send.
    private var roadTestPedal = 0.0
    private var roadTestSpeed = 0.0
    private var roadTestTime: TimeInterval?
    private var roadTestElapsed: TimeInterval = 0
    private var roadTestLimited = false
    private var roadReleaseX: Double?

    // nil is an ordinary state poll after release, never another pedal
    // request. Polls keep the last acknowledged command sequence.
    private func stationDriveReply(_ command: DriveRequest?) -> WorldSnapshot? {
        let env = ProcessInfo.processInfo.environment
        guard api == nil, token == nil, let run = env["BASTION_UI_RUN"],
              env["BASTION_UI_STATION_DRIVE"] == run, let state, state.drive?.vehicleID == 12,
              let source = env["BASTION_UI_WORLD"],
              var json = (try? JSONSerialization.jsonObject(with: Data(source.utf8))) as? [String: Any],
              var cars = json["vehicles"] as? [[String: Any]], cars.count == 2,
              var peers = json["nearby"] as? [[String: Any]], peers.count == 3 || peers.count == 6,
              let vehicle = state.vehicles?.first(where: { $0.id == 12 }),
              let start = json["x"] as? Double, let parked = cars[1]["x"] as? Double else { return nil }
        if let command {
            guard command.action == "step", command.sequence == state.sequence + 1,
                  command.dx == 0, (0.0...1.0).contains(command.dy) else { return nil }
        } else if roadReleaseX == nil || roadTestPedal != 0 { return nil }
        if env["BASTION_UI_CONVOY"] == run {
            guard let command else { return nil }
            // Same displacement in both confirmed positions. A long reply
            // follows two ordinary ones. Occupants trail their car by a tick.
            let advance = command.sequence.isMultiple(of: 3) ? 2.8 : 1.2
            let next = command.dy > 0 ? min(vehicle.x + advance, start + 24) : vehicle.x
            let separation = parked - start
            cars[0]["x"] = next
            cars[1]["x"] = next + separation
            peers[0]["x"] = vehicle.x
            // Keep the walker within the 14 m ground probe radius at both ends.
            peers[1]["x"] = start + 10 + (next - start) * 0.20
            peers[2]["x"] = vehicle.x + separation
            json["x"] = vehicle.x
            json["vehicles"] = cars
            json["nearby"] = peers
            json["sequence"] = command.sequence
            if command.dy == 0 { json["messages"] = ["Колонна остановилась"] }
            guard let data = try? JSONSerialization.data(withJSONObject: json) else { return nil }
            return try? JSONDecoder().decode(WorldSnapshot.self, from: data)
        }
        var x = vehicle.x
        // Integrate the previous input for the actual time between
        // commands, instead of assuming exactly twelve ticks per packet.
        let now = ProcessInfo.processInfo.systemUptime
        let elapsed = max(0, now - (roadTestTime ?? now))
        if command != nil { roadTestElapsed += elapsed }
        roadTestTime = now
        var t = 0.0
        while t < elapsed {
            let dt = min(0.02, elapsed - t)
            // Peace expires the old input before translating this tick.
            let target = t + dt < 0.38 ? roadTestPedal * 20 : 0
            let change = (target < roadTestSpeed ? 14.0 : 6.0) * dt
            roadTestSpeed += min(change, max(-change, target - roadTestSpeed))
            x += roadTestSpeed * dt
            if t >= 0.38 && roadTestSpeed == 0 { break }
            t += dt
        }
        if let command {
            roadTestPedal = command.dy
            if command.dy > 0 && command.dy < 0.9 { roadTestLimited = true }
            roadReleaseX = command.dy == 0 ? x : nil
        }
        cars[0]["x"] = x
        peers[0]["x"] = vehicle.x // Both riders trail the car by one reply.
        let step = roadTestElapsed / 0.24
        peers[1]["x"] = start + 10 + step * 0.26
        if peers.count == 6 {
            // Four pedestrians moving along the sidewalk inside the near field.
            for index in 3...5 {
                guard let initial = peers[index]["x"] as? Double else { return nil }
                peers[index]["x"] = initial + step * 0.32
            }
        }
        json["vehicles"] = cars
        json["nearby"] = peers
        json["x"] = vehicle.x
        json["sequence"] = command?.sequence ?? state.sequence
        // Wait for a stationary sample after the last displacement, so
        // RoadSpeed has to settle via the regular state observer.
        if command == nil, let release = roadReleaseX, roadTestSpeed == 0, x == vehicle.x,
           (0.18...RoadSpeed.maxSample).contains(now - stream.sampledAt) {
            roadReleaseX = nil
            // Independent measurements of the taxi nose and ambulance tail
            // in the full cache. Generic sedan lengths miss 2.67 metres.
            let gap = parked - x - (2.564 + 3.901)
            let ok = roadTestLimited && x >= release && x - start > 7 && gap > 0 && gap < 4.5
            let result = ok ? "Проезд проверен" : "Проверь остановку"
            json["messages"] = [String(format: "%@ · докат %.3f м · зазор %.2f м", result, x - release, gap)]
        }
        guard let data = try? JSONSerialization.data(withJSONObject: json) else { return nil }
        return try? JSONDecoder().decode(WorldSnapshot.self, from: data)
    }

    // Offline integration fixture only. Responses advance on actual drive
    // packets from the button, never from a UI timer or a real connection.
    private func trafficReply(_ command: DriveRequest) -> WorldSnapshot? {
        let env = ProcessInfo.processInfo.environment
        guard api == nil, token == nil, let run = env["BASTION_UI_RUN"],
              env["BASTION_UI_CROSSING"] == run, let state, state.drive?.vehicleID == 12,
              let source = env["BASTION_UI_WORLD"],
              var json = (try? JSONSerialization.jsonObject(with: Data(source.utf8))) as? [String: Any],
              var cars = json["vehicles"] as? [[String: Any]], cars.count == 2,
              command.action == "step", command.sequence == state.sequence + 1,
              command.dx == 0 else { return nil }

        if env["BASTION_UI_TURN"] == run {
            // Replay a server-side reverse turn through north. Do not feed
            // the target yaw into the render monitor or the gesture.
            guard (-1.0...0.0).contains(command.dy), let car = stream.currentCar else { return nil }
            let tick = min(10, command.sequence - 5)
            let moving = command.dy < 0 && command.sequence <= 15
            let angle = moving ? Double((348 + 4 * tick) % 360) : car.angle
            let radians = angle * .pi / 180
            let x = car.x + (moving ? 0.5 * sin(radians) : 0)
            let y = car.y - (moving ? 0.5 * cos(radians) : 0)
            cars[0]["angle"] = angle
            cars[0]["x"] = x
            cars[0]["y"] = y
            json["vehicles"] = cars
            json["x"] = x
            json["y"] = y
            json["sequence"] = command.sequence
            if command.dy == 0 { json["messages"] = ["Поворот завершён"] }
            guard let data = try? JSONSerialization.data(withJSONObject: json) else { return nil }
            return try? JSONDecoder().decode(WorldSnapshot.self, from: data)
        }
        guard (0.0...1.0).contains(command.dy) else { return nil }

        if env["BASTION_UI_LOST_CAR"] == run {
            // Lose the car in the first throttle reply while keeping seat 0.
            // Only a neutral step can bring it back. Any automatic replay
            // while the same finger is still down changes the message again.
            json["sequence"] = command.sequence
            if command.sequence == 6 && command.dy > 0 {
                json["vehicles"] = [cars[1]]
                json["messages"] = ["Машина вне потока"]
            } else if command.sequence == 7 && command.dy == 0 && stream.waitingForVehicle {
                json["messages"] = ["Управление восстановлено"]
            } else if command.sequence >= 8 && (command.dy > 0 || state.messages.last == "Повторное нажатие") {
                json["messages"] = ["Повторное нажатие"]
            } else {
                json["messages"] = ["Неверная команда"]
            }
            guard let data = try? JSONSerialization.data(withJSONObject: json) else { return nil }
            return try? JSONDecoder().decode(WorldSnapshot.self, from: data)
        }
        let tick = command.sequence - 5
        let y = state.y + command.dy * 1.8
        cars[0]["y"] = y
        cars[1]["x"] = state.x + 6 - Double(tick - 2) * 3.2
        json["vehicles"] = cars
        json["y"] = y
        json["sequence"] = command.sequence
        var messages = state.messages
        // At tick 3 the obstacle is still outside the parked-car corridor.
        if tick == 3 && command.dy > 0 && command.dy < 0.95 {
            messages.append("Снижение тяги")
        } else if tick > 5 && command.dy == 1 && messages.last == "Снижение тяги" {
            messages.append("Проезд свободен")
        } else if tick > 7 && command.dy == 0 && messages.last == "Проезд свободен" {
            messages.append("Газ отпущен")
        }
        json["messages"] = messages
        guard let data = try? JSONSerialization.data(withJSONObject: json) else { return nil }
        return try? JSONDecoder().decode(WorldSnapshot.self, from: data)
    }

    private func stationReply<Body>(_ name: String, _ body: Body) -> WorldSnapshot? {
        let env = ProcessInfo.processInfo.environment
        guard api == nil, token == nil, let state, let run = env["BASTION_SKIN_CHECK"],
              run == env["BASTION_UI_RUN"], let snapshot = env["BASTION_UI_WORLD"],
              var json = (try? JSONSerialization.jsonObject(with: Data(snapshot.utf8))) as? [String: Any]
        else { return nil }
        let next = state.sequence + 1
        json["sequence"] = next
        json["messages"] = state.messages
        // Keep the accepted position across replies in the isolated simulator session.
        let initialY = json["y"] as? Double
        json["x"] = state.x
        json["y"] = state.y
        json["heading"] = state.heading
        if name == "move", let step = body as? MoveRequest, step.sequence == next,
           step.dx.isFinite, step.dy.isFinite, hypot(step.dx, step.dy) <= 1.0001 {
            if step.dx == 0 && step.dy == 0 {
                // A neutral packet alone (e.g. while loading a region) must not pass.
                if let initialY, state.y > initialY + 0.1 {
                    json["messages"] = state.messages + ["Шаг вперёд и остановка"]
                }
            } else {
                json["x"] = state.x + step.dx * 0.45
                json["y"] = state.y + step.dy * 0.45
                json["heading"] = atan2(-step.dx, step.dy) * 180 / Double.pi
            }
        } else if name == "chat", let chat = body as? ChatRequest, chat.sequence == next {
            if chat.text == "/rules" {
                json["dialog"] = ["id": 42, "revision": next, "style": 0, "title": "Правила",
                                  "body": "Правила сервера", "first": "Закрыть", "second": ""] as [String: Any]
            } else {
                json["messages"] = state.messages + ["Ivan_Petrov говорит: " + chat.text]
            }
        } else if name == "dialog", let answer = body as? DialogRequest, answer.sequence == next,
                  answer.id == state.dialog?.id, answer.revision == state.dialog?.revision {
            json.removeValue(forKey: "dialog")
        } else { return nil }
        guard let data = try? JSONSerialization.data(withJSONObject: json) else { return nil }
        return try? JSONDecoder().decode(WorldSnapshot.self, from: data)
    }

    init() {
        if let snapshot = ProcessInfo.processInfo.environment["BASTION_UI_WORLD"] {
            state = try? JSONDecoder().decode(WorldSnapshot.self, from: Data(snapshot.utf8))
            stream = WorldStream(state)
            pollInterval = state?.pollInterval ?? 1
            updateChat()
            if ProcessInfo.processInfo.environment["BASTION_UI_RECALL"] == "1" {
                sentChat.record("На вокзале")
                sentChat.record("/gps")
            }
        }
    }
    #endif

    func join(_ endpoint: RoleplayEndpoint, nick: String, password: String,
              onJoined: () -> Void = {}) async {
        guard active, !busy, token == nil, !Task.isCancelled else { return }
        let id = UUID()
        generation = id
        needsRefresh = false
        chatDelivery = ChatDelivery()
        sentChat = SentChatHistory()
        busy = true
        message = ""
        let api = RoleplayAPI(endpoint)
        self.api = api
        let installKey = "roleplay.installation." + endpoint.url.absoluteString
        let device = LauncherProfile.defaults.string(forKey: installKey) ?? UUID().uuidString
        LauncherProfile.defaults.set(device, forKey: installKey)
        do {
            let reply = try await api.join(JoinRequest(nick: nick, serverPassword: password, installation: device))
            guard id == generation else {
                _ = try? await api.post("leave", token: reply.token, body: EmptyRequest(), as: EmptyResponse.self)
                return
            }
            token = reply.token
            onJoined()
            recovery = .playing
            state = reply.state
        } catch { if id == generation { show(error) } }
        if id == generation { busy = false }
    }

    func pause(moving: Bool, background: Bool) {
        traffic = RoadTraffic()
        roadSpeed = RoadSpeed()
        controls.invalidate()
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

    @discardableResult
    private func acceptRefresh(_ result: WorldSnapshot) -> Bool {
        let restoring = recovery == .checking || needsRefresh
        guard recovery.confirm(sequence: result.sequence, previous: state?.sequence ?? 0) else {
            if restoring { message = "Ждём актуальное состояние сервера…" }
            return false
        }
        state = result
        if restoring {
            needsRefresh = false
            message = ""
        }
        return true
    }

    func poll() async {
        #if DEBUG && targetEnvironment(simulator)
        if active, !busy, needsRefresh, api == nil, token == nil, let fresh = boardingRefresh {
            boardingRefresh = nil
            acceptRefresh(fresh)
            return
        }
        if active, !busy, !needsRefresh, api == nil, token == nil, roadReleaseX != nil {
            let start = ProcessInfo.processInfo.systemUptime
            guard let fresh = stationDriveReply(nil) else { return }
            let accepted = acceptRefresh(fresh)
            pollClock.record(start: start, end: ProcessInfo.processInfo.systemUptime, accepted: accepted)
            return
        }
        #endif
        guard active, !busy, let api, let token else { return }
        if case .paused = recovery { return }
        let id = generation
        let started = ProcessInfo.processInfo.systemUptime
        var accepted = false
        defer {
            if id == generation {
                pollClock.record(start: started, end: ProcessInfo.processInfo.systemUptime, accepted: accepted)
            }
        }
        do {
            let result = try await api.post("state", token: token, body: EmptyRequest(), as: WorldSnapshot.self)
            guard id == generation, !busy, active, !Task.isCancelled else { return }
            accepted = acceptRefresh(result)
        } catch {
            guard id == generation, !Task.isCancelled else { return }
            await handleFailure(error, operation: "state", id: id)
        }
    }

    func answer(_ dialog: GameDialog, accepted: Bool, row: Int, text: String) async -> Bool {
        guard let state, let request = DialogRequest.response(to: dialog, current: state.dialog,
            sequence: state.sequence + 1, accepted: accepted, row: row, text: text) else { return false }
        return await act("dialog", request)
    }
    @discardableResult
    func chat(_ input: String, revision: UUID, confirmation: UUID? = nil) async -> Bool {
        guard let state, state.spawned, state.dialog == nil,
              let text = ChatRequest.message(input) else { return false }
        let attempt = ChatAttempt(revision, text)
        guard chatDelivery.permits(attempt, confirmation: confirmation) else { return false }
        let accepted = await act("chat", ChatRequest(text: text, sequence: state.sequence + 1), chatAttempt: attempt)
        if accepted { sentChat.record(text) }
        return accepted
    }
    private var nextAction: ContinuousClock.Instant?
    var readyForAction: Bool { !busy && (nextAction.map { $0 <= .now } ?? true) }

    func perform(_ action: WorldAction) async -> Bool {
        guard let state, action.available(in: state) else { return false }
        if let command = action.driveCommand { return await drive(command) }
        // Engine commands go through chat in sendPendingAction.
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
        return await act("drive", DriveRequest(action: action, dx: dx, dy: dy, sequence: state.sequence + 1,
                                               expectedVehicleID: drive.target(for: action)))
    }

    @discardableResult
    func move(dx: Double, dy: Double) async -> Bool {
        guard let state, state.walkingAvailable, state.spawned, state.dialog == nil else { return false }
        return await act("move", MoveRequest(dx: dx, dy: dy, sequence: state.sequence + 1))
    }

    @discardableResult
    private func act<Body: Encodable>(_ name: String, _ body: Body, neutral: Bool = false, chatAttempt: ChatAttempt? = nil) async -> Bool {
        guard !busy, (active && recovery == .playing) || neutral else { return false }
        let request: () async throws -> WorldSnapshot
        if let api, let token {
            request = { try await api.post(name, token: token, body: body, as: WorldSnapshot.self) }
        } else {
            #if DEBUG && targetEnvironment(simulator)
            if name == "drive", let drive = body as? DriveRequest, let reply = boardingReply(drive) {
                request = reply
            } else if name == "drive", let drive = body as? DriveRequest,
                      let reply = trafficReply(drive) ?? stationDriveReply(drive) {
                let slow = drive.sequence.isMultiple(of: 3) &&
                    ProcessInfo.processInfo.environment["BASTION_UI_CONVOY"] != nil
                request = {
                    try await Task.sleep(nanoseconds: slow ? 350_000_000 : 150_000_000)
                    return reply
                }
            } else {
                guard let reply = stationReply(name, body) else { return false }
                request = {
                    try await Task.sleep(nanoseconds: 150_000_000)
                    return reply
                }
            }
            #else
            return false
            #endif
        }
        // A lost response can leave the server one sequence ahead. A different
        // action must never reuse that sequence and appear to have succeeded.
        // Only the session loop refreshes state. UI callbacks must not race it.
        guard !needsRefresh else { return false }
        let id = UUID()
        generation = id // Invalidate an older poll that might still be in flight.
        busy = true
        message = ""
        if name != "move" && (body as? DriveRequest)?.action != "step" {
            nextAction = ContinuousClock.now.advanced(by: .milliseconds(150))
        }
        do {
            let result = try await request()
            guard generation == id else { return false }
            // Polls and action replies share a sequence. An old action
            // must not rewind the world or acknowledge a pending message.
            guard result.sequence >= (state?.sequence ?? 0) else {
                if let chatAttempt { chatDelivery.lostReply(for: chatAttempt) }
                busy = false
                needsRefresh = true
                message = "Ждём актуальное состояние сервера…"
                return false
            }
            state = result
            if let chatAttempt { chatDelivery.accepted(chatAttempt) }
            busy = false
            return true
        } catch {
            guard generation == id else { return false }
            if let chatAttempt, ChatDelivery.ambiguous(error) {
                chatDelivery.lostReply(for: chatAttempt)
            }
            await handleFailure(error, operation: name, id: id)
            return false
        }
    }

    private func handleFailure(_ error: Error, operation: String, id: UUID) async {
        defer { if generation == id { busy = false } }
        if ChatDelivery.ambiguous(error) || (error as? GameFailure)?.invalidatesState(operation: operation) == true {
            needsRefresh = true
        }
        guard let failure = error as? GameFailure, let api, let token,
              failure.addressChanged || (operation == "move" && failure.code == 403) else {
            show(error)
            return
        }

        // A state refresh may restore the session, but cannot confirm the rejected action.
        busy = true
        needsRefresh = true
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
                guard acceptRefresh(fresh) else { return }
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
                needsRefresh = false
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
        sentChat = SentChatHistory()
        api = nil; token = nil; state = nil; busy = false
        if let previous, let secret {
            Task { _ = try? await previous.post("leave", token: secret, body: EmptyRequest(), as: EmptyResponse.self) }
        }
    }
}

private func visibleText(_ text: String) -> String {
    text.replacingOccurrences(of: #"\{[0-9a-fA-F]{6}\}"#, with: "", options: .regularExpression)
}

private extension NearbyPlayer {
    var readableNameColor: UIColor {
        guard let tint else { return .white }
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard tint.getRed(&r, green: &g, blue: &b, alpha: &a) else { return .white }
        let lift = max(0, 0.52 - (0.299 * r + 0.587 * g + 0.114 * b))
        return UIColor(red: min(1, r + lift), green: min(1, g + lift), blue: min(1, b + lift), alpha: 1)
    }

    var tint: UIColor? {
        guard let rgb, rgb <= 0xffffff else { return nil }
        return UIColor(red: CGFloat(rgb >> 16) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
                       blue: CGFloat(rgb & 255) / 255, alpha: 1)
    }
}

private struct ChatMessageText: View, Equatable {
    let line: ChatLine

    var body: some View {
        var rendered = AttributedString()
        for run in line.runs {
            var part = AttributedString(run.text)
            if let rgb = run.rgb {
                let red = Double((rgb >> 16) & 255) / 255
                let green = Double((rgb >> 8) & 255) / 255
                let blue = Double(rgb & 255) / 255
                // Lift dark colors against the dark game surface.
                let lift = max(0, 0.52 - (0.299 * red + 0.587 * green + 0.114 * blue))
                part.foregroundColor = Color(red: min(1, red + lift), green: min(1, green + lift),
                                             blue: min(1, blue + lift))
            }
            rendered.append(part)
        }
        return Text(rendered).accessibilityLabel(Text(verbatim: line.plain))
    }
}

struct RoleplayView: View {
    let server: GameServer
    let nick: String
    @State private var login: RoleplayLogin
    private enum Panel { case world, menu, map, chat, settings }
    @State private var panel = Panel.world
    @State private var guidance: MapGuidance?
    @State private var chat = ChatComposition()
    @State private var confirmLeave = false
    @State private var retryCommand: QuickCommand?
    @State private var queuedEngine: QuickCommand?
    @State private var engineConfirmation: UUID?
    @State private var latestLine: ChatLine?
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @State private var orbit: CameraOrbit?
    @State private var freeCamera = FreeCameraView()
    @State private var dragStart: CameraOrbit.Pan?
    @GestureState private var cameraTouch: CameraTouch? = nil
    private var cameraGestureActive: Bool { cameraTouch != nil }
    @State private var pinchTookOver = false
    @GestureState private var pinch = FollowZoom.Pinch()
    @State private var zoom = FollowZoom()
    @AppStorage("ios.followCamera") private var followCamera = true
    @AppStorage("ios.controls") private var controlSize = 1
    private var buttonSide: CGFloat { controlSize == 0 ? 44 : controlSize == 2 ? 56 : 48 }
    @ObservedObject private var localMap: LocalMapSession

    @State private var triedAutomaticJoin = false
    @State private var driveInput = DriveInput()
    @State private var heldContext: MovementContext?
    @State private var release = MovementRelease()
    @State private var gestureHeading: Double?
    @State private var walkingIntent: WalkIntent?
    @State private var actions = WorldActionQueue()
    @State private var sendingAction: WorldAction?
    private var actionInFlight: Bool { sendingAction != nil }
    private var changingSeat: Bool { actions.blocksMovement(sending: sendingAction) }
    @State private var feedback: String?
    @AppStorage("ios.sharedDialogs") private var sharedDialogs = true
    @State private var nativeFallback: Int?
    @StateObject private var session = RoleplaySession()
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase

    init(server: GameServer, nick: String, published: RoleplayEndpoint?, requiresPassword: Bool, map: LocalMapSession) {
        self.server = server; self.nick = nick
        self.localMap = map
        _login = State(initialValue: RoleplayLogin(server: server, published: published,
                                                   requiresPassword: requiresPassword,
                                                   defaults: LauncherProfile.defaults))
    }

    private var inGame: Bool {
        session.recovery == .playing && session.state?.spawned == true &&
            session.state?.dialog == nil && panel == .world
    }

    private var mapVisible: Bool {
        panel == .map && session.recovery == .playing &&
            session.state?.spawned == true && session.state?.dialog == nil
    }

    private var loadingRegion: Bool {
        MapRegionKey.needsLoading(session.stream.regionKey, installed: localMap.assets != nil,
                                  loaded: localMap.region == nil ? nil : localMap.regionKey)
    }

    private var modelRequest: ModelRequest {
        ModelRequest(version: localMap.version, models: session.stream.models)
    }

    private func setDriveButton(_ button: DriveInput.Button, _ pressed: Bool, _ source: MovementContext, _ cycle: UUID) {
        guard !session.stream.waitingForVehicle else { return }
        guard session.controls.accepts(cycle), !changingSeat, !session.needsRefresh, source.mode == .buttons, source.accepts(session.state, playing: phase == .active && inGame) else { return }
        heldContext = source
        let wasIdle = driveInput.idle
        driveInput.set(button, pressed: pressed)
        if !wasIdle && driveInput.idle { release.schedule(source) }
        if !driveInput.idle { release.cancel() }
    }

    private func resetControls(keepFeedback: Bool = false) {
        actions.cancel()
        queuedEngine = nil
        engineConfirmation = nil
        if !keepFeedback { feedback = nil }
        if walkingIntent != nil || !driveInput.idle { release.schedule(heldContext) }
        gestureHeading = nil
        walkingIntent = nil
        driveInput = DriveInput()
    }

    private func runQuick(_ command: QuickCommand, confirmed: Bool = false) {
        guard phase == .active, session.recovery == .playing, !session.needsRefresh,
              session.controls.accepts(command.cycle), let world = session.state,
              command.valid(in: world) else { return }
        switch command.kind {
        case .engine: guard inGame, !actions.pending, !actionInFlight else { return }
        case .shortcut: guard panel == .menu else { return }
        }
        let confirmation = confirmed ? command.id : nil
        if !confirmed && session.chatDelivery.needsConfirmation(for: command.attempt) {
            // The alert can interrupt a held throttle or steering gesture.
            if case .engine = command.kind { resetControls() }
            retryCommand = command
            return
        }
        guard session.chatDelivery.permits(command.attempt, confirmation: confirmation) else { return }
        switch command.kind {
        case .engine:
            queuedEngine = command
            engineConfirmation = confirmation
            request(.engine, cycle: command.cycle)
        case .shortcut:
            Task { @MainActor in
                guard panel == .menu, phase == .active, session.controls.accepts(command.cycle),
                      let current = session.state, command.valid(in: current) else { return }
                if await session.chat(command.text, revision: command.id, confirmation: confirmation),
                   panel == .menu { panel = .world }
            }
        }
    }

    private func request(_ action: WorldAction, cycle: UUID, target: Int? = nil) {
        guard session.controls.accepts(cycle), phase == .active, inGame, !session.needsRefresh, !actionInFlight, !actions.pending,
              let world = session.state else { return }
        if let command = action.driveCommand {
            guard target == world.vehicleControl?.target(for: command) else {
                feedback = "Машина изменилась. Выбери ещё раз."
                return
            }
            resetControls()
        }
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
        sendingAction = action
        defer { sendingAction = nil }
        let accepted: Bool
        if action == .engine {
            guard let command = queuedEngine, session.controls.accepts(command.cycle),
                  command.valid(in: world) else { return }
            let confirmation = engineConfirmation
            queuedEngine = nil
            engineConfirmation = nil
            accepted = await session.chat(command.text, revision: command.id, confirmation: confirmation)
        } else {
            accepted = await session.perform(action)
        }
        guard phase == .active, inGame else { return }
        if !accepted {
            feedback = session.message.isEmpty ? "Действие не подтверждено" : session.message
        } else if case .key(let key) = action {
            feedback = "Клавиша \(key.rawValue) отправлена"
        }
    }

    private func updateStick(x: Double, down: Double, source: MovementContext, cycle: UUID) {
        guard session.controls.accepts(cycle), !changingSeat, !session.needsRefresh, source.accepts(session.state, playing: phase == .active && inGame) else { return }
        heldContext = source
        // Follow mode keeps a fixed basis as the character turns. Free mode
        // retains the screen input until the next movement packet.
        let heading = source.mode == .stick ? 0 : (gestureHeading ?? (followCamera ? orbit?.heading ?? session.state?.heading ?? 0 : 0))
        let intent = WalkIntent(x: x, down: down, cameraHeading: heading)
        release.updateStick(source, from: walkingIntent, to: intent)
        gestureHeading = intent == nil || source.mode == .stick ? nil : heading
        // Preserve the camera basis after a strafe or a backwards step.
        if source.mode == .walk, followCamera, intent != nil, orbit == nil {
            orbit = CameraOrbit(heading: heading)
        }
        walkingIntent = intent
    }

    private func showRoute(_ target: MapTarget) {
        guard let current = session.state, target.waypoint(in: current) != nil else { return }
        guidance = MapGuidance(target, in: current)
        panel = .map
    }

    @ViewBuilder private func routeRow<Content: View>(_ target: MapTarget, world: WorldSnapshot,
                                                     @ViewBuilder content: () -> Content) -> some View {
        if target.waypoint(in: world) != nil {
            Button { showRoute(target) } label: {
                HStack {
                    content()
                    Image(systemName: "map.fill").foregroundStyle(target.color)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Показать маршрут на карте")
        } else {
            // Local checkpoint distances are still useful inside a building.
            HStack { content() }
        }
    }

    private func checkpointIndicator(_ target: MapTarget, _ checkpoint: GameCheckpoint, world: WorldSnapshot) -> some View {
        routeRow(target, world: world) {
            Image(systemName: checkpoint.inside ? "checkmark.circle.fill" : target.icon)
                .foregroundStyle(target.color)
            Text(target.title).font(.subheadline)
            Spacer()
            if let distance = checkpoint.distance(from: world) {
                Text(checkpoint.inside ? "В зоне" : String(format: "%.0f м", distance))
                    .font(.caption.monospacedDigit())
            }
        }.accessibilityIdentifier(target == .checkpoint ? "onlineCheckpoint" : "onlineRaceCheckpoint")
    }

    private var sessionContent: some View {
        ZStack {
            // Keep the viewport mounted for server dialogs as well as local
            // panels. Login, recovery and leaving the world release it.
            if let world = session.state, world.spawned, !session.recovery.pending {
                viewport(world)
                if !inGame { Color(uiColor: .systemBackground).ignoresSafeArea() }
            }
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
                case .world:
                    if loadingRegion {
                        RegionLoadingView { panel = .menu }
                            .onAppear {
                                session.invalidateLayoutTouches()
                                resetControls(keepFeedback: true)
                                dragStart = nil
                                pinchTookOver = false
                            }
                    } else {
                        playfield(world)
                    }
                case .menu: menu
                case .settings:
                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) {
                            GamePreferences()
                            Toggle("Камера за персонажем", isOn: $followCamera)
                            Toggle("Окна Android / ПК", isOn: $sharedDialogs)
                        }.font(.subheadline).padding().frame(maxWidth: 600)
                            .frame(maxWidth: .infinity)
                    }
                case .map:
                    WorldMapView(world: world.navigation(in: session.stream), stream: session.stream,
                                 guidance: $guidance) { panel = .world }
                case .chat:
                    GameChat(session: session, composition: $chat) {
                        if panel == .chat { panel = .world }
                    }
                }
            } else {
                menu
            }
        }
    }

    var body: some View {
        NavigationStack {
            sessionContent
            .navigationTitle(panel == .map ? "Карта" : panel == .chat ? "Чат" : panel == .settings ? "Настройки" : "Bastion RP")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Color(uiColor: .systemBackground), for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar((inGame || mapVisible) ? .hidden : .visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if session.state == nil {
                        Button("Выйти") { dismiss() }
                    } else if session.recovery != .playing || session.state?.spawned != true ||
                                (panel == .menu && session.state?.dialog == nil) {
                        Button("Отключиться", role: .destructive) { confirmLeave = true }
                            .accessibilityIdentifier("disconnectOnline")
                    } else if panel == .settings && session.state?.dialog == nil {
                        Button("Меню") { panel = .menu }.accessibilityIdentifier("settingsToMenu")
                    }
                }
                if session.recovery == .playing, let dialog = session.state?.dialog, SharedDialogPayload.canPresent(dialog) {
                    ToolbarItem(placement: .confirmationAction) {
                        let showingWeb = sharedDialogs && nativeFallback != dialog.revision
                        Button(showingWeb ? "Вид iOS" : "Вид ПК") {
                            // Do not reverse an automatic fallback during the same press.
                            guard session.state?.dialog?.revision == dialog.revision,
                                  showingWeb == (sharedDialogs && nativeFallback != dialog.revision) else { return }
                            if nativeFallback == dialog.revision { nativeFallback = nil }
                            else { sharedDialogs = !showingWeb }
                        }
                        .id(showingWeb)
                    }
                } else if session.recovery == .playing && session.state?.spawned == true && session.state?.dialog == nil && panel != .world && panel != .map {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("К игре") { panel = .world }.accessibilityIdentifier("resumeOnline")
                    }
                }
            }
            .alert("Выйти в лаунчер?", isPresented: $confirmLeave) {
                Button("Остаться", role: .cancel) {}
                Button("Отключиться", role: .destructive) { dismiss() }
            } message: {
                Text("Соединение с сервером будет закрыто.")
            }
            .alert(item: $retryCommand) { command in
                Alert(title: Text("Повторить \(command.text)?"),
                      message: Text("Сервер мог уже выполнить команду. Проверь результат перед повтором."),
                      primaryButton: .default(Text("Повторить")) { runQuick(command, confirmed: true) },
                      secondaryButton: .cancel(Text("Отмена")))
            }
            .onChange(of: inGame) { playing in
                if !playing { resetControls(); dragStart = nil; pinchTookOver = false }
            }
            .onChange(of: session.state?.spawned) { spawned in
                if spawned != true { panel = .world; orbit = nil; zoom = FollowZoom(); chat = ChatComposition() }
            }
            .onChange(of: session.state?.dialog?.revision) { revision in
                nativeFallback = nil
                if revision != nil { panel = .world }
            }
            .onChange(of: followCamera) { _ in orbit = nil; zoom = FollowZoom() }
            .onChange(of: session.state?.vehicleControl?.vehicleID) { _ in
                orbit = nil
                dragStart = nil
            }
            .onChange(of: cameraGestureActive) { active in
                // SwiftUI omits onEnded if another gesture or iOS interrupts the drag.
                if !active { dragStart = nil; pinchTookOver = false }
            }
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
            .task(id: session.chatHistory) {
                latestLine = session.chatHistory.last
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
                   localMap.assets?.ready == true, let endpoint = login.automaticEndpoint {
                    triedAutomaticJoin = true
                    await session.join(endpoint, nick: nick, password: "")
                }
                await runSession()
            }
            .task(id: modelRequest) { [modelRequest] in await localMap.showModels(modelRequest.models) }
            .task(id: MapRequest(version: localMap.version, region: session.stream.regionKey)) {
                await loadVisibleRegion()
            }
            .onChange(of: guidance?.active(in: session.state)) { target in
                if target == nil { guidance = nil }
            }
            .onChange(of: session.viewID) { _ in
                orbit = nil
                zoom = FollowZoom()
                dragStart = nil
                pinchTookOver = false
                retryCommand = nil
                // Preserve a neutral packet after a same-world position jump.
                // MovementRelease rejects it if the movement context changed.
                resetControls()
                heldContext = nil
            }
            .onChange(of: session.state.map(MovementContext.init)) { _ in
                resetControls()
                dragStart = nil
                heldContext = nil
                release.cancel()
            }
            .onAppear {
                if phase == .active { session.activate() }
                else { session.pause(moving: false, background: phase == .background) }
            }
            .onChange(of: phase) { phase in
                if phase == .active {
                    session.activate()
                } else {
                    let moving = walkingIntent != nil || !driveInput.idle || release.pending
                    resetControls()
                    dragStart = nil
                    release.cancel()
                    if phase == .background { login.password = "" }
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
        let usesMap = localMap.assets != nil && session.stream.regionKey != nil
        let region = usesMap ? localMap.visibleRegion(for: session.stream.regionKey) : nil
        if usesMap && region == nil { return nil }
        let height = region != nil && freeCamera.groundRegion === region?.node
            ? freeCamera.ground.height ?? world.z : world.z
        let cars = session.stream.cars
        return intent.constrained { step in
            var nearest: WalkIntent.Contact?
            for car in cars {
                if let hit = step.vehicleContact(car, x: world.x, y: world.y, z: height,
                                                 footprint: localMap.roadFootprints[car.model]),
                   hit.distance < (nearest?.distance ?? .infinity) { nearest = hit }
            }
            // A second pass along a wall must also check parked vehicles.
            if let region, region.drawn > 0,
               let wall = wallContact(step, in: world, region: region, height: height),
               wall.distance < (nearest?.distance ?? .infinity) { return wall }
            return nearest
        }
    }

    private func wallContact(_ intent: WalkIntent, in world: WorldSnapshot,
                             region: BastionMapRegion, height: Double) -> WalkIntent.Contact? {
        let length = hypot(intent.dx, intent.dy)
        guard length > 0 else { return nil }
        let dx = Float(intent.dx / length), dy = Float(intent.dy / length)
        let reach = Float(intent.probeLength)
        var contact: WalkIntent.Contact?
        for side: Float in [0, -0.18, 0.18] {
            let start = SCNVector3(Float(world.x) - dy * side, Float(world.y) + dx * side, Float(height) - (side == 0 ? 0 : 0.18))
            let end = SCNVector3(start.x + dx * reach, start.y + dy * reach, start.z)
            if let hit = MapWall.contact(in: region.node, from: start, to: end),
               hit.distance < (contact?.distance ?? Double(reach)) {
                contact = hit
            }
        }
        return contact
    }

    // Static geometry is tested on drive input, not on every render frame.
    // Cars and players are checked separately from the current network stream.
    private struct BumperProbe {
        weak var node: SCNNode?
        var scan = RoadPath.WallScan()

        mutating func distance(_ path: RoadPath, in geometry: SCNNode) -> Double? {
            if node !== geometry {
                node = geometry
                scan = RoadPath.WallScan()
            }
            return scan.distance(path) { from, to in
                let z = Float(path.car.z + 0.25)
                let start = SCNVector3(Float(from.x), Float(from.y), z)
                let end = SCNVector3(Float(to.x), Float(to.y), z)
                let length = hypot(end.x - start.x, end.y - start.y)
                guard length > 0.0001, let hit = MapWall.contact(in: geometry, from: start, to: end) else { return nil }
                return min(1, hit.distance / Double(length))
            }
        }
    }

    private func drivingInput(_ packet: (steer: Double, pedal: Double), world: WorldSnapshot,
                              probe: inout BumperProbe) -> (steer: Double, pedal: Double) {
        let stream = session.stream
        guard let car = stream.currentCar else { return (0, 0) }
        guard VehicleSilhouette(model: car.model).roadHalfSize != nil else { return packet }
        let traffic = session.traffic
        let now = ProcessInfo.processInfo.systemUptime
        let region = localMap.visibleRegion(for: stream.regionKey)
        return session.roadSpeed.constrained(car, steer: packet.steer, pedal: packet.pedal,
                                            movingTraffic: traffic.hasMotion(at: now),
                                            footprint: localMap.roadFootprints[car.model]) { path in
            var gap: Double?
            for other in stream.cars {
                let velocity = traffic.velocity(of: other, at: now)
                if let d = path.gap(to: other, velocity: velocity, footprint: localMap.roadFootprints[other.model]) {
                    if d <= 0.2 { return d }
                    gap = min(gap ?? d, d)
                }
            }
            for peer in stream.peers {
                let velocity = traffic.velocity(of: peer.player, at: now)
                if let d = path.gap(to: peer.player, velocity: velocity) {
                    if d <= 0.2 { return d }
                    gap = min(gap ?? d, d)
                }
            }
            if let region, region.drawn > 0, let d = probe.distance(path, in: region.node) {
                gap = min(gap ?? d, d)
            }
            return gap
        }
    }

    @MainActor private func runSession() async {
        var bumperProbe = BumperProbe()
        var stoppedForObstacle = false
        while !Task.isCancelled {
            if session.controls.pendingReset {
                // Keep the rejection visible for the feedback timer even if
                // the refresh clears the session message within one frame.
                resetControls(keepFeedback: true)
                heldContext = nil
                stoppedForObstacle = false
                session.finishControlReset()
            }
            // A network response can arrive before SwiftUI delivers onChange.
            if let held = heldContext, session.state.map(MovementContext.init) != held {
                resetControls()
                heldContext = nil
                release.cancel()
                stoppedForObstacle = false
            }
            // Do this before the next request even if SwiftUI has not yet
            // removed the pressed button. Keep queued exit actions intact.
            if !driveInput.idle && session.stream.waitingForVehicle {
                driveInput.stopIfMissing(session.stream, source: heldContext, release: &release)
            }
            if !session.active || session.recovery.pending {
                stoppedForObstacle = false
                if case .paused(.some) = session.recovery {
                    await session.stopWhilePaused()
                } else if session.active, session.recovery == .checking, !session.busy {
                    // This is the only request allowed on wake. Never resend a
                    // chat message, dialog response or a held control.
                    await session.poll()
                }
                let retry = session.recovery == .checking && !session.busy
                do { try await Task.sleep(nanoseconds: retry ? 1_000_000_000 : 80_000_000) } catch { return }
            } else if session.needsRefresh, session.state != nil {
                if walkingIntent != nil || !driveInput.idle || actions.pending { resetControls() }
                stoppedForObstacle = false
                if !session.busy {
                    await session.poll()
                }
                if session.needsRefresh {
                    let delay: UInt64 = session.busy ? 80_000_000 : 1_000_000_000
                    do { try await Task.sleep(nanoseconds: delay) } catch { return }
                }
            } else if let stop = release.take(in: session.state, busy: session.busy, needsRefresh: session.needsRefresh) {
                stoppedForObstacle = false
                switch stop {
                case .drive: _ = await session.drive("step", dx: 0, dy: 0)
                case .walk: _ = await session.move(dx: 0, dy: 0)
                }
            } else if actions.pending && session.readyForAction {
                await sendPendingAction()
            } else if let world = session.state, MovementContext(world).mode == .buttons,
                      let packet = driveInput.packet(playing: inGame) {
                let start = ProcessInfo.processInfo.systemUptime
                if !session.busy {
                    let input = drivingInput(packet, world: world, probe: &bumperProbe)
                    if !(await session.drive("step", dx: input.steer, dy: input.pedal)) {
                        if !driveInput.idle { release.schedule(heldContext) }
                        driveInput = DriveInput()
                    }
                }
                if release.pending && !session.busy { continue }
                let wait = MovementPacing.delay(start: start, end: ProcessInfo.processInfo.systemUptime, driving: true)
                do { try await Task.sleep(nanoseconds: UInt64(wait * 1e9)) } catch { return }
            } else if inGame, let intent = walkingIntent, let snapshot = session.state,
                      [MovementContext.Mode.walk, .stick].contains(MovementContext(snapshot).mode) {
                let start = ProcessInfo.processInfo.systemUptime
                if !session.busy {
                    let ok: Bool
                    if session.state?.vehicleControl?.canControl == true {
                        ok = await session.drive("step", dx: intent.dx, dy: intent.dy)
                    } else {
                        let movement = followCamera ? intent : freeCamera.movement(intent)
                        guard let movement, let step = walkStep(movement, in: snapshot) else {
                            // Stop once while blocked or streaming. Keep the touch
                            // so steering away or rotating the camera can resume.
                            if !stoppedForObstacle {
                                stoppedForObstacle = true
                                if !(await session.move(dx: 0, dy: 0)) { resetControls() }
                            } else if session.pollClock.due(interval: snapshot.pollInterval, now: ProcessInfo.processInfo.systemUptime) {
                                await session.poll()
                            }
                            do { try await Task.sleep(nanoseconds: 90_000_000) } catch { return }
                            continue
                        }
                        stoppedForObstacle = false
                        ok = await session.move(dx: step.dx, dy: step.dy)
                    }
                    if !ok { resetControls() }
                }
                let walking = session.state?.canMove == true && session.state?.vehicleControl?.canControl != true
                if release.pending && !session.busy { continue }
                let wait = walking ? MovementPacing.delay(start: start, end: ProcessInfo.processInfo.systemUptime,
                                                          driving: false) : 0.300
                do { try await Task.sleep(nanoseconds: UInt64(wait * 1e9)) } catch { return }
            } else {
                if walkingIntent != nil { resetControls() }
                let interval = session.pollInterval
                if session.pollClock.due(interval: interval, now: ProcessInfo.processInfo.systemUptime) {
                    await session.poll()
                }
                do { try await Task.sleep(nanoseconds: 40_000_000) } catch { return }
            }
        }
    }

    private func answerDialog(_ dialog: GameDialog, accepted: Bool, row: Int, text: String) async {
        guard let before = session.state,
              await session.answer(dialog, accepted: accepted, row: row, text: text),
              let after = session.state,
              MapGuidance.selectsGPS(dialog, accepted: accepted, row: row, before: before, after: after)
        else { return }
        guidance = MapGuidance(.gps, in: after)
    }

    private func serverDialog(_ dialog: GameDialog) -> some View {
        VStack(spacing: 0) {
            if sharedDialogs && nativeFallback != dialog.revision && SharedDialogPayload.canPresent(dialog) {
                SharedDialogWebView(dialog: dialog, busy: session.busy || session.needsRefresh, fallback: {
                    guard session.state?.dialog?.revision == dialog.revision else { return }
                    nativeFallback = dialog.revision
                }) { accepted, row, text in
                    await answerDialog(dialog, accepted: accepted, row: row, text: text)
                    return session.state?.dialog?.id == dialog.id && session.state?.dialog?.revision == dialog.revision
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ServerDialogForm(dialog: dialog.nativePresentation, busy: session.busy || session.needsRefresh) { accepted, row, text in
                    Task { await answerDialog(dialog, accepted: accepted, row: row, text: text) }
                }.frame(maxWidth: 720).padding(.horizontal)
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
                    HStack {
                        Text("\(world.nick) · \(server.name)").font(.headline)
                        Spacer()
                        if world.spawned {
                            Button { panel = .settings } label: {
                                Image(systemName: "gearshape.fill").frame(width: 44, height: 44)
                                    .contentShape(Rectangle())
                            }.accessibilityLabel("Настройки").accessibilityIdentifier("onlineSettings")
                        }
                    }
                    if !world.spawned {
                        HStack { ProgressView(); Text("Сервер готовит персонажа…") }
                    }
                    if world.spawned {
                        let navigation = world.navigation(in: session.stream)
                        RoleplayHUD(world: world)
                        if !session.stream.companions.isEmpty {
                            Label("С вами в машине", systemImage: "person.2.fill").font(.subheadline.bold())
                            Text(session.stream.companions.joined(separator: " · "))
                                .font(.subheadline).fixedSize(horizontal: false, vertical: true)
                                .accessibilityIdentifier("ride.roster")
                        }
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 92), spacing: 8)], spacing: 8) {
                            ForEach(RoleplayShortcut.allCases, id: \.rawValue) { shortcut in
                                Button {
                                    runQuick(QuickCommand(.shortcut(shortcut), world: world, cycle: session.controls.id))
                                } label: {
                                    VStack(spacing: 5) {
                                        Image(systemName: shortcut.icon).font(.title3)
                                        Text(shortcut.title).font(.caption2.weight(.semibold))
                                    }.frame(maxWidth: .infinity, minHeight: 44)
                                }
                                .buttonStyle(.bordered)
                                .accessibilityIdentifier("rpShortcut_" + String(shortcut.rawValue.dropFirst()))
                            }
                        }.disabled(session.busy || session.needsRefresh)
                        Toggle("Камера за персонажем", isOn: $followCamera)
                        HStack {
                            Button { panel = .map } label: {
                                Label("Карта", systemImage: "map.fill").frame(maxWidth: .infinity, minHeight: 36)
                            }
                            Button { chat.opened(); panel = .chat } label: {
                                Label("Чат", systemImage: "bubble.left.fill").frame(maxWidth: .infinity, minHeight: 36)
                            }
                        }.buttonStyle(.bordered)
                        DisclosureGroup("Сведения о карте") {
                            if let region = localMap.visibleRegion(for: session.stream.regionKey) {
                                Text("Объекты рядом: \(region.drawn) из \(region.nearby). Без текстуры: \(region.missingTextures) материалов.")
                            }
                            Text("Координаты  \(Int(navigation.x))   \(Int(navigation.y))   \(Int(navigation.z))")
                        }.font(.caption).foregroundStyle(.secondary)
                        if !session.stream.cars.isEmpty {
                            DisclosureGroup("Транспорт рядом") {
                                ForEach(Array(world.prioritized(session.stream.cars).prefix(5)), id: \.id) { car in
                                    HStack {
                                        Image(systemName: "car.fill").foregroundStyle(.orange)
                                        VStack(alignment: .leading) {
                                            Text("ID \(car.id) · модель \(car.model)").font(.caption.bold())
                                            if let occupied = car.occupied {
                                                Text(occupied ? "В салоне есть игроки" : "Салон пуст").font(.caption2)
                                            }
                                            if let role = world.boardingRole(for: car.id) {
                                                Text(role.rawValue).font(.caption2).foregroundStyle(.green)
                                            }
                                        }
                                        Spacer()
                                        if let distance = car.distance(from: navigation) {
                                            Text("\(distance, specifier: "%.1f") м").font(.caption.monospacedDigit())
                                        }
                                    }.padding(.vertical, 3)
                                }
                            }.font(.subheadline)
                        }
                        if let gps = navigation.visibleGPS, let distance = gps.distance(from: navigation) {
                            routeRow(.gps, world: world) {
                                Image(systemName: gps.bearing(from: navigation) == nil ? "circle.fill" : "arrow.up")
                                    .foregroundStyle(.green)
                                    .rotationEffect(.degrees(gps.bearing(from: navigation) ?? 0))
                                Text("GPS · \(distance, specifier: "%.0f") м")
                                    .font(.subheadline.monospacedDigit())
                                Spacer()
                                if let bearing = gps.bearing(from: navigation) {
                                    Text("\(bearing, specifier: "%.0f")°").font(.caption.monospacedDigit())
                                }
                            }.accessibilityIdentifier("onlineGPS")
                        } else if world.gps != nil, let interior = world.interior, interior != 0 {
                            Label("GPS в помещении недоступен", systemImage: "location.slash")
                                .font(.footnote).foregroundStyle(.secondary)
                                .accessibilityIdentifier("indoorGPS")
                        }
                        if let checkpoint = world.checkpoint {
                            checkpointIndicator(.checkpoint, checkpoint, world: navigation)
                        }
                        if let checkpoint = world.raceCheckpoint {
                            checkpointIndicator(.race, checkpoint, world: navigation)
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
                if session.state != nil && !session.message.isEmpty { Text(session.message).font(.callout).foregroundStyle(.orange) }
            }.frame(maxWidth: 640, alignment: .leading).padding().frame(maxWidth: .infinity)
        }.clipped().scrollDismissesKeyboard(.interactively)
    }

    private var connection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(server.name, systemImage: "server.rack").font(.title2.bold())
            Text(nick).font(.headline).foregroundStyle(.secondary)
            if !session.busy && !session.message.isEmpty {
                Text(session.message).font(.callout).foregroundStyle(.orange)
                    .accessibilityIdentifier("onlineConnectionError")
            }
            Text("Игровой сервер · \(server.endpoint.address)")
                .font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
                .accessibilityIdentifier("onlineGameAddress")
            if session.busy {
                HStack { ProgressView(); Text("Подключаемся к серверу…") }
            } else {
                if localMap.assets?.ready != true {
                    Label("Без полного кэша игры часть объектов может отображаться схематично.",
                          systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(.orange)
                }
                TextField("HTTPS-адрес игрового модуля", text: $login.address)
                    .accessibilityIdentifier("onlineAddress")
                    .textContentType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    .keyboardType(.URL).textFieldStyle(.roundedBorder)
                if login.address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text("Укажи HTTPS-адрес модуля iOS, который выдал владелец сервера.")
                        .font(.footnote).foregroundStyle(.secondary)
                } else if RoleplayEndpoint(login.address) == nil {
                    Text("Нужен HTTPS-адрес без пути, например https://game.example:8443")
                        .font(.footnote).foregroundStyle(.orange)
                        .accessibilityIdentifier("onlineAddressError")
                }
                if !login.initialAddress.isEmpty && login.address != login.initialAddress {
                    Button("Вернуть исходный адрес") { login.address = login.initialAddress }
                        .accessibilityIdentifier("restoreOnlineAddress")
                }
                if login.requiresPassword {
                    Label("Для входа нужен пароль сервера.", systemImage: "lock.fill")
                        .font(.footnote).foregroundStyle(.orange)
                }
                SecureField(login.requiresPassword ? "Пароль сервера" : "Пароль закрытого сервера (если задан)", text: $login.password)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityIdentifier("serverPassword")
                Button {
                    guard let endpoint = login.manualEndpoint else { return }
                    let pwd = login.password
                    login.password = ""
                    Task {
                        await session.join(endpoint, nick: nick, password: pwd) {
                            login.rememberSuccessfulJoin(endpoint)
                        }
                    }
                } label: {
                    Label(session.message.isEmpty ? "Подключиться" : "Повторить подключение", systemImage: "network").frame(maxWidth: .infinity, minHeight: 32)
                }.buttonStyle(.borderedProminent)
                    .disabled(localMap.opening || login.manualEndpoint == nil)
                    .accessibilityIdentifier("connectOnline")
            }
        }
    }

    private var canPanCamera: Bool {
        followCamera && inGame && !loadingRegion && phase == .active && !pinchTookOver && pinch.preview == nil
    }

    private func acceptsCameraTouch(_ source: CameraTouch) -> Bool {
        (cameraTouch == nil || cameraTouch == source) &&
            source.accepts(view: session.viewID, controls: session.controls,
                           vehicle: session.state?.vehicleControl?.vehicleID)
    }

    private func cameraPan(_ source: CameraTouch) -> some Gesture {
        DragGesture(minimumDistance: 8)
            .onChanged { value in
                guard acceptsCameraTouch(source), canPanCamera else { return }
                let car = session.stream.currentCar
                var pan = dragStart ?? CameraOrbit.Pan(orbit ?? CameraOrbit.start(
                    heading: gestureHeading ?? car?.angle ?? session.state?.heading ?? 0,
                    driving: car != nil,
                    presentedRight: car == nil ? nil : freeCamera.view?.pointOfView?.presentation.simdWorldTransform.columns.0))
                pan.update(right: Double(value.translation.width), down: Double(value.translation.height))
                dragStart = pan
                orbit = pan.orbit
            }
            .onEnded { value in
                guard acceptsCameraTouch(source) else { return }
                defer { dragStart = nil }
                guard var pan = dragStart, canPanCamera else { return }
                pan.update(right: Double(value.translation.width), down: Double(value.translation.height))
                orbit = pan.orbit
            }
    }

    private func cameraPinch(_ source: CameraTouch) -> some Gesture {
        MagnificationGesture()
            .updating($pinch) { scale, current, _ in
                guard acceptsCameraTouch(source),
                      followCamera, inGame, !loadingRegion, phase == .active else { return }
                current.update(Double(scale), from: zoom)
            }
            .onChanged { _ in if acceptsCameraTouch(source) { pinchTookOver = true } }
            .onEnded { scale in
                guard acceptsCameraTouch(source),
                      followCamera, inGame, !loadingRegion, phase == .active else { return }
                zoom = pinch.ended(Double(scale), from: zoom)
            }
    }

    // Keep SceneKit's layer and loaded region alive across local panels.
    // The control overlay still unmounts immediately, cancelling held touches.
    @MainActor private func loadVisibleRegion() async {
        await localMap.show(session.stream.regionKey) { node in
            guard let view = freeCamera.view else { return }
            // The renderer prepares textures and geometry asynchronously.
            // A failed prewarm still allows SceneKit's normal lazy upload.
            await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                view.prepare([node], completionHandler: { _ in done.resume() })
            }
        }
    }

    private func viewport(_ world: WorldSnapshot) -> some View {
        GeometryReader { frame in
            let source = CameraTouch(view: session.viewID, cycle: session.controls.id, vehicle: world.vehicleControl?.vehicleID)
            let currentZoom = acceptsCameraTouch(source) ? (pinch.preview ?? zoom) : zoom
            OnlineWorldViewport(world: world, stream: session.stream, visible: inGame,
                                measuring: inGame && !loadingRegion && phase == .active,
                                aspect: Float(frame.size.width / max(1, frame.size.height)),
                                freeCamera: freeCamera, followCamera: followCamera, gestureHeading: gestureHeading,
                                facing: followCamera && world.vehicleControl?.vehicleID == nil ? walkingIntent?.facingDegrees : nil,
                                orbit: orbit, zoom: currentZoom, cameraGestureActive: cameraGestureActive,
                                region: localMap.visibleRegion(for: session.stream.regionKey), floors: localMap.floors, models: localMap.models)
                .contentShape(Rectangle())
                .gesture(cameraPan(source).simultaneously(with: cameraPinch(source))
                    .updating($cameraTouch) { _, first, _ in if first == nil { first = source } },
                    including: followCamera ? .all : .subviews)
                .id(session.viewID)
                .id(followCamera)
                .onChange(of: frame.size.width > frame.size.height) { _ in
                    guard inGame else { return }
                    // Reject late callbacks immediately. The movement loop sends
                    // a single neutral packet once any in-flight request finishes.
                    session.invalidateLayoutTouches()
                    resetControls(keepFeedback: true)
                    dragStart = nil
                    pinchTookOver = false
                }
        }.ignoresSafeArea()
        .allowsHitTesting(inGame && !loadingRegion)
        .accessibilityHidden(!inGame || loadingRegion)
    }

    private func playfield(_ world: WorldSnapshot) -> some View {
        let source = MovementContext(world)
        let cycle = session.controls.id
        let navigation = world.navigation(in: session.stream)
        let destination = guidance?.active(in: navigation) ?? .gps
        let waypoint = destination.waypoint(in: navigation)
        return ZStack {
            VStack(spacing: 6) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 5) {
                        Button { panel = .map } label: {
                            Radar(world: navigation, stream: session.stream, span: 160, selected: destination)
                                .frame(width: 88, height: 88)
                                .overlay(RoundedRectangle(cornerRadius: 12).stroke(.white.opacity(0.35)))
                        }.buttonStyle(.plain).accessibilityLabel("Открыть карту").accessibilityIdentifier("openWorldMap")
                        if let point = waypoint, let distance = point.distance(from: navigation) {
                            let status = destination.checkpointData(in: world)?.inside == true
                                ? "В зоне" : String(format: "%.0f м", distance)
                            Button { showRoute(destination) } label: {
                                HStack(spacing: 3) {
                                    if destination == .gps { Text("GPS") }
                                    else { Image(systemName: destination.icon) }
                                    Text(status)
                                }
                                .font(.caption.bold().monospacedDigit()).foregroundStyle(destination.color)
                                .padding(4).background(.black.opacity(0.68), in: Capsule())
                                .frame(minWidth: 88, minHeight: 36)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityHint("Показать маршрут на карте")
                            .accessibilityLabel("\(destination.title) · \(status)")
                            .accessibilityIdentifier("radarDestination")
                        }
                    }
                    if verticalSizeClass == .compact {
                        feed.frame(maxWidth: .infinity)
                    } else { Spacer(minLength: 0) }
                    VStack(alignment: .trailing, spacing: 5) {
                        RoleplayHUD(world: world).frame(width: 148)
                        HStack(spacing: 5) {
                            if followCamera && (orbit != nil || zoom != FollowZoom()) {
                                Button { orbit = nil; zoom = FollowZoom() } label: { Image(systemName: "viewfinder") }
                                    .accessibilityLabel("Камера за персонажем")
                                    .accessibilityValue(Text("\(Int((zoom.factor * 100).rounded()))%"))
                                    .accessibilityIdentifier("resetFollowCamera")
                            }
                            Button { chat.opened(); panel = .chat } label: {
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
                if verticalSizeClass != .compact { feed }
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: 6) {
                    if verticalSizeClass != .compact {
                        if source.mode == .buttons, let drive = world.vehicleControl {
                            rideStatus(drive, source: source, cycle: cycle)
                        }
                        worldKeys(world, cycle: cycle)
                    }
                    HStack(alignment: .bottom, spacing: 8) {
                        if source.mode == .walk || source.mode == .stick {
                            WalkStick(controlSize: controlSize) { x, down in
                                updateStick(x: x, down: down, source: source, cycle: cycle)
                            }
                        } else if source.mode == .buttons && !session.stream.waitingForVehicle {
                            HStack(spacing: 4) {
                                DriveButton("◀", label: "Руль влево", side: buttonSide, identifier: "drive.left") { setDriveButton(.left, $0, source, cycle) }
                                DriveButton("▶", label: "Руль вправо", side: buttonSide, identifier: "drive.right") { setDriveButton(.right, $0, source, cycle) }
                            }
                        }
                        Spacer(minLength: 0)
                        interactions(world, source: source, cycle: cycle)
                            .controlSize(controlSize == 0 ? .small : controlSize == 2 ? .large : .regular)
                    }
                }.id(source).id(cycle)
                    // End the old touch even if the server refuses the seat change.
                    .id(session.needsRefresh || changingSeat)
                    .disabled(session.controls.pendingReset || session.needsRefresh || changingSeat)
            }
            .padding(12)
            .foregroundStyle(.white)
            .font(.subheadline.weight(.semibold))
        }
    }

    private var feed: some View {
        let drawn = localMap.visibleRegion(for: session.stream.regionKey)?.drawn
        return VStack(spacing: 2) {
            if !session.message.isEmpty {
                Text(session.message).foregroundStyle(.orange).lineLimit(2)
            } else if changingSeat {
                Text("Ожидание ответа сервера…").accessibilityIdentifier("seatChangePending")
            } else if let feedback {
                Text(feedback).lineLimit(2).accessibilityIdentifier("actionFeedback")
            } else if localMap.assets == nil {
                Text("Режим схемы · подключи карту в меню").foregroundStyle(.orange)
            } else if drawn == 0 {
                Text("В папке нет объектов для этой области").foregroundStyle(.orange)
            }
            if let line = latestLine {
                ChatMessageText(line: line).equatable().lineLimit(1).accessibilityIdentifier("lastMessage")
            }
        }
        .font(.caption.weight(.medium)).padding(.horizontal, 9).padding(.vertical, 4)
        .background(.black.opacity(!changingSeat && latestLine == nil && feedback == nil && session.message.isEmpty &&
                                    (drawn ?? 0) > 0 ? 0 : 0.64),
                    in: RoundedRectangle(cornerRadius: 8))
        .allowsHitTesting(false)
    }

    private func rideStatus(_ drive: VehicleControlState, source: MovementContext, cycle: UUID) -> some View {
        // A separate row reserves the label's actual height, including
        // Dynamic Type. The bottom of the controls stays anchored.
        VStack(alignment: .trailing, spacing: 5) {
            if let names = session.stream.companionSummary {
                Text("С вами · \(names)")
                    .font(.caption.weight(.semibold))
                    .lineLimit(1).minimumScaleFactor(0.78)
                    .padding(.horizontal, 9).padding(.vertical, 5)
                    .background(.black.opacity(0.72), in: Capsule())
                    .fixedSize(horizontal: false, vertical: true)
                    .allowsHitTesting(false)
                    .accessibilityIdentifier("ride.companions")
            }
            HStack {
                if let seat = drive.seat, seat > 0 { Text("Место \(seat)") }
                if session.stream.waitingForVehicle {
                    Text("Ждём данные машины…")
                        .font(.caption.bold()).lineLimit(2).minimumScaleFactor(0.8)
                        .padding(8).background(.black.opacity(0.75), in: Capsule())
                        .accessibilityIdentifier("drive.waiting")
                } else if source.mode == .buttons {
                    let value = session.roadSpeed.metresPerSecond.map { String(Int(($0 * 3.6).rounded())) } ?? "—"
                    Text("\(value) км/ч").lineLimit(1).minimumScaleFactor(0.8)
                        .font(.subheadline.bold().monospacedDigit())
                        .padding(.horizontal, 8).padding(.vertical, 6)
                        .background(.black.opacity(0.7), in: Capsule())
                        .accessibilityIdentifier("drive.speed")
                }
                Button("Выйти из машины") { request(.exit, cycle: cycle) }
                    .buttonStyle(SeatButtonStyle(side: buttonSide))
                    .disabled(actions.pending || actionInFlight)
            }
        }
    }

    @ViewBuilder private func worldKeys(_ world: WorldSnapshot, cycle: UUID) -> some View {
        if world.canKey == true || WorldAction.engine.available(in: world) {
            let shortcut = InteractionKey.shortcut(in: world)
            HStack(spacing: 6) {
                if let shortcut {
                    Button { request(.key(shortcut), cycle: cycle) } label: {
                        HStack(spacing: 4) {
                            Image(systemName: shortcut == .alt ? "hand.tap.fill" : "megaphone.fill")
                            Text(shortcut.rawValue)
                        }.padding(.horizontal, 7)
                    }
                    .buttonStyle(WorldButtonStyle(side: buttonSide))
                    .accessibilityLabel(shortcut.title)
                    .accessibilityIdentifier("quickKey." + shortcut.rawValue)
                }
                if WorldAction.engine.available(in: world) {
                    Button { runQuick(QuickCommand(.engine, world: world, cycle: cycle)) } label: {
                        Image(systemName: "power")
                    }
                    .buttonStyle(WorldButtonStyle(side: buttonSide))
                    .accessibilityLabel("Двигатель")
                }
                ForEach(InteractionKey.allCases, id: \.self) { key in
                    if key != shortcut && WorldAction.key(key).available(in: world) {
                        Button { request(.key(key), cycle: cycle) } label: {
                            Text(key.rawValue).font(.headline)
                        }
                        .buttonStyle(WorldButtonStyle(side: buttonSide))
                        .accessibilityLabel(key.title)
                        .accessibilityIdentifier("quickKey." + key.rawValue)
                    }
                }
            }
            .disabled(actions.pending || actionInFlight)
        }
    }

    private func interactions(_ world: WorldSnapshot, source: MovementContext, cycle: UUID) -> some View {
        VStack(alignment: .trailing, spacing: 6) {
            if let drive = world.vehicleControl {
                if drive.vehicleID != nil {
                    if source.mode != .buttons || verticalSizeClass == .compact {
                        rideStatus(drive, source: source, cycle: cycle)
                    }
                    if source.mode == .buttons && !session.stream.waitingForVehicle {
                        HStack(spacing: 4) {
                            DriveButton("Тормоз", label: "Тормоз и задний ход", side: buttonSide, identifier: "drive.brake") { setDriveButton(.brake, $0, source, cycle) }
                            DriveButton("Газ", label: "Газ", side: buttonSide, identifier: "drive.gas") { setDriveButton(.gas, $0, source, cycle) }
                        }
                    }
                } else {
                    if drive.canEnter {
                        Button(drive.driverTarget.map { "За руль · №\($0)" } ?? "За руль") {
                            request(.enter, cycle: cycle, target: drive.driverTarget)
                        }
                            .buttonStyle(SeatButtonStyle(side: buttonSide))
                            .id(drive.driverTarget)
                            .disabled(actions.pending || actionInFlight)
                    }
                    if drive.canEnterPassenger == true {
                        Button(drive.passengerTarget.map { "Пассажиром · G · №\($0)" } ?? "Пассажиром · G") {
                            request(.passenger, cycle: cycle, target: drive.passengerTarget)
                        }
                            #if DEBUG && targetEnvironment(simulator)
                            .buttonStyle(SeatButtonStyle(side: buttonSide, pressed: {
                                session.changeBusDuringPress()
                            }))
                            #else
                            .buttonStyle(SeatButtonStyle(side: buttonSide))
                            #endif
                            .id(drive.passengerTarget)
                            .disabled(actions.pending || actionInFlight)
                    }
                }
            }
            if verticalSizeClass == .compact { worldKeys(world, cycle: cycle) }
        }
        .buttonStyle(.borderedProminent)
        .tint(Color(white: 0.18))
    }

}

private struct SeatButtonStyle: ButtonStyle {
    let side: CGFloat
    var pressed: (() -> Void)? = nil

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, 12)
            .frame(minWidth: side, minHeight: side)
            .background(.black.opacity(configuration.isPressed ? 0.9 : 0.70), in: Capsule())
            .contentShape(Rectangle())
            .onChange(of: configuration.isPressed) { down in
                if down { pressed?() }
            }
    }
}

private struct WorldButtonStyle: ButtonStyle {
    var side: CGFloat = 44

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(minWidth: side, minHeight: side)
            .background(.black.opacity(configuration.isPressed ? 0.9 : 0.70), in: RoundedRectangle(cornerRadius: 9))
            .contentShape(Rectangle())
    }
}

private struct ChatTranscript: View {
    let history: [ChatLine]
    let limit: Int
    @Binding var window: ChatWindow
    @Namespace private var space

    var body: some View {
        let lines = window.rows(history, limit: limit)
        GeometryReader { viewport in
            ScrollViewReader { reader in
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                            ChatMessageText(line: line).equatable().font(.callout)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        Color.clear.frame(height: 1).id("bottom")
                    }
                    .background {
                        GeometryReader { content in
                            let frame = content.frame(in: .named(space))
                            let gap = frame.maxY - viewport.size.height
                            Color.clear.onChange(of: gap) { remaining in
                                window.scrolled(gap: Double(remaining),
                                                scrollable: frame.height > viewport.size.height, rows: lines)
                            }
                        }
                    }
                }
                .clipped()
                .coordinateSpace(name: space)
                .accessibilityIdentifier("chatTranscript")
                .simultaneousGesture(DragGesture(minimumDistance: 4).onChanged { value in
                    window.drag(vertical: Double(value.translation.height), horizontal: Double(value.translation.width))
                })
                .scrollDismissesKeyboard(.interactively)
                .onAppear { reader.scrollTo("bottom", anchor: .bottom) }
                .onChange(of: lines) { _ in
                    window.layoutChanged()
                    if !window.readingHistory { reader.scrollTo("bottom", anchor: .bottom) }
                }
                .onChange(of: viewport.size) { _ in
                    window.layoutChanged()
                    if !window.readingHistory { reader.scrollTo("bottom", anchor: .bottom) }
                }
                .onChange(of: window.readingHistory) { reading in
                    // The pinned and live lists can be identical. In that
                    // case the rows' onChange above will not run on tap.
                    if !reading { reader.scrollTo("bottom", anchor: .bottom) }
                }
            }
        }
    }
}

private struct GameChat: View {
    @ObservedObject var session: RoleplaySession
    @Binding var composition: ChatComposition
    @State private var retryRevision: UUID?
    let close: () -> Void
    @State private var window = ChatWindow()
    @AppStorage("ios.chatLines") private var chatLines = 10
    @AppStorage("ios.chatKeyboard") private var keyboard = 0
    // A temporary switch belongs to this chat panel, not the saved preference.
    @State private var keyboardOverride: Bool?
    private var usesSystemKeyboard: Bool { keyboardOverride ?? (keyboard != 0) }
    @State private var sending = false

    var body: some View {
        let input = ChatRequest.Draft(composition.text)
        let suggestions = composition.suggestions
        VStack(spacing: 8) {
            ChatTranscript(history: session.chatHistory, limit: chatLines, window: $window)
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
            } else if session.chatDelivery.needsConfirmation(for: composition.attempt) {
                Text(session.needsRefresh ? "Нет подтверждения. Проверяем связь с сервером…" :
                     "Ответ потерян. Перед повтором проверь чат или результат команды.")
                    .font(.footnote).foregroundStyle(.orange)
                    .accessibilityIdentifier("chatUnconfirmed")
            } else if !session.message.isEmpty {
                Text(session.message).font(.footnote).foregroundStyle(.orange)
            }
            HStack {
                Button { keyboardOverride = !usesSystemKeyboard } label: {
                    Image(systemName: usesSystemKeyboard ? "keyboard.chevron.compact.down" : "keyboard")
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel(usesSystemKeyboard ? "Клавиатура Bastion" : "Клавиатура телефона")
                .accessibilityHint("Переключить до закрытия чата")
                .accessibilityIdentifier("switchChatKeyboard")
                ChatDraftField(draft: $composition, systemKeyboard: usesSystemKeyboard, send: send)
                    .frame(maxWidth: .infinity, minHeight: 36, maxHeight: 40)
                Text("\(input.count)/\(ChatRequest.limit)").font(.caption.monospacedDigit())
                    .foregroundStyle(input.warning == nil ? Color.secondary : Color.red)
                    .accessibilityIdentifier("chatCount")
                Button(action: send) { Image(systemName: "paperplane.fill") }
                    .buttonStyle(.borderedProminent).accessibilityLabel("Отправить")
                    .disabled(session.busy || session.needsRefresh || sending || input.message == nil)
            }
            if !usesSystemKeyboard {
                GameKeyboard(draft: $composition)
            }
        }.padding(.horizontal, 8).padding(.bottom, 8)

            .toolbar {
                if window.readingHistory {
                    ToolbarItem(placement: .navigationBarLeading) {
                        let unread = window.hasUpdates(session.chatHistory, limit: chatLines)
                        Button { window.follow() } label: {
                            HStack(spacing: 4) {
                                Image(systemName: unread ? "arrow.down.circle.fill" : "arrow.down.circle")
                                Text(unread ? "Новые" : "Вниз")
                                    .font(.subheadline.bold()).lineLimit(1).minimumScaleFactor(0.75)
                            }
                            .frame(minHeight: 40)
                        }
                        .accessibilityLabel(unread ? "Новые сообщения" : "Вниз")
                        .accessibilityIdentifier("chatJumpToLatest")
                    }
                }
                if !session.sentChat.messages.isEmpty || composition.browsing {
                    ToolbarItem(placement: .principal) {
                        HStack(spacing: 0) {
                            Button { composition.older(session.sentChat) } label: {
                                Image(systemName: "arrow.up").frame(width: 44, height: 40)
                            }
                            .accessibilityLabel("Предыдущее отправленное сообщение")
                            .accessibilityIdentifier("chatOlder")
                            .disabled(!composition.canRecallOlder(session.sentChat))
                            Button { composition.newer() } label: {
                                Image(systemName: "arrow.down").frame(width: 44, height: 40)
                            }
                            .accessibilityLabel("Следующее сообщение или черновик")
                            .accessibilityIdentifier("chatNewer")
                            .disabled(!composition.browsing)
                        }
                        .disabled(sending || retryRevision != nil)
                    }
                }
            }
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
        if session.chatDelivery.needsConfirmation(for: composition.attempt) {
            retryRevision = composition.revision
            return
        }
        submit(confirmation: nil)
    }

    private func submit(confirmation: UUID?) {
        guard !sending, !session.busy, !session.needsRefresh,
              session.chatDelivery.permits(composition.attempt, confirmation: confirmation),
              let text = ChatRequest.message(composition.text) else { return }
        let submitted = composition.revision
        let presentation = composition.presentation
        sending = true
        Task {
            defer { sending = false }
            if await session.chat(text, revision: submitted, confirmation: confirmation),
               composition.acknowledge(submitted), composition.presentation == presentation {
                close()
            }
        }
    }
}

// Both keyboards edit the same native field, including selection and paste.
private struct ChatDraftField: UIViewRepresentable {
    @Binding var draft: ChatComposition
    let systemKeyboard: Bool
    let send: () -> Void

    @MainActor final class Coordinator: NSObject, UITextFieldDelegate {
        var owner: ChatDraftField
        var applying = false
        var usingSystem: Bool?

        init(_ owner: ChatDraftField) { self.owner = owner }

        @objc func edited(_ field: UITextField) {
            guard !applying else { return }
            let text = field.text ?? ""
            if !text.utf16.elementsEqual(owner.draft.text.utf16) { owner.draft.text = text }
            textFieldDidChangeSelection(field)
        }

        func textFieldDidChangeSelection(_ field: UITextField) {
            guard !applying, field.isFirstResponder, field.markedTextRange == nil,
                  (field.text ?? "").utf16.elementsEqual(owner.draft.text.utf16),
                  let selected = field.selectedTextRange else { return }
            let start = field.offset(from: field.beginningOfDocument, to: selected.start)
            let count = field.offset(from: selected.start, to: selected.end)
            let range = NSRange(location: start, length: count)
            if owner.draft.selection != range { owner.draft.select(range) }
        }

        func textFieldShouldReturn(_ field: UITextField) -> Bool {
            if field.markedTextRange == nil { owner.send() }
            return false
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UITextField {
        let field = UITextField()
        field.placeholder = "Сообщение или /команда"
        field.accessibilityIdentifier = "chatInput"
        field.borderStyle = .roundedRect
        field.returnKeyType = .send
        field.autocapitalizationType = .none
        field.autocorrectionType = .no
        field.smartDashesType = .no
        field.smartQuotesType = .no
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.delegate = context.coordinator
        field.addTarget(context.coordinator, action: #selector(Coordinator.edited(_:)), for: .editingChanged)
        return field
    }

    func updateUIView(_ field: UITextField, context: Context) {
        let delegate = context.coordinator
        delegate.owner = self
        delegate.applying = true
        defer { delegate.applying = false }
        if delegate.usingSystem != systemKeyboard {
            delegate.usingSystem = systemKeyboard
            // The Bastion rows are already laid out below the field.
            if field.markedTextRange != nil { field.unmarkText() }
            field.inputView = systemKeyboard ? nil : UIView(frame: .zero)
            if field.isFirstResponder { field.reloadInputViews() }
            else {
                DispatchQueue.main.async { [weak field] in
                    guard let field, field.window != nil else { return }
                    field.becomeFirstResponder()
                }
            }
        }
        guard field.markedTextRange == nil else { return }
        if !(field.text ?? "").utf16.elementsEqual(draft.text.utf16) { field.text = draft.text }
        let range = draft.selection
        if let existing = field.selectedTextRange,
           field.offset(from: field.beginningOfDocument, to: existing.start) == range.location,
           field.offset(from: existing.start, to: existing.end) == range.length { return }
        guard let start = field.position(from: field.beginningOfDocument, offset: range.location),
              let end = field.position(from: start, offset: range.length) else { return }
        field.selectedTextRange = field.textRange(from: start, to: end)
    }
}

private struct GameKeyboard: View {
    @Binding var draft: ChatComposition
    private var russian: Bool { draft.russian }
    private var symbols: Bool { draft.symbols }
    @State private var uppercase = false
    @Environment(\.verticalSizeClass) private var vertical

    private var rows: [String] { draft.keyboardRows }

    var body: some View {
        VStack(spacing: 4) {
            ForEach(rows, id: \.self) { row in
                HStack(spacing: 3) {
                    if row == rows.last {
                        key("←") { draft.moveCursor(left: true) }.accessibilityLabel("Курсор влево")
                    }
                    ForEach(Array(row), id: \.self) { character in
                        let label = uppercase ? String(character).uppercased() : String(character)
                        key(label) { append(label) }
                    }
                    if row == rows.last {
                        key("→") { draft.moveCursor(left: false) }.accessibilityLabel("Курсор вправо")
                    }
                }
            }
            HStack(spacing: 3) {
                key(russian ? "EN" : "РУ") { draft.russian.toggle(); draft.symbols = false }
                key(symbols ? (russian ? "АБВ" : "ABC") : "123") { draft.symbols.toggle() }
                key("⇧", active: uppercase) { uppercase.toggle() }.accessibilityLabel("Верхний регистр")
                key("/") { append("/") }
                key("Пробел", width: 75) { append(" ") }
                key(",") { append(",") }
                key(".") { append(".") }
                key("⌫", width: 42) { draft.eraseBackward() }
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
        draft.replaceSelection(with: text)
        uppercase = false
    }
}

struct DriveButton: View {
    let title: String
    let label: String
    let changed: (Bool) -> Void
    @GestureState private var pressed = false

    let side: CGFloat
    let identifier: String

    init(_ title: String, label: String, side: CGFloat, identifier: String, changed: @escaping (Bool) -> Void) {
        self.side = side
        self.identifier = identifier
        self.title = title
        self.label = label
        self.changed = changed
    }

    var body: some View {
        Text(title).lineLimit(1).minimumScaleFactor(0.8)
            .padding(.horizontal, 8).frame(minWidth: side, minHeight: side)
            .contentShape(Rectangle())
            .background(pressed ? Color.orange : Color.black.opacity(0.65))
            .cornerRadius(8).accessibilityLabel(label)
            .accessibilityIdentifier(identifier)
            .gesture(DragGesture(minimumDistance: 0).updating($pressed) { _, state, _ in state = true })
            .onChange(of: pressed) { changed($0) }
            .onDisappear { if pressed { changed(false) } }
    }
}

struct WalkStick: View {
    let controlSize: Int
    var identifier = "onlineStick"
    var label = "Джойстик движения"
    private var size: CGFloat { controlSize == 0 ? 96 : controlSize == 2 ? 128 : 112 }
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
            .accessibilityLabel(Text(label))
            .accessibilityValue(touch == .zero ? Text("По центру") : Text("Отклонён"))
            .accessibilityIdentifier(identifier)
    }
}

// Bundle-only WebKit adapter for the existing Bastion Android/PC dialog renderer.
private struct SharedDialogWebView: UIViewRepresentable {
    let dialog: GameDialog
    let busy: Bool
    let fallback: () -> Void
    let send: @MainActor (Bool, Int, String) async -> Bool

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
            document.addEventListener('submit', function(event) {
                const form = event.target;
                if (!form.matches('form.samp') || !form.querySelector('.list')) return;
                if (!form.querySelector('.list .r.sel[data-i]:not(.hide)')) {
                    event.preventDefault();
                    event.stopImmediatePropagation();
                }
            }, true);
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
                guard let web, let coordinator, coordinator.page == page else { return }
                guard let list else { coordinator.fail(); return }
                web.configuration.userContentController.add(list)
                web.loadFileURL(page, allowingReadAccessTo: page.deletingLastPathComponent().deletingLastPathComponent())
            }
        } else {
            DispatchQueue.main.async { [weak coordinator = context.coordinator] in coordinator?.fail() }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak coordinator = context.coordinator] in
            if let coordinator, !coordinator.ready { coordinator.fail() }
        }
        return web
    }

    func updateUIView(_ web: WKWebView, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        coordinator.render(web)
    }

    static func dismantleUIView(_ web: WKWebView, coordinator: Coordinator) {
        coordinator.active = false
        coordinator.page = nil
        web.stopLoading()
        web.navigationDelegate = nil
        web.configuration.userContentController.removeScriptMessageHandler(forName: "bastionResponse")
    }

    @MainActor final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        var parent: SharedDialogWebView
        var page: URL?
        var ready = false
        var presented: Int?
        var responded = false
        var active = true

        init(_ parent: SharedDialogWebView) { self.parent = parent }

        func fail() {
            guard active else { return }
            active = false
            page = nil
            parent.fallback()
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { fail() }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { fail() }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
                     withError error: Error) { fail() }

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
            web.isUserInteractionEnabled = active && !parent.busy && !responded
            guard active, ready, !responded, presented != parent.dialog.revision else { return }
            guard let bytes = try? JSONEncoder().encode(SharedDialogPayload(parent.dialog)),
                  let payload = String(data: bytes, encoding: .utf8) else { fail(); return }
            presented = parent.dialog.revision
            let script = "window.BastionUI.open(" + payload + "); document.querySelector('#root.on form.samp') !== null"
            web.evaluateJavaScript(script) { [weak self] rendered, error in
                if error != nil || rendered as? Bool != true { self?.fail() }
            }
        }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.name == "bastionResponse", message.frameInfo.isMainFrame,
                  message.frameInfo.request.url?.standardizedFileURL == page?.standardizedFileURL,
                  active, page != nil, ready, !responded, let web = message.webView,
                  presented == parent.dialog.revision else { return }
            // The common renderer clears its DOM before posting the response.
            // Reopen it if the tap raced a poll, without resending the action.
            guard !parent.busy else { presented = nil; render(web); return }
            guard let data = message.body as? [String: Any],
                  let button = data["button"] as? Int, let row = data["row"] as? Int,
                  let text = data["text"] as? String,
                  SharedDialogPayload.validResponse(button: button, row: row, text: text, dialog: parent.dialog)
            else { fail(); return }
            responded = true
            web.isUserInteractionEnabled = false
            let send = parent.send
            Task { @MainActor [weak self, weak web] in
                guard self?.active == true else { return }
                guard await send(button == 1, row, text) else { return }
                guard let self, self.active, let web else { return }
                self.responded = false
                self.presented = nil
                self.render(web)
            }
        }
    }
}

private struct ServerDialogForm: View {
    let dialog: GameDialog
    let busy: Bool
    let send: (Bool, Int, String) -> Void
    @State private var text = ""
    @State private var row = 0
    @State private var confirmRow: Int?
    @State private var query = ""
    @Environment(\.scenePhase) private var phase

    var body: some View {
        let list = DialogList(dialog, query: query)
        let missingRow = dialog.isList && !list.indices.contains(row)
        let dismissOnly = missingRow && dialog.canDismissWithoutSelection
        VStack(spacing: 0) {
            ScrollView {
                fields(list)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
            }
            .clipped()
            .scrollDismissesKeyboard(.interactively)
            Divider()
            HStack {
                Button(dialog.questWindow?.intro == 0 && row > 0 ? "Выбрать" :
                    visibleText(dialog.first.isEmpty ? "Готово" : dialog.first)) {
                    if dismissOnly { respond(false) }
                    else if dialog.questConfirmation(row: row) != nil { confirmRow = row }
                    else { respond(true) }
                }.buttonStyle(.borderedProminent)
                    .disabled((missingRow && !dismissOnly) || dialog.inputWarning(text) != nil)
                    .accessibilityIdentifier("dialogAccept")
                if !dialog.second.isEmpty {
                    Button(visibleText(dialog.second)) { respond(false) }.buttonStyle(.bordered)
                }
                Spacer(minLength: 0)
                if list.searchable {
                    Text("\(list.indices.count) из \(list.lines.count)")
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        .accessibilityIdentifier("dialogResultCount")
                }
            }
            .disabled(busy)
            .padding(.horizontal, 12).padding(.vertical, 8)
        }
        .background(.white.opacity(0.075), in: RoundedRectangle(cornerRadius: 12))
        .alert("Подтверди выбор", isPresented: Binding(
            get: { confirmRow != nil }, set: { if !$0 { confirmRow = nil } }
        ), presenting: confirmRow) { selected in
            Button("Подтвердить", role: .destructive) {
                guard phase == .active, row == selected, dialog.questConfirmation(row: selected) != nil else { return }
                respond(true)
            }
            Button("Отмена", role: .cancel) {}
        } message: { selected in
            Text(dialog.questConfirmation(row: selected) ?? "")
        }
        .onChange(of: phase) {
            if $0 == .background {
                confirmRow = nil
                if dialog.style == 3 { text = "" }
            }
        }
    }
    private func fields(_ list: DialogList) -> some View {
        let account = AccountWindow(dialog)
        return VStack(alignment: .leading, spacing: 12) {
            if let quest = dialog.questWindow {
                let current = quest.steps[quest.cur]
                Text("Первые шаги").font(.title3.bold())
                ProgressView(value: Double(quest.cur), total: Double(quest.steps.count))
                    .tint(.orange)
                Text("Задание \(quest.cur + 1) из \(quest.steps.count) · \(current.title)")
                    .font(.headline).accessibilityIdentifier("questCurrent")
                Text(visibleText(current.hint))
                if quest.need > 0 { Text("Выполнено \(quest.cnt) из \(quest.need)") }
                Text("Награда $\(current.reward) · Всего до $\(quest.sum)").foregroundStyle(.green)
                DisclosureGroup("Все задания") {
                    ForEach(quest.steps.indices, id: \.self) { index in
                        let step = quest.steps[index]
                        HStack {
                            Image(systemName: index < quest.cur ? "checkmark.circle.fill" : "circle")
                            Text(visibleText(step.title))
                            Spacer()
                            Text("$\(step.reward)")
                        }.foregroundStyle(index == quest.cur ? Color.orange : Color.secondary)
                    }
                }
            } else if dialog.title == "[ui:quest]" && dialog.style == 2 {
                Text("Не удалось прочитать задание. Закрой окно и повтори /quest.")
            } else {
                Text(account?.heading ?? visibleText(dialog.title)).font(.title3.bold())
            }
            if list.searchable {
                TextField("Поиск по списку", text: Binding(get: { query }, set: { value in
                    query = value
                    row = DialogList(dialog, query: value).selected(row)
                }))
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .textFieldStyle(.roundedBorder).submitLabel(.search).disabled(busy)
                .accessibilityIdentifier("dialogSearch")
                if list.indices.isEmpty {
                    HStack {
                        Text("Ничего не найдено").foregroundStyle(.secondary)
                            .accessibilityIdentifier("dialogNoResults")
                        Spacer()
                        Button("Сбросить поиск") {
                            query = ""
                            row = DialogList(dialog, query: "").selected(row)
                        }
                        .buttonStyle(.bordered)
                        .disabled(busy)
                        .accessibilityIdentifier("dialogClearSearch")
                    }
                }
            }
            if dialog.isInventory {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 125), spacing: 8)], spacing: 8) {
                    ForEach(list.indices, id: \.self) { index in
                        let cells = list.lines[index].components(separatedBy: "\t").map(visibleText)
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
                ForEach(list.indices, id: \.self) { index in
                    let line = list.lines[index]
                    Button {
                        row = index
                    } label: {
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: row == index ? "checkmark.circle.fill" : "circle")
                                .frame(width: 20)
                                .foregroundStyle(row == index ? Color.orange : Color.secondary)
                            if dialog.isTable {
                                ForEach(Array(line.components(separatedBy: "\t").prefix(8).enumerated()), id: \.offset) { _, cell in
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
                        .accessibilityIdentifier("dialogRow_\(index)")
                        .accessibilityAddTraits(row == index ? .isSelected : [])
                }
            } else {
                if let account {
                    if let name = account.name, !name.isEmpty {
                        Text(verbatim: name).font(.headline).accessibilityIdentifier("accountName")
                    }
                    Text(account.prompt).accessibilityIdentifier("accountPrompt")
                    if let error = account.error, !error.isEmpty {
                        Text(verbatim: visibleText(error)).foregroundStyle(.orange)
                            .accessibilityIdentifier("accountError")
                    }
                } else {
                    Text(visibleText(dialog.body))
                }
                if dialog.style == 3 {
                    SecureField("Пароль персонажа", text: $text)
                        .textContentType(account?.registering == true ? .newPassword : .password)
                        .textFieldStyle(.roundedBorder)
                        .accessibilityIdentifier("dialogPassword")
                        .submitLabel(.done).onSubmit { respond(true) }.disabled(busy)
                } else if dialog.style == 1 {
                    TextField("Ответ", text: $text).textInputAutocapitalization(.never).autocorrectionDisabled().textFieldStyle(.roundedBorder)
                        .accessibilityIdentifier("dialogInput")
                        .submitLabel(.done).onSubmit { respond(true) }.disabled(busy)
                }
                if let warning = dialog.inputWarning(text),
                   account == nil || (!text.isEmpty && warning != account?.prompt) {
                    Text(warning).font(.footnote).foregroundStyle(.orange)
                        .accessibilityIdentifier("dialogWarning")
                }
            }
        }
    }

    private func respond(_ accepted: Bool) {
        guard !busy, !accepted || dialog.inputWarning(text) == nil else { return }
        let selected = dialog.isList && DialogList(dialog, query: query).indices.contains(row)
        guard !accepted || !dialog.isList || selected else { return }
        let value = selected ? visibleText(dialog.cells(at: row).first ?? "").trimmingCharacters(in: .whitespaces)
                             : (accepted && dialog.acceptsText ? text : "")
        if !accepted || dialog.style == 3 { text = "" }
        send(accepted, selected ? row : -1, value)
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
    let stream: WorldStream
    @Binding var guidance: MapGuidance?

    let resume: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            // Reserve a stable tap target even as the route title changes.
            HStack(spacing: 8) {
                if let target = guidance?.active(in: world),
                   let distance = target.waypoint(in: world)?.distance(from: world) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(target.title).font(.subheadline.bold()).lineLimit(1).minimumScaleFactor(0.7)
                        Text(target.checkpointData(in: world)?.inside == true ? "В зоне" : String(format: "%.0f м", distance))
                            .font(.caption.monospacedDigit()).foregroundStyle(target.color)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("mapTargetInfo")
                } else {
                    Text("Карта").font(.headline)
                }
                Spacer(minLength: 0)
                Button(action: resume) {
                    Text("К игре").font(.headline).lineLimit(1)
                        .frame(minWidth: 96, minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain).foregroundStyle(Color.orange)
                .fixedSize().accessibilityIdentifier("resumeOnline")
            }
            .padding(.horizontal, 12).background(Color(uiColor: .systemBackground))
            // Interior and outdoor coordinates require separate gesture state.
            InteractiveWorldMap(world: world, stream: stream, guidance: $guidance)
                .id(world.usesOutdoorMap).id(world.virtualWorld)
        }
    }
}

private extension MapTarget {
    var title: String {
        switch self {
        case .gps: return "Цель GPS"
        case .checkpoint: return "Контрольная точка"
        case .race: return "Гоночная точка"
        }
    }

    var buttonLabel: String {
        switch self {
        case .gps: return "Показать цель GPS"
        case .checkpoint: return "Показать контрольную точку"
        case .race: return "Показать гоночную точку"
        }
    }

    var icon: String {
        switch self {
        case .gps: return "flag.fill"
        case .checkpoint: return "circle.inset.filled"
        case .race: return "flag.checkered"
        }
    }

    var color: Color {
        switch self {
        case .gps: return .green
        case .checkpoint: return .orange
        case .race: return .teal
        }
    }
}

private struct InteractiveWorldMap: View {
    let world: WorldSnapshot
    let stream: WorldStream
    @Binding var guidance: MapGuidance?
    @State private var focus = MapFocus.player()
    private var targets: [MapTarget] { MapTarget.allCases.filter { $0.waypoint(in: world) != nil } }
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
                Radar(world: world, stream: stream, span: map.span, focus: map.center, selected: guidance?.active(in: world), detail: detail)
                    .frame(width: size.width, height: size.height)
                    .clipped()
                    .overlay {
                        MapGestures(viewport: map, world: world, select: choose,
                                    changed: { focus = .manual($0) })
                    }
                controls(map, in: drawing, width: size.width, height: bar)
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
        .onAppear {
            if let target = guidance?.active(in: world) { focus = .route(target) }
        }
        .onChange(of: targets) { _ in focus.removeMissingTarget(in: world) }
        .onDisappear { detail = nil }
    }

    private func choose(_ target: MapTarget) {
        guard target.waypoint(in: world) != nil else { return }
        guidance = MapGuidance(target, in: world)
        focus = .route(target)
    }

    private func zoom(_ map: MapViewport, factor: Double, in size: CGSize) {
        focus = focus.zoomed(from: map, factor: factor, in: size)
    }

    private func controls(_ map: MapViewport, in size: CGSize, width: CGFloat, height: CGFloat) -> some View {
        let side = min(44, height, width / (5.5 + CGFloat(targets.count)))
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
            ForEach(targets, id: \.self) { target in
                Button {
                    choose(target)
                } label: {
                    if target == .gps && width >= 640 {
                        Label(target.buttonLabel, systemImage: target.icon)
                            .padding(.horizontal, 8).frame(height: side)
                    } else {
                        Image(systemName: target.icon).frame(width: side, height: side)
                    }
                }
                .foregroundStyle(target.color)
                .background(target.color.opacity(guidance?.active(in: world) == target ? 0.22 : 0), in: RoundedRectangle(cornerRadius: 9))
                .accessibilityLabel(target.buttonLabel)
                .accessibilityAddTraits(guidance?.active(in: world) == target ? .isSelected : [])
            }
            if world.usesOutdoorMap {
                Button {
                    guidance = nil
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

// Track the fingers on the map itself so lifting one finger can continue
// a drag without waiting for a second gesture recognizer to start.
private struct MapGestures: UIViewRepresentable {
    let viewport: MapViewport
    let world: WorldSnapshot
    let select: (MapTarget) -> Void
    let changed: (MapViewport) -> Void

    func makeUIView(context: Context) -> Surface {
        let surface = Surface()
        surface.isMultipleTouchEnabled = true
        surface.isAccessibilityElement = true
        surface.accessibilityLabel = "Область карты"
        surface.accessibilityIdentifier = "mapCanvas"
        return surface
    }

    func updateUIView(_ uiView: Surface, context: Context) {
        uiView.parent = self
    }

    final class Surface: UIView {
        var parent: MapGestures?
        private var fingers = Set<UITouch>()
        private var track = MapTouchTrack()
        private var tap: (target: MapTarget, origin: CGPoint, size: CGSize, time: TimeInterval)?

        private func sample() {
            guard let parent else { return }
            let size = MapViewport.drawingSize(in: bounds.size)
            let points = fingers.map { touch -> CGPoint in
                let p = touch.location(in: self)
                return CGPoint(x: p.x - (bounds.width - size.width) / 2,
                               y: p.y - (bounds.height - size.height) / 2)
            }
            if let map = track.update(points, size: size, displayed: parent.viewport) {
                parent.changed(map)
            }
        }

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
            tap = nil
            fingers.formUnion(touches)
            if fingers.count == 1, let touch = touches.first, let parent {
                let p = touch.location(in: self)
                if let target = parent.viewport.marker(at: p, in: bounds.size, world: parent.world) {
                    tap = (target, p, bounds.size, touch.timestamp)
                }
            }
            sample()
        }

        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
            if let candidate = tap, let touch = touches.first {
                let p = touch.location(in: self)
                if bounds.size == candidate.size && hypot(p.x - candidate.origin.x, p.y - candidate.origin.y) < 8 {
                    return
                }
                tap = nil
            }
            sample()
        }

        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
            let candidate = tap
            tap = nil
            fingers.subtract(touches)
            sample()
            guard fingers.isEmpty, let candidate, let touch = touches.first, let parent,
                  touch.timestamp - candidate.time < 0.45, bounds.size == candidate.size else { return }
            let p = touch.location(in: self)
            guard hypot(p.x - candidate.origin.x, p.y - candidate.origin.y) < 8,
                  parent.viewport.marker(at: p, in: bounds.size, world: parent.world) == candidate.target else { return }
            parent.select(candidate.target)
        }

        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
            tap = nil
            fingers.removeAll()
            track = MapTouchTrack()
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window == nil {
                tap = nil
                fingers.removeAll()
                track = MapTouchTrack()
            }
        }
    }
}

private struct Radar: View {
    let world: WorldSnapshot
    let stream: WorldStream
    let span: Double
    var focus: CGPoint? = nil
    var selected: MapTarget? = nil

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
            var labels: [(name: String, point: CGPoint, color: Color)] = []
            if showNames {
                layout.reserve(center, radius: 11)
                layout.reserve(CGPoint(x: screenCenter.x, y: 12), radius: 12)
            }
            for vehicle in stream.cars {
                guard let point = stream.carPoints[vehicle.id] else { continue }
                let px = center.x + CGFloat(point.x)*step/20
                let py = center.y + CGFloat(point.z)*step/20
                let location = CGPoint(x: px, y: py)
                let role = world.boardingRole(for: vehicle.id)
                if showNames {
                    layout.reserve(location, radius: 5)
                    if role != nil && CGRect(origin: .zero, size: size).contains(location) {
                        labels.append(("№\(vehicle.id)", location, .green))
                    }
                }
                let icon = Path(roundedRect: CGRect(x:px-4,y:py-3,width:8,height:6),cornerRadius:1)
                ctx.fill(icon, with: .color(role == nil ? .yellow : .green))
            }
            for peer in stream.peers where peer.player.showsMarker {
                let other = peer.player
                let px = center.x + CGFloat(peer.point.x)*step/20
                let py = center.y + CGFloat(peer.point.z)*step/20
                let dot = Path(ellipseIn: CGRect(x:px-3,y:py-3,width:6,height:6))
                ctx.fill(dot, with: .color(Color(uiColor: other.tint ?? .cyan)))
                ctx.stroke(dot, with: .color(.white.opacity(0.8)), lineWidth: 0.75)
                if showNames {
                    let point = CGPoint(x: px, y: py)
                    layout.reserve(point, radius: 4)
                    if !other.displayName.isEmpty && CGRect(origin: .zero, size: size).contains(point) {
                        labels.append((other.displayName, point, Color(uiColor: other.readableNameColor)))
                    }
                }
            }
            func marker(_ offset: (east: Double, north: Double), inset: Double = 10) -> CGPoint {
                let dx = offset.east * Double(scale), dy = -offset.north * Double(scale)
                // A panned map has a different origin. Let the canvas clip the true line.
                if focus != nil { return CGPoint(x: center.x + CGFloat(dx), y: center.y + CGFloat(dy)) }
                let delta = BastionMapProjection.radarOffset(dx: dx, dy: dy,
                    halfWidth: Double(screenCenter.x) - inset, halfHeight: Double(screenCenter.y) - inset)
                return CGPoint(x: center.x + CGFloat(delta.x), y: center.y + CGFloat(delta.y))
            }
            if let gps = world.visibleGPS, let offset = gps.offset(from: world) {
                let target = marker(offset)
                if showNames { layout.reserve(target, radius: 6) }
                var path = Path()
                path.move(to: center); path.addLine(to: target)
                if selected == nil || selected == .gps {
                    ctx.stroke(path, with: .color(.green.opacity(0.7)), style: StrokeStyle(lineWidth: 1.5, dash: [4,4]))
                }
                ctx.fill(Path(ellipseIn: CGRect(x:target.x-5,y:target.y-5,width:10,height:10)),with:.color(.green))
            }
            for kind in [MapTarget.checkpoint, .race] {
                guard let checkpoint = kind.checkpointData(in: world),
                      let delta = checkpoint.waypoint.offset(from: world),
                      checkpoint.distance(from: world) != nil else { continue }
                let radius = CGFloat(checkpoint.ringRadius(pointsPerMetre: Double(scale)))
                let target = marker(delta, inset: max(10, Double(radius) + 2))
                if showNames { layout.reserve(target, radius: radius + 1) }
                if selected == kind {
                    var guide = Path()
                    guide.move(to: center)
                    guide.addLine(to: target)
                    ctx.stroke(guide, with: .color(kind.color), style: StrokeStyle(lineWidth: 1.5, dash: [4, 4]))
                }
                ctx.stroke(Path(ellipseIn: CGRect(x:target.x-radius,y:target.y-radius,width:radius*2,height:radius*2)),
                           with: .color(kind.color),
                           style: StrokeStyle(lineWidth: selected == kind ? 3 : 2, dash: kind == .race ? [4, 3] : []))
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
            if focus == nil {
                for car in stream.cars where world.boardingRole(for: car.id) != nil {
                    guard let bearing = MapLabelLayout.boardingBearing(east: car.x - world.x, north: car.y - world.y) else { continue }
                    var arc = Path()
                    arc.addArc(center: center, radius: 15, startAngle: .radians(bearing - 0.22),
                               endAngle: .radians(bearing + 0.22), clockwise: false)
                    ctx.stroke(arc, with: .color(.black.opacity(0.8)), lineWidth: 5)
                    ctx.stroke(arc, with: .color(.green), lineWidth: 3)
                }
            }
            for label in labels {
                let text = ctx.resolve(Text(label.name).font(.caption2.bold()).foregroundColor(label.color))
                let measured = text.measure(in: CGSize(width: 4096, height: 256))
                guard let frame = layout.place(at: label.point, text: measured) else { continue }
                ctx.fill(Path(roundedRect: frame, cornerRadius: 5), with: .color(.black.opacity(0.76)))
                ctx.draw(text, at: CGPoint(x: frame.midX, y: frame.midY))
            }
            ctx.draw(Text("С").font(.caption.bold()).foregroundColor(.white),at:CGPoint(x:screenCenter.x,y:12))
        }
        .background(Color(red:0.10,green:0.15,blue:0.16),in: RoundedRectangle(cornerRadius:12))
        .clipShape(RoundedRectangle(cornerRadius:12))
        .accessibilityLabel("Рядом игроков: \(stream.markerCount), транспорт: \(stream.cars.count)")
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
    var ground = GroundTrack()
    weak var groundRegion: SCNNode?
    weak var view: SCNView?
    #if DEBUG && targetEnvironment(simulator)
    // The SwiftUI state owner survives replacing the viewport with a menu.
    let stationMonitor = StationCameraMonitor()
    #endif

    @MainActor func movement(_ input: WalkIntent) -> WalkIntent? {
        guard let camera = view?.pointOfView else { return nil }
        let right = camera.presentation.simdWorldTransform.columns.0
        return input.projected(rightX: Double(right.x), rightZ: Double(right.z))
    }
}

#if DEBUG && targetEnvironment(simulator)
private final class StationCameraMonitor: NSObject, SCNSceneRendererDelegate {
    private let lock = NSLock()
    private var samples = CameraRollSamples()

    func renderer(_ renderer: SCNSceneRenderer, didRenderScene scene: SCNScene, atTime time: TimeInterval) {
        guard let camera = renderer.pointOfView else { return }
        let pose = camera.presentation.simdWorldTransform
        let root = scene.rootNode
        if let parent = camera.parent, parent.name == "420" {
            let axis = parent.presentation.simdWorldTransform.columns.0
            lock.lock()
            samples.recordPose(right: pose.columns.0, up: pose.columns.1, position: pose.columns.3)
            samples.recordTurn(error: simd_length(axis - pose.columns.0))
            lock.unlock()
            return
        }
        let actors = root.childNode(withName: "worldOrigin", recursively: false)?.childNodes ?? []
        let axes = (root.childNodes + actors).compactMap { actor -> SIMD3<Float>? in
            guard let body = actor.childNode(withName: "body", recursively: false),
                  let imported = body.childNode(withName: "stationSkin", recursively: false) else { return nil }
            let up = imported.presentation.simdWorldTransform.columns.2
            return SIMD3(up.x, up.y, up.z)
        }
        lock.lock()
        samples.recordPose(right: pose.columns.0, up: pose.columns.1, position: pose.columns.3)
        samples.recordSkins(axes)
        lock.unlock()
    }

    var snapshot: CameraRollSamples {
        lock.lock()
        defer { lock.unlock() }
        return samples
    }
}

private final class StationCameraView: SCNView {
    private var firstFrame = 0
    private let instance = UUID().uuidString
    private var firstSkinFrame = 0

    func setVisible(_ visible: Bool) {
        guard rendersContinuously != visible else { return }
        if visible, let monitor { observe(monitor) }
        else { rendersContinuously = false }
    }
    private var monitor: StationCameraMonitor?

    func observe(_ trace: StationCameraMonitor) {
        let baseline = trace.snapshot
        firstFrame = baseline.count
        firstSkinFrame = baseline.skinFrames
        monitor = trace
        delegate = trace
        rendersContinuously = true
    }

    override var accessibilityValue: String? {
        get {
            if super.accessibilityValue == "turn-follow", let sample = monitor?.snapshot {
                let ready = sample.turnFrames >= 3 && abs(sample.yawDegrees - 28) < 0.1 &&
                    sample.turnError < 0.001 && sample.firstFailure == nil
                let status = ready ? "aligned" : "pending"
                return "turn \(status) frames=\(sample.turnFrames) error=\(sample.turnError) yaw=\(sample.yawDegrees) roll=\(sample.peak)"
            }
            guard super.accessibilityValue == "station: 3 upright" else { return super.accessibilityValue }
            guard window != nil, let sample = monitor?.snapshot,
                  sample.count >= firstFrame + 3 else { return "waiting for rendered frames" }
            let details = "frames=\(sample.count) peak=\(sample.peak) undefined=\(sample.undefinedCount) skins=\(sample.skinFrames) yaw=\(sample.yawDegrees) back=\(sample.horizontalDistance) view=\(instance)"
            if let frame = sample.firstSkinFailure { return "skin failure at frame \(frame) \(details)" }
            guard sample.skinFrames >= firstSkinFrame + 3 else { return "waiting for rendered skins" }
            if let frame = sample.firstFailure { return "camera failure at frame \(frame) \(details)" }
            return "station: 3 upright, level camera \(details)"
        }
        set { super.accessibilityValue = newValue }
    }
}
#endif

// SceneKit calls its delegate on the render thread. Only counters and
// the most recent sample are retained, never an account or a route.
final class WorldFrameMeter: NSObject, SCNSceneRendererDelegate, @unchecked Sendable {
    static let shared = WorldFrameMeter()
    private let lock = NSLock()
    private var owner: ObjectIdentifier?
    private var counter = MotionFrames()
    private var rate = 0
    private var quality = 0
    #if DEBUG && targetEnvironment(simulator)
    private var lastDraw: TimeInterval?
    private var regionAttached: TimeInterval?
    private var firstDraw: (interval: TimeInterval, sinceAttach: TimeInterval)?
    private weak var trackedWorld: SCNNode?
    private weak var trackedCar: SCNNode?
    private weak var trackedRider: SCNNode?
    private weak var trackedLead: SCNNode?
    private var peakConvoyError: Float = 0
    private var convoyFrames = 0
    private var lastWorldX: Float?
    private var startWorldX: Float?
    private var routeDistance: Float = 0
    private var travelFrames = 0
    private var peakCarOffset: Float = 0
    private var peakRiderOffset: Float = 0

    // Sample the transforms actually presented between packets, not only
    // the final SceneKit properties written by the snapshot handler.
    func watchRide(in view: SCNView, world: SCNNode, car: SCNNode, rider: SCNNode, lead: SCNNode?) -> String {
        lock.lock()
        defer { lock.unlock() }
        guard owner == ObjectIdentifier(view) else { return "missing meter" }
        if trackedWorld !== world || trackedCar !== car {
            startWorldX = nil
            lastWorldX = nil
            routeDistance = 0
        }
        trackedWorld = world
        trackedCar = car
        trackedRider = rider
        trackedLead = lead
        let convoy = lead == nil ? "" : ", convoy-frames=\(convoyFrames), convoy-error=\(peakConvoyError)"
        let aligned = peakCarOffset <= 0.02 && peakRiderOffset <= 0.02
        return "moving-frames=\(travelFrames), map-travel=\(routeDistance), car-offset=\(peakCarOffset), rider-offset=\(peakRiderOffset), aligned=\(aligned)" + convoy
    }

    private func sampleRide(_ id: ObjectIdentifier) {
        lock.lock()
        guard owner == id, let world = trackedWorld, let car = trackedCar, let rider = trackedRider else {
            lock.unlock()
            return
        }
        let lead = trackedLead
        lock.unlock()
        // Never hold the diagnostics lock while entering SceneKit.
        let x = world.presentation.simdPosition.x
        let position = car.presentation.simdWorldPosition
        let passenger = rider.presentation.simdWorldPosition
        let ahead = lead?.presentation.simdWorldPosition
        lock.lock()
        defer { lock.unlock() }
        guard owner == id, trackedWorld === world, trackedCar === car, trackedRider === rider else { return }
        // Include frames where only the car ahead moves, even after release.
        if let ahead, trackedLead === lead {
            let error = simd_length(ahead - position - SIMD3<Float>(20, 0, 0))
            peakConvoyError = error.isFinite ? max(error, peakConvoyError) : .infinity
            convoyFrames += 1
        }
        defer { self.lastWorldX = x }
        if startWorldX == nil { startWorldX = x }
        guard let startWorldX, let lastWorldX, abs(lastWorldX - x) > 0.001 else { return }
        routeDistance = max(routeDistance, startWorldX - x)
        travelFrames += 1
        let offset = simd_length(position)
        let drift = simd_length(passenger - position)
        peakCarOffset = offset.isFinite ? max(peakCarOffset, offset) : .infinity
        peakRiderOffset = drift.isFinite ? max(peakRiderOffset, drift) : .infinity
    }

    func markRegionSwap(_ view: SCNView) {
        lock.lock()
        defer { lock.unlock() }
        guard owner == ObjectIdentifier(view) else { return }
        firstDraw = nil
        regionAttached = CACurrentMediaTime()
    }

    var regionFrames: String {
        lock.lock()
        let frame = firstDraw
        lock.unlock()
        guard let frame else { return "" }
        return String(format: "swap-frame=%.1f ms, after-attach=%.1f ms, ",
                      1000 * frame.interval, 1000 * frame.sinceAttach)
    }
    #endif

    @MainActor func attach(_ view: SCNView) {
        lock.lock()
        owner = ObjectIdentifier(view)
        #if DEBUG && targetEnvironment(simulator)
        lastDraw = nil
        regionAttached = nil
        firstDraw = nil
        trackedWorld = nil
        trackedCar = nil
        trackedRider = nil
        trackedLead = nil
        peakConvoyError = 0
        convoyFrames = 0
        startWorldX = nil
        lastWorldX = nil
        routeDistance = 0
        travelFrames = 0
        peakCarOffset = 0
        peakRiderOffset = 0
        #endif
        counter = MotionFrames()
        lock.unlock()
        view.delegate = self
    }

    @MainActor func observe(_ view: SCNView, active: Bool, world: WorldSnapshot, stream: WorldStream) {
        let fps = view.preferredFramesPerSecond
        let smoothing = view.antialiasingMode.rawValue
        lock.lock()
        defer { lock.unlock() }
        guard owner == ObjectIdentifier(view) else { return }
        guard active else { counter.pause(); return }
        if rate != fps || quality != Int(smoothing) {
            counter = MotionFrames()
            rate = fps
            quality = Int(smoothing)
        }
        let observer = stream.observer(in: world)
        counter.observe(point: SceneMotion.position(x: observer.x, y: observer.y, z: observer.z),
                        vehicle: world.vehicleControl?.vehicleID, at: stream.sampledAt,
                        observedAt: CACurrentMediaTime())
        counter.beginScene(at: CACurrentMediaTime())
    }

    @MainActor func endScene(_ view: SCNView) {
        let now = CACurrentMediaTime()
        lock.lock()
        if owner == ObjectIdentifier(view) { counter.endScene(at: now) }
        lock.unlock()
    }

    func animate(_ view: SCNView, duration: TimeInterval) {
        let now = CACurrentMediaTime()
        lock.lock()
        if owner == ObjectIdentifier(view) { counter.animate(at: now, duration: duration) }
        lock.unlock()
    }

    func renderer(_ renderer: SCNSceneRenderer, updateAtTime time: TimeInterval) {
        let now = CACurrentMediaTime()
        lock.lock()
        if owner == ObjectIdentifier(renderer as AnyObject) { counter.willUpdate(at: now) }
        lock.unlock()
    }

    func renderer(_ renderer: SCNSceneRenderer, willRenderScene scene: SCNScene, atTime time: TimeInterval) {
        let now = CACurrentMediaTime()
        lock.lock()
        if owner == ObjectIdentifier(renderer as AnyObject) { counter.willRender(at: now) }
        lock.unlock()
    }

    func renderer(_ renderer: SCNSceneRenderer, didRenderScene scene: SCNScene, atTime time: TimeInterval) {
        let now = CACurrentMediaTime()
        lock.lock()
        if owner == ObjectIdentifier(renderer as AnyObject) {
            counter.rendered(at: now)
            #if DEBUG && targetEnvironment(simulator)
            if let regionAttached, let lastDraw, now >= regionAttached {
                firstDraw = (now - lastDraw, now - regionAttached)
                self.regionAttached = nil
            }
            lastDraw = now
            #endif
        }
        lock.unlock()
        #if DEBUG && targetEnvironment(simulator)
        sampleRide(ObjectIdentifier(renderer as AnyObject))
        #endif
    }

    var report: [String] {
        lock.lock()
        let stats = counter, limit = rate
        lock.unlock()
        var lines = [String]()
        for (label, sample) in [("Пешком", stats.walking), ("Транспорт", stats.riding)] {
            if let fps = sample.rate {
                var line = String(format: "%@ — %.1f FPS за %.1f с (лимит %d)", label, fps, sample.seconds, limit)
                if sample.longest > 0 {
                    line += String(format: ", макс. интервал %.0f мс", sample.longest * 1000)
                    if let before = sample.peak.beforeRender, let drawing = sample.peak.rendering {
                        line += String(format: " (до отрисовки %.1f мс, отрисовка %.1f мс)", before * 1000, drawing * 1000)
                        if let wait = sample.peak.beforeUpdate, let update = sample.peak.updating {
                            line += String(format: ". До начала кадра %.1f мс, обновление сцены %.1f мс", wait * 1000, update * 1000)
                        }
                    }
                }
                if let moving = sample.peak.interpolating {
                    line += String(format: ". Из ожидания на интерполяции %.1f мс", moving * 1000)
                }
                if let applying = sample.peak.applyingScene {
                    line += String(format: ". Из ожидания на применение изменений сцены %.1f мс", applying * 1000)
                }
                if sample.intervals > 0 {
                    line += String(format: ". Средний интервал позиций %.0f мс", sample.seconds * 1000 / Double(sample.intervals))
                }
                if sample.gaps > 0 {
                    line += ". Интервалы кадров свыше 100 мс — \(sample.longGaps) из \(sample.gaps)"
                }
                lines.append(line)
            }
        }
        return lines
    }
}

// Run at the configured display rate during confirmed movement. One
// outstanding wakeup per view rechecks the latest deadline. No display link
// or polling timer is left running when the observer stops or loses focus.
private final class MotionSceneView: SCNView {
    private var drawing = MotionRenderWindow()
    private var scheduled = false

    func track(_ motion: SceneMotion?, active: Bool) {
        let now = CACurrentMediaTime()
        drawing.update(motion, active: active, now: now)
        applyWindow(at: now)
        #if DEBUG && targetEnvironment(simulator)
        if active, motion?.originMoved == true, rendersContinuously { movingSamples += 1 }
        #endif
    }

    private func applyWindow(at now: TimeInterval) {
        let remaining = drawing.remaining(at: now)
        if rendersContinuously != (remaining > 0) { rendersContinuously = remaining > 0 }
        guard remaining > 0, !scheduled else { return }
        scheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0.001, remaining)) { [weak self] in
            guard let self else { return }
            self.scheduled = false
            self.applyWindow(at: CACurrentMediaTime())
        }
    }

    #if DEBUG && targetEnvironment(simulator)
    private var movingSamples = 0
    override var accessibilityValue: String? {
        get {
            guard let value = super.accessibilityValue, value.hasPrefix("road:") else { return super.accessibilityValue }
            let status = rendersContinuously ? "moving" : "idle"
            return value.replacingOccurrences(of: "grid=off,", with: "grid=off, draw=\(status)/\(movingSamples),")
        }
        set { super.accessibilityValue = newValue }
    }
    #endif
}

private struct OnlineWorldViewport: UIViewRepresentable {
    let world: WorldSnapshot
    let stream: WorldStream
    let visible: Bool
    let measuring: Bool
    let aspect: Float
    let freeCamera: FreeCameraView
    let followCamera: Bool
    let gestureHeading: Double?
    let facing: Double?
    let orbit: CameraOrbit?
    let zoom: FollowZoom
    let cameraGestureActive: Bool
    let region: BastionMapRegion?
    let floors: MapFloors?
    let models: [StreamedModel: SCNNode]

    var rendering = RenderSettings()

    func makeCoordinator() -> SceneModel { SceneModel(followCamera: followCamera) }

    func makeUIView(context: Context) -> SCNView {
        #if DEBUG && targetEnvironment(simulator)
        let env = ProcessInfo.processInfo.environment
        let view: SCNView = env["BASTION_SKIN_CHECK"] != nil || env["BASTION_UI_TURN"] != nil
            ? StationCameraView() : MotionSceneView()
        #else
        let view = MotionSceneView()
        #endif
        view.scene = context.coordinator.scene
        view.pointOfView = context.coordinator.camera
        #if DEBUG && targetEnvironment(simulator)
        (view as? StationCameraView)?.observe(freeCamera.stationMonitor)
        #endif
        if view.delegate == nil { WorldFrameMeter.shared.attach(view) }
        view.backgroundColor = UIColor(red: 0.08, green: 0.10, blue: 0.13, alpha: 1)
        rendering.apply(to: view)
        view.allowsCameraControl = !followCamera
        freeCamera.view = view
        view.defaultCameraController.interactionMode = .orbitTurntable
        view.defaultCameraController.target = SCNVector3(0, 0, 0)
        view.accessibilityLabel = "Игроки, транспорт и цели на трёхмерной схеме"
        view.accessibilityIdentifier = "onlineWorld3D"
        return view
    }

    static func dismantleUIView(_ uiView: SCNView, coordinator: SceneModel) {
        (uiView as? MotionSceneView)?.track(nil, active: false)
    }

    func updateUIView(_ uiView: SCNView, context: Context) {
        #if DEBUG && targetEnvironment(simulator)
        if let station = uiView as? StationCameraView {
            station.setVisible(visible)
        }
        #endif
        if visible { rendering.apply(to: uiView) }
        WorldFrameMeter.shared.observe(uiView, active: visible && measuring, world: world, stream: stream)
        if !measuring { (uiView as? MotionSceneView)?.track(nil, active: false) }
        guard visible else { return }
        context.coordinator.update(world, support: freeCamera, stream: stream, aspect: aspect,
                                   gestureHeading: gestureHeading, facing: facing, orbit: orbit, zoom: zoom,
                                   cameraGestureActive: cameraGestureActive, region: region, floors: floors, models: models) { motion in
            if measuring { (uiView as? MotionSceneView)?.track(motion, active: true) }
        }
        if measuring { WorldFrameMeter.shared.endScene(uiView) }
        #if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.environment["BASTION_UI_TURN"] != nil {
            uiView.isAccessibilityElement = true
            uiView.accessibilityValue = context.coordinator.camera.parent === context.coordinator.scene.rootNode
                ? "turn-manual" : "turn-follow"
        } else if ProcessInfo.processInfo.environment["BASTION_SKIN_CHECK"] != nil {
            uiView.isAccessibilityElement = true
            let waitingForVehicle = stream.cars.contains { models[.vehicle($0.model)] == nil }
            uiView.accessibilityValue = waitingForVehicle ? "waiting for vehicle mesh" : context.coordinator.skinReport()
        } else if ProcessInfo.processInfo.environment["BASTION_UI_STATION_DRIVE"] != nil {
            uiView.isAccessibilityElement = true
            uiView.accessibilityValue = context.coordinator.roadReport(stream, world: world, view: uiView)
        }
        #endif
    }

    final class SceneModel {
        private let map = SCNNode()
        private var placedModels: SCNNode?
        private var peerGround = PeerGround()

        private var surfaces: MapFloors?

        private struct CameraQuery: Equatable {
            let origin: SIMD3<Float>
            let yaw, angle, radius, aspect: Float
            let driving: Bool
        }
        private var lastCamera: CameraQuery?
        private var lastArm: FollowCameraOffset?
        private struct ViewInput: Equatable {
            let aspect: Float
            let gestureHeading, facing: Double?
            let orbit: CameraOrbit?
            let zoom: FollowZoom
            let cameraGestureActive: Bool
        }
        private var previousInput: ViewInput?
        private var poseGroups: [ObjectIdentifier: [Int: [SCNMorpher]]] = [:]
        let scene = SCNScene()
        let camera = SCNNode()
        private let gridOrigin = SCNNode()
        private let grid = SCNNode()
        private let worldOrigin = SCNNode()
        private var peerMotion: [String: ActorMotion] = [:]
        private var carMotion: [Int: ActorMotion] = [:]
        private let own = SCNNode()
        private let gpsMarker = SCNNode(geometry: SCNCone(topRadius: 0.42, bottomRadius: 0, height: 1.2))
        private let checkpointRing = SCNNode(geometry: SCNTorus(ringRadius: 1, pipeRadius: 0.09))
        private let raceRing = SCNNode(geometry: SCNTorus(ringRadius: 1, pipeRadius: 0.14))
        private var others: [String: SCNNode] = [:]
        // Text layout is immutable until the server changes a name.
        // Camera gestures need only the width measured at creation.
        private struct NameTag {
            let node: SCNNode
            let title: String
            let width: Float
            struct Style: Equatable {
                let rgb: UInt32?
                let depth: Bool
            }
            var style: Style?
        }
        private var plates: [String: NameTag] = [:]
        private var cars: [Int: VehicleVisual] = [:]
        private var playerSources: [ObjectIdentifier: SCNNode] = [:]
        private var strides: [ObjectIdentifier: WalkingPhase] = [:]
        private var boarding: [ObjectIdentifier: BoardingState] = [:]
        private var previousWorld: Int?
        private var previousInterior: Int?
        private var previousDriver: Int?
        private var cadence = SceneCadence()
        private var renderedModels: [StreamedModel: SCNNode] = [:]
        private let linearMotion = CAMediaTimingFunction(name: .linear)
        private var previousPosition: SIMD3<Double>?
        private var previousAnchor: Int?

        private let followCamera: Bool

        init(followCamera: Bool) {
            self.followCamera = followCamera
            scene.background.contents = UIColor(red: 0.08, green: 0.10, blue: 0.13, alpha: 1)
            camera.camera = SCNCamera()
            camera.camera?.usesOrthographicProjection = !followCamera
            camera.camera?.projectionDirection = .vertical
            camera.camera?.fieldOfView = 65
            if followCamera { camera.camera?.zNear = 0.05 }
            camera.camera?.orthographicScale = 15
            camera.camera?.zFar = 250
            LevelCameraFrame(yaw: 0, arm: FollowCameraOffset(back: 24, up: 18))
                .place(camera, at: SCNVector3(0, 18, 24))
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
            worldOrigin.name = "worldOrigin"
            scene.rootNode.addChildNode(worldOrigin)
            scene.rootNode.addChildNode(own)
            for (marker, color) in [(gpsMarker, UIColor.systemYellow), (checkpointRing, .systemOrange), (raceRing, .systemTeal)] {
                marker.geometry?.firstMaterial?.diffuse.contents = color
                marker.geometry?.firstMaterial?.lightingModel = .constant
                marker.isHidden = true
                worldOrigin.addChildNode(marker)
            }
        }

        #if DEBUG && targetEnvironment(simulator)
        // The driving test uses the ordinary SCNView delegate. Inspect
        // imported materials once per body without forcing extra draws.
        private var texturedBodies = Set<ObjectIdentifier>()
        private var roadSwaps = 0
        private var lateSteps = 0
        private var labelChecks = 0
        private var roadAssets = ""
        private var lostPassenger = false
        private var crossedBeforePlayer = false
        private var floorCheck: String?

        // Simulator fixture only. Measure before touching the gas. Alternate
        // order so the full scan does not always pay the first-query cost.
        private func compareFloors(_ floors: MapFloors) -> String {
            var matches = 0, found = 0, selected = 0, examined = 0, total = 0
            var fast = [Double](), full = [Double]()
            for i in 0..<24 {
                let x = 1738.15 + Double(i / 2) * 1.65
                let y = i.isMultiple(of: 2) ? -1862.7 : -1859.0
                func measure(_ indexed: Bool) -> MapFloors.Result {
                    let before = CACurrentMediaTime()
                    let result = floors.probe(x: x, y: y, center: 12.58, reach: 1.05, indexed: indexed)
                    let micros = (CACurrentMediaTime() - before) * 1e6
                    if indexed { fast.append(micros) } else { full.append(micros) }
                    return result
                }
                let first = (i / 2).isMultiple(of: 2)
                let a = measure(first)
                let b = measure(!first)
                examined += first ? a.examined : b.examined
                selected += first ? a.candidates : b.candidates
                total += first ? b.candidates : a.candidates
                if let p = a.height, let q = b.height {
                    found += 1
                    if abs(p - q) <= 0.003 { matches += 1 }
                } else if a.height == nil && b.height == nil { matches += 1 }
            }
            let ok = matches == 24 && found == 24 && selected > 0 && selected <= examined && examined < total
            func median(_ samples: [Double]) -> Double {
                let sorted = samples.sorted()
                return (sorted[11] + sorted[12]) / 2
            }
            return String(format: "floors=%@ %d/24, present=%d, candidates=%d/%d, boxes=%d, median-us=%.1f/%.1f",
                          ok ? "ok" : "failed", matches, found, selected, total, examined, median(fast), median(full))
        }

        // Same start and end for indexed and full queries, alternating the
        // order. Half cross the pavement, the rest look along the street
        // or towards the facade.
        // Run only before the ride so this cannot affect measured FPS.
        private func compareSightLines(_ floors: MapFloors) -> String {
            var matches = 0, blocked = 0
            var indexed = [Double](), full = [Double]()
            let options: [String: Any] = [
                SCNHitTestOption.backFaceCulling.rawValue: false,
                SCNHitTestOption.searchMode.rawValue: SCNHitTestSearchMode.closest.rawValue
            ]
            for i in 0..<24 {
                let x = Float(1738.15) + Float(i / 2) * 1.65
                let ground = i.isMultiple(of: 2)
                let from = SCNVector3(ground ? x : x - 7, -1859, 15.58)
                let to = SCNVector3(x, i % 4 == 1 ? -1865 : -1859, ground ? 11.08 : 14.25)
                func measure(_ fast: Bool) -> Bool {
                    let start = CACurrentMediaTime()
                    let value = fast ? floors.blocked(from: from, to: to)
                        : !floors.region.hitTestWithSegment(from: from, to: to, options: options).isEmpty
                    let micros = (CACurrentMediaTime() - start) * 1e6
                    if fast { indexed.append(micros) } else { full.append(micros) }
                    return value
                }
                let first = (i / 2).isMultiple(of: 2)
                let a = measure(first)
                let b = measure(!first)
                if a == b { matches += 1 }
                if a { blocked += 1 }
            }
            func median(_ values: [Double]) -> Double {
                let samples = values.sorted()
                return (samples[11] + samples[12]) * 0.5
            }
            let ok = matches == 24 && blocked > 0 && blocked < 24
            return String(format: "sight=%@ %d/24, blocked=%d, sight-us=%.1f/%.1f",
                          ok ? "ok" : "failed", matches, blocked, median(indexed), median(full))
        }

        func roadReport(_ stream: WorldStream, world: WorldSnapshot, view: SCNView) -> String {
            guard let placedModels, let driver = stream.currentCar,
                  let car = cars[driver.id], stream.cars.count == 2 else { return "waiting for road" }
            guard gridOrigin.parent == nil, gridOrigin.animationKeys.isEmpty else { return "grid still moving" }
            for item in stream.cars {
                guard renderedModels[.vehicle(item.model)] != nil,
                      let body = cars[item.id]?.body else { return "waiting for car \(item.model)" }
                let key = ObjectIdentifier(body)
                if !texturedBodies.contains(key) {
                    func textured(_ part: SCNNode) -> Bool {
                        part.geometry?.materials.contains { $0.diffuse.contents is UIImage } == true
                    }
                    var found = textured(body)
                    body.enumerateChildNodes { child, stop in
                        if textured(child) {
                            found = true
                            stop.pointee = true
                        }
                    }
                    guard found else { return "missing textures \(item.model)" }
                    texturedBodies.insert(key)
                }
            }
            guard let rider = stream.peers.first(where: { $0.player.vehicleID == driver.id }),
                  let node = others[rider.key],
                  let medic = stream.peers.first(where: { $0.player.vehicleID == 25 }),
                  let ambulance = cars[25], let plate = plates[medic.key]?.node,
                  (stream.peers.count == 3 || stream.peers.count == 6), stream.peers.allSatisfy({ peer in
                      guard let actor = others[peer.key] else { return false }
                      return playerSources[ObjectIdentifier(actor)] != nil
                  }) else { return "waiting for passenger and pedestrian" }
            guard rider.point.x == 0, rider.point.z == 0,
                  stream.carPoints[driver.id] == rider.point else { return "radar drifted from car" }
            let expected = SceneMotion.position(x: driver.x, y: driver.y, z: driver.z)
            let manual = previousInput?.orbit != nil || previousInput?.gestureHeading != nil
            let expectedParent = manual ? scene.rootNode : car.node
            if placedModels.parent !== worldOrigin || placedModels.simdPosition != .zero ||
                worldOrigin.simdPosition != -expected || carMotion[driver.id]?.position != expected ||
                car.node.parent !== scene.rootNode || camera.parent !== expectedParent || car.node.simdPosition != .zero ||
                ambulance.node.parent !== worldOrigin || node.parent !== car.node || node.simdPosition != .zero ||
                node.simdWorldPosition != car.node.simdWorldPosition || plates[rider.key] != nil ||
                plate.parent !== ambulance.node || simd_length(car.node.simdWorldPosition) > 0.01 {
                lostPassenger = true
            }
            guard !lostPassenger else { return "passenger or camera separated from car" }
            if world.x < 1728, driver.x >= 1728, stream.regionKey?.x == 27 {
                crossedBeforePlayer = true
            }
            let convoy = ProcessInfo.processInfo.environment["BASTION_UI_CONVOY"] != nil
            if convoy {
                guard let lead = carMotion[25], abs(lead.position.x - expected.x - 20) < 0.01,
                      let peer = others[medic.key], peer.parent === ambulance.node,
                      peer.simdPosition == .zero else { return "convoy packet misaligned" }
            }
            let alignment = WorldFrameMeter.shared.watchRide(in: view, world: worldOrigin, car: car.node,
                                                            rider: node, lead: convoy ? ambulance.node : nil)
            if manual && previousInput?.cameraGestureActive == true {
                return labelChecks == 0 ? "panning" : "unexpected wall query"
            }
            let walkers = stream.peers.filter { $0.player.vehicleID == nil }
            let shifts = walkers.compactMap { peer -> String? in
                guard let name = plates[peer.key]?.node, !name.isHidden else { return nil }
                let offset = simd_length(name.simdPosition - SIMD3<Float>(0, 1.05, 0))
                return String(format: "%d=%.2f", peer.player.id ?? -1, offset)
            }.joined(separator: "/")
            if manual {
                return "manual view settled, checks=\(labelChecks), sequence=\(world.sequence), tags=\(shifts),"
            }
            guard !plate.isHidden, (1.7...2.1).contains(plate.simdPosition.y) else {
                return "missing ambulance roof label"
            }
            if floorCheck == nil, let surfaces {
                floorCheck = compareFloors(surfaces) + ", " + compareSightLines(surfaces)
            }
            let supported = walkers.filter { peerGround.sampled($0.key) }.count
            return String(format: "road: 2 textured cars, rider aligned, pedestrian, x=%.2f, roof tag=%.2f, probed=%d/%d, swaps=%d, %@",
                          driver.x, plate.simdPosition.y, supported, walkers.count, roadSwaps, floorCheck ?? "no floors")
                + ", \(alignment), late-steps=\(lateSteps), car-first=\(crossedBeforePlayer), grid=off, tags=\(shifts), " + WorldFrameMeter.shared.regionFrames + roadAssets
        }

        // Read the actual imported mesh after cloning, joints, axis conversion
        // and heading. A placeholder avatar cannot satisfy this check.
        func skinReport() -> String {
            guard placedModels != nil else { return "waiting for station" }
            let actors = [own] + others.keys.sorted().compactMap { others[$0] }
            guard actors.count == 3 else { return "actors: \(actors.count)" }
            for (index, actor) in actors.enumerated() {
                let sources = PlayerRig.parts(in: actor).compactMap { part -> (SCNNode, SCNGeometrySource)? in
                    guard let source = part.geometry?.sources(for: .vertex).first else { return nil }
                    return (part, source)
                }
                guard let (part, source) = sources.max(by: { $0.1.vectorCount < $1.1.vectorCount }),
                      source.vectorCount > 0, source.usesFloatComponents, source.bytesPerComponent == 4,
                      source.componentsPerVector == 3, source.dataStride == 12, source.dataOffset == 0,
                      source.data.count >= source.vectorCount * 12 else { return "missing skin \(index)" }
                let transform = part.simdWorldTransform
                var low = SIMD3<Float>(repeating: .infinity)
                var high = -low
                source.data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
                    for i in 0..<source.vectorCount {
                        let x = bytes.loadUnaligned(fromByteOffset: i * 12, as: Float.self)
                        let y = bytes.loadUnaligned(fromByteOffset: i * 12 + 4, as: Float.self)
                        let z = bytes.loadUnaligned(fromByteOffset: i * 12 + 8, as: Float.self)
                        let p = transform * SIMD4<Float>(x, y, z, 1)
                        let point = SIMD3<Float>(p.x, p.y, p.z)
                        low = simd_min(low, point)
                        high = simd_max(high, point)
                    }
                }
                let size = high - low
                let feet = low.y - actor.simdWorldPosition.y
                guard size.y > max(size.x, size.z), size.y > 1.2, abs(feet + 1) < 0.03 else {
                    return "skin \(index) bounds \(size), feet \(feet)"
                }
            }
            return "station: 3 upright"
        }
        #endif

        private func cameraContact(from focus: SCNVector3, to desired: SCNVector3) -> FollowCameraOffset.Contact? {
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
            let distance = simd_length(SIMD3<Float>(contact.x - focus.x, contact.y - focus.y, contact.z - focus.z))
            return .init(distance, normalY: hit.worldNormal.y)
        }

        // Fallback for interiors and maps without artwork. Build only on
        // demand, then keep the entire subtree off the live scene when hidden.
        private func prepareGrid() {
            gridOrigin.addChildNode(grid)
            let lineColor = UIColor(red: 0.20, green: 0.25, blue: 0.30, alpha: 1)
            for i in -17...17 {
                let p = Float(i) * 5
                addBox(width: 170, height: 0.015, length: 0.035,
                       at: SCNVector3(0, -0.06, p), color: lineColor, to: grid)
                addBox(width: 0.035, height: 0.015, length: 170,
                       at: SCNVector3(p, -0.06, 0), color: lineColor, to: grid)
            }
        }

        private func updateGrid(visible: Bool, origin: SIMD3<Float>, center: @autoclosure () -> SIMD3<Float>,
                                moved: Bool, reset: Bool) {
            let attached = gridOrigin.parent != nil
            guard visible || attached else { return }
            guard !visible || !attached || moved || reset else { return }
            let target = SIMD3<Float>(origin.x, -0.9, origin.z)
            SCNTransaction.begin()
            SCNTransaction.disableActions = true
            if !visible {
                gridOrigin.removeAllAnimations()
                gridOrigin.removeFromParentNode()
            } else {
                if !attached {
                    if grid.parent == nil { prepareGrid() }
                    scene.rootNode.addChildNode(gridOrigin)
                }
                // Recycle cells without interpolating a five-metre reset.
                let cell = center()
                if grid.simdPosition != cell { grid.simdPosition = cell }
                if !attached || reset {
                    gridOrigin.removeAllAnimations()
                    gridOrigin.simdPosition = target
                }
            }
            SCNTransaction.commit()
            if visible && attached && moved && !reset { gridOrigin.simdPosition = target }
        }

        private func updateVehicles(_ world: WorldSnapshot, stream: WorldStream,
                                    models: [StreamedModel: SCNNode], motion: SceneMotion) {
            let streamedIDs = stream.carIDs
            for car in stream.cars {
                guard stream.carPoints[car.id] != nil else { continue }
                // Pool IDs can be reused after a vehicle is destroyed.
                if let old = cars[car.id], old.model != car.model {
                    old.node.removeFromParentNode()
                    cars.removeValue(forKey: car.id)
                }
                let existing = cars[car.id]
                let visual = existing ?? VehicleVisual(model: car.model)
                visual.update(prototype: models[.vehicle(car.model)], paint: car.paint) {
                    vehicleModel(model: car.model, primary: car.paint.primary)
                }
                if existing == nil {
                    cars[car.id] = visual
                    carMotion[car.id] = ActorMotion()
                }
                visual.updateBoardingTarget(eligible: world.boardingRole(for: car.id) != nil) {
                    let label = nameplate("№\(car.id)").node
                    label.renderingOrder = 100
                    label.childNode(withName: "nameBackground", recursively: false)?.renderingOrder = 99
                    label.scale = SCNVector3(0.19, 0.19, 0.19)
                    label.geometry?.firstMaterial?.diffuse.contents = UIColor.systemGreen
                    label.geometry?.firstMaterial?.writesToDepthBuffer = false
                    return label
                }
                let target = SceneMotion.position(x: car.x, y: car.y, z: car.z)
                var track = carMotion[car.id] ?? ActorMotion()
                let heading = car.heading
                let local = stream.currentCar?.id == car.id
                track.observe(position: target, time: stream.sampledAt, scene: motion,
                              vehicle: true, localCar: local, heading: heading)
                carMotion[car.id] = track
                visual.place(root: scene.rootNode, world: worldOrigin, local: local, track: track, heading: heading)
            }
            for id in Array(cars.keys) where !streamedIDs.contains(id) {
                carMotion.removeValue(forKey: id)
                cars.removeValue(forKey: id)?.node.removeFromParentNode()
            }
        }

        func update(_ world: WorldSnapshot, support: FreeCameraView, stream: WorldStream, aspect: Float,
                    gestureHeading: Double?, facing: Double?, orbit: CameraOrbit?, zoom: FollowZoom,
                    cameraGestureActive: Bool, region: BastionMapRegion?, floors: MapFloors?, models: [StreamedModel: SCNNode],
                    onMotion: (SceneMotion) -> Void) {
            guard world.x.isFinite, world.y.isFinite, world.z.isFinite else { return }
            let observer = stream.observer(in: world)
            let newSnapshot = cadence.last != stream.sampledAt
            let selected = (region?.drawn ?? 0) > 0 ? region?.node : nil
            let regionChanged = placedModels !== selected
            let swapping = regionChanged && selected != nil && placedModels != nil
            let inputs = ViewInput(aspect: aspect, gestureHeading: gestureHeading, facing: facing,
                                   orbit: orbit, zoom: zoom, cameraGestureActive: cameraGestureActive)
            let finishedGesture = previousInput?.cameraGestureActive == true && !cameraGestureActive
            // Busy flags and HUD changes invalidate SwiftUI while an action
            // is in flight. Leave active SceneKit transactions untouched.
            let newContent = newSnapshot || regionChanged || renderedModels.count != models.count ||
                models.contains { renderedModels[$0.key] !== $0.value }
            guard newContent || previousInput != inputs else { return }
            previousInput = inputs
            if newSnapshot {
                SCNTransaction.begin()
                SCNTransaction.disableActions = true
                if let gps = world.visibleGPS, LocalWorldPoint(waypoint: gps, relativeTo: world) != nil {
                    gpsMarker.simdPosition = SceneMotion.position(x: gps.x, y: gps.y, z: gps.z + 0.6)
                    gpsMarker.isHidden = false
                } else {
                    gpsMarker.isHidden = true
                }
                updateRing(checkpointRing, world.checkpoint, world: world)
                updateRing(raceRing, world.raceCheckpoint, world: world)
                SCNTransaction.commit()
            }
            if regionChanged {
                #if DEBUG && targetEnvironment(simulator)
                if swapping { roadSwaps += 1 }
                if let region {
                    roadAssets = "shared=\(region.reusedModels)/\(region.uniqueModels), objects=\(region.drawn), missing=\(region.missingTextures)"
                }
                #endif
                placedModels?.removeFromParentNode()
                placedModels = selected
                surfaces = selected.flatMap { node in
                    if let floors, floors.region === node { return floors }
                    return MapFloors(node)
                }
                // Inherit exactly the same in-flight interpolation as cars,
                // pedestrians and markers, even on a mid-packet region swap.
                if let selected {
                    selected.simdPosition = .zero
                    worldOrigin.addChildNode(selected)
                    #if DEBUG && targetEnvironment(simulator)
                    if swapping, let view = support.view { WorldFrameMeter.shared.markRegionSwap(view) }
                    #endif
                }
            }
            let sceneChanged = previousInterior != world.interior || previousWorld != world.virtualWorld
            let riding = world.vehicleControl?.vehicleID != nil
            let elapsed = cadence.travelTime(at: stream.sampledAt)
            let anchorChanged = previousAnchor != stream.currentCar?.id
            let teleported = sceneChanged || anchorChanged || previousDriver != world.vehicleControl?.vehicleID || (previousPosition.map {
                SceneMotion.jumped(from: .zero,
                                   to: SceneMotion.position(x: observer.x - $0.x, y: observer.y - $0.y, z: observer.z - $0.z),
                                   vehicle: riding, elapsed: elapsed)
            } ?? true)
            if teleported || support.groundRegion !== selected || world.vehicleControl?.vehicleID != nil {
                support.ground = GroundTrack()
                support.groundRegion = selected
            }
            if teleported || regionChanged { peerGround = PeerGround() }
            let renderZ: Double
            if let surfaces, world.vehicleControl?.vehicleID == nil {
                renderZ = support.ground.resolve(x: world.x, y: world.y, z: world.z) { center, reach in
                    surfaces.probe(x: world.x, y: world.y, center: center, reach: reach).height
                }
            } else { renderZ = observer.z }
            let origin = -SceneMotion.position(x: observer.x, y: observer.y, z: renderZ)
            let refresh = newContent || teleported
            let motion = cadence.motion(from: previousPosition, to: observer, at: stream.sampledAt,
                                        riding: riding, reset: teleported || (regionChanged && !swapping))
            // Wake the renderer before any camera, name or vehicle queries.
            if motion.reset || motion.originMoved { onMotion(motion) }
            #if DEBUG && targetEnvironment(simulator)
            if let step = motion.vehicleStep, step.elapsed > 0.28 { lateSteps += 1 }
            #endif
            let moved = motion.originMoved
            previousWorld = world.virtualWorld
            previousInterior = world.interior
            previousDriver = world.vehicleControl?.vehicleID
            previousPosition = observer
            previousAnchor = stream.currentCar?.id
            // Publish map and vehicle changes together. In a convoy the
            // two equal translations must start on the same display frame.
            let batchVehicles = refresh && !stream.cars.isEmpty
            if batchVehicles {
                SCNTransaction.begin()
                SCNTransaction.animationDuration = 0
            }
            SCNTransaction.begin()
            SCNTransaction.animationTimingFunction = linearMotion
            SCNTransaction.animationDuration = motion.mapDuration
            if moved || motion.reset || (swapping && worldOrigin.simdPosition != origin) {
                worldOrigin.simdPosition = origin
            }
            let hideMap = placedModels != nil || !world.usesOutdoorMap || map.geometry == nil
            let hideGrid = placedModels != nil || !hideMap
            if !hideMap && (moved || motion.reset || map.isHidden) {
                map.simdPosition = SIMD3(origin.x, -0.97, origin.z)
            }
            if map.isHidden != hideMap { map.isHidden = hideMap }
            updateGrid(visible: !hideGrid, origin: origin, center: SceneMotion.gridCenter(x: observer.x, y: observer.y),
                       moved: moved, reset: motion.reset)
            let ownYaw = PlayerOrientation.radians(world.heading) ?? PlayerOrientation.yaw(of: own)
            // Rotate the visual only. Keep the camera and position independent.
            if facing != nil { SCNTransaction.animationDuration = 0.075 }
            PlayerOrientation.turn(own, to: PlayerOrientation.radians(facing) ?? ownYaw)
            SCNTransaction.commit()
            // Resolve the vehicle first, including removal and model changes
            // at a fixed position, before choosing the camera's parent.
            if refresh { updateVehicles(world, stream: stream, models: models, motion: motion) }
            if batchVehicles { SCNTransaction.commit() }
            if (moved || motion.reset), let view = support.view {
                WorldFrameMeter.shared.animate(view, duration: motion.mapDuration)
            }
            let driving = stream.currentCar != nil
            var cameraChanged = finishedGesture
            if followCamera {
                let anchor = orbit == nil && gestureHeading == nil ? stream.currentCar.flatMap { cars[$0.id]?.node } : nil
                let yaw = PlayerOrientation.radians(orbit?.heading ?? gestureHeading)
                    ?? stream.currentCar?.heading ?? ownYaw
                let angle = Float(orbit?.elevation ?? CameraOrbit.defaultElevation(driving: driving)) * .pi / 180
                let radius = zoom.radius(driving: driving)
                let query = CameraQuery(origin: origin, yaw: yaw, angle: angle, radius: radius,
                                        aspect: aspect, driving: driving)
                if regionChanged || query != lastCamera || camera.parent !== (anchor ?? scene.rootNode) {
                    cameraChanged = true
                    lastCamera = query
                    let distance = radius * cos(angle)
                    func position(_ offset: FollowCameraOffset) -> SCNVector3 {
                        SCNVector3(offset.back * sin(yaw), offset.focusHeight + offset.up, offset.back * cos(yaw))
                    }
                    let desired = FollowCameraOffset(back: distance, up: radius * sin(angle))
                    let resolved = desired.resolved(driving: driving) { ray in
                        cameraContact(from: SCNVector3(0, ray.focusHeight, 0), to: position(ray))
                    }
                    // The car already animates the whole camera arm. Only write
                    // a new local transform for a zoom, obstruction or rebind.
                    if anchor == nil || camera.parent !== anchor || resolved != lastArm {
                        resolved.placeCamera(camera, root: scene.rootNode, vehicle: anchor, yaw: yaw)
                        lastArm = resolved
                    }
                } else if !refresh && !finishedGesture {
                    // Stick-only updates already turned the player above.
                    return
                }
            }
            // GestureState can reset without a final change of yaw or a new
            // network reply. Refit once on release, never raycast per finger move.
            var wallChecks = cameraGestureActive ? 0 : 2
            #if DEBUG && targetEnvironment(simulator)
            labelChecks = 0
            #endif
            func fitPlate(_ tag: NameTag, on node: SCNNode, at target: SIMD3<Float>, height tagHeight: Float,
                          walker: Bool = false) {
                if followCamera, let lens = camera.camera {
                    let plate = tag.node
                    let base = target + SIMD3<Float>(0, tagHeight, 0)
                    let anchor = camera.simdConvertPosition(base, from: nil)
                    if let fit = NameplateFit(x: anchor.x, depth: -anchor.z, aspect: aspect,
                                              verticalFOV: Float(lens.fieldOfView), width: tag.width) {
                        var placement = SIMD2<Float>(fit.shift, 0)
                        // Peers are sorted by distance. No hit tests on a pan,
                        // passengers, off-screen actors or server-disabled LOS.
                        if walker, wallChecks > 0, fit.shift == 0, -anchor.z < 17,
                           world.nameTagLOS ?? true, let geometry = placedModels {
                            wallChecks -= 1
                            #if DEBUG && targetEnvironment(simulator)
                            labelChecks += 1
                            #endif
                            let right = camera.simdWorldTransform.columns.0
                            placement = MapWall.namePlacement(fit, in: geometry, at: base, eye: camera.simdWorldPosition,
                                                              right: SIMD3(right.x, 0, right.z), floors: surfaces)
                        }
                        let offset = placement.x == 0 ? SIMD3<Float>.zero : node.simdConvertVector(SIMD3<Float>(placement.x, 0, 0), from: camera)
                        let position = SIMD3<Float>(offset.x, tagHeight + placement.y, offset.z)
                        if plate.simdPosition != position { plate.simdPosition = position }
                        if plate.simdScale.x != fit.scale { plate.simdScale = SIMD3<Float>(repeating: fit.scale) }
                        if plate.isHidden { plate.isHidden = false }
                    } else if !plate.isHidden {
                        plate.isHidden = true
                    }
                }
            }
            if !refresh {
                if followCamera {
                    for peer in stream.peers {
                        guard let plate = plates[peer.key], let node = plate.node.parent else { continue }
                        // Always start at the unadjusted height. A raised
                        // baseline must not accumulate on every camera drag.
                        let height: Float = peer.player.vehicleID == nil ? 1.05 : plate.node.position.y
                        fitPlate(plate, on: node, at: node.simdWorldPosition, height: height,
                                 walker: peer.player.vehicleID == nil && peer.distanceSquared <= 144)
                    }
                }
                return
            }
            renderedModels = models
            let localBody = setBody(own, prototype: world.skin.flatMap { models[.pedestrian($0)] }, local: true)
            walk(own, body: localBody, x: world.x, y: world.y, elevation: renderZ, reset: teleported, inVehicle: world.vehicleControl?.vehicleID != nil,
                 travelTime: motion.mapDuration, now: stream.sampledAt)
            updateBody(own, body: localBody, x: observer.x, y: observer.y, z: observer.z, vehicle: world.vehicleControl?.vehicleID,
                       inside: driving, reset: sceneChanged, yaw: ownYaw)
            if let surfaces {
                peerGround.update(stream, defaultZ: world.z) { player, center, reach in
                    surfaces.probe(x: player.x, y: player.y, center: center, reach: reach).height
                }
            }
            for peer in stream.peers {
                let player = peer.player
                let peerZ = peerGround.height(for: peer.key) ?? player.z ?? world.z
                let ride = player.vehicleID.flatMap { carMotion[$0] }
                let insideCar = ride != nil
                let heading = PlayerOrientation.radians(player.heading)
                var needsPose: Bool
                let track: ActorMotion
                if let ride {
                    peerMotion.removeValue(forKey: peer.key)
                    track = ride
                    // Refit the roof label on movement or a turn. There is
                    // no separate passenger position animation.
                    needsPose = ride.poseChanged
                } else {
                    var stride = peerMotion[peer.key] ?? ActorMotion()
                    let position = SceneMotion.position(x: player.x, y: player.y, z: peerZ)
                    needsPose = stride.observe(position: position, time: stream.sampledAt, scene: motion,
                                               vehicle: player.vehicleID != nil, heading: heading)
                    peerMotion[peer.key] = stride
                    track = stride
                }
                let target = track.position
                let existing = others[peer.key]
                let node = existing ?? SCNNode()
                if existing == nil { others[peer.key] = node }
                let vehicle = player.vehicleID.flatMap { cars[$0] }
                let binding = PlayerOrientation.bindPeer(node, world: worldOrigin, vehicle: vehicle?.node,
                                                         target: target, heading: heading)
                let anchor = vehicle?.node ?? node
                let companion = insideCar && player.vehicleID == stream.currentCar?.id
                let title = companion ? "" : String(player.displayName.prefix(32))
                var plate = plates[peer.key]
                if title.isEmpty {
                    if let plate { plate.node.removeFromParentNode(); plates.removeValue(forKey: peer.key) }
                    plate = nil
                } else if plate?.title != title {
                    plate?.node.removeFromParentNode()
                    let replacement = nameplate(title)
                    replacement.node.name = "plate"
                    plates[peer.key] = replacement
                    plate = replacement
                    needsPose = true
                }
                let style = NameTag.Style(rgb: player.rgb, depth: world.nameTagLOS ?? true)
                let styleChanged = plate?.style != style
                if let plate = plate?.node {
                    if plate.parent !== anchor {
                        plate.removeFromParentNode()
                        anchor.addChildNode(plate)
                        plate.simdPosition = .zero
                        needsPose = true
                    }
                    if styleChanged {
                        world.configureNameplate(plate)
                        plate.geometry?.firstMaterial?.diffuse.contents = player.readableNameColor
                        plates[peer.key]?.style = style
                    }
                }
                let peerBody = setBody(node, prototype: player.skin.flatMap { models[.pedestrian($0)] }, local: false)
                walk(node, body: peerBody, x: player.x, y: player.y, elevation: peerZ, reset: teleported || track.jumped, inVehicle: player.vehicleID != nil,
                     travelTime: track.duration, now: stream.sampledAt)
                // Door offsets must start at the actual rendered anchor.
                // A passenger's raw coordinates can lag behind their car.
                let peerYaw = binding.yaw
                let crossing = updateBody(node, body: peerBody, x: Double(target.x), y: -Double(target.z), z: Double(target.y),
                                          vehicle: player.vehicleID, inside: insideCar, reset: sceneChanged,
                                          yaw: peerYaw)
                let applyPose = needsPose || binding.changed || crossing
                if applyPose && vehicle == nil && !binding.changed {
                    SCNTransaction.begin()
                    SCNTransaction.animationTimingFunction = linearMotion
                    SCNTransaction.animationDuration = crossing ? 0 : track.duration
                    if node.simdPosition != target { node.simdPosition = target }
                    PlayerOrientation.turn(node, to: peerYaw)
                    SCNTransaction.commit()
                }
                if let plate {
                    var height: Float = 1.05
                    if let vehicle {
                        let space: Float = vehicle.boardingTarget == nil ? 0 : 0.34
                        height = vehicle.roof + 0.14 + space + 0.42 * Float(peer.labelRow)
                    }
                    // A roof model, boarding marker or passenger row can
                    // change the label even while the car is parked.
                    let resized = (vehicle != nil || !followCamera) && plate.node.position.y != height
                    if resized { plate.node.position.y = height }
                    if applyPose || cameraChanged || resized || styleChanged {
                        fitPlate(plate, on: anchor, at: target + origin, height: height,
                                 walker: player.vehicleID == nil && peer.distanceSquared <= 144)
                    }
                }
            }
            for name in Array(others.keys) where !stream.peerKeys.contains(name) {
                plates.removeValue(forKey: name)?.node.removeFromParentNode()
                if let node = others.removeValue(forKey: name) {
                    playerSources.removeValue(forKey: ObjectIdentifier(node))
                    peerMotion.removeValue(forKey: name)
                    strides.removeValue(forKey: ObjectIdentifier(node))
                    poseGroups.removeValue(forKey: ObjectIdentifier(node))
                    boarding.removeValue(forKey: ObjectIdentifier(node))
                    node.removeFromParentNode()
                }
            }
        }

        @discardableResult
        private func updateBody(_ node: SCNNode, body: SCNNode, x: Double, y: Double, z: Double,
                                vehicle: Int?, inside: Bool, reset: Bool, yaw: Float) -> Bool {
            let key = ObjectIdentifier(node)
            let step = boarding[key, default: BoardingState()].update(
                x: x, y: y, z: z, vehicle: vehicle, visible: inside, reset: reset)
            let changed = boarding[key]?.anchorChanged == true
            let actionKey = PlayerRig.seatAction
            let active = body.action(forKey: actionKey) != nil
            if !changed && step == nil && active && inside == (vehicle != nil) { return false }
            if active { body.removeAction(forKey: actionKey) }
            let hidden = inside && step == nil
            if body.isHidden != hidden { body.isHidden = hidden }
            guard let step else {
                if active { PlayerRig.finishSeatPose(body) }
                return changed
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
                PlayerRig.bend(target, weight: CGFloat(bend))
                SCNTransaction.commit()
            }
            body.runAction(.sequence([pose, .run { target in
                target.isHidden = step.entering
                PlayerRig.finishSeatPose(target)
            }]), forKey: actionKey)
            return true
        }

        private func walk(_ node: SCNNode, body: SCNNode, x: Double, y: Double, elevation: Double, reset: Bool, inVehicle: Bool,
                          travelTime: TimeInterval, now: TimeInterval) {
            let key = ObjectIdentifier(node)
            guard let change = strides[key, default: WalkingPhase()].update(
                x: x, y: y, reset: reset, inVehicle: inVehicle, elevation: elevation, travelTime: travelTime, now: now) else { return }
            if !inVehicle, body.action(forKey: PlayerRig.seatAction) != nil {
                body.removeAction(forKey: PlayerRig.seatAction)
                PlayerRig.finishSeatPose(body)
            }
            let gait: WalkingPhase?
            if case .step = change { gait = strides[key] } else { gait = nil }
            body.removeAction(forKey: "settle")
            guard let groups = poseGroups[key], !groups.isEmpty else { return }
            guard let gait else {
                SCNTransaction.begin()
                SCNTransaction.disableActions = true
                for parts in groups.values {
                    for rig in parts {
                        for i in rig.targets.indices { rig.setWeight(0, forTargetAt: i) }
                    }
                }
                SCNTransaction.commit()
                return
            }
            // One clock and transaction for every mesh on this character.
            // Keep the seat bend (index 16) separate from locomotion.
            let cursor = PoseCursor()
            let step = SCNAction.customAction(duration: gait.duration) { _, elapsed in
                let sample = gait.sample(fraction: Double(elapsed) / gait.duration)
                let strength = gait.amplitude(at: Double(elapsed))
                SCNTransaction.begin()
                SCNTransaction.disableActions = true
                for (count, parts) in groups {
                    let blend = count == 16 ? sample.blend : 0
                    let mask = WalkingPhase.poseMask(phase: sample.phase, blend: blend)
                    var dirty = (cursor.previous[count] ?? 0xffff) | mask
                    cursor.previous[count] = mask
                    while dirty != 0 {
                        let i = dirty.trailingZeroBitCount
                        dirty &= dirty - 1
                        guard i < count else { continue }
                        let w = CGFloat(strength * WalkingPhase.weight(i, phase: sample.phase, runBlend: blend))
                        for part in parts where part.weight(forTargetAt: i) != w {
                            part.setWeight(w, forTargetAt: i)
                        }
                    }
                }
                SCNTransaction.commit()
            }
            let end = gait.sample(fraction: 1)
            let fade = SCNAction.customAction(duration: WalkingPhase.fadeDuration) { _, elapsed in
                let strength = gait.amplitude(at: gait.settleDelay + Double(elapsed))
                SCNTransaction.begin()
                SCNTransaction.disableActions = true
                for (count, parts) in groups {
                    let mix = count == 16 ? end.blend : 0
                    for i in 0..<count where ((cursor.previous[count] ?? 0xffff) & (1 << i)) != 0 {
                        let w = CGFloat(strength * WalkingPhase.weight(i, phase: end.phase, runBlend: mix))
                        for part in parts where part.weight(forTargetAt: i) != w {
                            part.setWeight(w, forTargetAt: i)
                        }
                    }
                }
                SCNTransaction.commit()
            }
            body.runAction(.sequence([step, .wait(duration: gait.settleDelay - gait.duration), fade]), forKey: "settle")
        }

        // Private to a single sequential action. The first frame also
        // clears any pose left by an interrupted action on the same body.
        private final class PoseCursor {
            var previous: [Int: Int] = [:]
        }

        private func setBody(_ node: SCNNode, prototype: SCNNode?, local: Bool) -> SCNNode {
            let key = ObjectIdentifier(node)
            let old = node.childNode(withName: "body", recursively: false)
            if let old, playerSources[key] === prototype { return old }
            let color = local ? UIColor(red: 0.79, green: 0.64, blue: 0.29, alpha: 1)
                              : UIColor(red: 0.22, green: 0.72, blue: 0.82, alpha: 1)
            let body = SCNNode()
            let model = prototype.map { PlayerRig.instance(of: $0) } ?? avatar(color: color)
            #if DEBUG && targetEnvironment(simulator)
            if prototype != nil { model.name = "stationSkin" }
            #endif
            body.addChildNode(model)
            body.name = "body"
            old?.removeFromParentNode()
            node.addChildNode(body)
            playerSources[key] = prototype
            let rigs = PlayerRig.parts(in: body).compactMap { $0.morpher }
            poseGroups[key] = Dictionary(grouping: rigs) { min(16, $0.targets.count) }
            return body
        }

        private func updateRing(_ node: SCNNode, _ checkpoint: GameCheckpoint?, world: WorldSnapshot) {
            guard let checkpoint, checkpoint.radius.isFinite, checkpoint.radius > 0,
                  checkpoint.radius <= 2 * LocalWorldPoint.visibleRadius,
                  LocalWorldPoint(waypoint: checkpoint.waypoint, relativeTo: world) != nil,
                  let ring = node.geometry as? SCNTorus else {
                node.isHidden = true
                return
            }
            ring.ringRadius = CGFloat(checkpoint.radius)
            ring.pipeRadius = min(checkpoint.inside ? 0.18 : 0.09, ring.ringRadius / 3)
            node.simdPosition = SceneMotion.position(x: checkpoint.x, y: checkpoint.y, z: checkpoint.z)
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

        private func nameplate(_ name: String) -> NameTag {
            let text = SCNText(string: name, extrusionDepth: 0)
            text.font = UIFont.systemFont(ofSize: 1, weight: .semibold)
            text.flatness = 0.2
            let material = SCNMaterial()
            material.diffuse.contents = UIColor.white
            material.lightingModel = .constant
            text.materials = [material]
            let node = SCNNode(geometry: text)
            let bounds = node.boundingBox
            node.pivot = SCNMatrix4MakeTranslation((bounds.min.x + bounds.max.x) / 2, bounds.min.y, 0)
            // Share the billboard pivot and use the glyph bounds before scaling.
            let width = CGFloat(bounds.max.x - bounds.min.x) + 0.48
            let height = CGFloat(bounds.max.y - bounds.min.y) + 0.24
            let panel = SCNPlane(width: width, height: height)
            panel.cornerRadius = 0.14
            let shade = SCNMaterial()
            shade.lightingModel = .constant
            shade.diffuse.contents = UIColor.black
            shade.transparency = 0.62
            shade.writesToDepthBuffer = false
            panel.materials = [shade]
            let backing = SCNNode(geometry: panel)
            backing.name = "nameBackground"
            backing.position = SCNVector3((bounds.min.x + bounds.max.x) / 2,
                                          (bounds.min.y + bounds.max.y) / 2, -0.01)
            node.addChildNode(backing)
            node.scale = SCNVector3(0.28, 0.28, 0.28)
            node.position = SCNVector3(0, 1.05, 0)
            node.constraints = [SCNBillboardConstraint()]
            return NameTag(node: node, title: name, width: Float(width))
        }
    }
}
