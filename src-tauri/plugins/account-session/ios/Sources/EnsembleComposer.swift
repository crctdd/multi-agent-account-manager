import SwiftUI
import UniformTypeIdentifiers

extension Record {
  var inProgress: Bool { ["queued", "sending", "streaming"].contains(text("status")) }
  var mentionTag: String {
    ["cue": "Cue", "muse": "Muse", "dot": "Dot", "hark": "Hark", "xiaodou": "小豆"][pid]
      ?? pid.uppercased()
  }
}

struct ConversationDraft {
  var text = ""
  var uploads: [Upload] = []
  var targets = Set<String>()
  var channels = Set<String>()
  var reply: Record?
}

extension Upload {
  static func paste(_ provider: NSItemProvider) async -> Upload? {
    let candidates = provider.registeredTypeIdentifiers.compactMap { UTType($0) }
    if candidates.contains(.fileURL) {
      return await withCheckedContinuation { continuation in
        provider.loadDataRepresentation(forTypeIdentifier: UTType.fileURL.identifier) { data, _ in
          guard let data, let url = URL(dataRepresentation: data, relativeTo: nil), url.isFileURL,
            let bytes = try? readFile(url, limit: 50 * 1024 * 1024)
          else {
            continuation.resume(returning: nil)
            return
          }
          continuation.resume(returning: Upload(name: url.lastPathComponent, bytes: bytes))
        }
      }
    }
    guard
      let type = candidates.first(where: {
        $0.conforms(to: .data) && !$0.conforms(to: .text) && !$0.conforms(to: .url)
      })
    else { return nil }
    let name = provider.suggestedName ?? localized("附件")
    return await withCheckedContinuation { continuation in
      provider.loadFileRepresentation(forTypeIdentifier: type.identifier) { url, _ in
        guard let url, let data = try? readFile(url, limit: 50 * 1024 * 1024) else {
          continuation.resume(returning: nil)
          return
        }
        let ext = type.preferredFilenameExtension ?? url.pathExtension
        let filename =
          (name as NSString).pathExtension.isEmpty && !ext.isEmpty ? name + "." + ext : name
        continuation.resume(
          returning: Upload(name: filename, bytes: data, mimeType: type.preferredMIMEType))
      }
    }
  }
}

extension EnsembleStore {
  func reconstruct(_ message: Record, in row: Record) async -> ConversationDraft? {
    var result = ConversationDraft(text: message.text("content"))
    if row.group {
      let members = Set(row.list("members").map(\.key))
      let original = Set(message.list("targets").map(\.key))
      guard original.isSubset(of: members) else {
        toast("群成员已变更，请重新选择接收人")
        return nil
      }
      result.targets = original
      let replyID = message.text("replyToId")
      if !replyID.isEmpty {
        result.reply = row.messages.first { $0.id == replyID }
        guard result.reply != nil else {
          toast("找不到引用的消息")
          return nil
        }
      }
    }
    for media in message.list("media") {
      let path = media.text("localPath")
      var name = media.text("name", localized("附件"))
      var mime = media.text("mimeType")
      var bytes: Data?
      if !path.isEmpty, let item = await run("load_cached_media", ["cacheFile": path]) {
        bytes = Data(base64Encoded: item.text("dataBase64"))
        name = media.text("name", item.text("filename", name))
        mime = item.text("mimeType", mime)
      }
      let url = media.text("url")
      if bytes == nil && url.hasPrefix("data:"), let comma = url.firstIndex(of: ",") {
        let header = String(url[..<comma]).dropFirst(5)
        if header.hasSuffix(";base64") {
          mime = header.split(separator: ";").first.map(String.init) ?? mime
          bytes = Data(base64Encoded: String(url[url.index(after: comma)...]))
        }
      }
      guard let bytes, !bytes.isEmpty, bytes.count <= 50 * 1024 * 1024, result.uploads.count < 6
      else {
        toast("无法读取原附件，请重新添加")
        return nil
      }
      result.uploads.append(Upload(name: name, bytes: bytes, mimeType: mime.isEmpty ? nil : mime))
    }
    return result
  }

  func sendDraft(_ draft: ConversationDraft, to row: Record, resendID: String? = nil) async -> Bool {
    var args: Fields = row.group ? ["groupId": row.id] : row.args
    args["content"] = draft.text
    args["attachments"] = draft.uploads.map(\.args)
    if row.group {
      let group = session(row.routeKey)
      let members = group.list("members")
      guard group.group, draft.targets.isSubset(of: Set(members.map(\.key))),
        draft.channels.isSubset(of: Set(members.map(\.pid)))
      else {
        toast("群成员已变更，请重新选择接收人")
        return false
      }
      if !draft.targets.isEmpty { args["targetMembers"] = draft.targets.map(\.accountArgs) }
      if !draft.channels.isEmpty { args["autoChannels"] = Array(draft.channels) }
      args["replyToId"] = draft.reply?.id
      args["resendId"] = resendID
    }
    return await run(row.group ? "send_group_message" : "send_direct_message", args) != nil
  }

  func mention(_ member: Record, among members: [Record]) -> String {
    func alias(_ item: Record) -> String {
      let account = person(item.key)
      if let role = account.list("cueAgents").first(where: { item.id == account.id + "#" + $0.id })
      {
        return role.name.clean + "·" + account.name.clean
      }
      return account.name.clean
    }
    let name = alias(member)
    let duplicates = members.filter { alias($0).caseInsensitiveCompare(name) == .orderedSame }
    if duplicates.count <= 1 { return name }
    let suffix =
      duplicates.filter { $0.pid == member.pid }.count > 1 ? "#" + String(member.id.prefix(6)) : ""
    return name + "(" + member.mentionTag + suffix + ")"
  }
}

struct MentionList: View {
  @EnvironmentObject var store: EnsembleStore
  let members: [Record]
  let query: String
  let select: (String) -> Void
  var body: some View {
    let search = String(query.dropFirst())
    let all = localized("全体成员")
    let matches = members.filter { m in
      search.isEmpty || store.memberName(m).localizedCaseInsensitiveContains(search)
        || m.mentionTag.localizedCaseInsensitiveContains(search)
    }
    VStack(alignment: .leading, spacing: 0) {
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 0) {
          if search.isEmpty || all.contains(search) || "all".hasPrefix(search.lowercased()) {
            Button {
              select(all == "全体成员" ? all : "all")
            } label: {
              Label(all, systemImage: "person.3").frame(maxWidth: .infinity, alignment: .leading)
                .frame(minHeight: 44)
            }
          }
          ForEach(matches, id: \.key) { member in
            let label = store.mention(member, among: members)
            Button {
              select(label)
            } label: {
              HStack {
                Brand(key: member.key, size: 28)
                Text(label).foregroundStyle(.primary)
                Spacer()
                Text(store.provider(member.pid)).foregroundStyle(.secondary).font(.caption)
              }.frame(minHeight: 44).contentShape(Rectangle())
            }.buttonStyle(.plain)
          }
        }
      }.frame(maxHeight: CGFloat(min(matches.count + 1, 4)) * 46)
    }.padding(.horizontal)
  }
}

struct NotePicker: View {
  @EnvironmentObject var store: EnsembleStore
  @Environment(\.dismiss) var dismiss
  @State var query = ""
  let choose: (String) -> Void
  var body: some View {
    SheetNavigation {
      List {
        ForEach(
          store.state.list("notes").filter {
            query.clean.isEmpty
              || [$0.name, $0.text("content"), $0.strings("tags").joined(separator: " ")].joined(
                separator: " "
              ).localizedCaseInsensitiveContains(query.clean)
          }
        ) { note in
          Button {
            choose(note.text("content"))
            dismiss()
          } label: {
            VStack(alignment: .leading, spacing: 4) {
              Text(note.name).font(.headline)
              Text(note.text("content")).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
            }
          }.buttonStyle(.plain)
        }
      }.searchable(text: $query, prompt: "搜索笔记和标签").navigationTitle("插入笔记")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } } }
    }
  }
}
