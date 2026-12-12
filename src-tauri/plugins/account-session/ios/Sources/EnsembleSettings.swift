import SwiftUI
import UniformTypeIdentifiers

struct Preferences: View {
  @EnvironmentObject var store: EnsembleStore
  @AppStorage("appearance") var appearance = "system"
  @AppStorage("language") var language = "zh-CN"
  @AppStorage("palette") var selected = Palette.sky.rawValue
  @Environment(\.colorScheme) var scheme
  var config: Record { store.settings }
  var body: some View {
    Form {
      Section("外观") {
        Picker("显示模式", selection: $appearance) {
          Text("跟随系统").tag("system")
          Text("浅色").tag("light")
          Text("深色").tag("dark")
        }.onChange(of: appearance) { mode in
          store.perform(
            "set_app_theme",
            [
              "mode": mode,
              "effectiveDark": mode == "dark" || (mode == "system" && scheme == .dark),
            ])
        }
        LabeledContent("主题色", value: localized(selected))
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 44, maximum: 68))]) {
          ForEach(Palette.allCases, id: \.self) { theme in
            Button {
              selected = theme.rawValue
            } label: {
              Circle().fill(theme.fill).frame(width: 36, height: 36)
                .overlay {
                  if theme.rawValue == selected {
                    Image(systemName: "checkmark").font(.body.bold()).foregroundColor(.black)
                  }
                }
                .frame(width: 44, height: 44)
            }.buttonStyle(.plain).accessibilityLabel(localized(theme.rawValue))
              .accessibilityAddTraits(selected == theme.rawValue ? .isSelected : [])
          }
        }
        let zoom = config.int("uiZoomPercent", 100)
        Stepper(
          "界面缩放 \(zoom)%",
          value: Binding(
            get: { zoom },
            set: { store.perform("set_ui_zoom", ["zoomPercent": $0, "persist": true]) }),
          in: 70...150, step: 10)
        Picker("语言", selection: $language) {
          Text("简体中文").tag("zh-CN")
          Text("English").tag("en")
        }.onChange(of: language) { store.perform("set_app_language", ["language": $0]) }
      }
      Section {
        Go("通知与声音", "bell", .sound)
        Go("代理", "network", .pools)
        Go("备份与同步", "arrow.triangle.2.circlepath", .sync)
        Go("内置大脑", "brain", .brain)
        Go("对话与隐私", "hand.raised", .preferences)
      }
      Section {
        HStack {
          Image("Ensemble").resizable().frame(width: 44, height: 44).clipShape(
            RoundedRectangle(cornerRadius: 11))
          Text("Ensemble").font(.headline)
          Spacer()
          Text(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")
            .foregroundStyle(.secondary)
        }
      }
    }.navigationTitle("设置")
  }
}
extension EnsembleStore {
  func change(_ data: Fields) {
    let base: Fields = [
      "minimizeToTray": settings.flag("minimizeToTray"),
      "globalShortcut": settings.text("globalShortcut"),
    ]
    perform("update_app_settings", base.plus(data))
  }
  func option(_ field: String) -> Binding<Bool> {
    Binding(get: { self.settings.flag(field) }, set: { self.change([field: $0]) })
  }
}
struct ChatOptions: View {
  @EnvironmentObject var store: EnsembleStore
  var body: some View {
    Form {
      Section {
        Toggle("协议直连", isOn: store.option("enableProtocolTransport"))
        Toggle("自动审批", isOn: store.option("autoApprove"))
        Toggle(
          "允许 AI 读写笔记",
          isOn: Binding(
            get: { store.settings.flag("aiNoteAccessEnabled") },
            set: { store.perform("set_ai_note_access", ["enabled": $0]) }))
        let mins = store.settings.int("silentSyncIntervalMins")
        Stepper(
          mins == 0 ? "不自动刷新用量" : "每 \(mins) 分钟刷新用量",
          value: Binding(get: { mins }, set: { store.change(["silentSyncIntervalMins": $0]) }),
          in: 0...120)
      }
      Section("Muse 与 Hark") {
        Button("全部切换到轻量聊天") { store.perform("batch_set_lightweight_chat", ["enabled": true]) }
        Button("全部切换到网页") { store.perform("batch_set_lightweight_chat", ["enabled": false]) }
      }
      Section("诊断") {
        Toggle(
          "记录协议日志",
          isOn: Binding(
            get: { store.state.flag("protocolCaptureEnabled") },
            set: { store.perform("set_protocol_capture_enabled", ["enabled": $0]) }))
        Button("导出日志") { store.perform("export_protocol_capture", success: "已导出") }
      }
    }.navigationTitle("对话与隐私")
  }
}
struct SoundOptions: View {
  @EnvironmentObject var store: EnsembleStore
  @State var picker = false
  var s: Record { store.settings }
  var body: some View {
    Form {
      Section {
        Toggle("回复通知", isOn: store.option("replyNotificationEnabled"))
        Toggle("仅在后台或其他会话时提醒", isOn: store.option("notifyOnlyWhenBackground"))
        Toggle("提示音", isOn: store.option("replySoundEnabled"))
      }
      Section {
        Picker(
          "声音",
          selection: Binding(
            get: { s.text("replySoundPreset") },
            set: { store.change(["replySoundPreset": $0, "clearReplySoundCustom": true]) })
        ) {
          Text("琉璃").tag("crystal")
          Text("气泡").tag("pop")
          Text("木琴").tag("marimba")
          Text("钢琴").tag("piano")
        }
        if !s.text("replySoundCustomName").isEmpty {
          Text(s.text("replySoundCustomName"))
          Button("移除自定义声音") { store.change(["clearReplySoundCustom": true]) }
        }
        Button("导入音频") { picker = true }
        let vol = s.int("replySoundVolume", 70)
        Stepper(
          "音量 \(vol)%",
          value: Binding(get: { vol }, set: { store.change(["replySoundVolume": $0]) }),
          in: 10...100, step: 10)
        Button("试听") { store.play(s) }
        Button("测试通知") {
          store.perform(
            "test_reply_notification",
            ["enablePopup": true, "enableSound": s.flag("replySoundEnabled")])
        }
      }
    }.navigationTitle("通知与声音")
      .fileImporter(isPresented: $picker, allowedContentTypes: [.audio]) { result in
        guard let url = try? result.get() else { return }
        guard let data = try? readFile(url, limit: 2 * 1024 * 1024) else {
          store.toast("请选择 2 MB 以内的音频")
          return
        }
        let mime = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "audio/mpeg"
        store.change([
          "replySoundCustomDataUrl": "data:" + mime + ";base64," + data.base64EncodedString(),
          "replySoundCustomName": url.lastPathComponent,
        ])
      }
  }
}
struct Brain: View {
  @EnvironmentObject var store: EnsembleStore
  @Environment(\.dismiss) var dismiss
  @State var form = Fields()
  var body: some View {
    Form {
      Section {
        Picker("模型账号", selection: $form.field("localBrainAgentId")) {
          Text("未选择").tag("")
          ForEach(store.agents.filter { $0.pid == "api" }) { Text($0.name).tag($0.id) }
        }
        Go("添加模型", "plus", .external(""))
      }
      Section("已连接的电脑") {
        ForEach(store.state.list("remoteHosts")) { host in
          LabeledContent(
            host.text("deviceName"),
            value: host.flag("remoteControlEnabled") ? localized("可用") : localized("未开启控制"))
        }
        if store.state.list("remoteHosts").isEmpty {
          Go("连接自建同步", "arrow.triangle.2.circlepath", .sync)
        }
      }
    }.onAppear { if form.isEmpty { form = store.settings["computerUse"].data } }
      .navigationTitle("内置大脑").toolbar {
        ActionButton("保存") {
          if Record(form).text("localBrainAgentId").isEmpty { form["localBrainAgentId"] = nil }
          if await store.run("update_computer_use_settings", ["settings": form]) != nil {
            dismiss()
          }
        }
      }
  }
}
