import SwiftUI

final class BrowserState: ObservableObject {
    @Published var title = ""
    @Published var domain = ""
    @Published var loading = false
    @Published var popup = false
    @Published var alert = false
    var alertTitle = ""
    var message = ""
}

struct SiteSlot: UIViewRepresentable {
    let container: UIView
    func makeUIView(context: Context) -> UIView { container }
    func updateUIView(_ uiView: UIView, context: Context) {}
}

struct BrowserShell: View {
    @ObservedObject var state:BrowserState
    let main:UIView
    let popup:UIView
    let back:()->Void
    let reload:()->Void
    @AppStorage("palette") var palette = Palette.sky.rawValue
    @AppStorage("language") var language="zh-CN"
    @AppStorage("appearance") var appearance="system"

    var body:some View {
        NavigationStack {
            ZStack {
                SiteSlot(container:main).accessibilityHidden(state.popup)
                SiteSlot(container:popup).opacity(state.popup ? 1 : 0).allowsHitTesting(state.popup).accessibilityHidden(!state.popup)
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.navigationBarLeading) {
                    Button(action:back) { Label("关闭", systemImage:"xmark") }
                }
                ToolbarItem(placement:.principal) {
                    VStack {
                        Text(state.title).font(.headline).lineLimit(1)
                        if state.popup { Text(state.domain).font(.caption).lineLimit(1).truncationMode(.middle) }
                    }
                }
                ToolbarItem(placement:.navigationBarTrailing) {
                    HStack {
                        if state.loading { ProgressView() }
                        Button(action:reload) { Label("刷新",systemImage:"arrow.clockwise") }
                    }
                }
            }
            .alert(state.alertTitle,isPresented:$state.alert) {
                Button("好",role:.cancel) {}
            } message: { Text(state.message) }
        }.tint((Palette(rawValue:palette) ?? .sky).ink)
        .environment(\.locale,Locale(identifier:language))
        .preferredColorScheme(appearance == "system" ? nil : appearance == "light" ? .light : .dark)
    }
}

struct CameraOverlay: View {
    let cancel:()->Void
    @AppStorage("language") var language="zh-CN"
    @AppStorage("palette") var palette = Palette.sky.rawValue
    var body:some View {
        GeometryReader { geo in
            let side=min(geo.size.width,geo.size.height)*0.64
            ZStack {
                VStack(spacing:20) {
                    RoundedRectangle(cornerRadius:24,style:.continuous)
                        .stroke((Palette(rawValue:palette) ?? .sky).fill,lineWidth:3)
                        .frame(width:side,height:side)
                    Text("扫描同步二维码").font(.headline).foregroundColor(.white)
                        .padding(12).background(.black.opacity(0.7),in:Capsule())
                }
                VStack {
                    HStack {
                        Button(action:cancel) {
                            Image(systemName:"xmark").frame(width:44,height:44)
                        }.accessibilityLabel("取消").modifier(ControlSurface())
                        Spacer()
                    }
                    Spacer()
                }.padding()
            }.frame(maxWidth:.infinity,maxHeight:.infinity)
        }.environment(\.locale,Locale(identifier:language)).environment(\.colorScheme,.dark)
    }
}

extension UIViewController {
    func hostContent<Content:View>(_ content:Content) {
        let controller=UIHostingController(rootView:content)
        addChild(controller)
        controller.view.backgroundColor = .clear
        controller.view.translatesAutoresizingMaskIntoConstraints=false
        view.addSubview(controller.view)
        NSLayoutConstraint.activate([
            controller.view.topAnchor.constraint(equalTo:view.topAnchor),
            controller.view.leadingAnchor.constraint(equalTo:view.leadingAnchor),
            controller.view.bottomAnchor.constraint(equalTo:view.bottomAnchor),
            controller.view.trailingAnchor.constraint(equalTo:view.trailingAnchor)
        ])
        controller.didMove(toParent:self)
    }
}
