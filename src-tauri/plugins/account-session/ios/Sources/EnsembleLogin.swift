import SwiftUI

struct AccountEditor: View {
  @EnvironmentObject var store: EnsembleStore
  @Environment(\.dismiss) var dismiss
  var key: String = ""
  @State var pid = ""
  @State private var alias = ""
  @State private var timezone = ""
  @State private var proxy = ""
  @State private var pool = ""
  @State private var node = ""
  @State private var relay = false
  @State private var cookies = ""
  @State private var loaded = false
  var args: Fields {
    var data: Fields = [
      "providerId": pid, "alias": alias.clean, "timezone": timezone.clean, "proxyUrl": proxy.clean,
      "proxyPoolId": pool, "proxyPoolNodeId": node, "proxyViaRelay": relay,
    ]
    if !key.isEmpty { data["uuid"] = store.person(key).id }
    if !cookies.clean.isEmpty { data["rawCookies"] = cookies.clean }
    return data
  }
  var body: some View {
    Form {
      Section {
        if key.isEmpty {
          Picker("平台", selection: $pid) {
            ForEach(store.providers) { p in
              Text(p.name).tag(p.id)
            }
          }
        }
        TextField("备注名", text: $alias)
        if key.isEmpty { SecureField("Cookie（选填）", text: $cookies) }
      }
      Section("网络") {
        Picker("代理池", selection: $pool) {
          Text("不使用").tag("")
          ForEach(store.pools) { Text($0.name).tag($0.id) }
        }.onChange(of: pool) { _ in if loaded { node = "" } }
        if pool.isEmpty {
          TextField("代理地址（选填）", text: $proxy).urlInput()
          if !proxy.isEmpty { Toggle("通过前置代理连接", isOn: $relay) }
        } else {
          NodePicker(pool: pool, node: $node)
        }
        TextField("时区，如 Asia/Shanghai", text: $timezone).textInputAutocapitalization(.never)
          .autocorrectionDisabled()
        ActionButton("测试连接") {
          var params = args
          if !key.isEmpty { params["accountUuid"] = store.person(key).id }
          if let reply = await store.run("test_account_proxy", params) {
            store.toast(
              [
                reply.text("message"), reply.text("exitIp"), reply.text("exitLocation"),
                "\(reply.int("latencyMs")) ms",
              ].filter { !$0.isEmpty }.joined(separator: " · "))
          }
        }
      }
      if key.isEmpty { Go("添加其他网站", "globe", .sites) }
    }.navigationTitle(key.isEmpty ? "添加账号" : "编辑账号")
      .toolbar(.hidden, for: .tabBar)
      .onAppear {
        guard !loaded else { return }
        let a = store.person(key)
        if !key.isEmpty {
          pid = a.pid
          alias = a.name
          proxy = a.text("proxyUrl")
          timezone = a.text("timezone")
          pool = a.text("proxyPoolId")
          node = a.text("proxyPoolNodeId")
          relay = a.flag("proxyViaRelay")
        } else if pid.isEmpty {
          pid = store.providers.first?.id ?? "muse"
        }
        DispatchQueue.main.async { loaded = true }
      }
      .toolbar {
        ActionButton("保存") {
          let known = Set(store.accounts.map(\.key))
          guard await store.run(key.isEmpty ? "add_account" : "rename_account", args) != nil else {
            return
          }
          dismiss()
          if key.isEmpty,
            let a = store.accounts.first(where: { !known.contains($0.key) && $0.pid == pid }),
            a.direct
          {
            store.tab = 0
            store.chats = a.text("authState") == "authenticated" ? [.chat(a.key)] : [.login(a.key)]
          }
        }.disabled(pid.isEmpty)
      }
  }
}
extension View {
  func urlInput() -> some View {
    keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
  }
}
struct NodePicker: View {
  @EnvironmentObject var store: EnsembleStore
  let pool: String
  @Binding var node: String
  var body: some View {
    Picker("节点", selection: $node) {
      Text("自动").tag("")
      if let p = store.pools.first(where: { $0.id == pool }) {
        ForEach(p.list("subscriptionNodes").filter { $0.flag("enabled", true) }) {
          Text($0.name).tag($0.id)
        }
        ForEach(p.strings("proxies"), id: \.self) {
          Text(URL(string: $0)?.host ?? $0).tag("manual:" + $0)
        }
      }
    }
  }
}
struct Login: View {
  @EnvironmentObject var store: EnsembleStore
  @Environment(\.dismiss) var dismiss
  let key: String
  @State private var secret = ""
  @State private var phone = ""
  @State private var sms = ""
  @State private var callback = ""
  @State private var qr: UIImage?
  @State private var token = ""
  @State private var hint = ""
  var a: Record { store.person(key) }
  var body: some View {
    Form {
      Section {
        HStack(spacing: 10) {
          Brand(key: a.key, size: 24)
          Text(a.name).lineLimit(2)
          Spacer()
          Text(a.text("authState") == "authenticated" ? localized("已登录") : localized("待登录"))
            .foregroundStyle(.secondary)
        }
      }
      switch a.pid {
      case "dot":
        Section {
          ActionButton("使用 ChatGPT 登录") { await store.run("start_dot_browser_login", a.args) }
          if store.state.text("dotBrowserWaitingUuid") == a.id {
            if let url = URL(string: store.state.text("dotOauthAuthorizeUrl")),
              url.scheme == "https"
            {
              Link("重新打开授权页", destination: url)
            }
            TextField("回调链接", text: $callback).urlInput()
            Button("完成授权") {
              store.perform("complete_dot_oauth_callback", a.args.plus(["input": callback]))
            }
            Button("取消授权", role: .cancel) { store.perform("cancel_dot_browser_login", a.args) }
          }
        }
      case "cue":
        Section {
          ActionButton("使用 Cue 登录") { await store.run("start_cue_browser_login", a.args) }
          if let url = URL(string: "https://cue.im/login") {
            Link("在浏览器中登录", destination: url)
          }
          if store.state.text("cueBrowserWaitingUuid") == a.id {
            Button("取消授权") { store.perform("cancel_cue_browser_waiting", a.args) }
          }
        }
      case "xiaodou": doubao
      default:
        Button("网页登录") { store.perform("switch_account", a.args) }
        if store.state.text("harkBrowserWaitingUuid") == a.id {
          Button("重新授权") { store.perform("reopen_hark_browser_login", a.args) }
          Button("取消授权") { store.perform("cancel_hark_browser_waiting", a.args) }
        }
      }
      Section("手动登录") {
        SecureField(a.pid == "cue" ? "Token 或 Cookie" : "Cookie", text: $secret)
        ActionButton("导入") {
          let cue = a.pid == "cue"
          let args = a.args.plus([cue ? "rawInput" : "rawCookies": secret])
          if await store.run(cue ? "import_cue_token_or_cookies" : "import_account_cookies", args)
            != nil
          {
            secret = ""
            dismiss()
          }
        }.disabled(secret.clean.isEmpty)
        Confirm("复制 Cookie", "doc.on.doc") {
          store.perform("copy_account_cookie", a.args, success: "已复制")
        }
      }
      if a.text("authState") == "authenticated" {
        Confirm("退出登录", "rectangle.portrait.and.arrow.right") {
          let cmd = [
            "cue": "logout_cue_account", "dot": "logout_dot_account",
            "xiaodou": "logout_xiaodou_account",
          ][a.pid]
          store.perform(cmd ?? "clear_account_data", a.args)
        }
      }
    }.navigationTitle("登录与授权").navigationBarTitleDisplayMode(.inline)
      .onChange(of: a.text("authState")) { if $0 == "authenticated" { dismiss() } }
      .task(id: token) {
        let current = token
        guard !current.isEmpty else { return }
        while !Task.isCancelled {
          try? await Task.sleep(nanoseconds: 2_000_000_000)
          guard !Task.isCancelled,
            let result = await store.run("poll_xiaodou_qr_login", a.args.plus(["token": current])),
            !Task.isCancelled
          else { return }
          switch result.text("status") {
          case "new": continue
          case "scanned": hint = "请在手机上确认"
          default:
            hint = result.text("message")
            qr = nil
            return
          }
        }
      }
  }
  @ViewBuilder var doubao: some View {
    Section("短信登录") {
      TextField("手机号", text: $phone).keyboardType(.phonePad).textContentType(.telephoneNumber)
      TextField("验证码", text: $sms).keyboardType(.numberPad).textContentType(.oneTimeCode)
      ActionButton("获取验证码") {
        await store.run("send_xiaodou_sms_code", a.args.plus(["mobile": phone.clean]), success: "已发送")
      }.disabled(phone.clean.isEmpty)
      ActionButton("登录") {
        await store.run(
          "login_xiaodou_sms_code", a.args.plus(["mobile": phone.clean, "code": sms.clean]))
      }.disabled(phone.clean.isEmpty || sms.clean.isEmpty)
    }
    Section {
      ActionButton(qr == nil ? "扫码登录" : "刷新二维码") {
        guard let r = await store.run("start_xiaodou_qr_login", a.args),
          let raw = r.text("qrDataUrl").split(separator: ",").last,
          let bytes = Data(base64Encoded: String(raw))
        else { return }
        qr = UIImage(data: bytes)
        token = r.text("token")
        hint = "使用豆包扫码"
      }
      if let qr {
        Image(uiImage: qr).interpolation(.none).resizable().scaledToFit().frame(maxWidth: 280)
      }
      if !hint.isEmpty { Text(hint) }
      Button("网页登录") { store.perform("open_xiaodou_sso_login", a.args) }
      Button("检查登录状态") { store.perform("check_xiaodou_login_status", a.args) }
    }
  }
}
struct Roles: View {
  @EnvironmentObject var store: EnsembleStore
  let key: String
  @State private var editing = ""
  @State private var name = ""
  @State private var session = ""
  @State private var prompt = ""
  var a: Record { store.person(key) }
  var body: some View {
    Form {
      Section {
        ForEach(a.list("cueAgents")) { role in
          DisclosureGroup {
            AvatarControl(key: key + "#" + role.id)
            Text(role.text("description", role.text("rolePrompt"))).font(.callout)
            Button("使用此角色") {
              store.perform("select_cue_agent", a.args.plus(["agentUid": role.id]))
            }
            if role.flag("isCustom") {
              Button("编辑角色") {
                editing = role.id
                name = role.name
                session = role.text("sessionUid")
                prompt = role.text("rolePrompt")
              }
              Confirm("删除角色") {
                store.perform("delete_cue_custom_role", a.args.plus(["roleId": role.id]))
              }
            }
          } label: {
            HStack {
              Brand(key: key + "#" + role.id, size: 32)
              Text(role.name)
              if a.text("activeCueAgentUid") == role.id {
                Image(systemName: "checkmark").foregroundStyle(.tint)
              }
            }
          }
        }
        ActionButton("同步角色") { await store.run("sync_cue_agents", a.args) }
      }
      Section(editing.isEmpty ? "新建角色" : "编辑角色") {
        TextField("名称", text: $name)
        TextField("会话 ID（选填）", text: $session)
        TextField("角色设定", text: $prompt, axis: .vertical).lineLimit(3...10)
        ActionButton("保存角色") {
          var args = a.args.plus(["name": name, "rolePrompt": prompt, "sessionUid": session])
          if !editing.isEmpty { args["roleId"] = editing }
          if await store.run("save_cue_custom_role", args) != nil {
            editing = ""
            name = ""
            session = ""
            prompt = ""
          }
        }.disabled(name.clean.isEmpty)
      }
    }.navigationTitle("角色")
  }
}
