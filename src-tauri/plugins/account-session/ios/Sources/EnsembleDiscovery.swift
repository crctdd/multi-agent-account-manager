import SwiftUI

struct InboxFilters: Codable {
  var order: [String] = []
  var hidden: Set<String> = []
  func sorted(_ keys: [String]) -> [String] {
    order.filter(keys.contains) + keys.filter { !order.contains($0) }
  }
  var encoded: Data { (try? JSONEncoder().encode(self)) ?? Data() }
  static func decode(_ data: Data) -> Self {
    (try? JSONDecoder().decode(Self.self, from: data)) ?? Self()
  }
}

struct FilterEditor: View {
  @EnvironmentObject var store: EnsembleStore
  @Environment(\.dismiss) private var dismiss
  let keys: [String]
  @State var choices: InboxFilters
  let save: (InboxFilters) -> Void
  var body: some View {
    SheetNavigation {
      List {
        Section {
          ForEach(choices.sorted(keys), id: \.self) { key in
            Toggle(
              store.filterName(key),
              isOn: Binding(
                get: { !choices.hidden.contains(key) },
                set: { if $0 { choices.hidden.remove(key) } else { choices.hidden.insert(key) } }))
          }.onMove { offsets, dest in
            var order = choices.sorted(keys)
            order.move(fromOffsets: offsets, toOffset: dest)
            choices.order = order
          }
        }
        Button("恢复默认") { choices = InboxFilters() }
      }
      .environment(\.editMode, .constant(.active))
      .navigationTitle("管理筛选项").navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) {
          Button("完成") {
            save(choices)
            dismiss()
          }
        }
      }
    }
  }
}

struct MessageHit: Identifiable {
  let session: Record
  let topic: Record?
  let message: Record
  let snippet: String
  var id: String { session.routeKey + "/" + (topic?.id ?? "") + "/" + message.id }
}

extension EnsembleStore {
  func filterName(_ key: String) -> String {
    key == "group" ? localized("群聊") : provider(key)
  }

  func matches(in rows: [Record], query: String) -> [MessageHit] {
    guard !query.isEmpty else { return [] }
    var found = [MessageHit]()
    for row in rows {
      let chat = history(row)
      func scan(_ record: Record, topic: Record?) {
        for message in record.messages {
          let text = message.text("content")
          guard
            let range = text.range(of: query, options: [.caseInsensitive, .diacriticInsensitive])
          else { continue }
          let start =
            text.index(range.lowerBound, offsetBy: -18, limitedBy: text.startIndex)
            ?? text.startIndex
          let snippet = (start == text.startIndex ? "" : "…") + String(text[start...].prefix(120))
          found.append(MessageHit(session: row, topic: topic, message: message, snippet: snippet))
        }
      }
      scan(chat, topic: nil)
      for topic in chat.list("archivedTopics") { scan(topic, topic: topic) }
    }
    return found.sorted { $0.message.int("createdAtMs") > $1.message.int("createdAtMs") }
  }

  func jump(to hit: MessageHit) async {
    let row = hit.session
    let chat = history(row)
    if !chat.messages.contains(where: { $0.id == hit.message.id }) {
      guard let topic = hit.topic else {
        toast("找不到这条消息")
        return
      }
      if chat.messages.contains(where: { $0.inProgress }) {
        toast("请等待回复完成后再切换话题")
        return
      }
      guard await run("switch_direct_chat_topic", row.args.plus(["topicId": topic.id])) != nil
      else { return }
    }
    if row.group {
      perform("select_group_chat", ["groupId": row.id])
    } else if row.direct {
      perform("switch_account", row.args)
    }
    tab = 0
    chats = [.located(row.routeKey, hit.message.id)]
  }
}

struct SearchHits: View {
  @EnvironmentObject var store: EnsembleStore
  let hits: [MessageHit]
  @State private var navigating = false
  var body: some View {
    Section("聊天记录") {
      ForEach(hits) { hit in
        Button {
          navigating = true
          Task {
            await store.jump(to: hit)
            navigating = false
          }
        } label: {
          HStack(spacing: 12) {
            Brand(key: hit.session.routeKey, size: 36)
            VStack(alignment: .leading, spacing: 4) {
              Text([hit.session.name, hit.topic?.name].compactMap { $0 }.joined(separator: " · "))
                .font(.headline).foregroundStyle(.primary).lineLimit(2)
              Text(hit.snippet).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
              Text(dateText(hit.message.int("createdAtMs"))).font(.caption).foregroundStyle(
                .secondary)
            }
          }.padding(.vertical, 4)
        }.buttonStyle(.plain).disabled(navigating)
      }
    }
  }
}
