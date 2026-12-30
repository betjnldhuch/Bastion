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
                .defaultAppStorage(LauncherProfile.defaults)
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

struct LauncherBackdrop: View {
    var body: some View {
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
}

struct RegionLoadingView: View {
    let openMenu: () -> Void

    var body: some View {
        ZStack {
            LauncherBackdrop().accessibilityHidden(true)
            VStack(spacing: 16) {
                if let banner = Brand.banner {
                    Image(uiImage: banner).resizable().scaledToFit()
                        .frame(maxWidth: 260, maxHeight: 90).accessibilityHidden(true)
                }
                ProgressView("Загрузка окружения…")
                    .foregroundStyle(.white).tint(Brand.orange)
                    .accessibilityIdentifier("onlineRegionLoading")
            }.padding()
        }
        .overlay(alignment: .topTrailing) {
            Button(action: openMenu) {
                Label("Меню", systemImage: "line.3.horizontal")
                    .frame(minHeight: 44).padding(.horizontal, 12)
            }
            .foregroundStyle(.white).background(Brand.panel, in: RoundedRectangle(cornerRadius: 10))
            .accessibilityIdentifier("loadingRegionMenu").padding(12)
        }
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
    @State private var addressMessage = ""
    @FocusState private var addressFocus: String?

    var body: some View {
        GeometryReader { bounds in
            let wide = bounds.size.width >= 580 && !typeSize.isAccessibilitySize
            let width = min(1120, max(1, bounds.size.width - (wide ? 40 : 32)))
            let compact = bounds.size.height < 230
            VStack(spacing: 0) {
                let scrollingFooter = typeSize.isAccessibilitySize
                if scrollingFooter || !compact || addressFocus != nil { header(compact: compact) }
                if scrollingFooter {
                    // Keep the text field mounted when the keyboard reduces the
                    // viewport. Put launch controls before the news archive.
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
                            if settings { options }
                            else if bounds.size.height >= 500 { banner(height: 76) }
                            servers(compact: false)
                            footer(wide: false, compact: false)
                            if !settings { news }
                        }
                        .frame(width: width, alignment: .leading)
                        .padding(.vertical, 12)
                    }
                    .id(settings)
                    .accessibilityIdentifier("launcher.largeText")
                    .scrollDismissesKeyboard(.interactively)
                    .refreshable { await reload() }
                } else if !compact || addressFocus != nil {
                    ScrollView {
                        content(width: width, wide: wide, height: bounds.size.height)
                            .padding(.vertical, wide ? (store.choices.count > 1 ? 7 : 13) : 16)
                    }
                    .id(settings)
                    .scrollDismissesKeyboard(.interactively)
                    .refreshable { await reload() }
                } else { Spacer(minLength: 0) }
                if !scrollingFooter && (!compact || addressFocus == nil) {
                    footer(wide: wide, compact: compact)
                }
            }
            .frame(width: width)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .background { LauncherBackdrop() }
        .task(id: monitoring) {
            guard monitoring else { return }
            await store.refreshAndProbe()
            while !Task.isCancelled {
                do { try await Task.sleep(nanoseconds: ServerProbe.interval) } catch { return }
                await store.probe()
            }
        }
        .task(id: store.selection) { await store.map.restore() }
        .sheet(isPresented: $showingServers) { ServerPicker(store: store) }
        .sheet(isPresented: $showingFiles) { files }
        .fullScreenCover(isPresented: $playing) { PortView(nickname: nickname.trimmingCharacters(in: .whitespacesAndNewlines)) }
        .fullScreenCover(item: $launch) { request in
            RoleplayView(server: request.server, nick: request.nick,
                         published: request.endpoint, requiresPassword: request.requiresPassword, map: request.map)
        }
        .alert("Проверь адреса серверов", isPresented: $addressError) {
            Button("Закрыть", role: .cancel) {}
        } message: { Text(verbatim: addressMessage) }
    }

    private func footer(wide: Bool, compact: Bool) -> some View {
        LauncherFooter(store: store, map: store.map, nickname: $nickname,
                       launch: $launch, wide: wide, compact: compact,
                       allowPlay: monitoring && !settings && !showingServers && !showingFiles,
                       prepare: saveAddresses)
            .id(store.selection)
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
                    servers(compact: store.choices.count > 1)
                }
            } else {
                HStack(alignment: .top, spacing: gap) {
                    newsPanel(height: min(154, max(72, height * 0.27)))
                        .frame(width: width - gap - right, alignment: .leading)
                    servers(compact: store.choices.count > 1).frame(width: right, alignment: .leading)
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 18) {
                if settings { options }
                else { banner(height: 102) }
                servers(compact: false)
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

    private func servers(compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: compact ? 6 : 10) {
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
            OtherCacheInstallations(installs: CacheInstallations.shared, current: store.map,
                                    servers: store.choices, select: store.select)
            if store.choices.isEmpty {
                Text("Нет доступных серверов. Обнови список или добавь свой адрес.").font(.callout)
            }
            ForEach(store.choices) { server in
                let endpoint = store.effectiveEndpoint(for: server)
                let manual = endpoint != server.endpoint || !store.servers.contains(server)
                ServerCard(server: server, selected: store.selection == server.id,
                           status: store.status(for: server), compact: compact,
                           manualAddress: manual ? endpoint.address : nil) {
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
        await store.refreshAndProbe()
    }

    private func loadAddresses() {
        hosts = [:]
        ports = [:]
        for server in store.servers {
            let endpoint = store.effectiveEndpoint(for: server)
            hosts[server.overrideKey] = endpoint.host
            ports[server.overrideKey] = String(endpoint.port)
        }
    }

    private var draftEndpoints: [String: ServerEndpoint] {
        var entries = [String: ServerEndpoint]()
        for server in store.servers {
            let prior = store.effectiveEndpoint(for: server)
            entries[server.id] = ServerEndpoint(input: hosts[server.overrideKey] ?? prior.host,
                                                separatePort: ports[server.overrideKey] ?? String(prior.port))
        }
        return entries
    }

    private func saveAddresses() -> Bool {
        guard settings else { return true }
        addressFocus = nil
        let entries = draftEndpoints
        let issues = ServerOverrides.addressIssues(entries, servers: store.servers)
        for server in store.servers {
            if let issue = issues[server.id] {
                addressMessage = "\(server.name) — \(issue)"
                addressError = true
                return false
            }
        }
        guard store.servers.contains(where: { entries[$0.id] != store.effectiveEndpoint(for: $0) }) else { return true }
        guard store.applyEndpoints(entries) else {
            addressMessage = "Не удалось сохранить адреса. Проверь список серверов."
            addressError = true
            return false
        }
        Task { await store.probe() }
        return true
    }

    private var addressPanel: some View {
        let entries = draftEndpoints
        let issues = ServerOverrides.addressIssues(entries, servers: store.servers)
        return VStack(alignment: .leading, spacing: 10) {
            SectionCaption("АДРЕСА СЕРВЕРОВ").padding(.top, 6)
            ForEach(store.servers) { server in
                let endpoint = store.effectiveEndpoint(for: server)
                let input = hosts[server.overrideKey] ?? endpoint.host
                let parsed = entries[server.id]
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text(server.name.uppercased()).font(Brand.title(11))
                        Spacer()
                        if parsed != server.endpoint {
                            Button {
                                addressFocus = nil
                                hosts[server.overrideKey] = server.endpoint.host
                                ports[server.overrideKey] = String(server.endpoint.port)
                            } label: {
                                Label("Сбросить", systemImage: "arrow.uturn.backward")
                                    .font(.caption.bold()).frame(minHeight: 36)
                            }
                            .buttonStyle(.plain).foregroundStyle(Brand.orange)
                            .accessibilityLabel("Вернуть адрес по умолчанию для " + server.name)
                            .accessibilityIdentifier("resetServer." + server.id)
                        }
                    }
                    HStack(spacing: 6) {
                        TextField("IP или хост", text: Binding(get: { hosts[server.overrideKey] ?? endpoint.host },
                                                             set: { hosts[server.overrideKey] = $0 }))
                            .keyboardType(.URL).focused($addressFocus, equals: "host-" + server.overrideKey)
                            .accessibilityLabel("Адрес " + server.name)
                            .submitLabel(input.contains(":") ? .done : .next)
                            .onSubmit {
                                if input.contains(":") {
                                    guard let parsed else { return }
                                    hosts[server.overrideKey] = parsed.host
                                    ports[server.overrideKey] = String(parsed.port)
                                    addressFocus = nil
                                } else {
                                    addressFocus = "port-" + server.overrideKey
                                }
                            }
                        if !input.contains(":") {
                            TextField("Порт", text: Binding(get: { ports[server.overrideKey] ?? String(endpoint.port) },
                                                            set: { ports[server.overrideKey] = $0 }))
                                .keyboardType(.numberPad).focused($addressFocus, equals: "port-" + server.overrideKey)
                                .accessibilityLabel("Порт " + server.name).frame(width: 84)
                        }
                    }.textFieldStyle(.roundedBorder).autocorrectionDisabled().textInputAutocapitalization(.never)
                    if let issue = issues[server.id] {
                        Text(verbatim: issue)
                            .font(.caption).foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("addressIssue." + server.id)
                    }
                }.id(server.overrideKey)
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
                Button("Свой сервер") {
                    guard saveAddresses() else { return }
                    showingServers = true
                }.accessibilityIdentifier("chooseServer")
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
    let compact: Bool
    let manualAddress: String?
    let select: () -> Void

    var body: some View {
        Button(action: select) {
            VStack(alignment: .leading, spacing: compact ? 4 : 7) {
                HStack(spacing: 5) {
                    Text(server.name.uppercased()).font(Brand.title(compact ? 16 : 18))
                        .lineLimit(1).minimumScaleFactor(0.64)
                    Spacer(minLength: 0)
                    info
                }
                if let manualAddress {
                    Text(verbatim: manualAddress)
                        .font(compact ? .caption.monospaced() : .footnote.monospaced())
                        .foregroundStyle(Brand.orange)
                        .fixedSize(horizontal: false, vertical: true)
                } else if !server.detail.isEmpty {
                    Text(server.detail).font(compact ? .caption : .footnote)
                        .foregroundStyle(Color(white: 0.7))
                        .fixedSize(horizontal: false, vertical: true)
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
            .padding(.leading, compact ? 12 : 18).padding(.trailing, compact ? 10 : 14)
            .padding(.vertical, compact ? 6 : 11)
            .frame(minHeight: 44)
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
            .accessibilityIdentifier("verifyInstalledCache")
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
    let allowPlay: Bool
    let prepare: () -> Bool
    @FocusState private var editingNick: Bool
    @State private var requestedNickname = false
    @State private var nicknameRevision = 0
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var confirmingInstall = false
    private struct Offer: Equatable {
        let package: GameCachePackage
        let version: Int
        let updating: Bool
    }
    private struct Confirmation {
        let offer: Offer
        let serverName: String
        let request: InstallPlayRequest?
    }
    @State private var pending: Confirmation?
    @State private var installChanged = false
    @State private var availableBytes: Int64?

    private var offer: Offer? {
        guard !map.opening, let package = map.offeredDownload else { return nil }
        return Offer(package: package, version: map.version, updating: map.assets?.ready == true)
    }

    private func confirm(_ candidate: Offer) {
        guard prepare(), store.map === map, offer == candidate else { return }
        editingNick = false
        // The per-server folder may not exist yet. Application Support and
        // the app home share a volume. The downloader rechecks before writing.
        let attributes = try? FileManager.default.attributesOfFileSystem(forPath: NSHomeDirectory())
        availableBytes = (attributes?[.systemFreeSize] as? NSNumber)?.int64Value
        guard let server = store.current else { return }
        installChanged = false
        pending = Confirmation(offer: candidate, serverName: server.name, request: playRequest)
        confirmingInstall = true
    }
    @State private var playAfterInstall: InstallPlayRequest?

    private var playRequest: InstallPlayRequest? {
        guard allowPlay, Catalog.validNickname(name), let server = store.current,
              store.map === map, let package = map.package else { return nil }
        return InstallPlayRequest(serverID: server.id, serverName: server.name,
                                  address: store.effectiveEndpoint(for: server),
                                  api: store.roleplayEndpoint(for: server), nickname: name,
                                  package: package, version: map.version)
    }

    private func install(_ confirmation: Confirmation, play: Bool) {
        Task { @MainActor in
            // The catalog may refresh while the system alert is on screen.
            guard store.map === map, store.current?.name == confirmation.serverName,
                  offer == confirmation.offer,
                  !play || (confirmation.request != nil && confirmation.request == playRequest) else {
                installChanged = true
                return
            }
            playAfterInstall = play ? confirmation.request : nil
            await map.downloadAndInstall(confirmation.offer.package)
        }
    }

    private var name: String { nickname.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var primary: LauncherAction {
        if map.damaged, let package = map.package { return .install(package) }
        return .primary(assets: map.assets, package: map.package)
    }
    private var editingOnly: Bool { compact && editingNick }

    // Closing a focused TextField can deliver one last edit. An accepted
    // correction starts a new field, so the old keyboard cannot overwrite it.
    private var nicknameInput: Binding<String> {
        let revision = nicknameRevision
        return Binding(get: { nickname }, set: { value in
            guard revision == nicknameRevision else { return }
            nickname = value
        })
    }

    @ViewBuilder private var nicknameHelp: some View {
        switch Catalog.nicknameFeedback(name) {
        case .suggestion(let corrected):
            Button {
                // A suggestion for a prefix must not replace later typing.
                guard Catalog.nicknameFeedback(name) == .suggestion(corrected) else { return }
                nicknameRevision += 1
                editingNick = false
                nickname = corrected
            } label: {
                Label("Исправить на \(corrected)", systemImage: "pencil")
                    .font(.footnote.weight(.semibold))
                    .frame(minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain).foregroundStyle(Brand.orange)
            .accessibilityLabel(Text("Исправить на \(corrected)"))
            .accessibilityIdentifier("nickname.correct")
        case .hint(let message):
            Text(message).font(.caption)
                .foregroundStyle(requestedNickname ? Brand.orange : Color.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("nickname.hint")
        case nil:
            EmptyView()
        }
    }

    private func requestEntry() {
        guard Catalog.validNickname(name) else {
            requestedNickname = true
            editingNick = true
            return
        }
        enter()
    }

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
                if map.installation?.isPausable == true {
                    Text("Пауза сохранит загрузку. Отмена удалит её.")
                        .font(.caption).foregroundStyle(.secondary)
                        .accessibilityIdentifier("launcher.pauseHint")
                }
                if playAfterInstall != nil {
                    Button("Отменить вход после установки") { playAfterInstall = nil }
                        .font(.footnote.weight(.semibold))
                        .accessibilityIdentifier("launcher.cancelAutoPlay")
                }
            } else {
                if installChanged {
                    Text("Данные изменились. Проверь сервер и ник, затем повтори выбор.")
                        .font(.caption).foregroundStyle(Brand.orange)
                        .accessibilityIdentifier("launcher.installChanged")
                }
                actions
            }
        }.padding(.vertical, 8)
        .onChange(of: nickname) { value in
            if Catalog.validNickname(value.trimmingCharacters(in: .whitespacesAndNewlines)) {
                requestedNickname = false
            }
        }
        .onChange(of: allowPlay) { allowed in
            if !allowed { playAfterInstall = nil }
        }
        .onDisappear { playAfterInstall = nil }
        .onChange(of: map.opening) { opening in
            guard !opening, let request = playAfterInstall else { return }
            playAfterInstall = nil
            guard !map.installControl.stopped, !map.hasError else { return }
            guard request.completed(current: playRequest, assets: map.assets, installedDigest: map.installedDigest) else {
                installChanged = true
                return
            }
            enter()
        }
        .alert(pending?.offer.updating == true ? "Обновить кэш игры?" : "Установить кэш игры?",
               isPresented: $confirmingInstall, presenting: pending) { confirmation in
            let candidate = confirmation.offer
            let package = candidate.package
            if confirmation.request != nil {
                Button(candidate.updating ? "Обновить и играть" : "Установить и играть") {
                    install(confirmation, play: true)
                }
            }
            Button(package.installTitle(received: map.downloadedBytes(package), updating: candidate.updating)) {
                install(confirmation, play: false)
            }
            Button("Отменить", role: .cancel) {}
        } message: { confirmation in
            let package = confirmation.offer.package
            let target = confirmation.request.map { "\(confirmation.serverName) · \($0.nickname)" } ?? confirmation.serverName
            let received = map.downloadedBytes(package)
            let space = CacheSpace(required: package.requiredSpace(received: received), available: availableBytes)
            Text("\(target)\n\(package.sizeLabel(received: received)). \(space.message) Оставь приложение открытым.")
        }
    }

    private func cacheUpdate(_ candidate: Offer) -> some View {
        let title = candidate.package.updateLabel(received: map.downloadedBytes(candidate.package),
                                                  hasTextures: map.assets?.readyWithTextures == true)
        return Button { confirm(candidate) } label: {
            Label(title, systemImage: "arrow.down.circle.fill")
                .font(.footnote.weight(.semibold))
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, wide ? 0 : 12)
                .frame(maxWidth: wide ? nil : .infinity, minHeight: 44, alignment: .leading)
                .background(Brand.orange.opacity(wide ? 0 : 0.10), in: RoundedRectangle(cornerRadius: 8))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).foregroundStyle(Brand.orange)
        .accessibilityLabel(Text(verbatim: title))
        .accessibilityIdentifier("launcher.downloadGameCache")
    }

    private var actions: some View {
        VStack(alignment: .leading, spacing: 4) {
            // In portrait, the nickname and Play already share one row.
            // Leave room for the full download size or resume progress.
            if !wide, !editingOnly, let candidate = offer, candidate.updating {
                cacheUpdate(candidate)
            }
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout()) : AnyLayout(HStackLayout(spacing: wide ? 18 : 10))
            layout {
                VStack(alignment: .leading, spacing: 1) {
                    HStack {
                        if editingOnly && !Catalog.validNickname(name) {
                            nicknameHelp
                        } else {
                            Text("ТВОЙ НИК").font(Brand.title(10)).tracking(2.2)
                                .foregroundStyle(Color(white: 0.66))
                        }
                        if wide, !editingOnly, case .install(let package) = primary {
                            Spacer()
                            cacheSize(package)
                            manualEntry
                        } else if wide, !editingOnly, let candidate = offer, candidate.updating {
                            Spacer(minLength: 4)
                            cacheUpdate(candidate)
                        }
                    }
                    TextField("Имя_Фамилия", text: nicknameInput)
                        .id(nicknameRevision)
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
                                guard let candidate = offer, candidate.package == package, !candidate.updating else { return }
                                confirm(candidate)
                            } label: {
                                let received = map.downloadedBytes(package)
                                actionTitle(received > 0 && received < package.bytes ? "ПРОДОЛЖИТЬ" : (map.damaged ? "ВОССТАНОВИТЬ" : "УСТАНОВИТЬ"))
                            }
                            .accessibilityValue(Text(verbatim: destination))
                                .accessibilityIdentifier("launcher.downloadGameCache")
                        case .play, .connect:
                            Button(action: requestEntry) { actionTitle(primary == .play ? "ИГРАТЬ" : "ВОЙТИ") }
                                .accessibilityValue(Text(verbatim: destination))
                                .accessibilityIdentifier("enterOnline")
                                .accessibilityHint(Catalog.validNickname(name) ? "" : "Проверь ник перед входом")
                        }
                    }.buttonStyle(OrangeButton())
                }
            }
            if !wide, !editingOnly, case .install(let package) = primary {
                ViewThatFits(in: .horizontal) {
                    HStack { cacheSize(package); Spacer(); manualEntry }
                    VStack(alignment: .leading) { cacheSize(package); manualEntry }
                }
            }
            if !editingOnly && (requestedNickname || editingNick || !name.isEmpty) {
                nicknameHelp
            }
        }
        .padding(.horizontal, wide ? 14 : 0)
    }

    private var destination: String {
        store.current.map { server in
            let endpoint = store.effectiveEndpoint(for: server)
            return endpoint != server.endpoint || !store.servers.contains(server) ? endpoint.address : server.name
        } ?? ""
    }

    private func actionTitle(_ title: String) -> some View {
        return VStack(spacing: 1) {
            Text(title).font(Brand.title(wide ? 22 : 17))
            Text(verbatim: destination).font(.system(size: wide ? 13 : 11, weight: .semibold))
                .lineLimit(1).truncationMode(.middle)
        }
        .foregroundStyle(.black)
        .padding(.horizontal, 6)
        .frame(width: typeSize.isAccessibilitySize ? nil : (wide ? 218 : 136))
        .frame(maxWidth: typeSize.isAccessibilitySize ? .infinity : nil,
               minHeight: typeSize.isAccessibilitySize ? 68 : (wide ? 60 : 52))
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(title))
    }

    private func cacheSize(_ package: GameCachePackage) -> some View {
        Text("Кэш игры · \(package.sizeLabel(received: map.downloadedBytes(package)))").foregroundStyle(.secondary)
            .font(.caption).lineLimit(1).minimumScaleFactor(0.7)
            .accessibilityIdentifier("launcher.cacheSize")
    }

    private var manualEntry: some View {
        Button("Ручной вход", action: requestEntry)
            .font(.footnote.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
            .accessibilityIdentifier("enterOnline")
            .frame(minHeight: wide ? 30 : 36)
            .accessibilityHint(Catalog.validNickname(name) ? "" : "Проверь ник перед входом")
    }
}

private struct ServerPicker: View {
    @ObservedObject var store: LauncherStore
    @Environment(\.dismiss) private var dismiss
    @State private var host = ""
    @State private var port = "7777"
    private var candidate: ServerEndpoint? {
        ServerEndpoint(input: host, separatePort: port)
    }

    private var duplicate: Bool {
        guard let candidate else { return false }
        return store.servers.contains { $0.endpoint == candidate && store.effectiveEndpoint(for: $0) != candidate }
    }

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
                        .accessibilityIdentifier("custom.host")
                        .submitLabel(.done)
                        .onSubmit {
                            guard host.contains(":"), let endpoint = candidate else { return }
                            host = endpoint.host
                            port = String(endpoint.port)
                        }
                    if !host.contains(":") {
                        TextField("Порт", text: $port).keyboardType(.numberPad)
                            .accessibilityIdentifier("custom.port")
                    }
                    if !host.isEmpty && candidate == nil {
                        Text("Проверь адрес и порт от 1 до 65535").foregroundStyle(.orange)
                            .accessibilityIdentifier("custom.invalid")
                    }
                    Button("Проверить этот сервер") {
                        guard let endpoint = candidate, store.setCustom(endpoint) else { return }
                        Task { await store.probe() }
                        dismiss()
                    }.disabled(candidate == nil || duplicate)
                        .accessibilityIdentifier("custom.check")
                    if duplicate { Text("Сначала сбрось адрес этого сервера в настройках.").foregroundStyle(.orange) }
                } header: { Text("Свой адрес") } footer: {
                    Text("Введи IP и порт отдельно или вместе, например 192.168.1.10:7777.")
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

private struct OtherCacheInstallations: View {
    @ObservedObject var installs: CacheInstallations
    let current: LocalMapSession
    let servers: [GameServer]
    let select: (GameServer) -> Void

    @ViewBuilder private func status(_ outcome: CacheNotices.Outcome) -> some View {
        switch outcome {
        case .installed:
            Label("Кэш установлен", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        case .paused:
            Label("Установка на паузе", systemImage: "pause.circle")
        case .cancelled:
            Label("Установка отменена", systemImage: "xmark.circle")
        case .failed(let reason):
            Label(reason, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        }
    }

    var body: some View {
        ForEach(installs.notices.items) { notice in
            let server = servers.first { $0.id == notice.id }
            HStack(alignment: .top, spacing: 6) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(server?.name ?? notice.id).font(.subheadline.bold())
                    status(notice.outcome).font(.footnote).fixedSize(horizontal: false, vertical: true)
                    if let server, current.serverID != notice.id {
                        Button("Выбрать сервер") { select(server) }
                            .buttonStyle(.bordered)
                            .accessibilityIdentifier("cacheNotice.select." + notice.id)
                    }
                }
                Spacer(minLength: 0)
                Button { installs.dismiss(notice.id) } label: {
                    Image(systemName: "xmark").frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Закрыть уведомление")
                .accessibilityIdentifier("cacheNotice.close." + notice.id)
            }
            .padding(10)
            .background(.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 8))
        }
        ForEach(installs.running.filter { $0 !== current }, id: \.serverID) { map in
            VStack(alignment: .leading, spacing: 4) {
                let name = servers.first { $0.id == map.serverID }?.name ?? map.serverID
                Label(name, systemImage: "arrow.down.circle").font(.subheadline.bold())
                MapInstallStatus(map: map, cancelID: "otherInstall." + map.serverID)
            }
            .padding(10)
            .background(.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 8))
        }
    }
}

private struct MapInstallStatus: View {
    @ObservedObject var map: LocalMapSession
    let cancelID: String
    @State private var speed = CacheSpeedMeter()

    var body: some View {
        if let progress = map.installation {
            let installID = map.installControl.id
            TimelineView(.periodic(from: .now, by: 0.25)) { tick in
                let fraction = min(1, max(0, progress.fractionCompleted))
                let stage = map.downloading ? progress.userInfo[CacheStage.key] as? CacheStage : nil
                HStack {
                    if progress.totalUnitCount <= 0 {
                        ProgressView("Проверка ZIP…")
                    } else {
                        ProgressView(value: stage.map { Double($0.percent) / 100 } ?? fraction) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(stage?.label ?? progressLabel(progress, fraction: fraction))
                                if map.downloading, let status = progress.userInfo[CacheRetry.statusKey] as? String {
                                    Text(status).foregroundStyle(.orange).accessibilityIdentifier(cancelID + ".retry")
                                } else if map.downloading, stage == nil, let estimate = speed.estimate(remaining: progress.totalUnitCount - progress.completedUnitCount) {
                                    Text(estimate).foregroundStyle(.secondary)
                                }
                            }.monospacedDigit().font(.caption).fixedSize(horizontal: false, vertical: true)
                        }.progressViewStyle(.linear)
                    }
                    Spacer()
                    if progress.isPausable {
                        Button {
                            map.stopInstallation(installID, pause: true)
                        } label: {
                            Image(systemName: "pause.fill").frame(width: 40, height: 44)
                        }
                        .buttonStyle(.borderless).disabled(progress.isCancelled)
                        .accessibilityLabel(map.downloading && fraction < 1
                            ? "Приостановить загрузку" : "Приостановить установку и сохранить ZIP")
                        .accessibilityHint("При продолжении распаковка начнётся заново")
                        .accessibilityIdentifier(cancelID + ".pause")
                    }
                    Button(progress.isCancelled ? "Стоп…" : "Отменить") {
                        map.stopInstallation(installID)
                    }
                        .buttonStyle(.borderless).disabled(progress.isCancelled)
                        .accessibilityHint(progress.isPausable ? "Удалить загрузку. Чтобы сохранить файл, нажми паузу." : "Остановить установку")
                        .accessibilityIdentifier(cancelID)
                }
                .onChange(of: tick.date) { _ in
                    if stage != nil || progress.userInfo[CacheRetry.statusKey] != nil {
                        if speed.bytesPerSecond != nil { speed = CacheSpeedMeter() }
                    } else if map.downloading {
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
    @State private var reinstall: GameCachePackage?
    @State private var discard: GameCachePackage?
    @State private var errorText = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if map.opening {
                if details { MapInstallStatus(map: map, cancelID: identifier("cancelGameInstall")) }
            } else {
                if map.damaged {
                    Label("Повреждены файлы кэша", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                } else if map.assets?.ready == true {
                    Label("Карта подключена", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    if map.assets?.readyWithTextures == true {
                        Text("Текстуры интерьеров и транспорта подключены.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                if details, !map.damaged, let package = map.offeredDownload {
                    let received = map.downloadedBytes(package)
                    Button {
                        errorText = ""
                        let selected = map
                        Task { await selected.downloadAndInstall(package) }
                    } label: {
                        HStack {
                            Image(systemName: "arrow.down.circle.fill")
                            Text(package.installTitle(received: received, updating: map.assets?.ready == true))
                                .fontWeight(.semibold)
                            Spacer(minLength: 4)
                            if received < package.bytes {
                                Text(package.sizeLabel(received: received)).monospacedDigit()
                            }
                        }.font(.subheadline).frame(minHeight: 34)
                    }
                    .buttonStyle(.borderedProminent).foregroundStyle(.black)
                    .accessibilityIdentifier(identifier("downloadGameCache"))
                }
                if let package = map.package {
                    let received = map.downloadedBytes(package)
                    if (map.offeredDownload == nil || map.damaged) && (location == .settings || received > 0) {
                        Button(received > 0 ? "Продолжить переустановку · \(package.sizeLabel(received: received))"
                                            : (map.damaged ? "Восстановить кэш из каталога" : "Переустановить кэш из каталога")) { reinstall = package }
                            .accessibilityIdentifier(identifier("reinstallCache"))
                    }
                    if location == .settings && received > 0 {
                        Button("Удалить загрузку · \((received + 999_999) / 1_000_000) МБ", role: .destructive) {
                            discard = package
                        }.accessibilityIdentifier("settings.discardDownload")
                    }
                }
                if map.offeredDownload == .peace && map.assets?.readyWithTextures != true {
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
                if (details || map.hasError || map.installControl.stopped), !map.message.isEmpty {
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
        .alert("Удалить загрузку?", isPresented: Binding(
            get: { discard != nil }, set: { if !$0 { discard = nil } }
        ), presenting: discard) { package in
            Button("Удалить загрузку", role: .destructive) { map.discardDownload(package) }
            Button("Отменить", role: .cancel) {}
        } message: { _ in
            Text("Скачивать архив придётся заново. Установленная игра останется на месте.")
        }
        .alert("Переустановить кэш?", isPresented: Binding(
            get: { reinstall != nil }, set: { if !$0 { reinstall = nil } }
        ), presenting: reinstall) { package in
            Button("Переустановить") {
                let selected = map
                Task { await selected.downloadAndInstall(package, reinstall: true) }
            }
            Button("Отменить", role: .cancel) {}
        } message: { package in
            let received = map.downloadedBytes(package)
            let remaining = (package.bytes - received + 999_999) / 1_000_000
            let required = (package.requiredSpace(received: received) + 999_999) / 1_000_000
            Text("Осталось скачать \(remaining) МБ. Нужно \(required) МБ свободного места. Текущий кэш заменится после проверки нового. Оставь приложение открытым.")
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

// Only include device and game metrics. Never append raw errors, paths,
// endpoint URLs, chat, user defaults or player identifiers to shared text.
private struct DiagnosticReport: View {
    @ObservedObject var map: LocalMapSession
    private var rendering = RenderSettings()
    @State private var report = ""
    @State private var copied = false

    init(map: LocalMapSession) {
        self.map = map
    }

    @MainActor private func snapshot() -> String {
        let device = UIDevice.current
        let process = ProcessInfo.processInfo
        let bundle = Bundle.main
        let version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
        let build = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—"
        let revision = bundle.object(forInfoDictionaryKey: "BastionRevision") as? String ?? "локальная"
        let thermal: String
        switch process.thermalState {
        case .nominal: thermal = "нормальный"
        case .fair: thermal = "умеренный"
        case .serious: thermal = "сильный"
        case .critical: thermal = "критический"
        @unknown default: thermal = "неизвестен"
        }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let screen = scenes.first { $0.activationState == .foregroundActive }?.screen
        let quality = ["низкое", "среднее", "высокое"][rendering.quality]
        var lines = [
            "Bastion iOS \(version) (\(build))",
            "Сборка — \(revision)",
            "\(device.model) · \(device.systemName) \(device.systemVersion)",
            "ОЗУ устройства — \(process.physicalMemory / 1_048_576) МиБ",
            "Нагрев — \(thermal)",
            "Энергосбережение — \(process.isLowPowerModeEnabled ? "вкл." : "выкл.")",
            "Лимит FPS — \(rendering.frameRate)",
            "Качество графики — \(quality)"
        ]
        let rates = WorldFrameMeter.shared.report
        if rates.isEmpty {
            lines.append("Для замера FPS подвигайтесь в игре несколько секунд.")
        } else {
            lines.append("Отрисовка при движении в последней сцене")
            lines.append(contentsOf: rates)
        }
        if let screen {
            let size = screen.nativeBounds.size
            lines.append("Экран — \(Int(size.width)) × \(Int(size.height)), до \(screen.maximumFramesPerSecond) Гц")
        }
        let attributes = try? FileManager.default.attributesOfFileSystem(forPath: NSHomeDirectory())
        if let free = attributes?[.systemFreeSize] as? NSNumber {
            lines.append("Свободно — \(free.int64Value / 1_000_000) МБ")
        }
        if let assets = map.assets {
            let state = assets.readyWithTextures ? "полный" : (assets.ready ? "базовый" : "неполный")
            lines.append("Кэш — \(state)")
            lines.append("Объекты — \(assets.placements), скины — \(assets.skins), транспорт — \(assets.vehicles)")
            lines.append("Текстуры интерьеров — \(assets.interiorTextures ? "есть" : "нет")")
            lines.append("Текстуры транспорта — \(assets.vehicleTextures ? "есть" : "нет")")
        } else {
            lines.append("Кэш — не подключён")
        }
        if map.opening {
            lines.append(map.downloading ? "Идёт загрузка" : "Проверка или установка файлов")
        } else if map.hasError {
            lines.append("Последняя операция с кэшем завершилась ошибкой или отменена")
        }
        if let package = map.package, map.offeredDownload != nil || map.opening {
            let received = map.downloadedBytes(package)
            lines.append("Загрузка — \(received / 1_000_000) из \(package.bytes / 1_000_000) МБ")
        }
        return lines.joined(separator: "\n")
    }

    var body: some View {
        Section {
            Button {
                report = snapshot()
                copied = false
            } label: {
                Label(report.isEmpty ? "Составить отчёт" : "Обновить отчёт", systemImage: "doc.text")
            }
            .accessibilityIdentifier("diagnostics.prepare")
            if !report.isEmpty {
                Button {
                    UIPasteboard.general.string = report
                    copied = true
                } label: {
                    Label(copied ? "Скопировано" : "Копировать", systemImage: copied ? "checkmark" : "doc.on.doc")
                }
                .accessibilityIdentifier("diagnostics.copy")
                ShareLink(item: report) {
                    Label("Поделиться", systemImage: "square.and.arrow.up")
                }
                .accessibilityIdentifier("diagnostics.share")
                Text(report).font(.footnote.monospacedDigit())
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .accessibilityIdentifier("diagnostics.preview")
            }
        } header: {
            Text("Отчёт для поддержки")
        } footer: {
            Text("В отчёте только сведения об устройстве, графике и кэше. Ник, переписка и адреса серверов не включены.")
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
    @State private var diagnostic = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            GamePreferences()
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
                    DiagnosticReport(map: map)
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

}

struct GamePreferences: View {
    private var rendering = RenderSettings()
    @AppStorage("ios.chatLines") private var chatLines = 10
    @AppStorage("ios.controls") private var controls = 1
    @AppStorage("ios.chatKeyboard") private var keyboard = 0
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Group {
            SectionCaption("ИГРА")
            choices("Лимит FPS", rendering.frameRateSelection, rendering.frameRates.map { ($0, String($0)) })
            choices("Качество графики", rendering.qualitySelection, [(0, "Низкое"), (1, "Среднее"), (2, "Высокое")])
            Text("FPS зависит от экрана и нагрузки. Качество влияет на сглаживание.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("graphicsHint")
            SectionCaption("ИНТЕРФЕЙС").padding(.top, 3)
            choices("Строк в чате", $chatLines, [(10, "10"), (15, "15"), (20, "20")])
            choices("Размер кнопок", $controls, [(0, "S"), (1, "M"), (2, "L")])
            choices("Клавиатура в чате", $keyboard, [(0, "Bastion"), (1, "Телефона")])
        }
    }

    private func choices(_ title: String, _ value: Binding<Int>, _ items: [(Int, String)]) -> some View {
        let label = Text(title).font(.subheadline)
            .fixedSize(horizontal: false, vertical: true)
        let options =
        HStack(spacing: 1) {
            ForEach(items, id: \.0) { item in
                let selected = item.0 == value.wrappedValue
                Button { value.wrappedValue = item.0 } label: {
                    Text(item.1).font(Brand.title(12))
                        .lineLimit(2).minimumScaleFactor(0.85)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 4)
                        .frame(minWidth: 44, maxWidth: .infinity, minHeight: 44)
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
        let stacked = VStack(alignment: .leading, spacing: 4) {
            label
            options
        }
        let longOptions = items.contains { $0.1.count > 6 }
        let width: CGFloat = longOptions ? 246 : 194
        return ViewThatFits(in: .horizontal) {
            if !typeSize.isAccessibilitySize {
                HStack(spacing: 6) {
                    label.frame(minWidth: 96, maxWidth: .infinity, alignment: .leading)
                    options.frame(width: width)
                }
                // A fixed two-line label lets ViewThatFits measure the narrow
                // row without reserving the full single-line title width.
                if typeSize <= .xLarge {
                    HStack(spacing: 6) {
                        label.frame(width: 90, alignment: .leading)
                        options.frame(width: longOptions ? 232 : 194)
                    }
                }
            }
            stacked
        }
    }
}
