import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct MediaPicker: ViewModifier {
  @Binding var presented: Bool
  let limit: Int
  var imagesOnly = false
  let receive: (Data?, UTType?) -> Void
  @State private var providers: [NSItemProvider] = []

  func body(content: Content) -> some View {
    let filter: PHPickerFilter = imagesOnly ? .images : .any(of: [.images, .videos])
    if #available(iOS 16, *), !InterfaceVersion.legacy {
      content.modifier(
        ModernMediaPicker(presented: $presented, limit: limit, filter: filter, receive: receive))
    } else {
      content.sheet(isPresented: $presented, onDismiss: loadSelection) {
        PhotoLibrary(limit: limit, filter: filter) { selection in
          providers = selection
          presented = false
        }.ignoresSafeArea()
      }
    }
  }

  private func loadSelection() {
    let selection = providers
    providers.removeAll()
    Task { @MainActor in
      for item in selection {
        guard
          let type = item.registeredTypeIdentifiers.compactMap({ UTType($0) })
            .first(where: { $0.conforms(to: .image) || (!imagesOnly && $0.conforms(to: .movie)) })
        else {
          receive(nil, nil)
          continue
        }
        let data: Data? = await withCheckedContinuation { continuation in
          item.loadFileRepresentation(forTypeIdentifier: type.identifier) { url, _ in
            let data = url.flatMap { try? readFile($0, limit: 50 * 1024 * 1024) }
            continuation.resume(returning: data)
          }
        }
        receive(data, type)
      }
    }
  }
}

private struct PhotoLibrary: UIViewControllerRepresentable {
  let limit: Int
  let filter: PHPickerFilter
  let finish: ([NSItemProvider]) -> Void
  func makeCoordinator() -> Coordinator { Coordinator(finish) }
  func makeUIViewController(context: Context) -> PHPickerViewController {
    var configuration = PHPickerConfiguration()
    configuration.selectionLimit = limit
    configuration.filter = filter
    if limit > 1 { configuration.selection = .ordered }
    let picker = PHPickerViewController(configuration: configuration)
    picker.delegate = context.coordinator
    return picker
  }
  func updateUIViewController(_ controller: PHPickerViewController, context: Context) {}
  final class Coordinator: NSObject, PHPickerViewControllerDelegate {
    let finish: ([NSItemProvider]) -> Void
    init(_ finish: @escaping ([NSItemProvider]) -> Void) { self.finish = finish }
    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
      finish(results.map(\.itemProvider))
    }
  }
}

@available(iOS 16, *)
private struct ModernMediaPicker: ViewModifier {
  @Binding var presented: Bool
  let limit: Int
  let filter: PHPickerFilter
  let receive: (Data?, UTType?) -> Void
  @State private var selection: [PhotosPickerItem] = []
  func body(content: Content) -> some View {
    content.photosPicker(
      isPresented: $presented, selection: $selection, maxSelectionCount: limit, matching: filter
    )
    .onChange(of: selection) { chosen in
      guard !chosen.isEmpty else { return }
      selection = []
      Task { @MainActor in
        for item in chosen {
          let data = try? await item.loadTransferable(type: Data.self)
          receive(data, item.supportedContentTypes.first)
        }
      }
    }
  }
}
