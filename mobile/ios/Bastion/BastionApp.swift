import SwiftUI
import CoreText
import UIKit
import UniformTypeIdentifiers

private enum Brand {
    static let orange = Color(red: 1, green: 122/255, blue: 26/255)
    static let panel = Color(red: 20/255, green: 22/255, blue: 26/255)
    // These are loose files shared with Android and PC, outside Assets.xcassets.
    // Decode the exact resource URL once, including its filename extension.
    private static func artwork(_ name: String, _ ext: String) -> UIImage? {
        guard let file = Bundle.main.url(forResource: name, withExtension: ext) else { return nil }
        return UIImage(contentsOfFile: file.path)?.withRenderingMode(.alwaysOriginal)
    }

    static let pier = artwork("pier_sunset", "jpg")
    static let shield = artwork("logo-shield", "png")
    static let banner = artwork("logo_banner", "png")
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

private struct SectionCaption: View {
    let title: String

    init(_ title: String) { self.title = title }

    var body: some View {
        HStack(spacing: 8) {
            Rectangle().fill(Brand.orange).frame(width: 3, height: 13)
            Text(title).font(Brand.title(12)).tracking(1.6).foregroundStyle(Color(white: 0.68))
        }
    }
}

private struct OutlineButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Brand.title(12)).tracking(1.1).foregroundStyle(.white)
            .padding(.horizontal, 15).frame(minHeight: 36)
            .background(.black.opacity(configuration.isPressed ? 0.6 : 0.19))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(.white.opacity(0.17)))
            .contentShape(Rectangle())
    }
}

private struct OrangeButton: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .lineLimit(1).minimumScaleFactor(0.66)
            .shadow(color: .black.opacity(0.45), radius: 2, y: 1)
            .background(LinearGradient(colors: [Color(red: 1, green: 0.6, blue: 0.28), Brand.orange,
                                               Color(red: 0.77, green: 0.32, blue: 0.05)],
                                       startPoint: .top, endPoint: .bottom),
                        in: RoundedRectangle(cornerRadius: 6))
            .opacity(configuration.isPressed ? 0.7 : (enabled ? 1 : 0.55))
    }
}

struct LauncherView: View {
    @ObservedObject var store: LauncherStore
    @AppStorage("nickname") private var nickname = ""
    @State private var showingServers = false
    @State private var showingFiles = false
    @State private var settings = false
    @State private var playing = false
    @State private var launch: LaunchRequest?
    @Environment(\.scenePhase) private var phase
    private var monitoring: Bool { phase == .active && launch == nil && !playing }
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var hosts: [String: String] = [:]
    @State private var ports: [String: String] = [:]
    @State private var addressError = false
    @FocusState private var addressFocus: String?

    var body: some View {
        GeometryReader { bounds in
            let wide = bounds.size.width >= 580 && !typeSize.isAccessibilitySize
            let width = min(1120, max(1, bounds.size.width - (wide ? 40 : 32)))
            let compact = bounds.size.height < 230
            VStack(spacing: 0) {
                if !compact || addressFocus != nil { header(compact: compact) }
                if !compact || addressFocus != nil {
                    ScrollView {
                        content(width: width, wide: wide, height: bounds.size.height)
                            .padding(.vertical, wide ? 13 : 16)
                    }
                    .id(settings)
                    .scrollDismissesKeyboard(.interactively)
                    .refreshable { await reload() }
                } else { Spacer(minLength: 0) }
                if !compact || addressFocus == nil {
                    LauncherFooter(store: store, map: store.map, nickname: $nickname,
                                   launch: $launch, wide: wide, compact: compact, prepare: saveAddresses)
                        .id(store.selection)
                }
            }
            .frame(width: width)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .background { backdrop }
        .task(id: monitoring) {
            guard monitoring else { return }
            await store.refresh()
            while !Task.isCancelled {
                await store.probe()
                do { try await Task.sleep(nanoseconds: ServerProbe.interval) } catch { return }
            }
        }
        .task(id: store.selection) { await store.map.restore() }
        .sheet(isPresented: $showingServers) { ServerPicker(store: store) }
        .sheet(isPresented: $showingFiles) { files }
        .fullScreenCover(isPresented: $playing) { PortView(nickname: nickname) }
        .fullScreenCover(item: $launch) { request in
            RoleplayView(server: request.server, nick: request.nick,
                         published: request.endpoint, requiresPassword: request.requiresPassword, map: request.map)
        }
        .alert("Проверь адреса серверов", isPresented: $addressError) {
            Button("Закрыть", role: .cancel) {}
        } message: { Text("Укажи разные адреса серверов и порт от 1 до 65535. Можно вернуть адреса по умолчанию.") }
    }

    private var backdrop: some View {
        GeometryReader { proxy in
            ZStack {
                Color(red: 11/255, green: 12/255, blue: 15/255)
                if let image = Brand.pier {
                    Image(uiImage: image).renderingMode(.original).resizable().scaledToFill()
                        .frame(width: proxy.size.width, height: proxy.size.height, alignment: .center)
                        .clipped().opacity(0.50)
                }
                LinearGradient(stops: [.init(color: .black.opacity(0.18), location: 0),
                                       .init(color: .black.opacity(0.20), location: 0.44),
                                       .init(color: Color(red: 0.043, green: 0.047, blue: 0.06), location: 0.79)],
                               startPoint: .top, endPoint: .bottom)
            }
        }.ignoresSafeArea()
    }

    private func header(compact: Bool) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                if settings {
                    Text("НАСТРОЙКИ").font(Brand.title(18)).tracking(2.6)
                        .accessibilityIdentifier("settingsTitle")
                } else {
                    if let image = Brand.shield {
                        Image(uiImage: image).renderingMode(.original).resizable().scaledToFit()
                            .frame(width: 21, height: 24)
                    }
                    Text("BASTION ONLINE").font(Brand.title(12)).tracking(1.8)
                }
                Spacer(minLength: 2)
                Button {
                    if settings {
                        guard saveAddresses() else { return }
                    } else { loadAddresses() }
                    settings.toggle()
                } label: { Text(settings ? "ГОТОВО" : "НАСТРОЙКИ") }
                .buttonStyle(OutlineButton())
                .accessibilityIdentifier(settings ? "closeSettings" : "openSettings")
            }
            .lineLimit(1).minimumScaleFactor(0.68).foregroundStyle(Color(white: 0.68))
            .frame(minHeight: compact ? 40 : 54)
            LinearGradient(colors: [Brand.orange, .white.opacity(0.18), .clear],
                           startPoint: .leading, endPoint: .trailing).frame(height: 1)
        }
    }

    @ViewBuilder private func content(width: CGFloat, wide: Bool, height: CGFloat) -> some View {
        if wide {
            let gap = max(16, width * 0.022)
            let right = width * (settings ? 0.45 : 0.425)
            if settings {
                SettingsColumns(width: width, right: right, gap: gap) {
                    options
                    servers
                }
            } else {
                HStack(alignment: .top, spacing: gap) {
                    newsPanel(height: min(154, max(72, height * 0.27)))
                        .frame(width: width - gap - right, alignment: .leading)
                    servers.frame(width: right, alignment: .leading)
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 18) {
                if settings { options }
                else { banner(height: 102) }
                servers
                if !settings { news }
            }.frame(width: width, alignment: .leading)
        }
    }

    @ViewBuilder private func banner(height: CGFloat) -> some View {
        if let image = Brand.banner {
            Image(uiImage: image).renderingMode(.original).resizable().scaledToFit()
                .frame(maxWidth: .infinity, maxHeight: height, alignment: .leading)
                .accessibilityLabel("Bastion Online")
                .accessibilityIdentifier("launcher.banner")
        } else {
            Text("BASTION ONLINE").font(Brand.title(28)).foregroundStyle(Brand.orange)
        }
    }

    private func newsPanel(height: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            banner(height: height)
            news
        }
    }

    private var news: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionCaption("НОВОСТИ")
            if store.news.isEmpty { Text("Пока новостей нет").font(.callout) }
            ForEach(Array(store.news.prefix(10).enumerated()), id: \.offset) { _, item in
                HStack(alignment: .firstTextBaseline, spacing: 14) {
                    Text(item.date).font(Brand.title(10)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: true, vertical: false)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.title).font(.body)
                        Text(item.body).font(.footnote).foregroundStyle(.secondary)
                            .lineLimit(nil).fixedSize(horizontal: false, vertical: true)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            if let notice = store.catalogNotice { Text(notice).font(.footnote).foregroundStyle(.secondary) }
        }
    }

    private var servers: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                SectionCaption("ВЫБЕРИ СЕРВЕР")
                Spacer()
                Button { Task { await store.probe() } } label: {
                    Image(systemName: "arrow.clockwise").frame(width: 40, height: 34)
                        .contentShape(Rectangle())
                }
                .disabled(store.isProbing || store.updating)
                .accessibilityLabel("Обновить онлайн")
                .accessibilityIdentifier("serverRefresh")
            }
            if store.choices.isEmpty {
                Text("Нет доступных серверов. Обнови список или добавь свой адрес.").font(.callout)
            }
            ForEach(store.choices) { server in
                ServerCard(server: server, selected: store.selection == server.id, status: store.status(for: server)) {
                    store.select(server)
                }
            }
            if settings || store.choices.isEmpty {
                if settings { Spacer(minLength: 0) }
                addressPanel
            } else if store.current != nil {
                MapFilesButton(map: store.map, location: .launcher).id(store.selection)
            }
        }
    }

    private var options: some View {
        LauncherSettings(nickname: nickname, store: store, map: store.map, openPort: { playing = true },
                         openFiles: { showingFiles = true })
    }

    private var files: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let server = store.current { Text(server.name).font(Brand.title(18)) }
                    MapFilesButton(map: store.map, location: .settings).id(store.selection)
                    RecheckButton(map: store.map)
                }.padding().frame(maxWidth: .infinity, alignment: .leading)
            }
            .navigationTitle("Файлы игры").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Готово") { showingFiles = false } } }
        }
    }

    private func reload() async {
        await store.refresh()
        await store.probe()
    }

    private func loadAddresses() {
        hosts = [:]
        ports = [:]
        for server in store.servers {
            let endpoint = store.effectiveEndpoint(for: server)
            hosts[server.id] = endpoint.host
            ports[server.id] = String(endpoint.port)
        }
    }

    private func saveAddresses() -> Bool {
        guard settings else { return true }
        addressFocus = nil
        var entries = [String: ServerEndpoint]()
        for server in store.servers {
            let prior = store.effectiveEndpoint(for: server)
            guard let endpoint = ServerEndpoint(host: hosts[server.id] ?? prior.host,
                                                port: ports[server.id] ?? String(prior.port)) else {
                addressError = true
                return false
            }
            entries[server.id] = endpoint
        }
        guard store.servers.contains(where: { entries[$0.id] != store.effectiveEndpoint(for: $0) }) else { return true }
        guard store.applyEndpoints(entries) else { addressError = true; return false }
        Task { await store.probe() }
        return true
    }

    private var addressPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionCaption("АДРЕСА СЕРВЕРОВ").padding(.top, 6)
            ForEach(store.servers) { server in
                let endpoint = store.effectiveEndpoint(for: server)
                VStack(alignment: .leading, spacing: 3) {
                    Text(server.name.uppercased()).font(Brand.title(11))
                    HStack(spacing: 6) {
                        TextField("IP или хост", text: Binding(get: { hosts[server.id] ?? endpoint.host },
                                                             set: { hosts[server.id] = $0 }))
                            .keyboardType(.URL).focused($addressFocus, equals: "host-" + server.id)
                            .accessibilityLabel("Адрес " + server.name)
                            .submitLabel(.next).onSubmit { addressFocus = "port-" + server.id }
                        TextField("Порт", text: Binding(get: { ports[server.id] ?? String(endpoint.port) },
                                                       set: { ports[server.id] = $0 }))
                            .keyboardType(.numberPad).focused($addressFocus, equals: "port-" + server.id)
                            .accessibilityLabel("Порт " + server.name).frame(width: 84)
                    }.textFieldStyle(.roundedBorder).autocorrectionDisabled().textInputAutocapitalization(.never)
                }
            }
            if !store.servers.isEmpty {
                Text("Для проверки по Wi-Fi укажи IP и игровой порт ПК. При входе с изменённым адресом укажи HTTPS-адрес модуля iOS.")
                    .font(.caption).foregroundStyle(.secondary)
                Button("ВЕРНУТЬ АДРЕСА ПО УМОЛЧАНИЮ") {
                    addressFocus = nil
                    store.resetEndpoints()
                    loadAddresses()
                    Task { await store.probe() }
                }.buttonStyle(OutlineButton()).accessibilityIdentifier("resetServers")
            }
            HStack {
                Button("Свой сервер") { showingServers = true }.accessibilityIdentifier("chooseServer")
                Spacer()
                Button { Task { await reload() } } label: {
                    Label("Обновить", systemImage: "arrow.clockwise")
                }.disabled(store.updating || store.isProbing)
            }.font(.subheadline).frame(minHeight: 40)
        }
    }
}

// A vertical ScrollView proposes no height. Measure both columns first
// so the address form can align with the bottom of the settings panel.
private struct SettingsColumns: Layout {
    let width: CGFloat
    let right: CGFloat
    let gap: CGFloat
    private var left: CGFloat { width - gap - right }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let controls = subviews[0].sizeThatFits(.init(width: left, height: nil))
        let servers = subviews[1].sizeThatFits(.init(width: right, height: nil))
        return CGSize(width: width, height: max(controls.height, servers.height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews[0].place(at: bounds.origin, anchor: .topLeading,
                          proposal: .init(width: left, height: nil))
        subviews[1].place(at: CGPoint(x: bounds.maxX - right, y: bounds.minY), anchor: .topLeading,
                          proposal: .init(width: right, height: bounds.height))
    }
}

private struct ServerCard: View {
    let server: GameServer
    let selected: Bool
    let status: QueryState
    let select: () -> Void

    var body: some View {
        Button(action: select) {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 5) {
                    Text(server.name.uppercased()).font(Brand.title(18))
                        .lineLimit(1).minimumScaleFactor(0.64)
                    Spacer(minLength: 0)
                    info
                }
                if !server.detail.isEmpty {
                    Text(server.detail).font(.footnote).foregroundStyle(Color(white: 0.7))
                }
                GeometryReader { bar in
                    ZStack(alignment: .leading) {
                        Color.white.opacity(0.11)
                        if case let .received(value) = status {
                            Brand.orange.frame(width: bar.size.width * min(1, CGFloat(value.players) / CGFloat(max(1, value.capacity))))
                        }
                    }
                }.frame(height: 2)
            }
            .padding(.leading, 18).padding(.trailing, 14).padding(.vertical, 11)
            .background(selected ? Color(red: 0.11, green: 0.125, blue: 0.15).opacity(0.98) : Brand.panel.opacity(0.76))
            .overlay(alignment: .leading) { if selected { Brand.orange.frame(width: 4) } }
            .clipShape(RoundedRectangle(cornerRadius: 3))
            .overlay(RoundedRectangle(cornerRadius: 3)
                .strokeBorder(selected ? Brand.orange : Color.white.opacity(0.15), lineWidth: selected ? 2 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("server." + server.id)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder private var info: some View {
        switch status {
        case .checking, .idle:
            Text("…").font(Brand.title(16)).foregroundStyle(.secondary).accessibilityLabel("Проверка сервера")
        case .noReply:
            VStack(alignment: .trailing, spacing: 0) {
                Text("—").font(Brand.title(16))
                Text("НЕТ ДАННЫХ").font(Brand.title(9)).tracking(0.5)
            }.foregroundStyle(Color(white: 0.68))
            .accessibilityLabel("Онлайн неизвестен. Можно попробовать войти.")
        case let .previous(info):
            VStack(alignment: .trailing, spacing: 1) {
                Text("\(info.players)/\(info.capacity)").font(Brand.title(15))
                Text("РАНЕЕ").font(Brand.title(9))
            }.foregroundStyle(.secondary)
        case let .received(info):
            VStack(alignment: .trailing, spacing: 1) {
                HStack(spacing: 3) {
                    if info.hasPassword { Image(systemName: "lock.fill").accessibilityLabel("Закрытый сервер") }
                    Text("\(info.players)/\(info.capacity)").font(Brand.title(15))
                }.foregroundStyle(.green)
                Text("\(info.latencyMS) мс").font(Brand.title(10)).foregroundStyle(Brand.orange)
            }
        }
    }
}

private struct RecheckButton: View {
    @ObservedObject var map: LocalMapSession
    var body: some View {
        Button("Проверить файлы заново") { Task { await map.restore(recheck: true) } }
            .disabled(map.opening || map.assets == nil)
    }
}

private struct LauncherFooter: View {
    @ObservedObject var store: LauncherStore
    @ObservedObject var map: LocalMapSession
    @Binding var nickname: String
    @Binding var launch: LaunchRequest?
    let wide: Bool
    let compact: Bool
    let prepare: () -> Bool
    @FocusState private var editingNick: Bool
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var confirmingInstall = false
    @State private var pending: GameCachePackage?

    private var name: String { nickname.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var primary: LauncherAction { .primary(assets: map.assets, package: map.package) }
    private var editingOnly: Bool { compact && editingNick }

    private func enter() {
        // Saving an address can merge the custom row into a catalog server.
        // Re-evaluate the selected row and its installer before launching.
        guard Catalog.validNickname(name), prepare(), let server = store.current,
              store.map === map, !map.opening else { return }
        editingNick = false
        nickname = name
        launch = LaunchRequest(server: store.connectionServer(for: server), nick: name, endpoint: store.roleplayEndpoint(for: server),
                               requiresPassword: store.requiresPassword, map: map)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Rectangle().fill(.white.opacity(0.16)).frame(height: 1)
                .overlay(alignment: .leading) { Brand.orange.frame(width: wide ? 112 : 68, height: 2) }
                .padding(.bottom, wide ? 6 : 2)
            if map.opening {
                MapInstallStatus(map: map, cancelID: "launcher.cancelGameInstall")
            } else {
                actions
            }
        }.padding(.vertical, 8)
        .alert("Установить кэш игры?", isPresented: $confirmingInstall, presenting: pending) { package in
            Button(map.downloadedBytes(package) > 0 ? "Продолжить" : "Скачать и установить") {
                guard store.map === map, primary == .install(package) else { return }
                Task { await map.downloadAndInstall(package) }
            }
            Button("Отменить", role: .cancel) {}
        } message: { package in
            let received = map.downloadedBytes(package)
            let size = (package.requiredSpace(received: received) + 999_999) / 1_000_000
            Text("Осталось скачать ≈ \(Int((Double(package.bytes - received) / 1_000_000).rounded())) МБ. Для установки нужно \(size) МБ свободного места. Оставь приложение открытым.")
        }
    }

    private var actions: some View {
        VStack(alignment: .leading, spacing: 4) {
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout()) : AnyLayout(HStackLayout(spacing: wide ? 18 : 10))
            layout {
                VStack(alignment: .leading, spacing: 1) {
                    HStack {
                        Text("ТВОЙ НИК").font(Brand.title(10)).tracking(2.2)
                            .foregroundStyle(Color(white: 0.66))
                        if wide, !editingOnly, case .install(let package) = primary {
                            Spacer()
                            cacheSize(package)
                            manualEntry
                        }
                    }
                    TextField("Имя_Фамилия", text: $nickname)
                        .accessibilityLabel("Твой ник")
                        .accessibilityIdentifier("nickname")
                        .keyboardType(.asciiCapable).textInputAutocapitalization(.never).autocorrectionDisabled()
                        .textContentType(.nickname).focused($editingNick)
                        .submitLabel(.done).onSubmit { editingNick = false }
                        .font(.body).frame(minHeight: 36)
                        .contentShape(Rectangle())
                        .simultaneousGesture(TapGesture().onEnded { editingNick = true })
                    Rectangle().fill(editingNick ? Brand.orange : Color.white.opacity(0.18)).frame(height: 1)
                }.frame(maxWidth: .infinity, alignment: .leading)
                if !editingOnly && store.current != nil {
                    Group {
                        switch primary {
                        case .install(let package):
                            Button {
                                guard prepare(), store.map === map, primary == .install(package) else { return }
                                editingNick = false
                                pending = package
                                confirmingInstall = true
                            } label: { actionTitle(map.downloadedBytes(package) > 0 ? "ПРОДОЛЖИТЬ" : "УСТАНОВИТЬ") }
                            .accessibilityIdentifier("launcher.downloadGameCache")
                        case .play, .connect:
                            Button(action: enter) { actionTitle(primary == .play ? "ИГРАТЬ" : "ВОЙТИ") }
                                .accessibilityIdentifier("enterOnline")
                                .disabled(!Catalog.validNickname(name))
                        }
                    }.buttonStyle(OrangeButton())
                }
            }
            if !wide, !editingOnly, case .install(let package) = primary {
                HStack { cacheSize(package); Spacer(); manualEntry }
            }
            if !editingOnly && !Catalog.validNickname(name) && !name.isEmpty {
                Text("Например, Ivan_Petrov. Латиница, 6–24 символа.").font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, wide ? 14 : 0)
    }

    private func actionTitle(_ title: String) -> some View {
        Text(title).font(Brand.title(wide ? 22 : 17)).foregroundStyle(.black)
            .padding(.horizontal, 6).frame(width: wide ? 218 : 136, height: wide ? 60 : 52)
    }

    private func cacheSize(_ package: GameCachePackage) -> some View {
        Text("Кэш игры · \(package.bytes / 1_000_000) МБ").foregroundStyle(.secondary)
            .font(.caption).lineLimit(1).minimumScaleFactor(0.7)
            .accessibilityIdentifier("launcher.cacheSize")
    }

    private var manualEntry: some View {
        Button("Ручной вход", action: enter)
            .font(.footnote.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
            .accessibilityIdentifier("enterOnline")
            .frame(minHeight: wide ? 30 : 36)
            .disabled(!Catalog.validNickname(name))
    }
}

private struct ServerPicker: View {
    @ObservedObject var store: LauncherStore
    @Environment(\.dismiss) private var dismiss
    @State private var host = ""
    @State private var port = "7777"
    @State private var duplicate = false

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
                                    Text(store.effectiveEndpoint(for: server).address).font(.footnote.monospaced()).foregroundStyle(.secondary)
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
                            guard store.setCustom(endpoint) else { duplicate = true; return }
                            Task { await store.probe() }
                            dismiss()
                        }
                    }.disabled(ServerEndpoint(host: host, port: port) == nil)
                    if duplicate { Text("Сначала сбрось адрес этого сервера в настройках.").foregroundStyle(.orange) }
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
    @State private var speed = CacheSpeedMeter()

    var body: some View {
        if let progress = map.installation {
            TimelineView(.periodic(from: .now, by: 0.25)) { tick in
                let fraction = min(1, max(0, progress.fractionCompleted))
                HStack {
                    if progress.totalUnitCount <= 0 {
                        ProgressView("Проверка ZIP…")
                    } else {
                        ProgressView(value: fraction) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(progressLabel(progress, fraction: fraction))
                                if map.downloading, let estimate = speed.estimate(remaining: progress.totalUnitCount - progress.completedUnitCount) {
                                    Text(estimate).foregroundStyle(.secondary)
                                }
                            }.monospacedDigit().font(.caption).fixedSize(horizontal: false, vertical: true)
                        }.progressViewStyle(.linear)
                    }
                    Spacer()
                    if map.downloading && fraction < 1 {
                        Button {
                            progress.pause()
                            progress.cancel()
                        } label: {
                            Image(systemName: "pause.fill").frame(width: 40, height: 44)
                        }
                        .buttonStyle(.borderless).disabled(progress.isCancelled)
                        .accessibilityLabel("Приостановить загрузку")
                        .accessibilityIdentifier(cancelID + ".pause")
                    }
                    Button(progress.isCancelled ? "Стоп…" : "Отменить") { progress.cancel() }
                        .buttonStyle(.borderless).disabled(progress.isCancelled)
                        .accessibilityIdentifier(cancelID)
                }
                .onChange(of: tick.date) { _ in
                    if map.downloading {
                        speed.sample(progress.completedUnitCount, at: ProcessInfo.processInfo.systemUptime)
                    }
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
                            Text(map.downloadedBytes(package) > 0 ? "Продолжить загрузку" : "Скачать и установить").fontWeight(.semibold)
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
                if details || map.package == nil {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 12) { importButtons }.fixedSize(horizontal: true, vertical: false)
                        VStack(alignment: .leading) { importButtons }
                    }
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

private struct ServerDiagnostics: View {
    @ObservedObject var store: LauncherStore
    let server: GameServer
    @State private var checking = false
    @State private var result: String?

    private var online: String {
        switch store.status(for: server) {
        case .idle, .checking: return "Проверка…"
        case .noReply: return "Нет ответа по UDP"
        case .previous(let info): return "Ранее \(info.players) из \(info.capacity)"
        case .received(let info): return "\(info.players) из \(info.capacity) · \(info.latencyMS) мс"
        }
    }

    var body: some View {
        Section {
            LabeledContent("Игровой сервер", value: store.effectiveEndpoint(for: server).address)
            LabeledContent("Онлайн", value: online)
            if let endpoint = store.roleplayEndpoint(for: server) {
                LabeledContent("Вход iOS", value: endpoint.url.absoluteString)
                Button(checking ? "Проверка…" : "Проверить связь с сервером") {
                    checking = true
                    result = nil
                    Task {
                        defer { checking = false }
                        // Ask for state without a token. Only the expected authentication
                        // challenge confirms that the HTTPS module answered.
                        do {
                            _ = try await RoleplayAPI(endpoint).post("state", body: EmptyRequest(), as: EmptyResponse.self)
                            result = "Неожиданный ответ модуля iOS"
                        } catch let error as GameFailure where error.code == 401 {
                            result = "Модуль iOS отвечает"
                        } catch {
                            result = "Не удалось подтвердить связь с модулем iOS"
                        }
                    }
                }.disabled(checking).accessibilityIdentifier("checkIOSConnection")
                if let result { Text(result).accessibilityIdentifier("connectionResult") }
            } else {
                Text("При ручном входе укажи HTTPS-адрес модуля iOS.")
            }
        } header: {
            Text(server.name)
        } footer: {
            Text("Число игроков и вход в игру проверяются отдельно. Если онлайн неизвестен, всё равно можно попробовать войти. Проверка связи не использует ник и пароль.")
        }
    }
}

private struct LauncherSettings: View {
    let nickname: String
    @ObservedObject var store: LauncherStore
    @ObservedObject var map: LocalMapSession
    let openPort: () -> Void
    let openFiles: () -> Void
    var rendering = RenderSettings()
    @AppStorage("ios.followCamera") private var followCamera = true
    @AppStorage("ios.sharedDialogs") private var sharedDialogs = true
    @AppStorage("ios.chatLines") private var chatLines = 10
    @AppStorage("ios.controls") private var controls = 1
    @AppStorage("ios.chatKeyboard") private var keyboard = 0
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var diagnostic = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionCaption("ИГРА")
            choices("Лимит FPS", rendering.frameRateSelection, rendering.frameRates.map { ($0, String($0)) })
            choices("Качество графики", rendering.qualitySelection, [(0, "Низкое"), (1, "Среднее"), (2, "Высокое")])
            Text("Частота кадров зависит от экрана и нагрузки. Качество меняет сглаживание краёв.")
                .font(.caption).foregroundStyle(.secondary)
            SectionCaption("ИНТЕРФЕЙС").padding(.top, 3)
            choices("Строк в чате", $chatLines, [(10, "10"), (15, "15"), (20, "20")])
            choices("Размер кнопок", $controls, [(0, "S"), (1, "M"), (2, "L")])
            choices("Клавиатура в чате", $keyboard, [(0, "Bastion"), (1, "Телефона")])
            Button("ДИАГНОСТИКА") { diagnostic = true }
                .buttonStyle(OutlineButton()).accessibilityIdentifier("openDiagnostics")
            Button(action: openFiles) {
                Text("УСТАНОВИТЬ / ОБНОВИТЬ ИГРУ")
                    .font(Brand.title(12)).tracking(0.7).foregroundStyle(.white)
                    .padding(.horizontal, 6).frame(maxWidth: .infinity, minHeight: 44)
            }.buttonStyle(OrangeButton()).accessibilityIdentifier("settings.files")
            if map.hasError && !map.opening {
                Text(map.message).font(.footnote).foregroundStyle(.orange)
                    .accessibilityIdentifier("settings.installError")
            }
            Toggle("Камера за персонажем", isOn: $followCamera)
            Toggle("Окна Android / ПК", isOn: $sharedDialogs)
            Button(action: openPort) {
                Label("Войти в учебный порт", systemImage: "gamecontroller.fill")
                    .frame(maxWidth: .infinity, minHeight: 36)
            }.accessibilityIdentifier("enterPort")
             .disabled(!Catalog.validNickname(nickname.trimmingCharacters(in: .whitespacesAndNewlines)))
        }
        .font(.subheadline)
        .padding(14).background(Brand.panel, in: RoundedRectangle(cornerRadius: 3))
        .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(.white.opacity(0.14)))
        .sheet(isPresented: $diagnostic) {
            NavigationStack {
                Form {
                    if let server = store.current {
                        ServerDiagnostics(store: store, server: server)
                            .id(store.effectiveEndpoint(for: server))
                    }
                    Section("Графика") {
                        LabeledContent("Целевой FPS", value: String(rendering.frameRate))
                        LabeledContent("Сглаживание", value: ["Выкл.", "До 2×", "До 4×"][rendering.quality])
                    }
                    Section("Файлы игры") {
                        if let assets = map.assets {
                            LabeledContent("Объекты карты", value: String(assets.placements))
                            LabeledContent("Скины", value: String(assets.skins))
                            LabeledContent("Транспорт", value: String(assets.vehicles))
                            LabeledContent("Текстуры интерьеров", value: assets.interiorTextures ? "Есть" : "Нет")
                            LabeledContent("Текстуры транспорта", value: assets.vehicleTextures ? "Есть" : "Нет")
                        } else { Text("Карта ещё не подключена") }
                        if !map.message.isEmpty { Text(map.message) }
                        RecheckButton(map: map)
                    }
                }
                .navigationTitle("Диагностика").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) {
                    Button("Готово") { diagnostic = false }.accessibilityIdentifier("closeDiagnostics")
                } }
            }
        }
    }

    private func choices(_ title: String, _ value: Binding<Int>, _ items: [(Int, String)]) -> some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(spacing: 5))
        return layout {
            Text(title).font(.subheadline).frame(minWidth: 75, maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 1) {
                ForEach(items, id: \.0) { item in
                    let selected = item.0 == value.wrappedValue
                    Button { value.wrappedValue = item.0 } label: {
                        Text(item.1).font(Brand.title(12))
                            .lineLimit(1).minimumScaleFactor(0.67)
                            .padding(.horizontal, 4)
                            .frame(minWidth: 32, maxWidth: .infinity, minHeight: 34)
                            .foregroundStyle(selected ? .white : Color(white: 0.6))
                            .background(selected ? Brand.orange : Color.clear, in: RoundedRectangle(cornerRadius: 4))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(title + ", " + item.1)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            .padding(3).background(.black.opacity(0.32), in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.white.opacity(0.14)))
            .frame(maxWidth: typeSize.isAccessibilitySize ? .infinity : (title == "Качество графики" ? 246 : 194))
            .layoutPriority(1)
        }
    }
}
