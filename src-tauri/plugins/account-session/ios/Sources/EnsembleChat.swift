import PhotosUI
import QuickLook
import SwiftUI
import UniformTypeIdentifiers

struct Upload: Identifiable {
  let id = UUID()
  let name: String
  let bytes: Data
  var mimeType: String? = nil
  var args: Fields {
    let mime =
      UTType(filenameExtension: (name as NSString).pathExtension)?.preferredMIMEType
      ?? "application/octet-stream"
    return [
      "name": name, "mimeType": mimeType ?? mime, "size": bytes.count,
      "dataBase64": bytes.base64EncodedString(),
    ]
  }
}
struct Chat: View {
  @EnvironmentObject var store: EnsembleStore
  @Environment(\.palette) var palette
  let key: String
  var initialMessage: String? = nil
  @State private var highlighted: String?
  @State private var notePicker = false
  @State private var appeared = false
  @State private var draft = ""
  @Environment(\.scenePhase) private var phase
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
        || $0.text("senderName").localizedCaseInsensitiveContains(query)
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
      appeared = true
      if let saved = store.drafts[key] { apply(saved) }
      updateVisibility()
    }
    .onDisappear {
      appeared = false
      store.leaveChat(key)
      if !draft.isEmpty || !uploads.isEmpty || reply != nil || !targets.isEmpty || !channels.isEmpty
      {
        store.drafts[key] = composition
      } else {
        store.drafts[key] = nil
      }
    }
    .onChange(of: phase) { _ in updateVisibility() }
    .onChange(of: store.tab) { _ in updateVisibility() }
    .onChange(of: historyOpen) { _ in updateVisibility() }
    .onChange(of: notePicker) { _ in updateVisibility() }
    .sheet(isPresented: $notePicker) { NotePicker { draft += $0 } }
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
  var composition: ConversationDraft {
    ConversationDraft(
      text: draft, uploads: uploads, targets: targets, channels: channels, reply: reply)
  }
  func updateVisibility() {
    if appeared && phase == .active && store.tab == 0 && !historyOpen && !notePicker {
      store.enterChat(a)
    } else {
      store.leaveChat(key)
    }
  }
  func apply(_ value: ConversationDraft) {
    draft = value.text
    uploads = value.uploads
    reply = value.reply
    targets = value.targets
    channels = value.channels
  }
  var mentionQuery: String? {
    guard a.group, focused, let at = draft.lastIndex(of: "@") else { return nil }
    if at != draft.startIndex {
      let before = draft[draft.index(before: at)]
      if before.isASCII && (before.isNumber || before.isLetter) { return nil }
    }
    let suffix = draft[at...]
    guard suffix.count <= 64 && !suffix.contains(where: \.isWhitespace) else { return nil }
    return String(suffix)
  }
  func append(_ name: String, _ bytes: Data, mimeType: String? = nil) {
    guard uploads.count < 6 && bytes.count <= 50 * 1024 * 1024 else {
      store.toast("最多 6 个附件，每个不超过 50 MB")
      return
    }
    uploads.append(Upload(name: name, bytes: bytes, mimeType: mimeType))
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
                Task {
                  if let restored = await store.reconstruct(msg, in: a) {
                    apply(restored)
                    focused = true
                  }
                }
              }
            ).padding(.vertical, 2).background {
              if highlighted == msg.id {
                RoundedRectangle(cornerRadius: 16).fill(palette.ink.opacity(0.12))
              }
            }.id(msg.id)
          }
          Color.clear.frame(height: 2).id("tail").onAppear {
            if highlighted == nil { follow = true }
          }
        }.padding()
      }.scrollDismissesKeyboard(.interactively)
        .simultaneousGesture(
          DragGesture().onChanged { if $0.translation.height > 12 { follow = false } }
        )
        .task {
          await Task.yield()
          if let id = initialMessage, messages.contains(where: { $0.id == id }) {
            follow = false
            highlighted = id
            proxy.scrollTo(id, anchor: .center)
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            highlighted = nil
          } else {
            proxy.scrollTo("tail", anchor: .bottom)
          }
        }
        .onChange(of: conversation.messages.last?.text("content")) { _ in
          if follow && query.isEmpty { proxy.scrollTo("tail", anchor: .bottom) }
        }
        .onChange(of: conversation.messages.last?.id) { _ in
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
        let body = Transcript.markdown(title: a.name, messages: conversation.messages)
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
      Button {
        notePicker = true
      } label: {
        Label("插入笔记", systemImage: "note.text")
      }
      Button {
        let items = UIPasteboard.general.itemProviders
        Task {
          var added = false
          for provider in items.prefix(6) {
            guard uploads.count < 6 else { break }
            if let file = await Upload.paste(provider) {
              append(file.name, file.bytes, mimeType: file.mimeType)
              added = true
            }
          }
          if !added { store.toast("没有可粘贴的附件") }
        }
      } label: {
        Label("粘贴附件", systemImage: "doc.on.clipboard")
      }.disabled(uploads.count >= 6)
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
      if let mentionQuery {
        MentionList(members: a.list("members"), query: mentionQuery) { label in
          draft = String(draft.dropLast(mentionQuery.count)) + "@" + label + " "
          targets = []
          focused = true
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
    let submitted = composition
    follow = true
    Task {
      defer { sending = false }
      if await store.sendDraft(submitted, to: a) {
        if draft == submitted.text { draft = "" }
        uploads.removeAll { file in submitted.uploads.contains { $0.id == file.id } }
        if reply?.id == submitted.reply?.id { reply = nil }
        if appeared {
          store.drafts[key] = nil
        } else if var saved = store.drafts[key] {
          if saved.text == submitted.text { saved.text = "" }
          saved.uploads.removeAll { file in submitted.uploads.contains { $0.id == file.id } }
          if saved.reply?.id == submitted.reply?.id { saved.reply = nil }
          store.drafts[key] = saved
        }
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
