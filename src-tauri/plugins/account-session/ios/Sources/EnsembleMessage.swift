import QuickLook
import SwiftUI
import UniformTypeIdentifiers

struct MessageRow: View {
  @EnvironmentObject var store: EnsembleStore
  @Environment(\.palette) var palette
  let a: Record
  let msg: Record
  let reply: () -> Void
  let edit: () -> Void
  @State var input = ""
  var own: Bool { msg.text("role") == "user" }
  var text: String { msg.text("content") }
  var args: Fields { (a.group ? ["groupId": a.id] : a.args).plus(["msgId": msg.id]) }
  var status: String { msg.text("status") }
  var body: some View {
    VStack(alignment: own ? .trailing : .leading, spacing: 7) {
      if !own {
        HStack(spacing: 7) {
          Brand(key: a.group ? msg["sender"].key : a.avatarKey, size: 27)
          Text(msg.text("senderName", a.name)).font(.subheadline.weight(.semibold))
          if !msg.text("stageLabel").isEmpty {
            Text(msg.text("stageLabel")).font(.caption).foregroundStyle(.secondary)
          }
        }
      }
      if !msg.text("replyToId").isEmpty,
        let original = a.messages.first(where: { $0.id == msg.text("replyToId") })
      {
        Text(original.text("content")).font(.caption).lineLimit(2).foregroundStyle(.secondary)
      }
      if !text.isEmpty {
        if own {
          Text(text).foregroundColor(Color(rgb: 0x06273D)).padding(.vertical, 11).padding(
            .horizontal, 15
          )
          .background(palette.fill, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
          .padding(.leading, 30)
        } else {
          MarkdownBody(text: text)
        }
      }
      ForEach(Array(msg.list("media").enumerated()), id: \.offset) { item in
        MediaView(media: item.element)
      }
      if ["queued", "sending", "streaming"].contains(status) {
        HStack {
          ProgressView().controlSize(.small)
          if !a.group { Button("停止") { store.perform("cancel_direct_message", args) } }
        }
      }
      if !msg.text("error").isEmpty { Text(msg.text("error")).foregroundColor(.red).font(.callout) }
      if status == "error" || status == "needs_auth" {
        Button("重试") {
          store.perform(a.group ? "retry_group_message" : "retry_direct_message", args)
        }
      }
      if status == "waiting_approval" { approval }
      ForEach(msg.list("noteActions")) { action in noteAction(action) }
      HStack {
        Text(dateText(msg.int("createdAtMs"))).font(.caption2).foregroundStyle(.secondary)
        Menu {
          actions
        } label: {
          Image(systemName: "ellipsis").frame(width: 44, height: 44)
        }.accessibilityLabel("消息操作")
      }
    }.frame(maxWidth: .infinity, alignment: own ? .trailing : .leading).contextMenu { actions }
  }
  @ViewBuilder var actions: some View {
    Button {
      UIPasteboard.general.string = text
    } label: {
      Label("复制", systemImage: "doc.on.doc")
    }
    ShareLink(item: text)
    Button("存入笔记") {
      store.perform(
        "upsert_note",
        [
          "title": String(text.prefix(24)), "content": text, "tags": [String](), "pinned": false,
          "sourceLabel": a.name,
        ], success: "已保存")
    }
    if a.group {
      Button("引用", action: reply)
      Button("加入群聊背景") {
        store.perform("append_group_shared_context", ["groupId": a.id, "snippet": text])
      }
      if !own { Button("同步回复") { store.perform("sync_group_message_reply", args) } }
    }
    if !own {
      Button("重新生成") {
        store.perform(a.group ? "retry_group_message" : "retry_direct_message", args)
      }
    } else if !text.isEmpty {
      Button("编辑后重发", action: edit)
      Button("再次发送") {
        store.perform(
          a.group ? "send_group_message" : "send_direct_message", args.plus(["content": text]))
      }
    }
  }
  @ViewBuilder var approval: some View {
    let ap = msg["pendingApproval"]
    VStack(alignment: .leading, spacing: 12) {
      Text(ap.text("summary", "需要确认")).font(.headline)
      if !ap.text("displayHint").isEmpty { Text(ap.text("displayHint")) }
      if ap.text("inputMode") == "password" {
        SecureField(ap.text("inputPlaceholder", "密码"), text: $input)
      } else if !ap.text("inputMode").isEmpty {
        TextField(ap.text("inputPlaceholder", "请输入"), text: $input)
      }
      ForEach(ap.list("options"), id: \.dataKey) { option in
        Button(role: option.flag("destructive") ? .destructive : nil) {
          let params = args.plus(["decision": option.text("decision"), "inputText": input])
          store.perform(a.group ? "resolve_group_approval" : "resolve_direct_approval", params)
          input = ""
        } label: {
          Text(option.text("label"))
        }.buttonStyle(.bordered)
      }
    }.padding().background(
      Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16))
  }
  @ViewBuilder func noteAction(_ action: Record) -> some View {
    let params: Fields = [
      "scope": a.group ? "group" : "direct", "targetId": a.group ? a.id : a.key, "msgId": msg.id,
      "actionId": action.id,
    ]
    VStack(alignment: .leading) {
      Text(action.text("summary", action.name)).font(.subheadline)
      if action.text("status") == "pending_approval" {
        Text(action.text("content")).lineLimit(6)
        HStack {
          Button("拒绝") { store.perform("resolve_ai_note_action", params.plus(["approve": false])) }
          Button("允许") { store.perform("resolve_ai_note_action", params.plus(["approve": true])) }
        }.buttonStyle(.bordered)
      } else if action.text("status") == "executed" && action.text("kind") != "read" {
        Button("撤销") { store.perform("undo_ai_note_action", params) }
      }
    }
  }
}
extension Record { var dataKey: String { text("decision") } }
struct MarkdownBody: View {
  let text: String
  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      ForEach(Array(text.components(separatedBy: "```").enumerated()), id: \.offset) { idx, part in
        if idx % 2 == 1 {
          ScrollView(.horizontal) {
            Text(part.clean).font(.system(.callout, design: .monospaced)).padding()
          }.background(
            Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
          Button("复制代码") {
            UIPasteboard.general.string = String(part.drop(while: { $0 != "\n" })).clean
          }
        } else {
          let rich = try? AttributedString(
            markdown: part, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))
          Text(rich ?? AttributedString(part)).lineSpacing(4)
        }
      }
    }.textSelection(.enabled)
      .environment(
        \.openURL,
        OpenURLAction { url in
          ["https", "http"].contains(url.scheme?.lowercased() ?? "") ? .systemAction : .discarded
        })
  }
}
struct MediaView: View {
  @EnvironmentObject var store: EnsembleStore
  let media: Record
  @State private var preview: URL?
  @State private var image: UIImage?
  @State private var local: URL?
  var file: String { media.text("localPath") }
  var name: String { media.text("name", "附件") }
  var body: some View {
    VStack(alignment: .leading) {
      if !file.isEmpty {
        if let image {
          Button {
            preview = local
          } label: {
            Image(uiImage: image).resizable().scaledToFit().frame(maxHeight: 280).clipShape(
              RoundedRectangle(cornerRadius: 14))
          }
        }
        HStack {
          ActionButton(LocalizedStringKey(name)) {
            await load()
            preview = local
          }
          Button {
            store.perform(
              "save_cached_media_to_downloads", ["cacheFile": file, "suggestedName": name],
              success: "已存到「文件」")
          } label: {
            Label("下载", systemImage: "arrow.down.circle").labelStyle(.iconOnly).frame(
              width: 44, height: 44)
          }
        }
      } else if let url = URL(string: media.text("url")), url.scheme == "https" {
        Link(name, destination: url)
      }
      if !media.text("textPreview").isEmpty {
        Text(media.text("textPreview")).font(.callout).lineLimit(8)
      }
    }.task(id: file) { if media.text("kind") == "image" && !file.isEmpty { await load() } }
      .quickLookPreview($preview)
      .onDisappear {
        if let local { try? FileManager.default.removeItem(at: local) }
        local = nil
      }
  }
  func load() async {
    guard local == nil, let r = await store.run("load_cached_media", ["cacheFile": file]),
      let data = Data(base64Encoded: r.text("dataBase64"))
    else { return }
    let ext =
      UTType(mimeType: r.text("mimeType"))?.preferredFilenameExtension
      ?? (name as NSString).pathExtension
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
      .appendingPathExtension(ext)
    do {
      try data.write(to: url, options: .completeFileProtection)
      local = url
      if media.text("kind") == "image" { image = UIImage(data: data) }
    } catch { store.toast(error.localizedDescription) }
  }
}
