import CoreImage
import CoreImage.CIFilterBuiltins
import SwiftUI
import UniformTypeIdentifiers

struct SyncPanel: View {
  @EnvironmentObject var store: EnsembleStore
  @State private var form = Fields()
  @State private var secret = ""
  @State private var incoming = ""
  @State private var importFile = false
  @State private var selection = Set<String>()
  @State private var all = true
  @State private var proxy = false
  @AppStorage("sync.relay") private var relay = ""
  @State private var shareSummary = ""
  @State private var code = ""
  @State private var sharing = false
  @State private var visible = false
  @Environment(\.scenePhase) private var scene
  @State private var pin = ""
  @State private var invite = ""
  @State private var status = ""
  @State private var loaded = false
  @State private var registration = false
  @State private var transfer = 0
  @StateObject private var backup = BackupState()
  @State private var confirmImport = false
  @State private var pullNow = false
  var provider: String { Record(form).text("provider", "webdav") }
  var config: Fields {
    var cfg = form
    for k in [
      "autoSyncEnabled", "autoPullOnStartup", "autoPushOnAuth", "autoPullOnResume",
      "autoPushIntervalMins", "autoIncludeProxy", "syncPassphrase",
    ] { cfg.removeValue(forKey: k) }
    return cfg
  }
  var payload: Fields {
    var data: Fields = ["includeProxy": proxy, "passphrase": secret, "config": config]
    if !all { data["accountKeys"] = Array(selection) }
    return data
  }
  var noSelection: Bool { !all && selection.isEmpty }
  var preferences: Fields {
    let r = Record(form)
    return [
      "config": config, "syncPassphrase": secret, "autoSyncEnabled": r.flag("autoSyncEnabled"),
      "autoPullOnStartup": r.flag("autoPullOnStartup", true),
      "autoPushOnAuth": r.flag("autoPushOnAuth", true),
      "autoPullOnResume": r.flag("autoPullOnResume", true),
      "autoPushIntervalMins": r.int("autoPushIntervalMins", 10), "autoIncludeProxy": proxy,
    ]
  }
  func load() {
    let w = store.settings["webdav"]
    form = w.data
    secret = w.text("syncPassphrase")
    proxy = w.flag("autoIncludeProxy")
    status = w.text("lastSyncStatus")
  }
  func accept(_ result: Record?) {
    guard let result else { return }
    let summary = result["summary"]
    status = String(
      format: localized("新增 %lld 个账号，更新 %lld 个"), summary.int("addedAccounts"),
      summary.int("updatedAccounts"))
    if summary.int("skippedCookieAccounts") > 0 {
      status +=
        " · " + String(format: localized("%lld 个需重新登录"), summary.int("skippedCookieAccounts"))
    }
    store.toast(status)
  }
  var body: some View {
    Form {
      Picker("方式", selection: $transfer) {
        Text("文件").tag(0)
        Text("设备互传").tag(1)
        Text("云同步").tag(2)
      }.pickerStyle(.segmented)
      if !status.isEmpty { Text(status).font(.callout).foregroundStyle(.secondary) }
      if transfer != 1 { SecureField("加密口令", text: $secret) }
      Section {
        Toggle("包含代理配置", isOn: $proxy)
        Toggle("导出所有账号", isOn: $all)
        if !all {
          BatchSelection { all in selection = all ? Set(store.accounts.map(\.key)) : [] }
          ForEach(store.accounts, id: \.key) { a in
            Toggle(
              a.name,
              isOn: Binding(
                get: { selection.contains(a.key) },
                set: { if $0 { selection.insert(a.key) } else { selection.remove(a.key) } }))
          }
        }
      }
      if transfer == 0 {
        Section {
          ActionButton("导出加密备份") {
            if let r = await store.run("export_sync_bundle", payload) {
              status = localized("已保存到 ") + r.text("savedPath", localized("文件"))
            }
          }.disabled(noSelection)
          Button("导入备份") { importFile = true }
        }
        QuickBackupSection(backup: backup)
      } else if transfer == 1 {
        local
      } else {
        cloud
      }
      if transfer != 0 {
        Section {
          Button {
            Task {
              if let r = await store.run("scan_sync_qr_code"), !r.flag("cancelled") {
                incoming = r.text("content")
                confirmImport = !incoming.isEmpty
              }
            }
          } label: {
            Label("扫码导入", systemImage: "qrcode.viewfinder")
          }
          SecureField("同步地址或配置码", text: $incoming)
          if !incoming.hasPrefix("maam-cloud-cfg://") { SecureField("接收口令", text: $pin) }
          if incoming.hasPrefix("maam-cloud-cfg://") { Toggle("导入后立即同步", isOn: $pullNow) }
          Button("导入并合并") { confirmImport = true }.disabled(incoming.isEmpty)
        }
      }
    }.navigationTitle("备份与同步").navigationBarTitleDisplayMode(.inline)
      .onAppear {
        visible = true
        if !loaded {
          load()
          loaded = true
        }
      }
      .task(id: transfer) {
        if transfer == 0 { await backup.refresh(store) }
      }
      .modifier(
        LocalBackupConfirmation(backup: backup) {
          all = true
          selection.removeAll()
          incoming = ""
          pin = ""
          load()
        }
      )
      .sheet(isPresented: Binding(get: { !code.isEmpty }, set: { if !$0 { closeCode() } })) {
        NavigationStack {
          ScrollView {
            VStack(spacing: 18) {
              QRImage(value: code).privacySensitive()
              if sharing {
                Text(shareSummary).font(.subheadline.monospacedDigit())
                Text(status).font(.footnote).textSelection(.enabled)
              }
              Text("二维码包含登录信息，请勿转发。").font(.footnote).foregroundStyle(.secondary)
              Button("复制同步码") {
                UIPasteboard.general.setItems(
                  [["public.utf8-plain-text": code]],
                  options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(180)])
                store.toast("已复制")
              }.buttonStyle(.bordered)
            }.padding().frame(maxWidth: .infinity)
          }.navigationTitle("同步二维码").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("关闭") { closeCode() } }
            .overlay(alignment: .top) { Notice() }
            .opacity(scene == .active ? 1 : 0)
        }
      }
      .onDisappear {
        visible = false
        closeCode()
      }
      .confirmationDialog("仅导入来自可信设备的数据", isPresented: $confirmImport, titleVisibility: .visible) {
        Button("导入") { Task { await receive() } }
        Button("取消", role: .cancel) {}
      }
      .fileImporter(isPresented: $importFile, allowedContentTypes: [.data]) { result in
        guard let url = try? result.get() else { return }
        do {
          let bytes = try readFile(url, limit: 24 * 1024 * 1024)
          Task {
            accept(
              await store.run(
                "import_sync_bundle",
                payload.plus(["bundleJson": String(decoding: bytes, as: UTF8.self)])))
          }
        } catch { store.toast(error.localizedDescription) }
      }
  }
  func closeCode() {
    if sharing {
      store.perform("stop_lan_sync_share")
      status = ""
    }
    sharing = false
    code = ""
  }
  func receive() async {
    let raw = incoming.clean
    if raw.hasPrefix("maam-cloud-cfg://") {
      if await store.run("import_cloud_sync_config_uri", ["configUri": raw, "pullNow": pullNow])
        != nil
      {
        load()
        transfer = 2
        incoming = ""
      }
    } else {
      let parts = raw.components(separatedBy: "#")
      let pass = parts.count > 1 ? (parts[1].removingPercentEncoding ?? parts[1]) : pin
      if pass.isEmpty {
        store.toast("请输入接收口令")
        return
      }
      accept(
        await store.run(
          "pull_lan_sync_share", ["address": parts[0], "passphrase": pass, "includeProxy": proxy]))
    }
  }
  @ViewBuilder var local: some View {
    Section("发送") {
      ActionButton("局域网分享") { await share(false) }.disabled(noSelection)
      TextField("中转地址（选填）", text: $relay).urlInput()
      ActionButton("中转分享") { await share(true) }.disabled(noSelection)
    }
  }
  func share(_ remote: Bool) async {
    var args = payload
    args["passphrase"] = nil
    if !relay.clean.isEmpty { args["relayUrl"] = relay.clean }
    guard let r = await store.run(remote ? "start_relay_sync_share" : "start_lan_sync_share", args)
    else { return }
    guard visible else {
      store.perform("stop_lan_sync_share")
      return
    }
    sharing = true
    shareSummary = String(
      format: localized("%lld 个账号，含 %lld 个登录状态"), r.int("accountCount"), r.int("cookieAccountCount")
    )
    code = r.text("syncUri")
    status = r.text("address") + " · " + localized("失效时间") + " " + dateText(r.int("expiresAtMs"))
  }
  @ViewBuilder var cloud: some View {
    Section {
      Picker(
        "服务",
        selection: Binding(
          get: { provider },
          set: { new in
            if new != provider {
              form = ["provider": new]
              status = ""
              secret = ""
              closeCode()
            }
          })
      ) {
        Text("WebDAV").tag("webdav")
        Text("HTTP").tag("http")
        Text("Cloudflare").tag("cloudflare")
        Text("GitHub Gist").tag("github_gist")
        Text("自建服务").tag("self_hosted")
      }
      if provider != "github_gist" {
        TextField("服务器地址", text: $form.field("url")).urlInput()
          .onChange(of: Record(form).text("url")) { _ in
            if loaded && Record(form).text("url") != store.settings["webdav"].text("url") {
              form["authToken"] = ""
              form["password"] = ""
            }
          }
      }
      if ["webdav", "self_hosted"].contains(provider) {
        TextField("用户名", text: $form.field("username")).textInputAutocapitalization(.never)
        SecureField("密码", text: $form.field("password"))
      }
      if provider == "github_gist" { TextField("Gist ID", text: $form.field("gistId")).urlInput() }
      if provider == "cloudflare" { TextField("存储槽", text: $form.field("slotId", "default")) }
      if ["webdav", "github_gist"].contains(provider) {
        TextField("文件名", text: $form.field("filename"))
      }
      if ["http", "cloudflare"].contains(provider) {
        TextField("认证请求头", text: $form.field("authHeaderName"))
      }
      if ["http", "github_gist", "cloudflare"].contains(provider) {
        SecureField("Token", text: $form.field("authToken"))
      }
    }
    if provider == "self_hosted" { server }
    Section {
      Toggle("自动同步", isOn: $form.field("autoSyncEnabled", false))
      if Record(form).flag("autoSyncEnabled") {
        Toggle("启动时拉取", isOn: $form.field("autoPullOnStartup", true))
        Toggle("回到前台时拉取", isOn: $form.field("autoPullOnResume", true))
        Toggle("登录后上传", isOn: $form.field("autoPushOnAuth", true))
        Stepper(
          "每 \(Record(form).int("autoPushIntervalMins",10)) 分钟上传",
          value: $form.field("autoPushIntervalMins", 10), in: 1...1440)
      }
      ActionButton("保存设置") {
        await store.run("update_cloud_sync_config", preferences, success: "已保存")
      }
      ActionButton("测试连接") {
        if let r = await store.run("test_cloud_sync", ["config": config]) {
          status = r.text("message", localized("连接成功"))
        }
      }
      ActionButton("上传到云端") {
        if let r = await store.run("push_cloud_sync", payload) {
          if !r.text("resolvedGistId").isEmpty { form["gistId"] = r.text("resolvedGistId") }
          status = String(format: localized("已上传 %lld 个账号"), r.int("accountCount"))
        }
      }.disabled(noSelection)
      ActionButton("拉取并合并") { accept(await store.run("pull_cloud_sync", payload)) }
      ActionButton("生成配置码") {
        if let r = await store.run("export_cloud_sync_config_qr", preferences) {
          closeCode()
          code = r.text("configUri")
        }
      }
    }
  }
  @ViewBuilder var server: some View {
    Section {
      Toggle("实时同步", isOn: $form.field("syncRealtimeEnabled", true))
      if Record(form).text("authToken").isEmpty {
        Toggle("注册新账号", isOn: $registration)
        if registration { SecureField("邀请码（选填）", text: $invite) }
        ActionButton(registration ? "注册" : "登录") {
          let args = config.plus([
            "isRegister": registration, "inviteCode": invite, "syncPassphrase": secret,
          ])
          if await store.run("self_hosted_sync_auth", args) != nil { load() }
        }
      } else {
        Text(store.state["selfHostedSyncStatus"].flag("connected") ? "已连接" : "未连接")
        Go("登录设备", "laptopcomputer.and.iphone", .devices)
        Button("同步最新消息") { store.perform("self_hosted_sync_pull_events_now") }
        Confirm("退出同步账号", "rectangle.portrait.and.arrow.right") {
          Task { if await store.run("self_hosted_sync_logout") != nil { load() } }
        }
      }
    }
  }
}
struct QRImage: View {
  let value: String
  var body: some View {
    let filter = CIFilter.qrCodeGenerator()
    let _ = filter.setValue(Data(value.utf8), forKey: "inputMessage")
    if let image = filter.outputImage,
      let bitmap = CIContext().createCGImage(image, from: image.extent)
    {
      Image(uiImage: UIImage(cgImage: bitmap)).interpolation(.none).resizable().scaledToFit()
        .padding(16).background(Color.white).frame(maxWidth: 340).accessibilityLabel("同步二维码")
    } else {
      Text("内容过长，请复制同步码")
    }
  }
}
struct Devices: View {
  @EnvironmentObject var store: EnsembleStore
  @State var devices = [Record]()
  var body: some View {
    List(devices) { d in
      VStack(alignment: .leading) {
        Text(d.text("deviceName"))
        Text(d.text("platform") + " · " + dateText(d.int("lastSeenMs"))).font(.caption)
        if !d.flag("current") {
          Confirm("移除设备") {
            Task {
              if let r = await store.run("self_hosted_sync_revoke_device", ["deviceId": d.id]) {
                devices = r.list("result")
              }
            }
          }
        }
      }
    }.navigationTitle("登录设备").task {
      devices = await store.run("self_hosted_sync_list_devices")?.list("result") ?? []
    }
  }
}
