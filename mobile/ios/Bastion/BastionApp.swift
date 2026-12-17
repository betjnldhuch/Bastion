import SwiftUI
import CoreText
import UniformTypeIdentifiers

private enum Brand {
    static let orange = Color(red: 1, green: 122/255, blue: 26/255)
    static let panel = Color(red: 20/255, green: 22/255, blue: 26/255)
    static let typeface: String? = {
        guard let url = Bundle.main.url(forResource: "RussoOne-Regular", withExtension: "ttf", subdirectory: "fonts"),
              let provider = CGDataProvider(url: url as CFURL), let font = CGFont(provider),
              let name = font.postScriptName else { return nil }
        CTFontManagerRegisterGraphicsFont(font, nil)
        return name as String
    }()

    static func title(_ size: CGFloat) -> Font {
        if let typeface { return .custom(typeface, size: size, relativeTo: .headline) }
        return .system(size: size, weight: .heavy)
    }
}

@main
struct BastionApp: App {
    @StateObject private var store = LauncherStore()

    var body: some Scene {
        WindowGroup {
            LauncherView(store: store).preferredColorScheme(.dark).tint(Brand.orange)
        }
    }
}

private struct LaunchRequest: Identifiable {
    let id = UUID()
    let server: GameServer
    let nick: String
    let endpoint: RoleplayEndpoint?
    let requiresPassword: Bool
    let map: LocalMapSession
}

struct LauncherView: View {
    @ObservedObject var store: LauncherStore
    @AppStorage("nickname") private var nickname = ""
    @State private var showingServers = false
    @State private var playing = false
    @State private var launch: LaunchRequest?
    @Environment(\.dynamicTypeSize) private var typeSize: DynamicTypeSize

    var body: some View {
        NavigationStack {
            GeometryReader { bounds in
                let wide = bounds.size.width >= 580 && !typeSize.isAccessibilitySize
                VStack(spacing: 0) {
                    LinearGradient(colors: [Brand.orange, .white.opacity(0.18), .clear],
                                   startPoint: .leading, endPoint: .trailing).frame(height: 1)
                    if wide && bounds.size.height >= 220 {
                        HStack(alignment: .top, spacing: 24) {
                            ScrollView { newsPanel(height: min(112, bounds.size.height * 0.26)) }
                            ScrollView { servers }
                        }.padding(.vertical, 10)
                    } else {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 18) {
                                if !wide { banner(height: 106) }
                                servers
                                news
                            }.padding(.vertical, 12)
                        }
                    }
                    LauncherFooter(store: store, map: store.map, nickname: $nickname, launch: $launch, wide: wide)
                        .id(store.selection)
                }
                .frame(maxWidth: 1050)
                .padding(.horizontal, wide ? 22 : 16)
                .frame(maxWidth: .infinity)
                .scrollDismissesKeyboard(.interactively)
            }
            .background {
                Color(red: 11/255, green: 12/255, blue: 15/255).ignoresSafeArea()
                GeometryReader { proxy in
                    Image("pier_sunset.jpg").resizable().scaledToFill()
                        .frame(width: proxy.size.width, height: proxy.size.height).clipped().opacity(0.18)
                }.ignoresSafeArea()
                LinearGradient(colors: [.clear, .black.opacity(0.8)], startPoint: .top, endPoint: .bottom)
                    .ignoresSafeArea()
            }
            .navigationTitle("Bastion RP").navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    HStack(spacing: 8) {
                        Image("logo-shield.png").resizable().scaledToFit().frame(width: 24, height: 28)
                        Text("BASTION ONLINE").font(Brand.title(12)).tracking(1.7)
                    }.accessibilityElement(children: .combine)
                }
                ToolbarItem(placement: .principal) { Color.clear.frame(width: 1, height: 1) }
                ToolbarItem(placement: .navigationBarTrailing) {
                    NavigationLink {
                        LauncherSettings(nickname: nickname, map: store.map) {
                            playing = true
                        }
                    } label: {
                        Label("Настройки", systemImage: "gearshape").labelStyle(.iconOnly)
                    }.accessibilityIdentifier("openSettings")
                }
            }
            .task { await store.refresh() }
            .refreshable { await store.refresh(); await store.probe() }
            .task(id: store.current?.id) { await store.probe() }
            .task(id: store.selection) { await store.map.restore() }
            .sheet(isPresented: $showingServers) { ServerPicker(store: store) }
            .fullScreenCover(isPresented: $playing) { PortView(nickname: nickname) }
            .fullScreenCover(item: $launch) { request in
                RoleplayView(server: request.server, nick: request.nick,
                             published: request.endpoint, requiresPassword: request.requiresPassword, map: request.map)
            }
        }
    }

    private func banner(height: CGFloat) -> some View {
        Image("logo_banner.png").resizable().scaledToFit()
            .frame(maxWidth: .infinity, maxHeight: height, alignment: .leading)
            .accessibilityLabel("Bastion Online")
    }

    private func newsPanel(height: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            banner(height: height)
            news
        }
    }

    private var news: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("НОВОСТИ").font(Brand.title(12)).tracking(1.5).foregroundStyle(.secondary)
            if let notice = store.catalogNotice { Text(notice).font(.footnote).foregroundStyle(.secondary) }
            if store.news.isEmpty { Text("Пока новостей нет").font(.callout) }
            ForEach(Array(store.news.prefix(10).enumerated()), id: \.offset) { _, item in
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.date).font(.caption.monospacedDigit()).foregroundStyle(Brand.orange)
                    Text(item.title).font(.subheadline.bold())
                    Text(item.body).font(.footnote).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var servers: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("ВЫБЕРИ СЕРВЕР").font(Brand.title(12)).tracking(1.4).foregroundStyle(.secondary)
                Spacer()
                Button { showingServers = true } label: {
                    Image(systemName: "plus").frame(width: 36, height: 36)
                }.accessibilityLabel("Свой сервер").accessibilityIdentifier("chooseServer")
                Button {
                    Task { await store.refresh(); await store.probe() }
                } label: {
                    Image(systemName: "arrow.clockwise").frame(width: 36, height: 36)
                }.disabled(store.updating).accessibilityLabel("Обновить серверы и новости")
            }
            if store.choices.isEmpty {
                Text("Нет доступных серверов. Обнови список или добавь свой адрес.").font(.callout)
            }
            ForEach(store.choices) { server in
                let selected = store.selection == server.id
                Button { store.select(server) } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(server.name).font(Brand.title(18)).foregroundStyle(.white)
                            Spacer()
                            Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(selected ? Brand.orange : Color.secondary)
                        }
                        if !server.detail.isEmpty {
                            Text(server.detail).font(.footnote).foregroundStyle(.secondary)
                        }
                        if selected { serverStatus }
                    }
                    .padding(12)
                    .background(Brand.panel.opacity(0.93), in: RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12)
                        .stroke(selected ? Brand.orange : Color.white.opacity(0.14), lineWidth: 1.5))
                }.buttonStyle(.plain)
                 .accessibilityAddTraits(selected ? .isSelected : [])
            }
            if store.current != nil { MapFilesButton(map: store.map, location: .launcher) }
        }
    }

    @ViewBuilder private var serverStatus: some View {
        switch store.status {
        case .checking: Label("Проверка сервера…", systemImage: "clock").font(.caption)
        case .idle: Text("Статус неизвестен").font(.caption)
        case .noReply: Label("Нет ответа на запрос онлайна", systemImage: "wifi.slash").font(.caption)
        case let .received(info):
            HStack(spacing: 6) {
                Circle().fill(.green).frame(width: 7, height: 7)
                if info.hasPassword {
                    Image(systemName: "lock.fill").accessibilityLabel("Закрытый сервер")
                }
                Text("\(info.players) / \(info.capacity) игроков")
                Spacer()
                Text("\(info.latencyMS) мс").foregroundStyle(Brand.orange)
            }.font(.caption.monospacedDigit())
            ProgressView(value: Double(info.players), total: Double(max(1, info.capacity)))
        }
    }

}

private struct LauncherFooter: View {
    @ObservedObject var store: LauncherStore
    @ObservedObject var map: LocalMapSession
    @Binding var nickname: String
    @Binding var launch: LaunchRequest?
    let wide: Bool
    @FocusState private var editingNick: Bool
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var confirmingInstall = false
    @State private var pending: GameCachePackage?

    private var name: String { nickname.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var primary: LauncherAction { .primary(assets: map.assets, package: map.package) }

    private func enter() {
        guard let server = store.current, store.map === map, !map.opening,
              Catalog.validNickname(name) else { return }
        editingNick = false
        nickname = name
        launch = LaunchRequest(server: server, nick: name, endpoint: store.roleplayEndpoint(for: server),
                               requiresPassword: store.requiresPassword, map: map)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Divider()
            if map.opening {
                MapInstallStatus(map: map, cancelID: "launcher.cancelGameInstall")
            } else {
                actions
            }
        }.padding(.vertical, 8)
        .alert("Установить кэш игры?", isPresented: $confirmingInstall, presenting: pending) { package in
            Button("Скачать и установить") {
                guard store.map === map, primary == .install(package) else { return }
                Task { await map.downloadAndInstall(package) }
            }
            Button("Отменить", role: .cancel) {}
        } message: { package in
            let size = (package.requiredSpace(received: 0) + 999_999) / 1_000_000
            Text("Загрузка — \(package.bytes / 1_000_000) МБ. Для установки нужно \(size) МБ свободного места. Оставь приложение открытым.")
        }
    }

    private var actions: some View {
        VStack(alignment: .leading, spacing: 6) {
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout()) : AnyLayout(HStackLayout(spacing: 12))
            layout {
                HStack(spacing: 8) {
                    Image(systemName: "person.fill").foregroundStyle(Brand.orange)
                    TextField("Имя_Фамилия", text: $nickname)
                        .accessibilityLabel("Твой ник")
                        .accessibilityIdentifier("nickname")
                        .keyboardType(.asciiCapable).textInputAutocapitalization(.never).autocorrectionDisabled()
                        .textContentType(.nickname).focused($editingNick)
                        .submitLabel(.done).onSubmit { editingNick = false }
                }.padding(.horizontal, 12).frame(minHeight: 48)
                    .background(Brand.panel, in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10)
                        .stroke(editingNick ? Brand.orange : Color.white.opacity(0.15)))
                if store.current != nil {
                    switch primary {
                    case .install(let package):
                        Button {
                            editingNick = false
                            pending = package
                            confirmingInstall = true
                        } label: {
                            Text("УСТАНОВИТЬ").font(Brand.title(15))
                                .frame(minWidth: wide ? 190 : 105, minHeight: 34)
                        }
                        .buttonStyle(.borderedProminent).foregroundStyle(.black)
                        .accessibilityIdentifier("launcher.downloadGameCache")
                    case .play, .connect:
                        Button(action: enter) {
                            Label(primary == .play ? "ИГРАТЬ" : "ВОЙТИ", systemImage: "play.fill")
                                .font(Brand.title(16)).frame(minWidth: wide ? 190 : 100, minHeight: 34)
                        }
                        .buttonStyle(.borderedProminent).foregroundStyle(.black)
                        .accessibilityIdentifier("enterOnline")
                        .disabled(!Catalog.validNickname(name))
                    }
                }
            }
            if case .install(let package) = primary {
                HStack {
                    Text("Кэш игры · \(package.bytes / 1_000_000) МБ").foregroundStyle(.secondary)
                        .accessibilityIdentifier("launcher.cacheSize")
                    Spacer()
                    Button("Ручной вход", action: enter)
                        .accessibilityIdentifier("enterOnline")
                        .frame(minHeight: 34)
                        .disabled(!Catalog.validNickname(name))
                }.font(.subheadline)
            }
            if !Catalog.validNickname(name) {
                Text("Например, Ivan_Petrov. Латиница, 6–24 символа.").font(.caption).foregroundStyle(.secondary)
            }
        }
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

private struct MapInstallStatus: View {
    @ObservedObject var map: LocalMapSession
    let cancelID: String

    var body: some View {
        if let progress = map.installation {
            TimelineView(.periodic(from: .now, by: 0.25)) { _ in
                let fraction = min(1, max(0, progress.fractionCompleted))
                HStack {
                    if progress.totalUnitCount <= 0 {
                        ProgressView("Проверка ZIP…")
                    } else {
                        ProgressView(value: fraction) {
                            Text(progressLabel(progress, fraction: fraction)).monospacedDigit()
                        }.progressViewStyle(.linear)
                    }
                    Spacer()
                    Button(progress.isCancelled ? "Отмена…" : "Отменить") { progress.cancel() }
                        .buttonStyle(.borderless).disabled(progress.isCancelled)
                        .accessibilityIdentifier(cancelID)
                }
            }
        } else {
            HStack { ProgressView(); Text("Проверка файлов…") }
        }
    }

    private func progressLabel(_ progress: Progress, fraction: Double) -> String {
        if map.downloading {
            if fraction >= 1 { return "Проверка SHA-256…" }
            return "Загрузка · \(progress.completedUnitCount / 1_000_000) из \(progress.totalUnitCount / 1_000_000) МБ"
        }
        return fraction >= 1 ? "Проверка карты…" : "Установка · \(Int(fraction * 100)) %"
    }
}

struct MapFilesButton: View {
    enum Location { case launcher, settings, game }
    @ObservedObject var map: LocalMapSession
    let location: Location
    private var details: Bool { location != .launcher }

    // The launcher remains in the accessibility tree beneath a full-screen cover.
    private func identifier(_ action: String) -> String {
        switch location {
        case .launcher: return "launcher." + action
        case .settings: return "settings." + action
        case .game: return action
        }
    }

    @State private var choosing = false
    @State private var archive = true
    @State private var errorText = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if map.opening {
                if details { MapInstallStatus(map: map, cancelID: identifier("cancelGameInstall")) }
            } else {
                if map.assets?.ready == true {
                    Label("Карта подключена", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    if map.assets?.readyWithTextures == true {
                        Text("Текстуры интерьеров и транспорта подключены.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                if let package = map.offeredDownload, details || map.assets?.ready == true {
                    Button {
                        errorText = ""
                        let selected = map
                        Task { await selected.downloadAndInstall(package) }
                    } label: {
                        HStack {
                            Image(systemName: "arrow.down.circle.fill")
                            Text("Скачать и установить").fontWeight(.semibold)
                            Spacer(minLength: 4)
                            Text("\(package.bytes / 1_000_000) МБ").monospacedDigit()
                        }.font(.subheadline).frame(minHeight: 34)
                    }
                    .buttonStyle(.borderedProminent).foregroundStyle(.black)
                    .accessibilityIdentifier(identifier("downloadGameCache"))
                }
                if map.offeredDownload == .peace {
                    Text(map.assets?.ready == true
                         ? "Обнови кэш, чтобы подключить текстуры интерьеров и транспорта."
                         : "Полный кэш Peace с текстурами интерьеров и транспорта.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) { importButtons }.fixedSize(horizontal: true, vertical: false)
                    VStack(alignment: .leading) { importButtons }
                }
            }
            if !errorText.isEmpty { Text(errorText).font(.footnote).foregroundStyle(.orange) }
            if let assets = map.assets, !assets.ready {
                Text("Не найдены \(assets.missing.joined(separator: ", ")).").font(.footnote).foregroundStyle(.orange)
            }
            if !map.opening {
                if (details || map.hasError), !map.message.isEmpty {
                    Text(map.message).font(.footnote).foregroundStyle(map.hasError ? Color.orange : Color.secondary)
                }
                if let assets = map.assets, map.offeredDownload != .peace,
                   !assets.interiorTextures || !assets.vehicleTextures {
                    let folders: [String?] = [assets.interiorTextures ? nil : "gta_int", assets.vehicleTextures ? nil : "txd"]
                    Text("Дополнительные текстуры не найдены в texdb (\(folders.compactMap { $0 }.joined(separator: ", "))).")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if map.assets == nil && map.package == nil {
                    Text("Выбери ZIP с кэшем игры или папку с data и texdb.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
        .fileImporter(isPresented: $choosing, allowedContentTypes: archive ? [.zip] : [.folder]) { result in
            switch result {
            case .success(let url):
                let selectedMap = map
                let isArchive = archive
                Task { await selectedMap.open(url, archive: isArchive) }
            case .failure(let error):
                if (error as NSError).code != NSUserCancelledError { errorText = error.localizedDescription }
            }
        }
    }

    @ViewBuilder private var importButtons: some View {
        Button {
            errorText = ""
            archive = true
            choosing = true
        } label: {
            Label("Установить ZIP", systemImage: "archivebox").frame(minHeight: 32)
        }.buttonStyle(.bordered).accessibilityIdentifier(identifier("installGameZip"))
        Button {
            errorText = ""
            archive = false
            choosing = true
        } label: {
            Label("Папка", systemImage: "folder").frame(minHeight: 44)
        }.buttonStyle(.borderless).accessibilityIdentifier(identifier("selectGameMap"))
    }
}

private struct LauncherSettings: View {
    let nickname: String
    @ObservedObject var map: LocalMapSession
    let openPort: () -> Void
    @AppStorage("ios.followCamera") private var followCamera = true
    @AppStorage("ios.sharedDialogs") private var sharedDialogs = true
    @AppStorage("ios.frameRate") private var frameRate = 30
    @AppStorage("ios.smoothing") private var smoothing = true
    @AppStorage("ios.chatLines") private var chatLines = 15
    @AppStorage("ios.controls") private var controls = 1

    var body: some View {
        Form {
            Section("Файлы игры") {
                MapFilesButton(map: map, location: .settings)
                Button("Проверить файлы заново") { Task { await map.restore(recheck: true) } }
                    .disabled(map.opening || map.assets == nil)
            }
            Section("Графика и управление") {
                Picker("Лимит FPS", selection: $frameRate) {
                    ForEach([30, 60], id: \.self) { Text(String($0)) }
                }
                Toggle("Сглаживание 2×", isOn: $smoothing)
                Toggle("Камера за персонажем", isOn: $followCamera)
                Picker("Размер управления", selection: $controls) {
                    Text("S").tag(0)
                    Text("M").tag(1)
                    Text("L").tag(2)
                }
                Picker("Строк в чате", selection: $chatLines) {
                    ForEach([10, 15, 20], id: \.self) { Text(String($0)) }
                }
                Toggle("Окна Android / ПК", isOn: $sharedDialogs)
            }
            Section {
                Button(action: openPort) {
                    Label("Войти в учебный порт", systemImage: "gamecontroller.fill")
                }.accessibilityIdentifier("enterPort")
                 .disabled(!Catalog.validNickname(nickname))
            } header: {
                Text("Тренировка")
            } footer: {
                Text("Одиночная тренировка на этом iPhone. Прогресс отдельный от RP-сервера.")
            }
        }
        .navigationTitle("Настройки").navigationBarTitleDisplayMode(.inline)
    }
}
