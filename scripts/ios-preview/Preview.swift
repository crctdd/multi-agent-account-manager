import SwiftUI

// Only linked into the simulator fixture. It has no account or network backend.
@main
struct PreviewApp: App {
  @MainActor init() {
    let target = ProcessInfo.processInfo.environment["PREVIEW_PAGE"] ?? "inbox"
    let defaults = UserDefaults.standard
    defaults.set(target == "english" ? "en" : "zh-CN", forKey: "language")
    defaults.set(target == "dark" ? "dark" : "system", forKey: "appearance")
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
    let names = [("cue", "Cue"), ("dot", "ChatGPT"), ("xiaodou", "豆包"), ("hark", "Hark")]
    let providers: [Fields] = names.map {
      ["id": $0.0, "shortName": $0.1, "name": $0.1, "enabled": true]
    }
    let accounts: [Fields] = names.map {
      [
        "uuid": $0.0, "providerId": $0.0, "alias": $0.1,
        "authState": target == "login" ? "logged_out" : "authenticated",
        "lightweightChat": true,
      ]
    }
    let now = Int(Date().timeIntervalSince1970 * 1000)
    let notes = ["周六从大理出发，沿洱海西岸骑行。", "整理好这周的会议纪要了。", "饼干出炉后放凉再装盒。", "下一班车十分钟后到站。"]
    let chats: [Fields] = names.enumerated().map { index, pair in
      let messages: [Fields] = [
        ["id": "m0", "role": "user", "content": "周末想去洱海骑车，有什么路线推荐？", "createdAtMs": now - 800000],
        [
          "id": "m1", "role": "assistant", "content": notes[index],
          "createdAtMs": now - 60000 * (index + 1),
        ],
      ]
      return ["providerId": pair.0, "accountUuid": pair.0, "messages": messages]
    }
    store.receive(
      0,
      Record([
        "accounts": target == "empty" ? [] : accounts, "providers": providers,
        "cueDirectChats": chats, "settings": Fields(), "storageProtected": target == "recovery",
      ]))
    switch target {
    case "chat", "dark": store.chats = [.chat("cue:cue")]
    case "accounts": store.tab = 1
    case "add-cue": store.chats = [.add("cue")]
    case "add-hark": store.chats = [.add("hark")]
    case "add-dot": store.chats = [.add("dot")]
    case "login": store.chats = [.login("cue:cue")]
    case "settings", "english": store.tab = 3
    case "backup": store.chats = [.sync]
    case "tools": store.tab = 2
    default: break
    }
  }

  var body: some Scene {
    WindowGroup {
      EnsembleRoot().environmentObject(EnsembleStore.shared)
        .task {
          try? await Task.sleep(nanoseconds: 1_500_000_000)
          guard
            let window = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
              .flatMap({ $0.windows }).first(where: { $0.isKeyWindow })
          else { fatalError("No window") }
          precondition(window.bounds.width > 0 && window.rootViewController != nil)
          try! Data("ready".utf8).write(
            to: URL.documentsDirectory.appendingPathComponent("ready"), options: .atomic)
        }
    }
  }
}
