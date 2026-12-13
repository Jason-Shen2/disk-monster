import SwiftUI

// This index contains titles and links only. It has no role in file discovery or authorization.
struct AppGuide: Identifiable {
    let id: String
    let title: String
    var url: URL { Self.directory.appendingPathComponent(id) }
    static let directory = URL(string: "https://mole.fit/zh/tested-apps")!
    static let all: [AppGuide] = {
        guard let file = Bundle.main.url(forResource: "GuideLinks", withExtension: "json"),
            let data = try? Data(contentsOf: file),
            let names = try? JSONDecoder().decode([String: String].self, from: data)
        else { return [] }
        return names.map { AppGuide(id: $0.key, title: $0.value) }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }()
    static func find(name: String, bundleID: String) -> Self? {
        if let slug = AppRule.match(bundleID)?.slug { return all.first { $0.id == slug } }
        let exact = all.filter { $0.title.caseInsensitiveCompare(name) == .orderedSame }
        return exact.count == 1 ? exact.first : nil
    }
}

struct GuideButton: View {
    @State private var shown = false
    @State private var search = ""
    var body: some View {
        Button {
            search = ""
            shown = true
        } label: {
            Label("软件指南", systemImage: "book")
        }
        .sheet(isPresented: $shown) {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("软件清理与卸载指南").font(.title2.bold())
                    Spacer()
                    Close { shown = false }
                }
                Text("本地搜索 \(AppGuide.all.count) 个链接。点击标题将通过浏览器打开 Mole 的中文指南。")
                    .foregroundStyle(.secondary)
                TextField("搜索软件名称", text: $search).textFieldStyle(.roundedBorder)
                List(
                    AppGuide.all.filter {
                        search.isEmpty || $0.title.localizedCaseInsensitiveContains(search)
                            || $0.id.localizedCaseInsensitiveContains(search)
                    }
                ) { guide in
                    Link(destination: guide.url) {
                        HStack {
                            Text(guide.title).foregroundStyle(.primary)
                            Spacer()
                            Text(guide.id).font(.caption).foregroundStyle(.secondary)
                            Image(systemName: "arrow.up.right")
                        }.contentShape(Rectangle()).padding(.vertical, 4)
                    }.buttonStyle(.plain)
                }.clipShape(RoundedRectangle(cornerRadius: 10))
                Link("在 Mole 查看最新目录", destination: AppGuide.directory)
            }.padding(22).frame(width: 500, height: 525)
        }
    }
}
