import SwiftUI

struct Updates: View {
    var apps: [Entry]
    var info: [String: AppInfo]
    @State private var checking = false
    @State private var report = ""
    @State private var versions = [String: String]()
    var brew: String? {
        ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"].first { FileManager.default.isExecutableFile(atPath: $0) }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(L10n.bi("软件更新", "Software Updates")).font(.headline)
                Spacer()
                Button(L10n.bi("App Store 更新…", "App Store Updates…")) {
                    NSWorkspace.shared.open(URL(string: "macappstore://showUpdatesPage")!)
                }
                Button(L10n.bi("检查 Homebrew", "Check Homebrew")) {
                    guard let brew else { return }
                    checking = true
                    Task {
                        let result = await execute(brew, ["outdated", "--cask", "--verbose"])
                        report =
                            result.output.isEmpty
                            ? (result.code == 0
                                ? L10n.bi("未发现过期的 Homebrew 应用", "All Homebrew casks are up to date")
                                : L10n.bi("检查失败", "Check failed"))
                            : result.output
                        checking = false
                    }
                }.disabled(checking || brew == nil)
            }
            if checking { ProgressView() }
            if !report.isEmpty {
                ScrollView { Text(report).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                    .frame(maxHeight: 100)
            }
            Text(
                L10n.bi(
                    "Sparkle  ·  点击检查时才会连接对应软件的更新源。版本信息仅供参考，请在原应用内完成更新。",
                    "Sparkle  ·  Update feeds are only contacted when you click Check. Version info is for reference; install updates inside the original app."
                )
            ).font(.callout).foregroundStyle(.secondary)
            ScrollView {
                LazyVStack {
                    ForEach(apps) { entry in
                        if let app = info[entry.id], let url = app.feed {
                            HStack {
                                AppIcon(url: entry.url)
                                Text(app.name)
                                Text(app.version).foregroundStyle(.secondary)
                                Spacer()
                                Text(versions[entry.id] ?? "").foregroundStyle(Page.apps.tint)
                                Button(L10n.bi("检查", "Check")) {
                                    versions[entry.id] = L10n.bi("检查中…", "Checking…")
                                    Task { versions[entry.id] = await lookup(url, current: app.version) }
                                }.disabled(versions[entry.id] == L10n.bi("检查中…", "Checking…"))
                                Button(L10n.bi("打开", "Open")) { NSWorkspace.shared.open(entry.url) }
                            }.padding(10).background(MonsterTheme.card, in: RoundedRectangle(cornerRadius: 10))
                        }
                    }
                }
            }
        }.padding(.horizontal, 20).padding(.bottom, 12)
    }
    private func lookup(_ url: URL, current: String) async -> String {
        do {
            let session = URLSession(configuration: .ephemeral)
            defer { session.invalidateAndCancel() }
            let (stream, response) = try await session.bytes(for: URLRequest(url: url, timeoutInterval: 12))
            guard let http = response as? HTTPURLResponse, http.statusCode == 200, http.url?.scheme == "https"
            else { return "无法连接" }
            var data = Data()
            for try await byte in stream {
                if data.count >= 3_000_000 { break }
                data.append(byte)
            }
            let xml = String(decoding: data, as: UTF8.self)
            let pattern = #/sparkle:shortVersionString(?:="|>)([0-9][\w.\-+]*)/#
            guard
                let newest = xml.matches(of: pattern).map({ String($0.1) }).max(by: {
                    $0.compare($1, options: .numeric) == .orderedAscending
                })
            else { return "无法识别版本" }
            return newest.compare(current, options: .numeric) == .orderedDescending ? "发现版本 " + newest : "未发现新版"
        } catch { return "检查失败" }
    }
}
