import SwiftUI

struct Globe: View {
    let page: Page
    let size: CGFloat
    var spinning: Bool
    @State private var rotation = 0.0
    @GestureState private var drag = 0.0
    @State private var start = Date()
    @Environment(\.accessibilityReduceMotion) private var reduce
    init(_ page: Page, size: CGFloat, spinning: Bool = false) {
        self.page = page
        self.size = size
        self.spinning = spinning
    }
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 24.0, paused: reduce || size < 120)) { time in
            let t = reduce || size < 120 ? 0 : time.date.timeIntervalSince(start)
            let offset = rotation + drag + (page == .clean ? -0.17 : 0) + t / (spinning ? 5 : 128)
            Circle().fill(.white)
                .colorEffect(
                    ShaderLibrary.globe(
                        .float(size), .float(offset), .float(page == .clean ? 0.27 : 0), .float(Float(page.id)),
                        .image(Image(page.planet)))
                )
                .clipShape(Circle())
        }
        .frame(width: size, height: size)
        .accessibilityLabel(page.name)
        .gesture(
            DragGesture().updating($drag) { value, state, _ in state = -value.translation.width / size / 3 }.onEnded
            { rotation -= $0.translation.width / size / 3 }, including: size > 120 ? .all : .none)
    }
}
struct Mark: View {
    let size: CGFloat
    static let icon: NSImage = {
        if let url = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
            let icon = NSImage(contentsOf: url)
        {
            return icon
        }
        return NSApp.applicationIconImage
    }()
    var body: some View {
        Circle().fill(Color(hex: 0xfbf9f3)).frame(width: size, height: size).overlay {
            Image(nsImage: Self.icon).resizable().frame(width: size * 1.14, height: size * 1.14)
        }.clipShape(Circle())
    }
}
struct Primary: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 13, weight: .semibold)).foregroundStyle(.black)
            .frame(minWidth: 202, minHeight: 40).background(.white, in: Capsule())
            .shadow(color: .white.opacity(0.10), radius: 17)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
    }
}
struct Close: View {
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark.circle.fill").font(.system(size: 17)).foregroundStyle(.secondary)
        }
        .buttonStyle(.plain).keyboardShortcut(.cancelAction).help("返回").accessibilityLabel("返回")
    }
}
struct Heading: View {
    var title: String
    var subtitle: String
    var close: () -> Void
    var body: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.system(size: 18, weight: .semibold))
                Text(subtitle).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Spacer()
            Close(action: close)
        }.padding(.horizontal, 20).padding(.top, 44).padding(.bottom, 10)
    }
}
struct Busy: View {
    @ObservedObject var scan: Scan
    var body: some View {
        VStack(spacing: 16) {
            ProgressView().controlSize(.small)
            Text(scan.progress ?? "").lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
            Button("取消扫描") { scan.cancel() }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
struct AboutView: View {
    @EnvironmentObject var state: Workspace
    @Environment(\.dismiss) var dismiss
    var body: some View {
        VStack(spacing: 18) {
            HStack(alignment: .top) {
                Mark(size: 68)
                VStack(alignment: .leading, spacing: 8) {
                    Text("Disk Monster").font(.system(size: 26, weight: .semibold, design: .serif))
                    if let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String {
                        Text("磁盘小怪兽   ·   v\(version)").foregroundStyle(.secondary)
                    } else {
                        Text("磁盘小怪兽").foregroundStyle(.secondary)
                    }
                }.padding(.leading, 8)
                Spacer()
                Close { dismiss() }
            }
            ForEach(Page.allCases) { page in
                Button {
                    state.navigate(page)
                } label: {
                    HStack(spacing: 22) {
                        Globe(page, size: 43).padding(.horizontal, 12)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("\(page.name)  ·  \(page.label)").font(.headline).foregroundStyle(page.tint)
                            Text(page.hint).font(.system(size: 12)).foregroundStyle(.secondary)
                        }
                        Spacer()
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
            HStack {
                SettingsLink { Label("设置", systemImage: "gearshape") }
                Spacer()
                Text(
                    "星球贴图 [Solar System Scope](https://www.solarsystemscope.com/textures/) · [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/)"
                ).font(.caption)
            }
        }.padding(30).frame(width: 460)
    }
}
struct Preferences: View {
    @AppStorage("menu") var menu = true
    @AppStorage("moon") var moon = true
    @EnvironmentObject var state: Workspace
    var body: some View {
        Form {
            Section("显示") {
                Toggle("在菜单栏显示实时状态", isOn: $menu)
                if menu { BarPreferences() }
                Toggle("在清理页显示 AI 清理入口", isOn: $moon)
            }
            Section("保护清单") {
                if state.protected.isEmpty { Text("受保护的文件及其上级文件夹无法通过本应用移除。").foregroundStyle(.secondary) }
                ForEach(state.protected, id: \.self) { path in
                    HStack {
                        Text(URL(fileURLWithPath: path).short).lineLimit(1).truncationMode(.middle).help(path)
                        Spacer()
                        Button("解除保护") { state.protected.removeAll { $0 == path } }
                    }
                }
                Button("添加文件或文件夹…") {
                    let dialog = NSOpenPanel()
                    dialog.canChooseDirectories = true
                    dialog.allowsMultipleSelection = true
                    if dialog.runModal() == .OK {
                        for url in dialog.urls where !state.protected.contains(url.path) { state.protect(url) }
                    }
                }
            }
        }.formStyle(.grouped).frame(width: 480, height: 470)
    }
}
struct ConfirmTrash: View {
    @EnvironmentObject var state: Workspace
    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            Text("将 \(state.pending.count) 项移到废纸篓？").font(.title2.bold())
            Text("共 \(bytes(state.pending.reduce(0){$0+$1.size}))。请先退出相关应用，并检查所选会话、备份和设置。").foregroundStyle(
                .secondary)
            ScrollView {
                LazyVStack(alignment: .leading) {
                    ForEach(state.pending) { item in
                        HStack {
                            if let kind = item.policy?.kind {
                                Text(kind.rawValue).font(.caption).foregroundStyle(
                                    kind == .state ? Color.orange : .secondary
                                ).fixedSize().help(item.hint)
                            }
                            Text(item.url.short).font(.system(size: 11, design: .monospaced)).textSelection(
                                .enabled)
                            Spacer()
                            Text(bytes(item.size)).monospacedDigit()
                        }.padding(6)
                    }
                }
            }.frame(height: 200).background(.quaternary, in: RoundedRectangle(cornerRadius: 10))
            HStack {
                if state.removing { ProgressView().controlSize(.small) }
                Spacer()
                Button("取消") { state.pending = [] }.keyboardShortcut(.cancelAction)
                Button("移到废纸篓", role: .destructive) { state.remove() }.buttonStyle(.borderedProminent).tint(.red)
            }.disabled(state.removing)
        }.padding(24).frame(width: 560).interactiveDismissDisabled(state.removing)
    }
}
