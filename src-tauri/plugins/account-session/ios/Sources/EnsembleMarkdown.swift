import SwiftUI

enum Transcript {
  static func markdown(title: String, messages: [Record], now: Date = Date()) -> String {
    var lines = ["# " + title, "", "> " + localized("导出时间") + "  " + now.formatted(), ""]
    for msg in messages {
      let who =
        msg.text("role") == "user" ? localized("我") : msg.text("senderName", localized("助手"))
      let time = Date(timeIntervalSince1970: Double(msg.int("createdAtMs")) / 1000)
      lines += ["### " + who + " · " + time.formatted(), "", msg.text("content"), ""]
      for media in msg.list("media") {
        let name = media.text("name", media.text("kind", localized("附件")))
        let link = media.text("url")
        let visible = link.hasPrefix("https://") || link.hasPrefix("http://")
        lines.append("- " + localized("附件") + " · " + name + (visible ? " <" + link + ">" : ""))
      }
      if !msg.text("error").isEmpty {
        lines.append("> " + localized("状态说明") + " · " + msg.text("error"))
      }
      lines += ["", "---", ""]
    }
    return lines.joined(separator: "\n")
  }
}

enum MarkdownBlock {
  case heading(Int, String)
  case paragraph(String)
  case quote(String)
  case item(String, String)
  case code(String, String)
  case table([[String]])
  case divider

  static func cells(_ line: String) -> [String] {
    var value = line.clean
    if value.hasPrefix("|") { value.removeFirst() }
    if value.hasSuffix("|") && !value.hasSuffix("\\|") { value.removeLast() }
    var result = [String]()
    var field = ""
    for c in value {
      if c == "|" && field.last != "\\" {
        result.append(field.clean)
        field = ""
      } else {
        field.append(c)
      }
    }
    result.append(field.clean)
    return result
  }

  static func parse(_ raw: String) -> [Self] {
    let lines = raw.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
    var blocks = [Self]()
    var paragraph = [String]()
    func flush() {
      if !paragraph.isEmpty {
        blocks.append(.paragraph(paragraph.joined(separator: "\n")))
        paragraph = []
      }
    }
    var i = 0
    while i < lines.count {
      let line = lines[i].clean
      i += 1
      if line.isEmpty {
        flush()
        continue
      }
      if line.hasPrefix("~~~") || line.hasPrefix("```") {
        flush()
        let fence = String(line.prefix(3))
        let language = String(line.dropFirst(3)).clean
        let start = i
        while i < lines.count && !lines[i].clean.hasPrefix(fence) { i += 1 }
        let body = lines[start..<i].joined(separator: "\n")
        if !["note_action", "note-action", "noteaction"].contains(language.lowercased()) {
          blocks.append(.code(language, body))
        }
        if i < lines.count { i += 1 }
        continue
      }
      let level = line.prefix(while: { $0 == "#" }).count
      if (1...6).contains(level) && line.dropFirst(level).first == " " {
        flush()
        blocks.append(.heading(level, String(line.dropFirst(level + 1))))
        continue
      }
      if line.contains("|"), i < lines.count, lines[i].contains("|") {
        let headers = cells(line)
        let separator = cells(lines[i])
        if headers.count == separator.count
          && separator.allSatisfy({ field in
            let bars = field.trimmingCharacters(in: CharacterSet(charactersIn: ":"))
            return !bars.isEmpty && bars.allSatisfy { $0 == "-" }
          })
        {
          flush()
          i += 1
          var rows = [headers]
          while i < lines.count && lines[i].contains("|") {
            rows.append(cells(lines[i]))
            i += 1
          }
          blocks.append(.table(rows))
          continue
        }
      }
      if line.hasPrefix(">") {
        flush()
        var quotes = [String(line.dropFirst()).clean]
        while i < lines.count && lines[i].clean.hasPrefix(">") {
          quotes.append(String(lines[i].clean.dropFirst()).clean)
          i += 1
        }
        blocks.append(.quote(quotes.joined(separator: "\n")))
        continue
      }
      if line.count >= 3, let ch = line.first, "-_*".contains(ch), line.allSatisfy({ $0 == ch }) {
        flush()
        blocks.append(.divider)
        continue
      }
      let digits = line.prefix(while: { $0.isNumber })
      if !digits.isEmpty
        && (line.dropFirst(digits.count).hasPrefix(". ")
          || line.dropFirst(digits.count).hasPrefix(") "))
      {
        flush()
        blocks.append(.item(String(digits) + ".", String(line.dropFirst(digits.count + 2))))
      } else if ["- ", "* ", "+ "].contains(String(line.prefix(2))) {
        flush()
        blocks.append(.item("•", String(line.dropFirst(2))))
      } else {
        paragraph.append(lines[i - 1])
      }
    }
    flush()
    return blocks
  }
}

struct MarkdownBody: View {
  let text: String
  @ScaledMetric(relativeTo: .body) private var cellUnit: CGFloat = 18
  private func rich(_ value: String) -> Text {
    let parsed = try? AttributedString(
      markdown: value, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))
    return Text(parsed ?? AttributedString(value))
  }
  @ViewBuilder private func render(_ block: MarkdownBlock) -> some View {
    switch block {
    case .heading(let depth, let value):
      rich(value).font(depth == 1 ? .title2 : depth == 2 ? .title3 : .headline).bold().padding(
        .top, 4)
    case .paragraph(let value): rich(value).lineSpacing(4)
    case .item(let marker, let value):
      HStack(alignment: .firstTextBaseline, spacing: 8) {
        Text(marker).monospacedDigit()
        rich(value)
      }
    case .quote(let value):
      rich(value).foregroundStyle(.secondary).padding(.leading, 12)
        .overlay(alignment: .leading) { Capsule().fill(.tint).frame(width: 3) }
    case .divider: Divider()
    case .code(let language, let code):
      VStack(alignment: .leading, spacing: 4) {
        HStack {
          Text(verbatim: language).font(.caption).foregroundStyle(.secondary)
          Spacer()
          Button {
            UIPasteboard.general.string = code
          } label: {
            Label("复制代码", systemImage: "doc.on.doc").font(.subheadline).frame(minHeight: 44)
          }
        }
        ScrollView(.horizontal) {
          Text(verbatim: code).font(.system(.callout, design: .monospaced))
        }
      }.padding([.horizontal, .bottom], 12)
        .background(
          Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
    case .table(let rows):
      ScrollView(.horizontal) {
        if #available(iOS 16, *), !InterfaceVersion.legacy {
          Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 8) {
            ForEach(rows.indices, id: \.self) { row in
              GridRow {
                ForEach(rows[row].indices, id: \.self) { column in
                  rich(rows[row][column]).font(row == 0 ? .headline : .body)
                    .frame(maxWidth: 260, alignment: .leading).fixedSize(
                      horizontal: false, vertical: true)
                }
              }
              if row < rows.count - 1 { Divider().gridCellUnsizedAxes(.horizontal) }
            }
          }.padding(12)
        } else {
          let count = rows.map(\.count).max() ?? 0
          let widths = (0..<count).map { index in
            let length = rows.map { $0.indices.contains(index) ? $0[index].count : 0 }.max() ?? 0
            return CGFloat(min(14, max(4, length))) * cellUnit
          }
          VStack(alignment: .leading, spacing: 8) {
            ForEach(rows.indices, id: \.self) { row in
              HStack(alignment: .top, spacing: 16) {
                ForEach(widths.indices, id: \.self) { column in
                  rich(rows[row].indices.contains(column) ? rows[row][column] : "")
                    .font(row == 0 ? .headline : .body)
                    .frame(width: widths[column], alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                }
              }
              if row < rows.count - 1 { Divider() }
            }
          }.padding(12)
        }
      }.background(
        Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
    }
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      ForEach(Array(MarkdownBlock.parse(text).enumerated()), id: \.offset) { entry in
        render(entry.element)
      }
    }.textSelection(.enabled)
      .environment(
        \.openURL,
        OpenURLAction { url in
          ["https", "http"].contains(url.scheme?.lowercased() ?? "") ? .systemAction : .discarded
        })
  }
}
