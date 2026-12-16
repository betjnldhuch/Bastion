import SwiftUI

@main
struct BastionApp: App {
    @StateObject private var store = LauncherStore()

    var body: some Scene {
        WindowGroup {
            LauncherView(store: store)
                .preferredColorScheme(.dark)
                .tint(Color(red: 0.91, green: 0.68, blue: 0.32))
        }
    }
}

struct LauncherView: View {
    @ObservedObject var store: LauncherStore
    @AppStorage("nickname") private var nickname = ""
    @State private var showingServers = false
    @State private var playing = false
    @State private var onlineServer: GameServer?
    @FocusState private var editingNick: Bool
    @Environment(\.verticalSizeClass) private var heightClass
    @Environment(\.dynamicTypeSize) private var typeSize
    private var compact: Bool { heightClass == .compact && !typeSize.isAccessibilitySize }
    private let gold = Color(red: 0.91, green: 0.68, blue: 0.32)

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 21) {
                    if compact {
                        HStack(alignment: .top, spacing: 16) {
                            serverCard.frame(maxWidth: .infinity)
                            signIn.frame(maxWidth: .infinity)
                        }
                    } else {
                        hero
                        serverCard
                        signIn
                    }
                    if !store.news.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("Новости").font(.title2.bold())
                            ForEach(Array(store.news.prefix(5).enumerated()), id: \.offset) { _, item in
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(item.date).font(.caption.monospacedDigit()).foregroundStyle(gold)
                                    Text(item.title).font(.headline)
                                    Text(item.body).font(.subheadline).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    if let notice = store.catalogNotice { Text(notice).font(.footnote).foregroundStyle(.secondary) }
                }
                .frame(maxWidth: compact ? 940 : 620, alignment: .leading)
                .padding(.horizontal, 20).padding(.bottom, 30).frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .background {
                Color(red: 0.071, green: 0.078, blue: 0.094).ignoresSafeArea()
                if compact {
                    GeometryReader { geometry in
                        Image("pier_sunset.jpg").resizable().scaledToFill()
                            .frame(width: geometry.size.width, height: geometry.size.height)
                            .clipped().opacity(0.26)
                    }.ignoresSafeArea()
                }
            }
            .navigationTitle("Bastion RP").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink {
                        TrainingSettings(nickname: nickname) {
                            editingNick = false
                            playing = true
                        }
                    } label: {
                        Text("Настройки")
                    }
                    .accessibilityIdentifier("openSettings")
                }
            }
            .task { await store.refresh() }
            .task(id: store.current?.id) { await store.probe() }
            .refreshable { await store.refresh(); await store.probe() }
            .sheet(isPresented: $showingServers) { ServerPicker(store: store) }
            .fullScreenCover(isPresented: $playing) { PortView(nickname: nickname) }
            .fullScreenCover(item: $onlineServer) { server in
                RoleplayView(server: server, nick: nickname, published: store.roleplayEndpoint(for: server))
            }
        }
    }

    private var signIn: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 9) {
                Text("Ник персонажа").font(.headline)
                TextField("Имя_Фамилия латиницей", text: $nickname)
                    .accessibilityIdentifier("nickname")
                    .keyboardType(.asciiCapable)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .textContentType(.nickname).focused($editingNick)
                    .submitLabel(.done).onSubmit { editingNick = false }
                    .padding(13).background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 11))
                if !Catalog.validNickname(nickname) {
                    Text("Пример — Ivan_Petrov. Латиница, 6–24 символа.")
                        .font(.footnote).foregroundStyle(gold)
                }
            }
            if let server = store.current {
                Button {
                    editingNick = false
                    onlineServer = server
                } label: {
                    Label("ИГРАТЬ", systemImage: "play.fill")
                        .font(.headline).frame(maxWidth: .infinity).padding(.vertical, 8)
                }
                .buttonStyle(.borderedProminent).foregroundStyle(.black)
                .accessibilityIdentifier("enterOnline")
                .disabled(!Catalog.validNickname(nickname))
            }
        }
        .padding(16)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(gold.opacity(0.28)))
    }

    private var hero: some View {
        ZStack(alignment: .bottomLeading) {
            GeometryReader { geometry in
                Image("pier_sunset.jpg").resizable().scaledToFill()
                    .frame(width: geometry.size.width, height: geometry.size.height).clipped()
            }
            LinearGradient(colors: [.clear, .black.opacity(0.82)], startPoint: .center, endPoint: .bottom)
            HStack(spacing: 10) {
                Image("logo-shield.png").resizable().scaledToFit().frame(width: 43, height: 51)
                Text("Bastion Online").font(.system(.largeTitle, design: .rounded).weight(.heavy))
            }.padding(15)
        }.frame(height: 130).clipShape(RoundedRectangle(cornerRadius: 16))
        .accessibilityElement(children: .combine)
    }

    private var serverCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button { showingServers = true } label: {
                HStack {
                    Text(store.current?.name ?? "Выбрать сервер").font(.title2.bold())
                    Spacer()
                    Image(systemName: "chevron.up.chevron.down").font(.caption.weight(.bold)).foregroundStyle(gold)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            if let server = store.current {
                Text(server.endpoint.address).font(.subheadline.monospaced()).textSelection(.enabled)
                    .foregroundStyle(.secondary)
                if !server.detail.isEmpty { Text(server.detail).font(.subheadline).foregroundStyle(.secondary) }
                Divider()
                HStack {
                    Group {
                        switch store.status {
                        case .checking: Label("Проверка сервера…", systemImage: "clock")
                        case .idle: Label("Статус неизвестен", systemImage: "circle.dotted")
                        case .noReply: Label("Нет ответа", systemImage: "wifi.slash")
                        case let .received(info):
                            Label("\(info.players) / \(info.capacity) игроков · \(info.latencyMS) мс", systemImage: "person.2.fill")
                        }
                    }.font(.subheadline)
                    Spacer()
                    if case .checking = store.status { ProgressView().controlSize(.small) } else {
                        Button { Task { await store.probe() } } label: { Image(systemName: "arrow.clockwise") }
                            .accessibilityLabel("Проверить онлайн")
                    }
                }
            }
        }.padding(16).background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
    }
}

private struct ServerPicker: View {
    @ObservedObject var store: LauncherStore
    @Environment(\.dismiss) private var dismiss
    @State private var host = ""
    @State private var port = "7777"

    var body: some View {
        NavigationStack {
            Form {
                Section("Серверы") {
                    ForEach(store.choices) { server in
                        Button {
                            store.select(server)
                            dismiss()
                        } label: {
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(server.name).foregroundStyle(.primary)
                                    Text(server.endpoint.address).font(.footnote.monospaced()).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if server.id == store.selection { Image(systemName: "checkmark") }
                            }
                        }
                    }
                }
                Section {
                    TextField("IP или имя хоста", text: $host).keyboardType(.URL)
                        .autocorrectionDisabled().textInputAutocapitalization(.never)
                    TextField("Порт", text: $port).keyboardType(.numberPad)
                    Button("Проверить этот сервер") {
                        if let endpoint = ServerEndpoint(host: host, port: port) {
                            store.setCustom(endpoint)
                            dismiss()
                        }
                    }.disabled(ServerEndpoint(host: host, port: port) == nil)
                } header: { Text("Свой адрес") } footer: {
                    Text("Для проверки по Wi-Fi укажи доступный локальный адрес компьютера с сервером.")
                }
            }
            .navigationTitle("Выбор сервера").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() } } }
            .onAppear {
                if let endpoint = store.custom?.endpoint { host = endpoint.host; port = String(endpoint.port) }
            }
        }
    }
}

private struct TrainingSettings: View {
    let nickname: String
    let openPort: () -> Void

    var body: some View {
        Form {
            Section {
                Button(action: openPort) {
                    Label("Войти в учебный порт", systemImage: "gamecontroller.fill")
                }
                .accessibilityIdentifier("enterPort")
                .disabled(!Catalog.validNickname(nickname))
            } header: {
                Text("Тренировка")
            } footer: {
                Text("Одиночная тренировка на этом iPhone. Прогресс отдельный от RP-сервера.")
            }
        }
        .navigationTitle("Настройки")
        .navigationBarTitleDisplayMode(.inline)
    }
}
