import SwiftUI

enum MobileModel {
  static let id = "00000000-0000-4000-8000-000000000b02"
  static func accepts(_ address: String) -> Bool {
    let value = address.clean
    let source = value.contains("://") ? value : "https://" + value
    guard let url = URL(string: source), url.scheme?.lowercased() == "https",
      let host = url.host?.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[].")),
      !host.isEmpty, !["localhost", "0.0.0.0", "::1", "::"].contains(host),
      !host.hasSuffix(".localhost"), !host.hasSuffix(".local")
    else { return false }
    var ipv4 = in_addr()
    if inet_aton(host, &ipv4) == 1 {
      let octets = UInt32(bigEndian: ipv4.s_addr)
      let first = octets >> 24
      let pair = octets >> 16
      return ![0, 10, 127].contains(first) && pair != 0xc0a8 && pair != 0xa9fe
        && !(0xac10...0xac1f).contains(pair)
    }
    if host.contains(":") {
      var address = in6_addr()
      guard inet_pton(AF_INET6, host, &address) == 1 else { return false }
      let bytes = withUnsafeBytes(of: address) { Array($0) }
      if bytes.prefix(15).allSatisfy({ $0 == 0 }) || bytes[0] & 0xfe == 0xfc
        || (bytes[0] == 0xfe && bytes[1] & 0xc0 == 0x80)
      {
        return false
      }
      if bytes.prefix(10).allSatisfy({ $0 == 0 }) && bytes[10] == 255 && bytes[11] == 255 {
        return accepts(bytes.suffix(4).map { String($0) }.joined(separator: "."))
      }
    }
    return true
  }
}

extension EnsembleStore {
  func hostedRemotely(_ account: Record) -> Bool {
    let device = account.text("hostDeviceId")
    return !device.isEmpty && device != state.text("localDeviceId")
  }
  var mobileModels: [Record] {
    agents.filter {
      $0.pid == "api" && !hostedRemotely($0) && MobileModel.accepts($0.text("baseUrl"))
    }
  }
  func chooseModel(_ id: String) async -> Bool {
    guard id.isEmpty || mobileModels.contains(where: { $0.id == id }) else {
      toast("请选择可在本机使用的模型")
      return false
    }
    var settings = self.settings["computerUse"].data
    settings["localBrainAgentId"] = id.isEmpty ? nil : id
    return await run("update_computer_use_settings", ["settings": settings]) != nil
  }
}

struct HostStatus: View {
  let host: Record
  var body: some View {
    TimelineView(.periodic(from: .now, by: 30)) { context in
      let online =
        Int(context.date.timeIntervalSince1970 * 1000) - host.int("lastSeenMs") <= 120_000
      Label {
        Text(online ? "远程在线" : "远程离线")
      } icon: {
        Image(systemName: online ? "checkmark.circle" : "icloud.slash")
      }.font(.caption).foregroundStyle(.secondary)
    }
  }
}

struct ModelSettings: View {
  @EnvironmentObject var store: EnsembleStore
  @Environment(\.dismiss) var dismiss
  @State private var selection = ""
  @State private var loaded = false
  @State private var initial = ""
  var chosen: Record? { store.mobileModels.first { $0.id == selection } }
  var body: some View {
    Form {
      Section {
        Picker("模型账号", selection: $selection) {
          Text("未选择").tag("")
          ForEach(store.mobileModels) { model in Text(model.name).tag(model.id) }
        }
        if let model = chosen {
          LabeledContent("模型", value: model.text("model"))
          Button("进入会话") {
            dismiss()
            store.open(model)
          }
        }
        Go("独立配置本机模型", "iphone", .external(MobileModel.id))
        Go("添加 API", "plus", .external(""))
      }
      Section("已连接的电脑") {
        ForEach(store.state.list("remoteHosts")) { host in
          VStack(alignment: .leading, spacing: 5) {
            Text(host.text("deviceName"))
            HostStatus(host: host)
            if !host.flag("remoteControlEnabled") {
              Text("未开启控制").font(.caption).foregroundStyle(.secondary)
            }
          }
        }
        if store.state.list("remoteHosts").isEmpty {
          Go("连接自建同步", "arrow.triangle.2.circlepath", .sync)
        }
      }
    }.navigationTitle("内置模型")
      .onAppear {
        let saved = store.settings["computerUse"].text("localBrainAgentId")
        if !loaded || saved != initial {
          loaded = true
          initial = saved
          selection = store.mobileModels.contains(where: { $0.id == saved }) ? saved : ""
        }
      }
      .toolbar {
        ActionButton("保存") { if await store.chooseModel(selection) { dismiss() } }
      }
  }
}
