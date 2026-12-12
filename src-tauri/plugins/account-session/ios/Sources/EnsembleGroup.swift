import SwiftUI

struct SkillDraft: Identifiable {
  let id: String
  var name: String
  var description: String
  var content: String
  var enabled: Bool
  init(_ r: Record = Record()) {
    id = r.text("id", UUID().uuidString)
    name = r.text("name")
    description = r.text("description")
    content = r.text("content")
    enabled = r.flag("enabled", true)
  }
  static let presets = [
    ("极致简洁中文", "直接给出结论和依据", "统一使用简体中文回复，直接给结论、关键依据和可执行方案，省去寒暄和铺垫。"),
    ("架构与风险评审", "检查稳定性、安全性和性能", "分析技术方案时优先检查边界情况、并发竞争、权限安全与资源占用，明确指出取舍与潜在风险。"),
    ("交叉事实核查", "核对前提和其他成员的结论", "若共享上下文或前序成员发言存在矛盾、假设漏洞或遗漏，请先指出并修正，再给出补充判断。"),
  ]
  var fields: Fields {
    ["id": id, "name": name, "description": description, "content": content, "enabled": enabled]
  }
}
struct GroupEditor: View {
  @EnvironmentObject var store: EnsembleStore
  @Environment(\.dismiss) var dismiss
  let id: String
  @State private var savedID = ""
  @State private var name = ""
  @State private var members: [String] = []
  @State private var mode = "parallel"
  @State private var commander = ""
  @State private var hops = 2
  @State private var cross = true
  @State private var context = ""
  @State private var roles = [String: String]()
  @State private var bindings = [String: String]()
  @State private var skills = [SkillDraft]()
  @State private var loaded = false
  var group: Record { store.groups.first { $0.id == savedID } ?? Record() }
  var candidates: [Record] {
    store.people.flatMap { a -> [Record] in
      guard ["cue", "dot", "xiaodou", "muse", "hark", "cli", "api"].contains(a.pid) else {
        return []
      }
      return [a]
        + a.list("cueAgents").map { Record(["providerId": a.pid, "uuid": a.id + "#" + $0.id]) }
    }
  }
  var body: some View {
    Form {
      Section {
        TextField("群聊名称", text: $name)
        if !savedID.isEmpty { Button("进入群聊") { store.open(group) } }
      }
      Section("成员") {
        ForEach(candidates, id: \.key) { a in
          Button {
            if members.contains(a.key) {
              members.removeAll { $0 == a.key }
            } else {
              members.append(a.key)
            }
            if !members.contains(commander) { commander = members.first ?? "" }
          } label: {
            HStack {
              Brand(key: a.key, size: 34)
              Text(store.memberName(a)).foregroundStyle(.primary)
              Spacer()
              Image(systemName: members.contains(a.key) ? "checkmark.circle.fill" : "circle")
            }
          }.accessibilityValue(members.contains(a.key) ? "已选择" : "未选择")
        }
        if candidates.isEmpty { Go("添加账号", "plus", .add("")) }
      }
      Section("协作方式") {
        Picker("模式", selection: $mode) {
          Text("并行").tag("parallel")
          Text("评审").tag("review")
          Text("接力").tag("a2a_relay")
          Text("指挥").tag("commander")
        }
        if mode == "commander" {
          Picker("指挥", selection: $commander) {
            ForEach(members, id: \.self) { k in Text(store.memberName(Record(k.accountArgs))).tag(k)
            }
          }
        }
        if ["commander", "a2a_relay"].contains(mode) {
          Stepper("最多 \(hops) 轮", value: $hops, in: 1...3)
        }
        Toggle("共享对话上下文", isOn: $cross)
      }
      Section("分工") {
        ForEach(members, id: \.self) { k in role(k) }
      }
      Section("群聊背景") { TextEditor(text: $context).frame(minHeight: 108) }
      Section("共享技能") {
        ForEach($skills) { $skill in
          DisclosureGroup(skill.name.isEmpty ? "新技能" : skill.name) {
            Toggle("启用", isOn: $skill.enabled)
            TextField("名称", text: $skill.name)
            TextField("简介", text: $skill.description)
            TextField("内容", text: $skill.content, axis: .vertical).lineLimit(3...12)
          }
        }.onDelete { skills.remove(atOffsets: $0) }
        Menu("添加技能") {
          Button("自定义技能") { skills.append(SkillDraft()) }
          Section("预设") {
            ForEach(SkillDraft.presets, id: \.0) { preset in
              Button(localized(preset.0)) {
                skills.append(
                  SkillDraft(
                    Record([
                      "name": localized(preset.0), "description": localized(preset.1),
                      "content": preset.2,
                    ])))
              }.disabled(
                skills.contains { $0.name == localized(preset.0) || $0.content == preset.2 })
            }
          }
        }
      }
      if !savedID.isEmpty {
        Section {
          Confirm("清空消息") { store.perform("clear_group_messages", ["groupId": savedID]) }
          Confirm("删除群聊") {
            Task {
              if await store.run("delete_group_chat", ["groupId": savedID]) != nil {
                if store.tab == 0 { store.chats = [] } else { dismiss() }
              }
            }
          }
        }
      }
    }.navigationTitle(id.isEmpty ? "新建群聊" : "群聊设置")
      .toolbar {
        ActionButton("保存") { await save() }.disabled(name.clean.isEmpty || members.isEmpty)
      }
      .onAppear {
        guard !loaded else { return }
        loaded = true
        savedID = id
        guard !id.isEmpty else { return }
        name = group.name
        members = group.list("members").map(\.key)
        mode = group.text("workflowMode", "parallel")
        hops = group.int("maxRelayHops", 2)
        commander = group["commander"].id.isEmpty ? (members.first ?? "") : group["commander"].key
        cross = group.flag("crossMemberContext", true)
        context = group.text("sharedContext")
        for role in group.list("memberRoles") {
          roles[role["member"].key] = role.text("role")
          bindings[role["member"].key] = role.text("cueAgentUid")
        }
        skills = group.list("sharedSkills").map(SkillDraft.init)
      }
  }
  @ViewBuilder func role(_ key: String) -> some View {
    let a = store.person(key)
    DisclosureGroup(store.memberName(Record(key.accountArgs))) {
      TextField(
        "职责", text: Binding(get: { roles[key] ?? "" }, set: { roles[key] = $0 }), axis: .vertical)
      if a.pid == "cue" && !key.contains("#") {
        Picker("角色", selection: Binding(get: { bindings[key] ?? "" }, set: { bindings[key] = $0 }))
        {
          Text("默认").tag("")
          ForEach(a.list("cueAgents")) { Text($0.name).tag($0.id) }
        }
      }
      if !savedID.isEmpty {
        Confirm("重置会话绑定", "arrow.counterclockwise") {
          store.perform(
            "reset_group_thread_binding", ["groupId": savedID, "member": key.accountArgs])
        }
      }
    }
  }
  func save() async {
    if skills.contains(where: { $0.name.clean.isEmpty || $0.content.clean.isEmpty }) {
      store.toast("请填写技能名称和内容")
      return
    }
    let creating = savedID.isEmpty
    let args: Fields = ["groupId": savedID, "name": name, "members": members.map(\.accountArgs)]
    guard let r = await store.run(creating ? "create_group_chat" : "update_group_chat", args) else {
      return
    }
    if creating { savedID = r.text("activeGroupId") }
    var workflow: Fields = [
      "groupId": savedID, "workflowMode": mode, "maxRelayHops": hops, "crossMemberContext": cross,
    ]
    if !commander.isEmpty { workflow["commander"] = commander.accountArgs }
    guard await store.run("update_group_workflow", workflow) != nil else { return }
    let roleList: [Fields] = members.map { k in
      var obj: Fields = ["member": k.accountArgs, "role": roles[k] ?? ""]
      if let uid = bindings[k], !uid.isEmpty { obj["cueAgentUid"] = uid }
      return obj
    }
    let knowledge: Fields = [
      "groupId": savedID, "memberRoles": roleList, "sharedContext": context,
      "sharedSkills": skills.map(\.fields),
    ]
    if await store.run("update_group_knowledge", knowledge) != nil {
      dismiss()
      if id.isEmpty { store.open(group) }
    }
  }
}
