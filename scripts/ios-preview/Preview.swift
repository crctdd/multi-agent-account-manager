import SwiftUI

// Only linked into the simulator fixture. It has no account or network backend.
@main
struct PreviewApp: App {
  @MainActor init() {
    let target = ProcessInfo.processInfo.environment["PREVIEW_PAGE"] ?? "inbox"
    #if ENSEMBLE_PREVIEW
      precondition(
        InterfaceVersion.legacy == (ProcessInfo.processInfo.environment["PREVIEW_IOS15"] == "1"))
    #endif
    let defaults = UserDefaults.standard
    defaults.set(target == "english" ? "en" : "zh-CN", forKey: "language")
    defaults.set(["dark", "sms-dark"].contains(target) ? "dark" : "system", forKey: "appearance")
    defaults.set(target == "dark" ? Palette.iris.rawValue : Palette.sky.rawValue, forKey: "palette")
    defaults.removeObject(forKey: "read")
    let store = EnsembleStore.shared
    defaults.removeObject(forKey: "mockBackup")
    store.start { id, input in
      let data = Data(String(cString: input).utf8)
      if let command = try? JSONSerialization.jsonObject(with: data) as? [Any],
        command.first as? String == "manage_local_backup",
        let args = command.last as? Fields
      {
        let defaults = UserDefaults.standard
        switch args["action"] as? String {
        case "save": defaults.set(Int(Date().timeIntervalSince1970 * 1000), forKey: "mockBackup")
        case "clear": defaults.removeObject(forKey: "mockBackup")
        default: break
        }
        let stamp = defaults.integer(forKey: "mockBackup")
        let status: Fields = [
          "exists": stamp > 0, "savedAt": stamp, "available": true,
          "automatic": ProcessInfo.processInfo.environment["PREVIEW_PAGE"] == "recovery",
        ]
        let result = try! JSONSerialization.data(withJSONObject: ["result": status])
        String(decoding: result, as: UTF8.self).withCString { ensembleReceive(id, $0) }
        return
      }
      #"{"result":null}"#.withCString { ensembleReceive(id, $0) }
    }
    let loginProvider = [
      "login": "cue", "sms": "xiaodou", "sms-dark": "xiaodou",
      "login-dot": "dot", "callback-dot": "dot", "login-hark": "hark",
      "login-muse": "muse", "login-grok": "grok", "login-instinct": "instinct",
    ][target]
    var names = [("cue", "Cue"), ("dot", "ChatGPT"), ("xiaodou", "豆包"), ("hark", "Hark")]
    if let pid = loginProvider, !names.contains(where: { $0.0 == pid }) {
      let label = ["muse": "Muse", "grok": "Grok Bot", "instinct": "Instinct"][pid] ?? pid
      names = [(pid, label)]
    }
    let providers: [Fields] = names.map {
      ["id": $0.0, "shortName": $0.1, "name": $0.1, "enabled": true]
    }
    var accounts: [Fields] = names.map {
      [
        "uuid": $0.0, "providerId": $0.0, "alias": $0.1,
        "authState": $0.0 == loginProvider ? "logged_out" : "authenticated",
        "lightweightChat": true,
      ]
    }
    let now = Int(Date().timeIntervalSince1970 * 1000)
    let notes = ["周六从大理出发，沿洱海西岸骑行。", "整理好这周的会议纪要了。", "饼干出炉后放凉再装盒。", "下一班车十分钟后到站。"]
    var chats: [Fields] = names.enumerated().map { index, pair in
      let messages: [Fields] = [
        ["id": "m0", "role": "user", "content": "周末想去洱海骑车，有什么路线推荐？", "createdAtMs": now - 800000],
        [
          "id": "m1", "role": "assistant", "content": notes[index],
          "createdAtMs": now - 60000 * (index + 1),
        ],
      ]
      return ["providerId": pair.0, "accountUuid": pair.0, "messages": messages]
    }
    let bot: Fields = [
      "id": "sample", "kind": "openai_api", "name": "示例模型",
      "baseUrl": "https://api.example.org/v1", "model": "Sample",
    ]
    let reply: Fields = [
      "id": "source", "role": "assistant", "content": "确认路线", "createdAtMs": now - 10,
    ]
    let member: Fields = ["providerId": "cue", "uuid": "cue"]
    let group: Fields = ["id": "team", "name": "周末骑行", "members": [member], "messages": [reply]]
    if target == "usage" {
      accounts[1]["cookieExpiresAtMs"] = now + 3_600_000
      accounts[2]["authState"] = "logged_out"
      let topic: Fields = [
        "id": "past", "title": "旧话题", "messages": [["id": "past-hit", "content": "搜索存档验证"]],
      ]
      chats[0]["archivedTopics"] = [topic]
    }
    if target == "rich" {
      let text =
        "## 洱海西岸骑行\n\n| 路段 | 距离 |\n|---|---|\n| 大理古城 → 龙龛 | 5 公里 |\n| 龙龛 → 才村 | 4 公里 |\n\n> 建议清晨出发，避开午后日晒。\n\n1. 带上水和防晒用品\n2. 出发前检查刹车"
      chats[0]["messages"] = [
        ["id": "article", "role": "assistant", "content": text, "createdAtMs": now]
      ]
    }
    store.receive(
      0,
      Record([
        "accounts": target == "empty" ? [] : accounts, "providers": providers,
        "cueDirectChats": chats, "settings": Fields(),
        "groupChats": target == "usage" ? [group] : [],
        "externalAgents": ["usage", "models"].contains(target)
          ? [bot, bot.merging(["id": "remote", "hostDeviceId": "other"]) { _, b in b }] : [],
        "storageProtected": target == "recovery",
        "dotBrowserWaitingUuid": target == "callback-dot" ? "dot" : "",
        "dotOauthAuthorizeUrl": target == "callback-dot" ? "https://example.org/" : "",
        "harkBrowserWaitingUuid": target == "login-hark" ? "hark" : "",
      ]))
    if let pid = loginProvider {
      store.chats = [.login(pid + ":" + pid)]
      return
    }
    switch target {
    case "usage": store.chats = [.dashboard]
    case "models": store.chats = [.brain]
    case "chat", "dark", "rich": store.chats = [.chat("cue:cue")]
    case "accounts": store.tab = 1
    case "add-cue": store.chats = [.add("cue")]
    case "add-hark": store.chats = [.add("hark")]
    case "add-dot": store.chats = [.add("dot")]
    case "settings", "english": store.tab = 3
    case "backup": store.chats = [.sync]
    case "tools": store.tab = 2
    default: break
    }
  }

  @MainActor func verifyFeatures() async {
    let store = EnsembleStore.shared
    let hits = store.matches(in: store.sessions, query: "搜索存档验证")
    precondition(hits.count == 1 && hits.first?.topic?.id == "past")
    precondition(store.mobileModels.map(\.id) == ["sample"])
    precondition(
      !MobileModel.accepts("http://localhost:11434") && !MobileModel.accepts("https://127.0.0.1"))
    precondition(
      !MobileModel.accepts("https://[::1]") && !MobileModel.accepts("https://192.168.1.1"))
    precondition(MarkdownBlock.parse("# 标题\n> 重点\n| A | B |\n|---|---|\n| 1 | 2 |").count == 3)
    let prefs = InboxFilters(order: ["dot", "cue"], hidden: ["cue"])
    precondition(
      InboxFilters.decode(prefs.encoded).sorted(["cue", "dot", "api"]) == ["dot", "cue", "api"])
    let group = store.groups[0]
    let msg = Record([
      "role": "user", "content": "测试",
      "media": [["name": "route.txt", "url": "data:text/plain;base64,SGk="]],
      "targets": group.list("members").map(\.data), "replyToId": "source",
    ])
    let draft = await store.reconstruct(msg, in: group)
    precondition(
      draft?.targets == ["cue:cue"] && draft?.reply?.id == "source"
        && draft?.uploads.first?.bytes == Data("Hi".utf8))
    let export = Transcript.markdown(title: "行程", messages: [msg])
    precondition(
      export.contains("route.txt") && export.contains("行程") && !export.contains("base64"))
    let a = store.accounts[1]
    let health = AccountHealth(a, errors: [:], now: Int(Date().timeIntervalSince1970 * 1000))
    precondition(health.available && health.expiresSoon)
    precondition(store.mention(group.list("members")[0], among: group.list("members")) == "Cue")
    print("Ensemble feature checks passed")
  }

  var body: some Scene {
    WindowGroup {
      EnsembleRoot().environmentObject(EnsembleStore.shared)
        .task {
          if ProcessInfo.processInfo.environment["PREVIEW_PAGE"] == "usage" {
            await verifyFeatures()
          }
          try? await Task.sleep(nanoseconds: 1_500_000_000)
          guard
            let window = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
              .flatMap({ $0.windows }).first(where: { $0.isKeyWindow })
          else { fatalError("No window") }
          precondition(window.bounds.width > 0 && window.rootViewController != nil)
          try! Data("ready".utf8).write(
            to: FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
              .appendingPathComponent("ready"), options: .atomic)
        }
    }
  }
}
