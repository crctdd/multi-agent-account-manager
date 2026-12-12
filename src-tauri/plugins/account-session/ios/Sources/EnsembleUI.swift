import SwiftUI

enum Palette: String, CaseIterable {
  case sky = "晴空"
  case iris = "鸢尾"
  case mint = "薄荷"
  case rose = "蔷薇"
  case amber = "琥珀"
  var colors: [Color] {
    switch self {
    case .sky: return [Color(rgb: 0x3ECEFE), Color(rgb: 0x00D0FD), Color(rgb: 0x47E9FE)]
    case .iris: return [Color(rgb: 0xBDB5FF), Color(rgb: 0xA99EFE)]
    case .mint: return [Color(rgb: 0x5BDDBE), Color(rgb: 0x86F1CE)]
    case .rose: return [Color(rgb: 0xFF96BA), Color(rgb: 0xFFC2D7)]
    case .amber: return [Color(rgb: 0xFFB45A), Color(rgb: 0xFFDB7A)]
    }
  }
  var fill: LinearGradient {
    LinearGradient(colors: colors, startPoint: .bottomLeading, endPoint: .topTrailing)
  }
  var ink: Color {
    let light = [0x00698B, 0x5742B7, 0x006C54, 0xA12856, 0x914400]
    let index = Palette.allCases.firstIndex(of: self) ?? 0
    return Color(
      uiColor: UIColor { style in
        style.userInterfaceStyle == .dark ? UIColor(colors[0]) : UIColor(Color(rgb: light[index]))
      })
  }
}
extension Color {
  init(rgb: Int) {
    self.init(
      red: Double(rgb >> 16) / 255, green: Double((rgb >> 8) & 255) / 255,
      blue: Double(rgb & 255) / 255)
  }
}
private struct PaletteKey: EnvironmentKey { static let defaultValue = Palette.sky }
extension EnvironmentValues {
  var palette: Palette {
    get { self[PaletteKey.self] }
    set { self[PaletteKey.self] = newValue }
  }
}
struct ControlSurface: ViewModifier {
  @Environment(\.accessibilityReduceTransparency) var opaque
  func body(content: Content) -> some View {
    let shape = RoundedRectangle(cornerRadius: 26, style: .continuous)
    if opaque {
      content.background(Color(uiColor: .secondarySystemBackground), in: shape)
    } else if #available(iOS 26.0, *) {
      content.glassEffect(.regular, in: shape)
    } else {
      content.background(.regularMaterial, in: shape)
    }
  }
}
struct EnsembleRoot: View {
  @EnvironmentObject var store: EnsembleStore
  @AppStorage("palette") private var style = Palette.sky.rawValue
  @AppStorage("appearance") private var appearance = "system"
  @AppStorage("language") private var language = "zh-CN"
  @Environment(\.scenePhase) private var phase
  var palette: Palette { Palette(rawValue: style) ?? .sky }
  var body: some View {
    Group {
      if store.state.data.isEmpty {
        VStack(spacing: 22) {
          AppMark().frame(width: 76, height: 76).clipShape(
            RoundedRectangle(cornerRadius: 18))
          ProgressView()
          if store.loadFailed { Button("重试") { store.perform("get_manager_state") } }
        }
      } else if store.state.flag("storageProtected") {
        ConfigurationRecovery()
      } else {
        TabView(selection: $store.tab) {
          TabNavigation(path: $store.chats) { Inbox() }.tabItem {
            Label("会话", systemImage: "bubble.left.and.bubble.right.fill")
          }.tag(0)
            .badge(store.sessions.reduce(0) { $0 + store.unread($1) })
          TabNavigation { DirectoryView() }.tabItem { Label("账号", systemImage: "person.2.fill") }
            .tag(1)
          TabNavigation { Toolkit() }.tabItem { Label("工具", systemImage: "square.grid.2x2.fill") }
            .tag(2)
          TabNavigation { Preferences() }.tabItem { Label("设置", systemImage: "gearshape.fill") }
            .tag(3)
        }
      }
    }
    .overlay(alignment: .top) { Notice() }
    .tint(palette.ink)
    .environment(\.palette, palette)
    .environment(\.locale, Locale(identifier: language))
    .preferredColorScheme(appearance == "system" ? nil : appearance == "light" ? .light : .dark)
    .onChange(of: phase) {
      if $0 == .active && !store.state.data.isEmpty { store.perform("get_manager_state") }
    }
  }
}
struct Notice: View {
  @EnvironmentObject var store: EnsembleStore
  var body: some View {
    if !store.notice.isEmpty {
      Button {
        store.notice = ""
      } label: {
        Text(store.notice).font(.callout).multilineTextAlignment(.leading)
          .padding(.horizontal, 18).padding(.vertical, 12).modifier(ControlSurface())
      }.buttonStyle(.plain).padding(.horizontal).accessibilityAddTraits(.isStaticText)
    }
  }
}
struct Go: View {
  let title: LocalizedStringKey
  let icon: String
  let page: Page
  init(_ title: LocalizedStringKey, _ icon: String, _ page: Page) {
    self.title = title
    self.icon = icon
    self.page = page
  }
  var body: some View { PageLink(value: page) { Label(title, systemImage: icon) } }
}
struct MenuDestination: View {
  @Environment(\.menuRoute) private var route
  let link: Go
  init(_ title: LocalizedStringKey, _ icon: String, _ page: Page) {
    link = Go(title, icon, page)
  }
  var body: some View {
    if let route {
      Button {
        route(link.page)
      } label: {
        Label(link.title, systemImage: link.icon)
      }
    } else {
      link
    }
  }
}
struct Confirm: View {
  let title: LocalizedStringKey
  let icon: String
  let action: () -> Void
  @State private var show = false
  init(_ title: LocalizedStringKey, _ icon: String = "trash", action: @escaping () -> Void) {
    self.title = title
    self.icon = icon
    self.action = action
  }
  var body: some View {
    Button(role: .destructive) {
      show = true
    } label: {
      Label(title, systemImage: icon)
    }
    .confirmationDialog(title, isPresented: $show, titleVisibility: .visible) {
      Button("确认", role: .destructive, action: action)
      Button("取消", role: .cancel) {}
    }
  }
}
struct ActionButton: View {
  let title: LocalizedStringKey
  let action: () async -> Void
  @State private var running = false
  init(_ title: LocalizedStringKey, action: @escaping () async -> Void) {
    self.title = title
    self.action = action
  }
  var body: some View {
    Button {
      running = true
      Task {
        await action()
        running = false
      }
    } label: {
      if running { ProgressView() } else { Text(title) }
    }.disabled(running)
  }
}
struct QuietState: View {
  let title: LocalizedStringKey
  let icon: String
  var body: some View {
    VStack(spacing: 12) {
      Image(systemName: icon).font(.largeTitle).foregroundStyle(.tint)
      Text(title).font(.headline)
    }.frame(maxWidth: .infinity).padding(.vertical, 44)
  }
}
struct AppMark: View {
  private static let artwork = UIImage(
    contentsOfFile: Bundle.main.bundleURL.appendingPathComponent("Ensemble.png").path)
  var body: some View {
    Group {
      if let image = Self.artwork {
        Image(uiImage: image).renderingMode(.original).resizable()
      } else {
        Image(systemName: "bubble.left.and.bubble.right.fill").resizable().scaledToFit()
          .foregroundStyle(.tint)
      }
    }.accessibilityHidden(true)
  }
}

struct Brand: View {
  @EnvironmentObject var store: EnsembleStore
  let key: String
  var size: CGFloat = 44
  @Environment(\.palette) var palette
  private var logo: String {
    let a = store.person(key)
    if !a.isExternal { return a.pid }
    let preset = a.text("providerPreset")
    let source =
      (preset + " " + a.text("baseUrl") + " " + a.text("command") + " " + a.text("model"))
      .lowercased()
    if preset == "openrouter" { return "openrouter" }
    if source.contains("anthropic") { return "claude" }
    if source.contains("x.ai") { return "grok" }
    if source.contains("generativelanguage.googleapis.com") { return "gemini" }
    return ["openrouter", "deepseek", "claude", "codex", "gemini", "openai", "ollama", "grok"].first
    { source.contains($0) } ?? ""
  }
  private var custom: UIImage? {
    let avatars = store.state["avatars"]
    let raw = avatars[key].text("jpeg", avatars[key.baseKey].text("jpeg"))
    guard !raw.isEmpty, let data = Data(base64Encoded: raw) else { return nil }
    return UIImage(data: data)
  }
  var body: some View {
    ZStack {
      if let image = custom {
        Image(uiImage: image).resizable().scaledToFill()
      } else if !logo.isEmpty, let icon = UIImage(named: logo) {
        if ["openai", "ollama", "grok"].contains(logo) { Color.black } else { Color.white }
        Image(uiImage: icon).resizable().scaledToFit().padding(
          ["cue", "dot", "xiaodou", "muse", "instinct"].contains(logo) ? 0 : size * 0.16)
      } else {
        palette.fill
        Image(systemName: key.hasPrefix("group:") ? "person.2.fill" : "cpu").font(
          .system(size: size * 0.47)
        ).foregroundColor(Color(rgb: 0x06273D))
      }
    }.frame(width: size, height: size).clipShape(Circle()).overlay(
      Circle().stroke(.secondary.opacity(0.15), lineWidth: 0.5)
    ).accessibilityHidden(true)
  }
}
struct IdentityRow: View {
  @EnvironmentObject var store: EnsembleStore
  let a: Record
  var inbox = false
  var body: some View {
    let last = store.history(a).lastMessage
    let count = store.unread(a)
    HStack(spacing: 12) {
      Brand(key: a.group ? a.routeKey : a.avatarKey, size: inbox ? 44 : 40)
      VStack(alignment: .leading, spacing: 4) {
        HStack {
          Text(a.name).font(.headline).lineLimit(1)
          Spacer()
          if inbox, let last {
            Text(dateText(last.int("createdAtMs"))).font(.caption).foregroundStyle(.secondary)
          }
        }
        if a.isExternal && store.hostedRemotely(a) {
          HostStatus(
            host: store.state.list("remoteHosts").first(where: { $0.id == a.text("hostDeviceId") })
              ?? Record())
        }
        HStack {
          Text(subtitle(last)).foregroundStyle(.secondary).font(.subheadline).lineLimit(2)
          Spacer(minLength: 0)
          if inbox && count > 0 {
            Text("\(count)").font(.caption.bold()).foregroundColor(.white).padding(5).background(
              .red, in: Capsule())
          }
        }
      }
    }.padding(.vertical, 4).contentShape(Rectangle())
  }
  func subtitle(_ last: Record?) -> String {
    if inbox, let last { return last.text("content", last.text("error", localized("附件"))) }
    if a.group { return String(format: localized("%lld 位成员"), a.list("members").count) }
    if a.isExternal { return a.text("model", a.text("command")) }
    let status =
      a.text("authState") == "authenticated"
      ? a.text("quotaText", localized("已登录")) : localized("待登录")
    if !inbox || a.name == store.provider(a.pid) { return status }
    return [store.provider(a.pid), status].joined(separator: " · ")
  }
}
struct AddMenu: View {
  @Environment(\.palette) var palette
  var body: some View {
    if #available(iOS 26, *) {
      menu.buttonStyle(.glassProminent).tint(palette.ink)
    } else {
      menu
    }
  }
  var menu: some View {
    Menu {
      MenuDestination("添加账号", "person.badge.plus", .add(""))
      MenuDestination("新建群聊", "person.3", .group(""))
      MenuDestination("添加 API", "plus.rectangle.on.folder", .external(""))
    } label: {
      Label("新建", systemImage: "plus")
    }
  }
}
struct Inbox: View {
  @EnvironmentObject var store: EnsembleStore
  @State private var query = ""
  @AppStorage("inbox.filter") private var filter = ""
  @AppStorage("inbox.filters") private var filters = Data()
  @State private var editingFilters = false
  var keys: [String] { ["group"] + store.providers.map(\.id) + ["api", "cli"] }
  var choices: InboxFilters { InboxFilters.decode(filters) }
  var activeFilters: [String] { choices.sorted(keys).filter { !choices.hidden.contains($0) } }
  var effectiveFilter: String { activeFilters.contains(filter) ? filter : "" }
  @Environment(\.palette) var palette
  var createAccount: some View {
    Button {
      store.chats.append(.add(""))
    } label: {
      Label("添加账号", systemImage: "plus").font(.headline).padding(.horizontal, 18)
        .frame(minHeight: 44).foregroundColor(Color(rgb: 0x06273D))
    }
  }
  var results: [Record] {
    let selected = effectiveFilter
    return store.sessions.filter { a in
      selected.isEmpty || (a.group ? selected == "group" : selected == a.pid)
    }.sorted {
      (store.history($0).lastMessage?.int("createdAtMs") ?? $0.int("createdAtMs"))
        > (store.history($1).lastMessage?.int("createdAtMs") ?? $1.int("createdAtMs"))
    }
  }
  var body: some View {
    Group {
      if store.sessions.isEmpty {
        GeometryReader { proxy in
          ScrollView {
            VStack(spacing: 16) {
              AppMark().frame(width: 90, height: 90).clipShape(
                RoundedRectangle(cornerRadius: 21)
              ).shadow(color: palette.colors[0].opacity(0.18), radius: 20, y: 9)
              Text("Ensemble").font(.title.bold()).padding(.bottom, 12)
              if #available(iOS 26, *) {
                createAccount.buttonStyle(.glassProminent).tint(palette.colors[0])
              } else {
                createAccount.buttonStyle(.plain).background(palette.fill, in: Capsule())
              }
              Button("导入备份") { store.chats.append(.sync) }.buttonStyle(.borderless)
            }.frame(maxWidth: .infinity, minHeight: proxy.size.height).padding(.horizontal)
          }.background(
            LinearGradient(
              colors: [palette.colors[0].opacity(0.12), Color.clear], startPoint: .top,
              endPoint: .center
            ).ignoresSafeArea())
        }
      } else {
        conversations
      }
    }.navigationTitle("会话")
      .toolbar { ToolbarItem(placement: .primaryAction) { AddMenu() } }
  }
  var conversations: some View {
    let rows = results
    let term = query.clean
    let matches = rows.filter { term.isEmpty || $0.name.localizedCaseInsensitiveContains(term) }
    let hits = store.matches(in: rows, query: term)
    return List {
      if matches.isEmpty && hits.isEmpty {
        QuietState(title: "没有匹配的会话", icon: "magnifyingglass")
      }
      ForEach(matches, id: \.routeKey) { a in
        Button {
          store.open(a)
        } label: {
          IdentityRow(a: a, inbox: true)
        }
        .buttonStyle(.plain).swipeActions {
          Button {
            store.markRead(a)
          } label: {
            Label("已读", systemImage: "envelope.open")
          }.tint(palette.ink)
        }
        .contextMenu {
          MenuDestination("详情", "info.circle", a.group ? .group(a.id) : .account(a.key))
        }
      }
      if !hits.isEmpty { SearchHits(hits: hits) }
    }.sheet(isPresented: $editingFilters) {
      FilterEditor(keys: keys, choices: choices) { updated in
        filters = updated.encoded
        if updated.hidden.contains(filter) { filter = "" }
      }
    }.listStyle(.plain).searchable(text: $query, prompt: "搜索会话和消息")
      .refreshable { await store.run("trigger_quota_sync") }
      .toolbar {
        ToolbarItem(placement: .navigationBarLeading) {
          Menu {
            Picker("筛选", selection: Binding(get: { effectiveFilter }, set: { filter = $0 })) {
              Text("全部").tag("")
              ForEach(activeFilters, id: \.self) { key in Text(store.filterName(key)).tag(key) }
            }
            Divider()
            Button {
              editingFilters = true
            } label: {
              Label("管理筛选项", systemImage: "slider.horizontal.3")
            }
          } label: {
            Label(
              "筛选",
              systemImage: effectiveFilter.isEmpty
                ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
          }
        }
      }
  }
}

struct Destination: View {
  let page: Page
  @ViewBuilder var body: some View {
    switch page {
    case .chat(let key): Chat(key: key).id(key)
    case .located(let key, let message): Chat(key: key, initialMessage: message).id(key + message)
    case .account(let key): AccountView(key: key)
    case .login(let key): Login(key: key)
    case .edit(let key): AccountEditor(key: key)
    case .add(let pid): AccountEditor(pid: pid)
    case .roles(let key): Roles(key: key)
    case .ordering: AccountOrder()
    case .dashboard: UsageView()
    case .group(let id): GroupEditor(id: id)
    case .external(let id): ExternalEditor(id: id)
    case .notes: NoteList()
    case .note(let id): NoteEditor(id: id)
    case .prompts: Templates()
    case .sites: Sites()
    case .adapters: AdapterEditor()
    case .sync: SyncPanel()
    case .devices: Devices()
    case .preferences: ChatOptions()
    case .sound: SoundOptions()
    case .brain: ModelSettings()
    case .pools, .proxyHealth: NetworkPanel()
    case .pool(let id): PoolEditor(id: id)
    case .relay: RelayEditor()
    }
  }
}
