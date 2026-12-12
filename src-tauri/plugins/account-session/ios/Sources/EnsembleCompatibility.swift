import SwiftUI

// Only the preview target can exercise the older controls on a newer simulator.
enum InterfaceVersion {
  static var legacy: Bool {
    #if ENSEMBLE_PREVIEW
      if ProcessInfo.processInfo.environment["PREVIEW_IOS15"] == "1" { return true }
    #endif
    if #available(iOS 16, *) { return false }
    return true
  }
}

struct SheetNavigation<Content: View>: View {
  @ViewBuilder let content: () -> Content
  var body: some View {
    if #available(iOS 16, *), !InterfaceVersion.legacy {
      NavigationStack { content() }
    } else {
      NavigationView { content() }.navigationViewStyle(.stack)
    }
  }
}

struct TabNavigation<Root: View>: View {
  private let path: Binding<[Page]>?
  private let root: Root
  @State private var localPath = [Page]()
  init(path: Binding<[Page]>? = nil, @ViewBuilder root: () -> Root) {
    self.path = path
    self.root = root()
  }
  var body: some View {
    let pages = path ?? $localPath
    if #available(iOS 16, *), !InterfaceVersion.legacy {
      NavigationStack(path: pages) {
        root.navigationDestination(for: Page.self) { Destination(page: $0) }
      }
    } else {
      NavigationView {
        root.modifier(LegacyMenuRoutes(pages: pages))
      }.navigationViewStyle(.stack)
    }
  }
}

private struct MenuRouteKey: EnvironmentKey {
  static let defaultValue: ((Page) -> Void)? = nil
}
extension EnvironmentValues {
  var menuRoute: ((Page) -> Void)? {
    get { self[MenuRouteKey.self] }
    set { self[MenuRouteKey.self] = newValue }
  }
}

// A menu disappears after a selection. Keep the presenting link in its parent screen.
struct LegacyMenuRoutes: ViewModifier {
  @Binding var pages: [Page]
  func body(content: Content) -> some View {
    content
      .environment(\.menuRoute, { page in pages = [page] })
      .background {
        NavigationLink(
          isActive: Binding(get: { !pages.isEmpty }, set: { if !$0 { pages.removeAll() } })
        ) {
          if let page = pages.first { Destination(page: page).id(page) }
        } label: {
          EmptyView()
        }
        .hidden().accessibilityHidden(true)
      }
  }
}

struct PageLink<Content: View>: View {
  let value: Page
  @ViewBuilder let label: () -> Content
  var body: some View {
    if #available(iOS 16, *), !InterfaceVersion.legacy {
      NavigationLink(value: value, label: label)
    } else {
      NavigationLink(destination: Destination(page: value), label: label)
    }
  }
}

extension View {
  @ViewBuilder func chatMenuRoutes(_ pages: Binding<[Page]>) -> some View {
    if InterfaceVersion.legacy { modifier(LegacyMenuRoutes(pages: pages)) } else { self }
  }
  @ViewBuilder func hideTabBarIfSupported() -> some View {
    if #available(iOS 16, *), !InterfaceVersion.legacy {
      toolbar(.hidden, for: .tabBar)
    } else {
      self
    }
  }
  @ViewBuilder func dismissKeyboardOnScroll() -> some View {
    if #available(iOS 16, *), !InterfaceVersion.legacy {
      scrollDismissesKeyboard(.interactively)
    } else {
      self
    }
  }
}

struct AdaptiveRow<Leading: View, Trailing: View>: View {
  @Environment(\.dynamicTypeSize) private var size
  @ViewBuilder let leading: () -> Leading
  @ViewBuilder let trailing: () -> Trailing
  var body: some View {
    if size.isAccessibilitySize {
      VStack(alignment: .leading, spacing: 4) {
        leading()
        trailing()
      }
    } else {
      HStack(spacing: 8) {
        leading()
        Spacer(minLength: 0)
        trailing()
      }
    }
  }
}

struct ValueRow: View {
  let title: Text
  let value: String
  init(_ title: LocalizedStringKey, value: String) {
    self.title = Text(title)
    self.value = value
  }
  init(verbatim title: String, value: String) {
    self.title = Text(verbatim: title)
    self.value = value
  }
  var body: some View {
    if #available(iOS 16, *), !InterfaceVersion.legacy {
      LabeledContent {
        Text(verbatim: value)
      } label: {
        title
      }
    } else {
      AdaptiveRow {
        title
      } trailing: {
        Text(verbatim: value).foregroundStyle(.secondary).multilineTextAlignment(.trailing)
      }
    }
  }
}

struct MultilineField: View {
  let title: LocalizedStringKey
  @Binding var text: String
  let lines: ClosedRange<Int>
  @ScaledMetric(relativeTo: .body) private var lineHeight = 21.0
  init(_ title: LocalizedStringKey, text: Binding<String>, lines: ClosedRange<Int> = 1...8) {
    self.title = title
    _text = text
    self.lines = lines
  }
  var body: some View {
    if #available(iOS 16, *), !InterfaceVersion.legacy {
      TextField(title, text: $text, axis: .vertical).lineLimit(lines)
    } else {
      // Measure the wrapped text, then let the editor scroll once the limit is reached.
      Text(verbatim: text + "\u{200B}")
        .font(.body).lineLimit(lines.upperBound).fixedSize(horizontal: false, vertical: true)
        .frame(
          maxWidth: .infinity, minHeight: CGFloat(lines.lowerBound) * lineHeight,
          alignment: .leading
        )
        .padding(.horizontal, 5).padding(.vertical, 8).hidden()
        .overlay(alignment: .topLeading) {
          TextEditor(text: $text).font(.body).accessibilityLabel(Text(title))
        }
        .overlay(alignment: .topLeading) {
          if text.isEmpty {
            Text(title).foregroundColor(Color(uiColor: .placeholderText))
              .padding(.horizontal, 5).padding(.vertical, 8).allowsHitTesting(false)
              .accessibilityHidden(true)
          }
        }.clipShape(RoundedRectangle(cornerRadius: 10))
    }
  }
}

struct MessageShareSheet: UIViewControllerRepresentable {
  let text: String
  func makeUIViewController(context: Context) -> UIActivityViewController {
    UIActivityViewController(activityItems: [text], applicationActivities: nil)
  }
  func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
