import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct DirectoryView: View {
  @EnvironmentObject var store: EnsembleStore
  @State private var query = ""
  func matches(_ a: Record) -> Bool {
    query.isEmpty || a.name.localizedCaseInsensitiveContains(query)
      || store.provider(a.pid).localizedCaseInsensitiveContains(query)
  }
  var body: some View {
    List {
      ForEach(store.state.list("conflicts"), id: \.id) { conflict in
        Section("账号冲突") {
          ForEach(conflict.strings("providers"), id: \.self) { pid in
            Confirm("保留 \(store.provider(pid)) 的资料", "checkmark.shield") {
              store.perform("resolve_uuid_conflict", ["keepProviderId": pid, "uuid": conflict.id])
            }
          }
        }
      }
      Go("用量与登录状态", "chart.bar", .dashboard)
      if store.sessions.isEmpty { Go("添加账号", "person.badge.plus", .add("")) }
      if !store.groups.isEmpty {
        Section("群聊") {
          ForEach(store.groups.filter(matches)) { a in
            NavigationLink(value: Page.group(a.id)) { IdentityRow(a: a) }
          }
        }
      }
      ForEach(store.providers) { p in
        let accounts = store.accounts.filter { $0.pid == p.id && matches($0) }
        if !accounts.isEmpty {
          Section(p.name) {
            ForEach(accounts) { a in
              NavigationLink(value: Page.account(a.key)) { IdentityRow(a: a) }
            }
          }
        }
      }
      if !store.agents.isEmpty {
        Section("API 与命令行") {
          ForEach(store.agents.filter(matches)) { a in
            NavigationLink(value: Page.account(a.key)) { IdentityRow(a: a) }
          }
        }
      }
    }.navigationTitle("账号").searchable(text: $query, prompt: "搜索账号和群聊")
      .refreshable { await store.run("trigger_quota_sync") }
      .toolbar {
        ToolbarItem(placement: .navigationBarLeading) { NavigationLink("排序", value: Page.ordering) }
        ToolbarItem(placement: .primaryAction) { AddMenu() }
      }
  }
}

struct AccountOrder: View {
  @EnvironmentObject var store: EnsembleStore
  func move(
    _ list: [Record], _ offsets: IndexSet, _ to: Int, _ cmd: String, _ key: String,
    _ more: Fields = [:]
  ) {
    var ids = list.map(\.id)
    ids.move(fromOffsets: offsets, toOffset: to)
    store.perform(cmd, more.plus([key: ids]))
  }
  var body: some View {
    List {
      Section("平台") {
        ForEach(store.providers) { Text($0.name) }.onMove {
          move(store.providers, $0, $1, "reorder_providers", "orderedProviderIds")
        }
      }
      Section("群聊") {
        ForEach(store.groups) { Text($0.name) }.onMove {
          move(store.groups, $0, $1, "reorder_group_chats", "orderedGroupIds")
        }
      }
      ForEach(store.providers) { p in
        let items = store.accounts.filter { $0.pid == p.id }
        if items.count > 1 {
          Section(p.name) {
            ForEach(items) { Text($0.name) }.onMove {
              move(items, $0, $1, "reorder_accounts", "orderedUuids", ["providerId": p.id])
            }
          }
        }
      }
    }.environment(\.editMode, .constant(.active)).navigationTitle("排序")
  }
}

struct Quota: View {
  let a: Record
  var body: some View {
    let q = a["quotaDetail"]
    VStack(alignment: .leading, spacing: 8) {
      if !a.text("quotaText").isEmpty { Text(a.text("quotaText")).font(.subheadline) }
      ForEach(["plan", "extra"], id: \.self) { type in
        if !q.text(type + "Label").isEmpty || !q.text(type + "Value").isEmpty {
          LabeledContent(q.text(type + "Label"), value: q.text(type + "Value"))
          if q.data[type + "UsedPercent"] is NSNumber {
            ProgressView(value: Double(max(0, min(q.int(type + "UsedPercent"), 100))), total: 100)
          }
          if !q.text(type + "Subtext").isEmpty {
            Text(q.text(type + "Subtext")).font(.caption).foregroundStyle(.secondary)
          }
        }
      }
      if q.data.isEmpty, a.data["quotaPercent"] is NSNumber {
        ProgressView(value: Double(a.int("quotaPercent")), total: 100)
      }
      LabeledContent(
        "登录状态", value: a.text("authState") == "authenticated" ? localized("已登录") : localized("待登录"))
      if a.int("cookieExpiresAtMs") > 0 {
        LabeledContent("有效期至", value: dateText(a.int("cookieExpiresAtMs")))
      }
      if a.flag("cookieSessionOnly") { Text("仅当前会话有效").foregroundStyle(.secondary) }
    }.font(.subheadline).monospacedDigit().padding(.vertical, 4)
  }
}
struct UsageView: View {
  @EnvironmentObject var store: EnsembleStore
  @State var sorted = false
  var body: some View {
    List {
      Toggle("按剩余额度排序", isOn: $sorted)
      ForEach(store.providers) { provider in
        let rows = store.accounts.filter { $0.pid == provider.id }
        if !rows.isEmpty {
          Section(provider.name) {
            let errors = Set(store.state.list("accountErrors").map(\.key))
            let ranked = rows.sorted { ($0.rank(errors) > $1.rank(errors)) }
            if let best = ranked.first, best.rank(errors) >= 200, rows.count > 1 {
              Button("切换到 \(best.name)") { store.open(best) }
            }
            ForEach(sorted ? ranked : rows) { a in
              NavigationLink(value: Page.account(a.key)) {
                VStack(alignment: .leading) {
                  IdentityRow(a: a)
                  Quota(a: a)
                }
              }
            }
          }
        }
      }
    }.navigationTitle("用量与登录状态").toolbar {
      Button {
        store.perform("trigger_quota_sync")
      } label: {
        Label("刷新", systemImage: "arrow.clockwise")
      }
    }
  }
}
extension Record {
  func rank(_ failures: Set<String>) -> Int {
    guard text("authState") != "logged_out", !failures.contains(key) else { return -1 }
    let d = self["quotaDetail"]
    if d.data.isEmpty {
      if text("quotaText").contains("用尽") { return 0 }
      if data["quotaPercent"] == nil || data["quotaPercent"] is NSNull {
        return text("authState") == "authenticated" ? 450 : 250
      }
    }
    let plan = d.text("planValue").lowercased()
    if !(d.data["planUsedPercent"] is NSNumber)
      && (plan.contains("无限") || plan.contains("unlimited"))
    {
      return 700
    }
    let available = 100 - d.int("planUsedPercent", 100 - int("quotaPercent", 50))
    let extra = 100 - d.int("extraUsedPercent", 50)
    let label = d.text("extraLabel").lowercased()
    let capped = ["月", "周", "monthly", "weekly"].contains(where: label.contains)
    if !capped && !label.isEmpty && extra > 0 {
      if available <= 0 { return 200 + extra }
      return 500 + available
    }
    let remaining =
      capped && d.data["extraUsedPercent"] is NSNumber ? min(available, extra) : available
    if remaining <= 0 { return 0 }
    return (remaining <= 15 ? 300 : 500) + remaining
  }
}
struct AvatarControl: View {
  @EnvironmentObject var store: EnsembleStore
  let key: String
  @State private var photo: PhotosPickerItem?
  @State private var files = false
  @State private var image: Photo?
  @State private var library = false
  struct Photo: Identifiable {
    let id = UUID()
    let image: UIImage
  }
  func load(_ data: Data?) {
    guard let data, let im = UIImage(data: data),
      let preview = im.preparingThumbnail(of: CGSize(width: 1600, height: 1600))
        ?? (im.size.width < 1600 ? im : nil)
    else {
      store.toast("无法读取图片")
      return
    }
    image = Photo(image: preview)
  }
  var body: some View {
    Menu {
      Button {
        library = true
      } label: {
        Label("从相册选择", systemImage: "photo")
      }
      Button {
        files = true
      } label: {
        Label("选择文件", systemImage: "folder")
      }
      if !store.state["avatars"][key].text("jpeg").isEmpty {
        Button(role: .destructive) {
          store.perform("set_avatar", ["key": key, "jpeg": ""])
        } label: {
          Label("恢复默认头像", systemImage: "arrow.uturn.backward")
        }
      }
    } label: {
      VStack {
        Brand(key: key, size: 82)
        Text("更换头像").font(.subheadline)
      }.frame(maxWidth: .infinity)
    }
    .photosPicker(isPresented: $library, selection: $photo, matching: .images)
    .onChange(of: photo) { item in
      guard let item else { return }
      Task {
        load(try? await item.loadTransferable(type: Data.self))
        photo = nil
      }
    }
    .fileImporter(isPresented: $files, allowedContentTypes: [.image]) { result in
      if let url = try? result.get() { load(try? readFile(url, limit: 32 * 1024 * 1024)) }
    }
    .sheet(item: $image) { photo in
      AvatarCrop(image: photo.image, key: key).overlay(alignment: .top) { Notice() }
    }
  }
}
func readFile(_ url: URL, limit: Int) throws -> Data {
  let scoped = url.startAccessingSecurityScopedResource()
  defer { if scoped { url.stopAccessingSecurityScopedResource() } }
  if (try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) > limit {
    throw CocoaError(.fileReadTooLarge)
  }
  let bytes = try Data(contentsOf: url)
  if bytes.count > limit { throw CocoaError(.fileReadTooLarge) }
  return bytes
}
struct AvatarCrop: View {
  @EnvironmentObject var store: EnsembleStore
  @Environment(\.dismiss) var dismiss
  let image: UIImage
  let key: String
  @State var scale: Double = 1
  @State var offset: CGSize = .zero
  @State var start: CGSize = .zero
  var body: some View {
    NavigationStack {
      GeometryReader { geo in
        let side = max(1, min(geo.size.width - 40, geo.size.height - 100))
        let ratio = side / min(image.size.width, image.size.height) * scale
        let w = image.size.width * ratio
        let h = image.size.height * ratio
        let dx = min(max(offset.width, (side - w) / 2), (w - side) / 2)
        let dy = min(max(offset.height, (side - h) / 2), (h - side) / 2)
        VStack(spacing: 24) {
          Image(uiImage: image).resizable().frame(width: w, height: h).offset(x: dx, y: dy)
            .frame(width: side, height: side).clipShape(Circle()).contentShape(Circle())
            .gesture(
              DragGesture().onChanged { value in
                offset = CGSize(
                  width: start.width + value.translation.width,
                  height: start.height + value.translation.height)
              }.onEnded { _ in
                start = CGSize(width: dx, height: dy)
                offset = start
              })
          Slider(value: $scale, in: 1...4).padding(.horizontal, 28).accessibilityLabel("缩放")
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
          .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
              ActionButton("保存") {
                let k = 320 / side
                let fmt = UIGraphicsImageRendererFormat()
                fmt.scale = 1
                fmt.opaque = true
                let bytes = UIGraphicsImageRenderer(
                  size: CGSize(width: 320, height: 320), format: fmt
                ).jpegData(withCompressionQuality: 0.82) { ctx in
                  UIColor.white.setFill()
                  ctx.fill(CGRect(x: 0, y: 0, width: 320, height: 320))
                  image.draw(
                    in: CGRect(
                      x: ((side - w) / 2 + dx) * k, y: ((side - h) / 2 + dy) * k, width: w * k,
                      height: h * k))
                }
                if await store.run("set_avatar", ["key": key, "jpeg": bytes.base64EncodedString()])
                  != nil
                {
                  dismiss()
                }
              }
            }
          }
      }.navigationTitle("调整头像").navigationBarTitleDisplayMode(.inline)
    }
  }
}
struct AccountView: View {
  @EnvironmentObject var store: EnsembleStore
  @Environment(\.dismiss) var dismiss
  let key: String
  var a: Record { store.person(key) }
  var body: some View {
    Form {
      Section { AvatarControl(key: key) }.listRowBackground(Color.clear)
      Section {
        if !a.isExternal { Quota(a: a) }
        if let error = store.state.list("accountErrors").first(where: { $0.key == key }) {
          Text(error.text("message")).foregroundColor(.red)
        }
        Button(a.direct ? "进入会话" : "打开网页") { store.open(a) }
        if !a.isExternal {
          Go("登录与授权", "person.badge.key", .login(key))
          if ["hark", "muse"].contains(a.pid) {
            Toggle(
              "轻量聊天",
              isOn: Binding(
                get: { a.flag("lightweightChat") },
                set: { store.perform("set_account_lightweight_chat", a.args.plus(["enabled": $0])) }
              ))
          }
          if a.pid == "cue" { Go("角色", "person.2", .roles(key)) }
        }
        Go("编辑", "pencil", a.isExternal ? .external(a.id) : .edit(key))
      }
      if !a.isExternal {
        Section {
          Button("刷新用量") {
            store.perform(
              a.pid == "cue" ? "refresh_cue_account_status" : "trigger_quota_sync", a.args)
          }
          Button("重新加载") { store.perform("reload_account", a.args) }
          Button("访问官网") { store.perform("open_official_site", a.args) }
          if !a.text("proxyPoolId").isEmpty || !a.text("proxyUrl").isEmpty {
            Button("更换代理会话") { store.perform("rotate_account_proxy_session", a.args) }
          }
          Confirm("清除账号数据", "eraser") { store.perform("clear_account_data", a.args) }
        }
      }
      Confirm("删除账号") {
        Task {
          if await store.run(
            a.isExternal ? "delete_external_agent" : "remove_account",
            a.isExternal ? ["id": a.id] : a.args) != nil
          {
            dismiss()
          }
        }
      }
    }.navigationTitle(a.name).navigationBarTitleDisplayMode(.inline)
  }
}
