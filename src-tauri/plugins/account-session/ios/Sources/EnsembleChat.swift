import PhotosUI
import QuickLook
import SwiftUI
import UniformTypeIdentifiers

struct Upload: Identifiable {
  let id = UUID()
  let name: String
  let bytes: Data
  var args: Fields {
    let mime =
      UTType(filenameExtension: (name as NSString).pathExtension)?.preferredMIMEType
      ?? "application/octet-stream"
    return [
      "name": name, "mimeType": mime, "size": bytes.count,
      "dataBase64": bytes.base64EncodedString(),
    ]
  }
}
struct Chat: View {
  @EnvironmentObject var store: EnsembleStore
  @Environment(\.palette) var palette
  let key: String
  @State private var draft = ""
  @State private var query = ""
  @State private var searching = false
  @State private var files = false
  @State private var photos = false
  @State private var selection: [PhotosPickerItem] = []
  @State private var uploads: [Upload] = []
  @State private var sending = false
  @State private var reply: Record?
  @State private var targets = Set<String>()
  @State private var channels = Set<String>()
  @State private var historyOpen = false
  @State private var follow = true
  @FocusState private var focused: Bool
  var a: Record { store.session(key) }
  var conversation: Record { store.history(a) }
  var messages: [Record] {
    conversation.messages.filter {
      query.isEmpty || $0.text("content").localizedCaseInsensitiveContains(query)
    }
  }
  var groupArgs: Fields { ["groupId": a.id] }
  var body: some View {
    VStack(spacing: 0) {
      if searching {
        HStack {
          TextField("搜索消息", text: $query).textFieldStyle(.roundedBorder)
          Button("完成") {
            query = ""
            searching = false
          }
        }.padding(.horizontal)
      }
      if !a.group && !a.isExternal && a.text("authState") != "authenticated" {
        NavigationLink(value: Page.login(key)) { Label("登录账号", systemImage: "person.crop.circle") }
          .padding()
      }
      if store.desktop.flag("active") {
        HStack {
          Text(store.desktop.text("action")).lineLimit(1)
          Button("停止", role: .destructive) { store.perform("stop_desktop_control") }
        }.padding()
      }
      timeline
    }
    .safeAreaInset(edge: .bottom, spacing: 0) { composer }
    .navigationTitle(a.name).navigationBarTitleDisplayMode(.inline)
    .toolbar { ToolbarItem(placement: .primaryAction) { options } }
    .toolbar(.hidden, for: .tabBar)
    .onAppear {
      draft = store.drafts[key] ?? ""
      store.markRead(a)
    }
    .onDisappear { store.drafts[key] = draft }
    .sheet(isPresented: $historyOpen) {
      TopicHistory(key: key).overlay(alignment: .top) { Notice() }
    }
    .fileImporter(isPresented: $files, allowedContentTypes: [.data], allowsMultipleSelection: true)
    { result in
      guard let urls = try? result.get() else { return }
      for url in urls {
        do { try append(url.lastPathComponent, readFile(url, limit: 50 * 1024 * 1024)) } catch {
          store.toast(error.localizedDescription)
        }
      }
    }
    .photosPicker(
      isPresented: $photos, selection: $selection, maxSelectionCount: max(1, 6 - uploads.count),
      matching: .any(of: [.images, .videos])
    )
    .onChange(of: selection) { chosen in
      if chosen.isEmpty { return }
      Task {
        for item in chosen {
          do {
            let ext = item.supportedContentTypes.first?.preferredFilenameExtension ?? "jpg"
            if let data = try await item.loadTransferable(type: Data.self) {
              append("附件\(uploads.count+1)." + ext, data)
            }
          } catch { store.toast(error.localizedDescription) }
        }
        selection = []
      }
    }
  }
  func append(_ name: String, _ bytes: Data) {
    guard uploads.count < 6 && bytes.count <= 50 * 1024 * 1024 else {
      store.toast("最多 6 个附件，每个不超过 50 MB")
      return
    }
    uploads.append(Upload(name: name, bytes: bytes))
  }
  var timeline: some View {
    ScrollViewReader { proxy in
      ScrollView {
        LazyVStack(spacing: 20) {
          if messages.isEmpty {
            QuietState(title: query.isEmpty ? "还没有消息" : "没有匹配的消息", icon: "bubble.left")
          }
          ForEach(messages) { msg in
            MessageRow(
              a: a, msg: msg,
              reply: {
                reply = msg
                focused = true
              },
              edit: {
                draft = msg.text("content")
                focused = true
              }
            ).id(msg.id)
          }
          Color.clear.frame(height: 2).id("tail").onAppear { follow = true }
        }.padding()
      }.scrollDismissesKeyboard(.interactively)
        .simultaneousGesture(
          DragGesture().onChanged { if $0.translation.height > 12 { follow = false } }
        )
        .onAppear { DispatchQueue.main.async { proxy.scrollTo("tail", anchor: .bottom) } }
        .onChange(of: conversation.messages.last?.text("content")) { _ in
          if follow && query.isEmpty { proxy.scrollTo("tail", anchor: .bottom) }
        }
        .onChange(of: conversation.messages.last?.id) { _ in
          store.markRead(a)
          if follow && query.isEmpty { proxy.scrollTo("tail", anchor: .bottom) }
        }
        .overlay(alignment: .bottomTrailing) {
          if !follow {
            Button {
              follow = true
              proxy.scrollTo("tail", anchor: .bottom)
            } label: {
              Image(systemName: "arrow.down").frame(width: 44, height: 44).modifier(
                ControlSurface())
            }.accessibilityLabel("回到最新消息").padding()
          }
        }
    }
  }
  var options: some View {
    Menu {
      Go("详情", "info.circle", a.group ? .group(a.id) : .account(key))
      if a.pid == "cue" && !a.group { Go("切换角色", "person.2", .roles(key)) }
      Button {
        searching = true
      } label: {
        Label("搜索消息", systemImage: "magnifyingglass")
      }
      if a.group {
        Button("新话题，保留背景") {
          store.perform("start_group_new_topic", groupArgs.plus(["keepSharedContext": true]))
        }
        Button("新话题，重置背景") {
          store.perform("start_group_new_topic", groupArgs.plus(["keepSharedContext": false]))
        }
      } else {
        Button("新建话题") { store.perform("clear_direct_chat", a.args) }
        Button("历史话题") { historyOpen = true }
      }
      Button("导出 Markdown") {
        let body = conversation.messages.map {
          "## " + $0.text("senderName") + "\n\n" + $0.text("content")
        }.joined(separator: "\n\n")
        store.perform(
          "export_chat_markdown", ["filename": a.name + ".md", "content": body], success: "已存到「文件」")
      }
    } label: {
      Label("更多", systemImage: "ellipsis.circle")
    }
  }
  var destination: some View {
    Menu {
      Button("默认分配") {
        targets = []
        channels = []
      }
      Section("指定成员") {
        ForEach(a.list("members"), id: \.key) { m in
          Button {
            channels.remove(m.pid)
            if !targets.insert(m.key).inserted { targets.remove(m.key) }
          } label: {
            Label(
              store.memberName(m),
              systemImage: targets.contains(m.key) ? "checkmark.circle.fill" : "circle")
          }
        }
      }
      Section("自动选择") {
        ForEach(Array(Set(a.list("members").map(\.pid))).sorted(), id: \.self) { pid in
          Button {
            targets = targets.filter { !$0.hasPrefix(pid + ":") }
            if !channels.insert(pid).inserted { channels.remove(pid) }
          } label: {
            Label(
              store.provider(pid),
              systemImage: channels.contains(pid) ? "checkmark.circle.fill" : "circle")
          }
        }
      }
    } label: {
      Image(systemName: targets.isEmpty && channels.isEmpty ? "at" : "at.circle.fill").frame(
        width: 42, height: 44)
    }.accessibilityLabel("指定接收人")
  }
  var more: some View {
    Menu {
      Button {
        photos = true
      } label: {
        Label("照片和视频", systemImage: "photo")
      }
      Button {
        files = true
      } label: {
        Label("文件", systemImage: "paperclip")
      }
      Menu("插入笔记") {
        ForEach(store.state.list("notes")) { n in Button(n.name) { draft += n.text("content") } }
      }
      Menu("快捷指令") {
        ForEach(store.state.list("promptTemplates")) { p in
          Button(p.name) { draft += p.text("content") }
        }
      }
    } label: {
      Image(systemName: "plus").frame(width: 44, height: 44)
    }.accessibilityLabel("添加附件")
  }
  var composer: some View {
    VStack(alignment: .leading, spacing: 4) {
      if let reply {
        HStack {
          Text(reply.text("content")).lineLimit(1)
          Spacer()
          Button {
            self.reply = nil
          } label: {
            Image(systemName: "xmark.circle.fill")
          }.accessibilityLabel("取消引用")
        }.font(.callout).padding(.horizontal)
      }
      if !uploads.isEmpty {
        ScrollView(.horizontal, showsIndicators: false) {
          HStack {
            ForEach(uploads) { upload in
              Button {
                uploads.removeAll { $0.id == upload.id }
              } label: {
                Label(upload.name, systemImage: "xmark.circle")
              }.buttonStyle(.bordered)
            }
          }
        }
      }
      if draft.hasPrefix("/") {
        ForEach(
          store.state.list("promptTemplates").filter {
            ("/" + $0.text("shortcut")).hasPrefix(draft) || $0.text("shortcut").hasPrefix(draft)
          }.prefix(4)
        ) { p in
          Button(p.name) { draft = p.text("content") }.padding(.horizontal)
        }
      }
      HStack(alignment: .bottom, spacing: 0) {
        more
        if a.group { destination }
        TextField("发消息", text: $draft, axis: .vertical).focused($focused).lineLimit(1...6).padding(
          .vertical, 11)
        Button {
          send()
        } label: {
          Group {
            if sending { ProgressView() } else { Image(systemName: "arrow.up").font(.headline) }
          }.foregroundColor(Color(rgb: 0x06273D)).frame(width: 36, height: 36).background(
            palette.fill, in: Circle()
          ).frame(width: 44, height: 44)
        }.accessibilityLabel("发送").disabled(sending || (draft.clean.isEmpty && uploads.isEmpty))
      }.padding(4).modifier(ControlSurface())
    }.padding(.horizontal, 12).padding(.bottom, 6)
  }
  func send() {
    sending = true
    let submitted = draft
    let batch = uploads
    var args = a.group ? groupArgs : a.args
    args["content"] = draft
    args["attachments"] = uploads.map(\.args)
    if a.group {
      if !targets.isEmpty { args["targetMembers"] = targets.map(\.accountArgs) }
      if !channels.isEmpty { args["autoChannels"] = Array(channels) }
      args["replyToId"] = reply?.id
    }
    follow = true
    Task {
      defer { sending = false }
      if await store.run(a.group ? "send_group_message" : "send_direct_message", args) != nil {
        if draft == submitted {
          draft = ""
          store.drafts[key] = ""
        }
        uploads.removeAll { upload in batch.contains { $0.id == upload.id } }
        reply = nil
      }
    }
  }
}

struct TopicHistory: View {
  @EnvironmentObject var store: EnsembleStore
  @Environment(\.dismiss) var dismiss
  let key: String
  @State var query = ""
  var body: some View {
    NavigationStack {
      let a = store.person(key)
      let topics = store.history(a).list("archivedTopics")
      List {
        if topics.isEmpty { QuietState(title: "暂无历史话题", icon: "clock") }
        ForEach(
          topics.filter {
            query.isEmpty || $0.name.localizedCaseInsensitiveContains(query)
              || $0.messages.contains { $0.text("content").localizedCaseInsensitiveContains(query) }
          }
        ) { topic in
          let args = a.args.plus(["topicId": topic.id])
          DisclosureGroup(topic.name) {
            ForEach(topic.messages) { Text($0.text("content")).textSelection(.enabled) }
            Button("继续对话") {
              store.perform("switch_direct_chat_topic", args)
              dismiss()
            }
            Confirm("删除话题") { store.perform("delete_direct_chat_topic", args) }
          }
        }
      }.navigationTitle("历史话题").searchable(text: $query).toolbar { Button("完成") { dismiss() } }
    }
  }
}
extension EnsembleStore {
  func memberName(_ m: Record) -> String {
    let a = person(m.key)
    if let r = a.list("cueAgents").first(where: { m.id == a.id + "#" + $0.id }) {
      return a.name + " · " + r.name
    }
    return a.name
  }
}
