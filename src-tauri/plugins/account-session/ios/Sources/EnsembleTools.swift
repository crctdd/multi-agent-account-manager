import SwiftUI
import UniformTypeIdentifiers

struct Toolkit: View {
  @EnvironmentObject var store: EnsembleStore
  var body: some View {
    List {
      Section {
        Go("笔记", "note.text", .notes)
        Go("快捷指令", "text.bubble", .prompts)
        Go("用量与登录状态", "chart.bar", .dashboard)
      }
      Section {
        Go("自定义网站", "globe", .sites)
        Go("添加 API", "server.rack", .external(""))
        Go("站点适配", "slider.horizontal.3", .adapters)
      }
    }.navigationTitle("工具")
  }
}
struct NoteList: View {
  @EnvironmentObject var store: EnsembleStore
  @State var query = ""
  var body: some View {
    List {
      ForEach(
        store.state.list("notes").filter {
          query.isEmpty
            || ($0.name + $0.text("content") + $0.strings("tags").joined())
              .localizedCaseInsensitiveContains(query)
        }
      ) { note in
        NavigationLink(value: Page.note(note.id)) {
          VStack(alignment: .leading, spacing: 6) {
            HStack {
              if note.flag("pinned") { Image(systemName: "pin.fill").foregroundStyle(.tint) }
              Text(note.name).font(.headline)
            }
            Text(note.text("content")).lineLimit(2).foregroundStyle(.secondary)
            Text(
              ([dateText(note.int("updatedAtMs"))] + note.strings("tags")).joined(separator: " · ")
            ).font(.caption).foregroundStyle(.secondary)
          }
        }
      }
      if store.state.list("notes").isEmpty { Go("新建笔记", "square.and.pencil", .note("")) }
    }.navigationTitle("笔记").searchable(text: $query)
      .toolbar {
        NavigationLink(value: Page.note("")) { Label("新建笔记", systemImage: "square.and.pencil") }
      }
  }
}
struct NoteEditor: View {
  @EnvironmentObject var store: EnsembleStore
  @Environment(\.dismiss) var dismiss
  let id: String
  @State var title = ""
  @State var tags = ""
  @State var bodyText = ""
  @State var pinned = false
  @State var preview = false
  @State var loaded = false
  var body: some View {
    Form {
      Section {
        TextField("标题", text: $title)
        TextField("标签，逗号分隔", text: $tags)
        Toggle("置顶", isOn: $pinned)
      }
      Section {
        if preview {
          MarkdownBody(text: bodyText)
        } else {
          TextEditor(text: $bodyText).frame(minHeight: 250)
        }
        Button(preview ? "继续编辑" : "预览") { preview.toggle() }
        Button("复制正文") {
          UIPasteboard.general.string = bodyText
          store.toast("已复制")
        }.disabled(bodyText.clean.isEmpty)
      }
      if !id.isEmpty {
        Button("导出 Markdown") {
          store.perform("export_note_markdown", ["noteId": id], success: "已存到「文件」")
        }
        Confirm("删除笔记") {
          Task { if await store.run("delete_note", ["noteId": id]) != nil { dismiss() } }
        }
      }
    }.navigationTitle(id.isEmpty ? "新建笔记" : "笔记").navigationBarTitleDisplayMode(.inline)
      .onAppear {
        guard !loaded, let n = store.state.list("notes").first(where: { $0.id == id }) else {
          return
        }
        title = n.name
        tags = n.strings("tags").joined(separator: "，")
        bodyText = n.text("content")
        pinned = n.flag("pinned")
        loaded = true
      }.toolbar {
        ActionButton("保存") {
          var args: Fields = [
            "title": title, "content": bodyText,
            "tags": tags.components(separatedBy: CharacterSet(charactersIn: ",，")).map(\.clean),
            "pinned": pinned,
          ]
          if !id.isEmpty {
            args["id"] = id
            args["sourceLabel"] =
              store.state.list("notes").first(where: { $0.id == id })?.data["sourceLabel"]
          }
          if await store.run("upsert_note", args) != nil { dismiss() }
        }
      }
  }
}
struct Templates: View {
  @EnvironmentObject var store: EnsembleStore
  @State var id = ""
  @State var name = ""
  @State var shortcut = ""
  @State var content = ""
  func reset() {
    id = ""
    name = ""
    shortcut = ""
    content = ""
  }
  var body: some View {
    Form {
      Section(id.isEmpty ? "新建指令" : "编辑指令") {
        TextField("名称", text: $name)
        TextField("快捷词", text: $shortcut).textInputAutocapitalization(.never)
        TextField("内容", text: $content, axis: .vertical).lineLimit(3...15)
        ActionButton("保存") {
          var args: Fields = ["title": name, "shortcut": shortcut, "content": content]
          if !id.isEmpty { args["id"] = id }
          if await store.run("save_prompt_template", args) != nil { reset() }
        }
        if !id.isEmpty { Button("取消") { reset() } }
      }
      ForEach(store.state.list("promptTemplates")) { p in
        DisclosureGroup(p.name + " · " + p.text("shortcut")) {
          Text(p.text("content"))
          Button("编辑") {
            id = p.id
            name = p.name
            shortcut = p.text("shortcut")
            content = p.text("content")
          }
          Confirm("删除指令") {
            store.perform("delete_prompt_template", ["id": p.id])
            reset()
          }
        }
      }
    }.navigationTitle("快捷指令")
  }
}
struct Sites: View {
  @EnvironmentObject var store: EnsembleStore
  @State var name = ""
  @State var short = ""
  @State var url = ""
  @State var hosts = ""
  let sites = [
    ("ChatGPT", "GPT", "https://chatgpt.com/", "auth.openai.com\nopenai.com"),
    ("Claude", "Claude", "https://claude.ai/", "accounts.google.com"),
    ("Gemini", "Gemini", "https://gemini.google.com/", "accounts.google.com"),
    ("DeepSeek", "DS", "https://chat.deepseek.com/", ""),
    ("Kimi", "Kimi", "https://kimi.moonshot.cn/", "kimi.com"),
    ("Grok", "Grok", "https://grok.com/", "x.ai\naccounts.x.ai"),
  ]
  var body: some View {
    Form {
      Section("添加网站") {
        Menu("常用网站") {
          ForEach(sites, id: \.0) { item in
            Button(item.0) {
              name = item.0
              short = item.1
              url = item.2
              hosts = item.3
            }
          }
        }
        TextField("名称", text: $name)
        TextField("简称", text: $short)
        TextField("网址", text: $url).urlInput()
        TextField("允许的域名，每行一个", text: $hosts, axis: .vertical).textInputAutocapitalization(.never)
          .autocorrectionDisabled()
        ActionButton("添加") {
          if await store.run(
            "add_custom_provider",
            ["name": name, "shortName": short, "entryUrl": url.clean, "allowedHosts": hosts.lines])
            != nil
          {
            name = ""
            short = ""
            url = ""
            hosts = ""
          }
        }
      }
      ForEach(store.state.list("customProviders")) { p in
        Section(p.name) {
          Go("添加账号", "plus", .add(p.id))
          Confirm("删除网站") { store.perform("delete_custom_provider", ["providerId": p.id]) }
        }
      }
    }.navigationTitle("自定义网站")
  }
}
struct AdapterEditor: View {
  @EnvironmentObject var store: EnsembleStore
  @State var json = ""
  @State var rules = [Record]()
  func load(_ result: Record?) {
    guard let result else { return }
    json = result.text("overrideJson")
    rules = result.list("adapters")
  }
  var body: some View {
    Form {
      ForEach(rules) { r in
        DisclosureGroup(r.name) {
          Text(r.strings("hostPatterns").joined(separator: "\n"))
          Button("复制配置") {
            if let bytes = try? JSONSerialization.data(
              withJSONObject: r.data, options: .prettyPrinted)
            {
              UIPasteboard.general.string = String(decoding: bytes, as: UTF8.self)
            }
          }
        }
      }
      Section("自定义规则") {
        TextEditor(text: $json).font(.system(.body, design: .monospaced)).frame(minHeight: 260)
          .autocorrectionDisabled().textInputAutocapitalization(.never)
        ActionButton("保存") {
          load(await store.run("save_site_adapter_overrides", ["rawJson": json], success: "已保存"))
        }
        Confirm("恢复默认规则", "arrow.counterclockwise") {
          Task { load(await store.run("reset_site_adapter_overrides")) }
        }
      }
    }.navigationTitle("站点适配").task { load(await store.run("get_site_adapters")) }
  }
}

struct ExternalEditor: View {
  @EnvironmentObject var store: EnsembleStore
  @Environment(\.dismiss) var dismiss
  let id: String
  @State var form = Fields()
  @State var models = [String]()
  var independent: Bool { id == MobileModel.id }
  var suitable: Bool { !independent || MobileModel.accepts(Record(form).text("baseUrl")) }
  var serviceAddress: Binding<String> {
    Binding(get: { Record(form).text("baseUrl") }) { value in
      let old = URLComponents(string: Record(form).text("baseUrl").clean)
      let new = URLComponents(string: value.clean)
      if old?.host?.lowercased() != new?.host?.lowercased() || old?.scheme != new?.scheme
        || old?.port != new?.port
      {
        form["apiKey"] = ""
      }
      models = []
      form["baseUrl"] = value
    }
  }
  func cli(_ codex: Bool) {
    form["name"] = codex ? "Codex CLI" : "Claude CLI"
    form["providerPreset"] = codex ? "codex_cli" : "claude_cli"
    form["command"] = codex ? "codex" : "claude"
    form["arguments"] = codex ? "exec\n{prompt}" : "-p"
    form["supportsVision"] = false
  }
  let presets = [
    ("openai", "OpenAI", "https://api.openai.com/v1", "gpt-4o"),
    (
      "gemini", "Gemini", "https://generativelanguage.googleapis.com/v1beta/openai",
      "gemini-2.5-pro"
    ),
    ("deepseek", "DeepSeek", "https://api.deepseek.com/v1", "deepseek-chat"),
    ("openrouter", "OpenRouter", "https://openrouter.ai/api/v1", "anthropic/claude-sonnet-4"),
    ("ollama", "Ollama", "http://127.0.0.1:11434/v1", "qwen2.5vl:7b"),
    ("magpie", "Magpie", "http://127.0.0.1:3425/v1", "claude-sonnet-4"),
  ]
  var body: some View {
    Form {
      Section {
        if !independent {
          Picker("类型", selection: $form.field("kind", "openai_api")) {
            Text("API").tag("openai_api")
            Text("CLI").tag("local_cli")
          }.disabled(!id.isEmpty)
        }
        TextField("名称", text: $form.field("name"))
      }
      if Record(form).text("kind") == "local_cli" {
        Section {
          Menu("命令预设") {
            Button("Claude CLI") { cli(false) }
            Button("Codex CLI") { cli(true) }
          }
          TextField("命令", text: $form.field("command")).urlInput()
          TextField("参数，每行一个", text: $form.field("arguments"), axis: .vertical)
            .textInputAutocapitalization(.never)
          TextField("工作目录", text: $form.field("workdir")).urlInput()
          if !Record(form).text("hostDeviceName").isEmpty {
            LabeledContent("电脑", value: Record(form).text("hostDeviceName"))
          }
        }
      } else {
        Section {
          Menu("选择服务") {
            ForEach(presets.filter { !independent || MobileModel.accepts($0.2) }, id: \.0) { p in
              Button(p.1) {
                form["providerPreset"] = p.0
                form["baseUrl"] = p.2
                form["model"] = p.3
                form["apiKey"] = ""
                models = []
                if Record(form).name.isEmpty { form["name"] = p.1 }
              }
            }
          }
          TextField("API 地址", text: serviceAddress).urlInput()
          if !suitable && !Record(form).text("baseUrl").isEmpty {
            Text("请使用本机可访问的公网 HTTPS 地址").font(.footnote).foregroundStyle(.secondary)
          }
          SecureField("API Key", text: $form.field("apiKey"))
          TextField("模型", text: $form.field("model")).urlInput()
          ActionButton("获取模型") {
            let params: Fields = [
              "baseUrl": Record(form).text("baseUrl"), "apiKey": Record(form).text("apiKey"),
            ]
            models = await store.run("fetch_openai_models", params)?.strings("result") ?? []
          }.disabled(!suitable)
          if !models.isEmpty {
            Picker("选择模型", selection: $form.field("model")) {
              ForEach(models, id: \.self) { Text($0).tag($0) }
            }
          }
        }
      }
      Section {
        Toggle("支持图片", isOn: $form.field("supportsVision", false))
        if !independent { Toggle("电脑操作", isOn: $form.field("enableComputerUse", false)) }
      }
    }.navigationTitle(independent ? "独立配置本机模型" : (id.isEmpty ? "添加成员" : "编辑成员"))
      .onAppear {
        guard form.isEmpty else { return }
        form = store.agents.first(where: { $0.id == id })?.data ?? ["kind": "openai_api"]
        if independent {
          form["id"] = MobileModel.id
          form["kind"] = "openai_api"
          form["enableComputerUse"] = false
          if Record(form).text("name").isEmpty { form["name"] = localized("内置模型") }
        }
        form["arguments"] = Record(form).strings("args").joined(separator: "\n")
      }
      .toolbar {
        ActionButton("保存") {
          var args: Fields = ["name": "", "baseUrl": "", "apiKey": "", "model": "", "command": ""]
          args = args.plus(form)
          args["args"] = Record(form).text("arguments").lines
          if independent, let previous = store.agents.first(where: { $0.id == id }),
            store.hostedRemotely(previous)
          {
            store.toast("请选择可在本机使用的模型")
            return
          }
          if await store.run("upsert_external_agent", args) != nil {
            if independent {
              guard await store.chooseModel(id) else { return }
            }
            dismiss()
          }
        }.disabled(!suitable)
      }
  }
}
extension Binding where Value == Fields {
  func field<T>(_ key: String, _ fallback: T) -> Binding<T> {
    Binding<T>(
      get: { self.wrappedValue[key] as? T ?? fallback }, set: { self.wrappedValue[key] = $0 })
  }
  func field(_ key: String) -> Binding<String> { field(key, "") }
}
