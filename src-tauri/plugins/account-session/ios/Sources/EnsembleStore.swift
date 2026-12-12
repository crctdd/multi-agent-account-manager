import AVFoundation
import SwiftUI

func localized(_ key: String) -> String {
  let lang = UserDefaults.standard.string(forKey: "language") == "en" ? "en" : "zh-Hans"
  guard let url = Bundle.main.url(forResource: lang, withExtension: "lproj"),
    let bundle = Bundle(url: url)
  else { return key }
  return bundle.localizedString(forKey: key, value: nil, table: nil)
}

typealias Fields = [String: Any]
struct Record: Identifiable {
  let data: Fields
  init(_ data: Fields = [:]) { self.data = data }
  func text(_ key: String, _ fallback: String = "") -> String {
    guard let value = data[key] as? String, !value.isEmpty else { return fallback }
    return value
  }
  func flag(_ key: String, _ fallback: Bool = false) -> Bool { data[key] as? Bool ?? fallback }
  func int(_ key: String, _ fallback: Int = 0) -> Int { data[key] as? Int ?? fallback }
  func strings(_ key: String) -> [String] { data[key] as? [String] ?? [] }
  func list(_ key: String) -> [Record] { (data[key] as? [Fields] ?? []).map(Record.init) }
  subscript(key: String) -> Record { Record(data[key] as? Fields ?? [:]) }
  var id: String { text("id", text("uuid", text("agentUid", text("deviceId")))) }
  var pid: String { text("providerId", text("kind") == "local_cli" ? "cli" : "api") }
  var key: String { pid + ":" + id }
  var args: Fields { ["providerId": pid, "uuid": id] }
  var name: String { text("alias", text("name", text("title", id))) }
  var isExternal: Bool { ["api", "cli"].contains(pid) }
  var direct: Bool {
    isExternal || ["dot", "cue", "xiaodou"].contains(pid)
      || (["muse", "hark"].contains(pid) && flag("lightweightChat")
        && text("authState") == "authenticated")
  }
  var group: Bool { data["members"] != nil }
  var routeKey: String { group ? "group:" + id : key }
  var avatarKey: String {
    let role = text("activeCueAgentUid")
    return pid == "cue" && !role.isEmpty && !id.contains("#") ? key + "#" + role : key
  }
  var messages: [Record] { list("messages") }
  var lastMessage: Record? {
    (data["messages"] as? [Fields])?.last.map(Record.init)
  }
}
extension Dictionary where Key == String, Value == Any {
  func plus(_ other: Fields) -> Fields { merging(other) { _, new in new } }
}
extension String {
  var clean: String { trimmingCharacters(in: .whitespacesAndNewlines) }
  var lines: [String] { components(separatedBy: .newlines).map(\.clean).filter { !$0.isEmpty } }
  var baseKey: String { String(prefix { $0 != "#" }) }
  var accountArgs: Fields {
    let parts = split(separator: ":", maxSplits: 1)
    return ["providerId": String(parts.first ?? ""), "uuid": String(parts.last ?? "")]
  }
}
func dateText(_ ms: Int) -> String {
  guard ms > 0 else { return "" }
  let date = Date(timeIntervalSince1970: Double(ms) / 1000)
  return date.formatted(
    date: Calendar.current.isDateInToday(date) ? .omitted : .abbreviated, time: .shortened)
}

// Notification callbacks run on the Rust runtime, off the main actor.
final class VisibleConversation: @unchecked Sendable {
  static let shared = VisibleConversation()
  private let lock = NSLock()
  private var key: String?
  func set(_ value: String) {
    lock.lock()
    defer { lock.unlock() }
    key = value
  }
  func clear(_ value: String) {
    lock.lock()
    defer { lock.unlock() }
    if key == value { key = nil }
  }
  func isVisible(_ value: String) -> Bool {
    lock.lock()
    defer { lock.unlock() }
    return key == value
  }
}

@_cdecl("ensemble_is_viewing")
func ensembleIsViewing(_ path: UnsafePointer<CChar>) -> Bool {
  VisibleConversation.shared.isVisible(String(cString: path))
}

typealias SendCommand = @convention(c) (Int64, UnsafePointer<CChar>) -> Void
@_cdecl("ensemble_connect")
func ensembleConnect(_ send: @escaping SendCommand) {
  DispatchQueue.main.async { EnsembleStore.shared.start(send) }
}
private let decoding = DispatchQueue(label: "com.crctdd.ensemble.events", qos: .userInitiated)
@_cdecl("ensemble_receive")
func ensembleReceive(_ id: Int64, _ pointer: UnsafePointer<CChar>) {
  let data = Data(bytes: pointer, count: strlen(pointer))
  decoding.async {
    let json = try? JSONSerialization.jsonObject(with: data) as? Fields
    DispatchQueue.main.async {
      EnsembleStore.shared.receive(id, Record(json ?? ["error": "数据格式有误"]))
    }
  }
}

enum Page: Hashable {
  case chat(String)
  case located(String, String)
  case account(String)
  case login(String)
  case edit(String)
  case add(String)
  case roles(String)
  case group(String)
  case external(String)
  case dashboard, notes
  case note(String)
  case prompts, sites, adapters
  case pools
  case pool(String)
  case relay, sync, devices, preferences, sound, brain, proxyHealth, ordering
}

@MainActor final class EnsembleStore: ObservableObject {
  static let shared = EnsembleStore()
  @Published var state = Record()
  @Published var tab = 0
  @Published var chats: [Page] = []
  @Published var notice = ""
  @Published var loadFailed = false
  @Published var desktop = Record()
  @Published var read: [String: Int] =
    UserDefaults.standard.dictionary(forKey: "read") as? [String: Int] ?? [:]
  var drafts = [String: ConversationDraft]()
  private var directHistories = [String: Record]()
  private var send: SendCommand?
  private var serial: Int64 = 0
  private var pending: [Int64: CheckedContinuation<Record, Never>] = [:]
  private var audio: AVAudioPlayer?
  private var lastNotice = ""
  private var hide: Task<Void, Never>?
  var settings: Record { state["settings"] }
  var providers: [Record] { state.list("providers").filter { $0.flag("enabled") } }
  var accounts: [Record] { state.list("accounts") }
  var agents: [Record] { state.list("externalAgents") }
  var groups: [Record] { state.list("groupChats") }
  var people: [Record] { accounts + agents }
  var sessions: [Record] { groups + people }
  var pools: [Record] { state.list("proxyPools") }
  func person(_ key: String) -> Record {
    people.first { $0.key == key.baseKey } ?? Record(key.accountArgs)
  }
  func provider(_ id: String) -> String {
    providers.first { $0.id == id }?.text("shortName") ?? id.uppercased()
  }
  func session(_ key: String) -> Record {
    groups.first { $0.routeKey == key } ?? person(key)
  }
  func history(_ a: Record) -> Record {
    if a.group { return a }
    return directHistories[a.key] ?? Record()
  }
  func unread(_ a: Record) -> Int {
    guard let stamp = read[a.routeKey] else { return 0 }
    let chat = history(a)
    guard (chat.lastMessage?.int("createdAtMs") ?? 0) > stamp else { return 0 }
    return chat.messages.lazy.filter {
      $0.text("role") != "user" && !$0.inProgress && $0.int("createdAtMs") > stamp
    }
    .count
  }
  func enterChat(_ row: Record) {
    VisibleConversation.shared.set(row.routeKey)
    markRead(row)
  }
  func leaveChat(_ key: String) {
    VisibleConversation.shared.clear(key)
  }
  func markRead(_ a: Record) {
    let stamp = history(a).messages.last(where: { !$0.inProgress })?.int("createdAtMs") ?? 0
    if read[a.routeKey] != stamp {
      read[a.routeKey] = stamp
      UserDefaults.standard.set(read, forKey: "read")
    }
  }
  func start(_ sender: @escaping SendCommand) {
    send = sender
    Task {
      await run("get_manager_state")
      await run(
        "set_app_language",
        ["language": UserDefaults.standard.string(forKey: "language") ?? "zh-CN"])
    }
  }
  func toast(_ message: String) {
    hide?.cancel()
    notice = localized(message).replacingOccurrences(of: "叠号", with: "Ensemble")
    hide = Task {
      try? await Task.sleep(nanoseconds: 4_000_000_000)
      if !Task.isCancelled { notice = "" }
    }
  }
  private func apply(_ next: Record) {
    guard next.data["accounts"] != nil else { return }
    loadFailed = false
    directHistories = [:]
    for chat in next.list("cueDirectChats") {
      directHistories[chat.text("providerId", "cue") + ":" + chat.text("accountUuid")] = chat
    }
    state = next
    var stamps = read
    for session in sessions
    where stamps[session.routeKey] == nil || VisibleConversation.shared.isVisible(session.routeKey)
    {
      stamps[session.routeKey] =
        history(session).messages.last(where: { !$0.inProgress })?.int("createdAtMs") ?? 0
    }
    if stamps != read {
      read = stamps
      UserDefaults.standard.set(stamps, forKey: "read")
    }
    let hint = next.text("notice")
    if !next.flag("storageProtected") && !hint.isEmpty && hint != lastNotice { toast(hint) }
    lastNotice = hint
  }
  func receive(_ id: Int64, _ json: Record) {
    switch id {
    case 0: apply(json)
    case -1:
      let group = json.text("groupId")
      let key =
        group.isEmpty ? json.text("providerId") + ":" + json.text("accountUuid") : "group:" + group
      if let account = sessions.first(where: { $0.routeKey == key }) { open(account) }
    case -2:
      let group = json.text("groupId")
      let key =
        group.isEmpty ? json.text("providerId") + ":" + json.text("accountUuid") : "group:" + group
      let viewing =
        VisibleConversation.shared.isVisible(key)
        && UIApplication.shared.applicationState == .active
      if json.flag("playSound")
        && (!json.flag("onlyWhenBackground") || !viewing || json.text("kind") == "test")
      {
        play(settings)
      }
    case -3: desktop = json
    default:
      guard let continuation = pending.removeValue(forKey: id) else { return }
      let result = json["result"]
      apply(result)
      apply(result["snapshot"])
      continuation.resume(returning: json)
    }
  }
  func play(_ config: Record) {
    let name = config.text("replySoundPreset", "crystal")
    if let tail = config.text("replySoundCustomDataUrl").split(separator: ",").last,
      let bytes = Data(base64Encoded: String(tail))
    {
      audio = try? AVAudioPlayer(data: bytes)
    } else if let url = Bundle.main.url(forResource: name, withExtension: "mp3") {
      audio = try? AVAudioPlayer(contentsOf: url)
    }
    audio?.volume = Float(config.int("replySoundVolume", 70)) / 100
    audio?.play()
  }
  @discardableResult
  func run(_ command: String, _ args: Fields = [:], success: String = "") async -> Record? {
    guard let send, JSONSerialization.isValidJSONObject(args),
      let bytes = try? JSONSerialization.data(withJSONObject: [command, args])
    else {
      toast("暂时无法执行，请重试")
      return nil
    }
    serial += 1
    let id = serial
    let response: Record = await withCheckedContinuation { continuation in
      pending[id] = continuation
      String(decoding: bytes, as: UTF8.self).withCString { send(id, $0) }
    }
    if !response.text("error").isEmpty {
      if command == "get_manager_state" { loadFailed = true }
      toast(response.text("error"))
      return nil
    }
    let result = response["result"]
    if !success.isEmpty { toast(success) }
    return result.data.isEmpty ? response : result
  }
  func perform(_ command: String, _ args: Fields = [:], success: String = "") {
    Task { await run(command, args, success: success) }
  }
  func open(_ a: Record) {
    if a.group {
      tab = 0
      chats = [.chat(a.routeKey)]
      perform("select_group_chat", ["groupId": a.id])
    } else if a.direct {
      tab = 0
      chats = [.chat(a.key)]
      perform("switch_account", a.args)
    } else {
      perform("switch_account", a.args)
    }
  }
}
