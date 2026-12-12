import SwiftUI

@_cdecl("ensemble_prepare_archive")
public func prepareArchiveDirectory(_ path: UnsafePointer<CChar>) -> Bool {
  var url = URL(fileURLWithPath: String(cString: path), isDirectory: true)
  var values = URLResourceValues()
  values.isExcludedFromBackup = true
  do {
    try url.setResourceValues(values)
    try? FileManager.default.setAttributes(
      [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
      ofItemAtPath: url.path)
    return true
  } catch {
    return false
  }
}

enum BackupAction: String, Identifiable {
  case save, quick, clear, automatic, reset
  var id: String { rawValue }

  func copy(replacing: Bool) -> (
    title: LocalizedStringKey, message: LocalizedStringKey, confirm: LocalizedStringKey,
    destructive: Bool
  ) {
    let title: LocalizedStringKey
    let message: LocalizedStringKey
    let confirm: LocalizedStringKey
    switch self {
    case .save:
      title = "快速备份配置？"
      message = replacing ? "仅保存在本机，将覆盖上次快速备份。" : "备份所有账号的配置、会话和设置，仅保存在本机。"
      confirm = replacing ? "覆盖" : "备份"
    case .quick:
      title = "恢复备份配置？"
      message = "当前配置和会话将被快速备份替换。部分账号可能需要重新登录。"
      confirm = "恢复"
    case .clear:
      title = "清除备份配置？"
      message = "只删除本机的快速备份，当前配置和自动存档不受影响。"
      confirm = "清除"
    case .automatic:
      title = "恢复上次正常配置？"
      message = "当前配置无法读取。将从最近的可用存档恢复，原文件会保留。"
      confirm = "恢复"
    case .reset:
      title = "重新创建配置？"
      message = "没有可用的存档。原文件会保留，应用将使用默认设置。"
      confirm = "重新创建"
    }
    let destructive =
      self == .clear || self == .reset || self == .quick || (self == .save && replacing)
    return (title, message, confirm, destructive)
  }

  func alert(replacing: Bool, perform: @escaping () -> Void) -> Alert {
    let (title, message, confirm, destructive) = copy(replacing: replacing)
    return Alert(
      title: Text(title), message: Text(message),
      primaryButton: destructive
        ? .destructive(Text(confirm), action: perform) : .default(Text(confirm), action: perform),
      secondaryButton: .cancel(Text("取消")))
  }
}

@MainActor final class BackupState: ObservableObject {
  @Published var info = Record()
  @Published var pending: BackupAction?
  @Published var busy = false
  var exists: Bool { info.flag("exists") }
  var valid: Bool { info.int("savedAt") > 0 }
  var date: String {
    guard valid else { return exists ? localized("备份损坏") : "" }
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.calendar = Calendar(identifier: .gregorian)
    formatter.timeZone = .current
    formatter.dateFormat = "yyyy-MM-dd / HH:mm"
    return formatter.string(from: Date(timeIntervalSince1970: Double(info.int("savedAt")) / 1000))
  }

  func refresh(_ store: EnsembleStore) async {
    busy = true
    defer { busy = false }
    if let result = await store.run("manage_local_backup", ["action": "status"]) { info = result }
  }

  func execute(_ action: BackupAction, store: EnsembleStore) async -> Bool {
    guard !busy else { return false }
    busy = true
    defer { busy = false }
    var args: Fields = ["action": action.rawValue]
    let defaults = UserDefaults.standard
    if action == .save {
      args["preferences"] = [
        "palette": defaults.string(forKey: "palette") ?? Palette.sky.rawValue,
        "appearance": defaults.string(forKey: "appearance") ?? "system",
        "language": defaults.string(forKey: "language") ?? "zh-CN",
      ]
    }
    guard let result = await store.run("manage_local_backup", args) else { return false }
    switch action {
    case .save, .clear:
      info = result
      store.toast(action == .save ? "已快速备份" : "已清除快速备份")
    case .quick, .automatic, .reset:
      let prefs = result["preferences"]
      if !prefs.data.isEmpty {
        for key in ["palette", "appearance", "language"] {
          defaults.set(prefs.text(key), forKey: key)
        }
        store.perform("set_app_language", ["language": prefs.text("language")])
      }
      store.drafts.removeAll()
      if store.chats.last != .sync { store.chats.removeAll() }
      store.read = Dictionary(
        store.sessions.map {
          ($0.routeKey, store.history($0).lastMessage?.int("createdAtMs") ?? 0)
        }, uniquingKeysWith: max)
      defaults.set(store.read, forKey: "read")
      store.toast(action == .reset ? "已重新创建配置" : "已恢复配置")
    }
    return true
  }
}

struct LocalBackupConfirmation: ViewModifier {
  @EnvironmentObject var store: EnsembleStore
  @ObservedObject var backup: BackupState
  let restored: () -> Void
  func body(content: Content) -> some View {
    let copy = (backup.pending ?? .save).copy(replacing: backup.exists)
    let showing = Binding(get: { backup.pending != nil }, set: { if !$0 { backup.pending = nil } })
    content.alert(copy.title, isPresented: showing, presenting: backup.pending) { action in
      Button(copy.confirm, role: copy.destructive ? .destructive : nil) {
        backup.pending = nil
        Task {
          if await backup.execute(action, store: store), action == .quick { restored() }
        }
      }
      Button("取消", role: .cancel) { backup.pending = nil }
    } message: { _ in
      Text(copy.message)
    }
  }
}

struct QuickBackupSection: View {
  @EnvironmentObject private var store: EnsembleStore
  private func confirm(_ action: BackupAction) {
    store.notice = ""
    backup.pending = action
  }
  @ObservedObject var backup: BackupState
  @Environment(\.dynamicTypeSize) private var size

  var body: some View {
    Section("本机备份") {
      Button {
        confirm(.save)
      } label: {
        let layout =
          size.isAccessibilitySize
          ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
          : AnyLayout(HStackLayout(spacing: 8))
        layout {
          Text("快速备份配置")
          if !size.isAccessibilitySize { Spacer(minLength: 0) }
          if !backup.date.isEmpty {
            Text(verbatim: backup.date).font(.footnote).monospacedDigit().foregroundStyle(
              Color.secondary
            )
            .layoutPriority(1)
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
      }
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(Text("快速备份配置"))
      .accessibilityValue(Text(verbatim: backup.date))
      .accessibilityAddTraits(.isButton)
      .accessibilityIdentifier("backup.save")
      Button("恢复备份配置") { confirm(.quick) }.disabled(!backup.valid)
        .accessibilityIdentifier("backup.restore")
      Button("清除备份配置", role: .destructive) { confirm(.clear) }.disabled(!backup.exists)
        .accessibilityIdentifier("backup.clear")
    }
    .disabled(backup.busy || backup.info.data.isEmpty)
  }
}

struct ConfigurationRecovery: View {
  @EnvironmentObject var store: EnsembleStore
  @StateObject private var backup = BackupState()

  var body: some View {
    VStack(spacing: 18) {
      Image(systemName: "lock.shield").font(.largeTitle).foregroundStyle(.tint)
      Text("配置已保护").font(.title2.bold())
      if backup.info.data.isEmpty || backup.busy {
        ProgressView()
      } else if !backup.info.flag("available") {
        Text("暂时无法读取配置，请解锁设备后重新打开应用。")
      } else {
        Text("当前配置无法读取，已暂停写入。").foregroundStyle(.secondary)
        if backup.info.flag("automatic") {
          Button("恢复上次正常配置") { backup.pending = .automatic }.buttonStyle(.borderedProminent)
        }
        if backup.valid {
          Button("恢复备份配置") { backup.pending = .quick }
          Text(backup.date).font(.footnote).foregroundStyle(.secondary)
        } else if !backup.info.flag("automatic") {
          Button("重新创建配置", role: .destructive) { backup.pending = .reset }
        }
      }
    }.padding().multilineTextAlignment(.center)
      .task {
        await backup.refresh(store)
        if backup.info.flag("automatic") { backup.pending = .automatic }
      }
      .alert(item: $backup.pending) { action in
        action.alert(replacing: false) {
          Task { _ = await backup.execute(action, store: store) }
        }
      }
  }
}
