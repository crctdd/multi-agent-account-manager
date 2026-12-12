import SwiftUI

struct NetworkPanel: View {
  @EnvironmentObject var store: EnsembleStore
  @State var pid = "muse"
  @State var checks = [Record]()
  var body: some View {
    List {
      Section {
        Go("前置代理", "arrow.triangle.branch", .relay)
        Go("新建代理池", "plus", .pool(""))
        ForEach(store.pools) { pool in Go(LocalizedStringKey(pool.name), "network", .pool(pool.id))
        }
      }
      Section("账号连接") {
        Picker("平台", selection: $pid) { ForEach(store.providers) { Text($0.name).tag($0.id) } }
        ActionButton("检查连接") {
          checks =
            await store.run("check_accounts_proxy_health", ["providerId": pid])?.list("result")
            ?? []
        }
        ForEach(checks) { r in
          NavigationLink(value: Page.edit(r.key)) {
            VStack(alignment: .leading) {
              Text(store.person(r.key).name)
              Text(r.text("message")).font(.caption).foregroundStyle(.secondary)
            }
          }
        }
      }
    }.navigationTitle("代理")
  }
}
struct PoolEditor: View {
  @EnvironmentObject var store: EnsembleStore
  @Environment(\.dismiss) var dismiss
  let id: String
  @State var form = Fields()
  @State var selected = Set<String>()
  @State var nodes = [Record]()
  @State var tests = [Record]()
  @State var pid = "muse"
  @State var loaded = false
  var visibleNodes: [Int] {
    let filter = Record(form).text("nodeFilter").clean
    return nodes.indices.filter {
      filter.isEmpty || nodes[$0].name.localizedCaseInsensitiveContains(filter)
    }
  }
  var config: Fields {
    var data = form
    data["providerId"] = pid
    data["accountKeys"] = selected.map(\.accountArgs)
    data["rawProxies"] = Record(form).text("manual").lines
    data["subscriptionNodes"] = nodes.map(\.data)
    return data
  }
  var body: some View {
    Form {
      Section {
        TextField("名称", text: $form.field("name"))
        TextField("时区", text: $form.field("timezone")).urlInput()
        TextField("代理地址，每行一个", text: $form.field("manual"), axis: .vertical).lineLimit(2...8)
          .autocorrectionDisabled().textInputAutocapitalization(.never)
        Toggle("动态代理", isOn: $form.field("dynamicRotating", false))
        Toggle("绕过 TUN", isOn: $form.field("bypassTun", true))
        Toggle("IPv6", isOn: $form.field("enableIpv6", false))
      }
      Section("订阅") {
        TextField("订阅地址或配置", text: $form.field("subscriptionUrl"), axis: .vertical).urlInput()
        ActionButton("更新节点") {
          guard
            let result = await store.run(
              "fetch_subscription_nodes", ["source": Record(form).text("subscriptionUrl")])
          else { return }
          let off = Set(nodes.filter { !$0.flag("enabled") }.map(\.id))
          nodes = result.list("result").map {
            Record($0.data.plus(["enabled": !off.contains($0.id)]))
          }
        }
        TextField("筛选节点", text: $form.field("nodeFilter"))
        DisclosureGroup("节点（\(nodes.count)）") {
          BatchSelection { enabled in
            var updated = nodes
            for index in visibleNodes {
              updated[index] = Record(nodes[index].data.plus(["enabled": enabled]))
            }
            nodes = updated
          }.disabled(visibleNodes.isEmpty)
          ForEach(visibleNodes, id: \.self) { i in
            Toggle(
              nodes[i].name,
              isOn: Binding(
                get: { nodes.indices.contains(i) && nodes[i].flag("enabled", true) },
                set: {
                  if nodes.indices.contains(i) {
                    nodes[i] = Record(nodes[i].data.plus(["enabled": $0]))
                  }
                }))
          }
        }
      }
      Section {
        Picker("测速平台", selection: $pid) { ForEach(store.providers) { Text($0.name).tag($0.id) } }
        ActionButton("测速") {
          tests = await store.run("test_proxy_pool", config)?.list("result") ?? []
        }
        ForEach(Array(tests.enumerated()), id: \.offset) { i, result in
          LabeledContent(
            result.text("proxy", "节点 \(i+1)"),
            value: result.flag("ok") ? "\(result.int("latencyMs")) ms" : result.text("message"))
        }
      }
      Section("绑定账号") {
        BatchSelection { all in selected = all ? Set(store.accounts.map(\.key)) : [] }.disabled(
          store.accounts.isEmpty)
        ForEach(store.accounts, id: \.key) { a in
          Toggle(
            a.name,
            isOn: Binding(
              get: { selected.contains(a.key) },
              set: { if $0 { selected.insert(a.key) } else { selected.remove(a.key) } }))
        }
      }
      if !id.isEmpty {
        Confirm("删除代理池") {
          Task { if await store.run("delete_proxy_pool", ["poolId": id]) != nil { dismiss() } }
        }
      }
    }.navigationTitle(id.isEmpty ? "新建代理池" : "编辑代理池")
      .onAppear {
        guard !loaded else { return }
        loaded = true
        if let p = store.pools.first(where: { $0.id == id }) {
          form = p.data
          form["manual"] = p.strings("proxies").joined(separator: "\n")
          nodes = p.list("subscriptionNodes")
          selected = Set(store.accounts.filter { $0.text("proxyPoolId") == id }.map(\.key))
        }
        form["enableIpv6"] = store.settings["relayProxy"].flag("enableIpv6")
      }
      .toolbar {
        ActionButton("保存") { if await store.run("save_proxy_pool", config) != nil { dismiss() } }
      }
  }
}
struct BatchSelection: View {
  let set: (Bool) -> Void
  var body: some View {
    HStack {
      Button("全选") { set(true) }.frame(minHeight: 44)
      Spacer()
      Button("取消全选") { set(false) }.frame(minHeight: 44)
    }.buttonStyle(.borderless)
  }
}

struct RelayEditor: View {
  @EnvironmentObject var store: EnsembleStore
  @Environment(\.dismiss) var dismiss
  @State var form = Fields()
  var body: some View {
    Form {
      Toggle("启用", isOn: $form.field("enabled", false))
      Picker(
        "代理池",
        selection: Binding(
          get: { Record(form).text("poolId") },
          set: {
            form["poolId"] = $0
            form["nodeId"] = ""
          })
      ) {
        Text("手动填写").tag("")
        ForEach(store.pools) { Text($0.name).tag($0.id) }
      }
      if Record(form).text("poolId").isEmpty {
        TextField("代理地址", text: $form.field("manualUrl")).urlInput()
      } else {
        NodePicker(pool: Record(form).text("poolId"), node: $form.field("nodeId"))
      }
      Toggle("绕过 TUN", isOn: $form.field("bypassTun", true))
      Toggle("IPv6", isOn: $form.field("enableIpv6", false))
    }.navigationTitle("前置代理").onAppear { form = store.settings["relayProxy"].data }
      .toolbar {
        ActionButton("保存") {
          if await store.run("update_relay_proxy_settings", form) != nil { dismiss() }
        }
      }
  }
}
