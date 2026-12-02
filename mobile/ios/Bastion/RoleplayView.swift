import SwiftUI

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
    func move(dx: Double, dy: Double) async {
        guard let state, state.testWalking == true, state.spawned, state.dialog == nil else { return }
        await act("move", MoveRequest(dx: dx, dy: dy, sequence: state.sequence + 1))
    }

    private func act<Body: Encodable>(_ name: String, _ body: Body) async {
        guard !busy, let api, let token else { return }
        let id = UUID()
        generation = id // Invalidate an older poll that might still be in flight.
        busy = true
        message = ""
        do {
            let result = try await api.post(name, token: token, body: body, as: WorldSnapshot.self)
            if generation == id { state = result }
        } catch { if generation == id { show(error) } }
        if generation == id { busy = false }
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
    @State private var address: String
    @State private var serverPassword = ""
    @State private var chat = ""
    @StateObject private var session = RoleplaySession()
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    private let key: String

    init(server: GameServer, nick: String, published: RoleplayEndpoint?) {
        self.server = server; self.nick = nick
        let key = "roleplay.endpoint." + server.id
        self.key = key
        _address = State(initialValue: published?.url.absoluteString ?? UserDefaults.standard.string(forKey: key) ?? "")
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 15) {
                    if let world = session.state {
                        Text("\(world.nick) · \(server.name)").font(.headline)
                        if let dialog = world.dialog {
                            ServerDialogForm(dialog: dialog, busy: session.busy) { accepted, row, text in
                                Task { await session.answer(dialog, accepted: accepted, row: row, text: text) }
                            }.id(dialog.revision)
                        } else if !world.spawned {
                            HStack { ProgressView(); Text("Сервер готовит персонажа…") }
                        }
                        if world.spawned {
                            Radar(world: world).frame(height: 200)
                            Text("Координаты  \(Int(world.x))   \(Int(world.y))   \(Int(world.z))")
                                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            if world.testWalking == true && world.dialog == nil {
                                VStack(spacing: 8) {
                                    Text("Локальная тестовая ходьба").font(.caption.bold())
                                    stepButton("arrow.up", "Север", dx: 0, dy: 1)
                                    HStack(spacing: 16) {
                                        stepButton("arrow.left", "Запад", dx: -1, dy: 0)
                                        stepButton("arrow.down", "Юг", dx: 0, dy: -1)
                                        stepButton("arrow.right", "Восток", dx: 1, dy: 0)
                                    }
                                    Text("Тестовая зона 2 м · без игровой геометрии")
                                        .font(.caption2).foregroundStyle(.secondary)
                                }.frame(maxWidth: .infinity).disabled(session.busy)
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
                    if !session.message.isEmpty { Text(session.message).font(.callout).foregroundStyle(.orange) }
                }.frame(maxWidth: 640, alignment: .leading).padding().frame(maxWidth: .infinity)
            }.scrollDismissesKeyboard(.interactively)
            .navigationTitle("Bastion RP").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Выйти") { dismiss() } } }
            .task {
                while !Task.isCancelled {
                    await session.poll()
                    do { try await Task.sleep(nanoseconds: 1_000_000_000) } catch { return }
                }
            }
            .onChange(of: phase) { if $0 == .background { session.leave() } }
            .onDisappear { session.leave() }
        }
    }

    private func stepButton(_ icon: String, _ label: String, dx: Double, dy: Double) -> some View {
        Button {
            Task { await session.move(dx: dx, dy: dy) }
        } label: {
            Image(systemName: icon).frame(width: 44, height: 44)
        }.buttonStyle(.bordered).accessibilityLabel(label)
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
            if dialog.isList {
                if let header = dialog.listHeader { Text(visibleText(header)).font(.caption.bold()) }
                ForEach(Array(dialog.rows.enumerated()), id: \.offset) { index, line in
                    Button {
                        row = index
                    } label: {
                        HStack {
                            Image(systemName: row == index ? "checkmark.circle.fill" : "circle")
                            Text(visibleText(line).replacingOccurrences(of: "\t", with: "   "))
                        }
                    }.buttonStyle(.plain)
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

private struct Radar: View {
    let world: WorldSnapshot
    var body: some View {
        Canvas { ctx, size in
            let center = CGPoint(x: size.width/2, y: size.height/2)
            let step = min(size.width, size.height) / 8
            for i in -4...4 {
                let d = CGFloat(i)*step
                var grid = Path()
                grid.move(to: CGPoint(x: center.x+d,y: 0)); grid.addLine(to: CGPoint(x: center.x+d,y: size.height))
                grid.move(to: CGPoint(x: 0,y: center.y+d)); grid.addLine(to: CGPoint(x: size.width,y: center.y+d))
                ctx.stroke(grid, with: .color(.white.opacity(0.12)))
            }
            for other in world.nearby {
                let px = center.x + CGFloat(other.x - world.x)*step/20
                let py = center.y - CGFloat(other.y - world.y)*step/20
                ctx.fill(Path(ellipseIn: CGRect(x:px-3,y:py-3,width:6,height:6)),with:.color(.cyan))
                ctx.draw(Text(other.name).font(.caption2).foregroundColor(.white), at:CGPoint(x:px,y:py-10))
            }
            ctx.fill(Path(ellipseIn: CGRect(x:center.x-5,y:center.y-5,width:10,height:10)),with:.color(.orange))
            ctx.draw(Text("С").font(.caption.bold()).foregroundColor(.white),at:CGPoint(x:center.x,y:12))
        }
        .background(Color(red:0.10,green:0.15,blue:0.16),in: RoundedRectangle(cornerRadius:12))
        .accessibilityLabel("Рядом игроков: \(world.nearby.count)")
    }
}
