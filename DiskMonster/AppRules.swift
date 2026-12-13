import Foundation

/// File ownership and operation policy travel with each row, independent of localized text.
struct FilePolicy {
    enum Kind: String {
        case cache = "可重建缓存"
        case log = "日志"
        case state = "设置与状态"
        case keep = "仅查看"
        case vendor = "自带卸载器"
        case app = "应用程序"
    }
    let kind: Kind
    let bundleIDs: [String]
    let applicationPath: String?
    var locked: Bool { kind == .vendor || kind == .keep }
    func inUse(_ runningIDs: Set<String>) -> Bool { !runningIDs.isDisjoint(with: bundleIDs) }
}

struct AppRule {
    let slug: String
    let ids: [String]
    let advice: String
    var engine: String?
    var browser: String?
    var extraCaches: [String] = []
    var preserve: [String] = []
    var logs: [String] = []
    var vendor = false

    static let catalog: [AppRule] = [
        .init(
            slug: "vscode", ids: ["com.microsoft.VSCode"], advice: "请先保存编辑中的内容。保留 Code/User、扩展和项目内的 .vscode 配置。",
            engine: "Code", preserve: ["Application Support/Code/User", ".vscode/extensions"]),
        .init(
            slug: "cursor", ids: ["com.todesktop.230313mzl4w4u92"], advice: "保留工作区状态、扩展和项目规则。卸载编辑器不会移除 Cursor CLI。",
            engine: "Cursor", extraCaches: ["Caches/cursor-compile-cache"],
            preserve: ["Application Support/Cursor/User", ".cursor/extensions"]),
        .init(
            slug: "claude", ids: ["com.anthropic.claudefordesktop"],
            advice: "保留桌面 MCP 配置。Claude Code 的设置和会话独立于桌面应用。", engine: "Claude",
            preserve: ["Application Support/Claude/claude_desktop_config.json"]),
        .init(
            slug: "chatgpt", ids: ["com.openai.chat", "com.openai.codex"],
            advice: "请先核实对话已同步。本地对话和 Codex 命令行数据会保留。", extraCaches: ["Caches/ChatGPTHelper"],
            preserve: ["Application Support/com.openai.chat"]),
        .init(
            slug: "notion", ids: ["notion.id"], advice: "请在网页端核实最近编辑已同步。离线页面和本地设置会保留。", engine: "Notion",
            extraCaches: ["Application Support/Caches/notion-updater"], logs: ["Notion"]),
        .init(
            slug: "slack", ids: ["com.tinyspeck.slackmacgap"], advice: "保留本地工作区和沙盒数据。卸载前请确认可重新登录工作区。",
            engine: "Slack", logs: ["Slack"]),
        .init(
            slug: "discord", ids: ["com.hnc.Discord"], advice: "本地设置和登录数据会保留，旧更新器缓存单独列出。", engine: "discord",
            extraCaches: ["Caches/com.discord.discord.ShipIt"]),
        .init(
            slug: "obsidian", ids: ["md.obsidian"], advice: "只检查应用缓存。不会扫描笔记库或其中的 .obsidian 配置。", engine: "obsidian"),
        .init(
            slug: "figma", ids: ["com.figma.Desktop"], advice: "请先同步草稿并退出 FigmaAgent。保留字体助手和本地文档。", engine: "Figma",
            extraCaches: ["Caches/com.figma.agent"]),
        .init(
            slug: "chrome", ids: ["com.google.Chrome"], advice: "个人资料、书签、密码和其他 Google 软件共用的更新服务会保留。",
            browser: "Google/Chrome", extraCaches: ["Caches/Google/Chrome"]),
        .init(
            slug: "microsoft-edge", ids: ["com.microsoft.edgemac"], advice: "收藏夹、密码、扩展和其他 Microsoft 软件的数据会保留。",
            browser: "Microsoft Edge", extraCaches: ["Caches/Microsoft Edge"]),
        .init(
            slug: "brave", ids: ["com.brave.Browser"], advice: "先备份钱包恢复信息。保留个人资料、钱包和奖励数据。",
            browser: "BraveSoftware/Brave-Browser", extraCaches: ["Caches/BraveSoftware/Brave-Browser"]),
        .init(
            slug: "arc", ids: ["company.thebrowser.Browser"], advice: "请另行备份侧边栏、扩展和密码。个人资料不会当作缓存处理。",
            browser: "Arc/User Data", extraCaches: ["Caches/Arc", "Caches/CloudKit/company.thebrowser.Browser"]),
        .init(
            slug: "firefox", ids: ["org.mozilla.firefox"], advice: "保留书签、扩展、密码和 Mozilla 共用目录。",
            extraCaches: ["Caches/Firefox", "Caches/Mozilla/updates/Applications/Firefox"],
            preserve: ["Application Support/Firefox/Profiles"]),
        .init(
            slug: "wechat", ids: ["com.tencent.xinWeChat"], advice: "微信 4 只检查各账号的缓存和头像。聊天数据库、收到的文件和媒体会保留。请先验证聊天备份。"),
        .init(
            slug: "spotify", ids: ["com.spotify.client"], advice: "离线歌曲和播客位于支持目录，重装后可能需要重新下载。",
            extraCaches: ["Caches/com.spotify.client.helper"], preserve: ["Application Support/Spotify"]),
        .init(
            slug: "ollama", ids: ["com.electron.ollama", "com.ollama.ollama"],
            advice: "先停止推理服务。保留模型，不跟随 OLLAMA_MODELS 到其他目录。", preserve: [".ollama/models"]),
        .init(
            slug: "lm-studio", ids: ["ai.elementlabs.lmstudio"], advice: "先关闭推理服务。保留模型与自定义存储位置。",
            preserve: [".lmstudio/models"]),
        .init(slug: "telegram", ids: ["ru.keepcoder.Telegram"], advice: "先核实本地下载和私密聊天。保留沙盒和共享容器。"),
        .init(
            slug: "1password", ids: ["com.1password.1password", "com.agilebits.onepassword7"],
            advice: "先在其他设备验证可访问保险库。密钥、共享数据和沙盒均保留。", logs: ["1Password"]),
        .init(
            slug: "docker", ids: ["com.docker.docker"],
            advice: "先备份并验证数据卷和镜像。请打开 Docker Desktop，在 Troubleshoot 中使用 Uninstall。保留共享 CLI 配置。", vendor: true),
        .init(
            slug: "zoom", ids: ["us.zoom.xos"], advice: "请先备份本地录像，再打开 Zoom，在应用菜单中选择卸载，以一并处理系统辅助工具。", vendor: true),
    ]

    static func match(_ id: String) -> Self? { catalog.first { $0.ids.contains(id) } }
    static let commonCaches = ["Cache", "Code Cache", "GPUCache", "DawnGraphiteCache", "DawnWebGPUCache"]
    // Filesystem locations verified against Mole 579a143 (lib/uninstall/review.sh and lib/clean/user.sh).
    // Some applications keep offline or live data in their nominal cache folders.
    static let retainedCacheRoots = Set([
        "com.spotify.client", "com.raycast.macos", "mullvadbrowser", "buzz", "deno", "mbx", "typescript",
        "com.ardia.browser",
    ])
    static func retainCache(_ relative: String) -> Bool {
        let parts = relative.lowercased().split(separator: "/")
        guard parts.count >= 3, parts[0] == "library", parts[1] == "caches" else { return false }
        return retainedCacheRoots.contains(String(parts[2]))
            || (parts[2] == "homebrew" && (parts.count < 4 || parts[3] != "downloads"))
    }

    static let sharedParents = Set([
        "google", "mozilla", "bravesoftware", "cloudkit", "microsoft", "adobe", "com.apple.cloudkit",
        "com.apple.bird",
    ])

    // All relative paths below are compiled into the app. No remote instructions, substring matches or wildcards.
    func cachePaths(base: URL) -> [String] {
        if vendor { return [] }
        var paths = extraCaches
        if let engine {
            let extra = ["Code", "Cursor"].contains(engine) ? ["CachedData", "CachedExtensionVSIXs"] : []
            paths += (Self.commonCaches + extra).map { "Application Support/\(engine)/\($0)" }
        }
        if let browser {
            let root = base.appendingPathComponent("Library/Application Support/" + browser)
            if Self.physical(root, base) {
                for profile in children(root) where Identity(profile)?.directory == true {
                    let name = profile.lastPathComponent
                    guard name == "Default" || name.wholeMatch(of: #/Profile [0-9]+/#) != nil else { continue }
                    let shaders = slug == "chrome" ? ["DawnCache", "GrShaderCache", "GraphiteDawnCache"] : []
                    paths += (Self.commonCaches + shaders).map { "Application Support/\(browser)/\(name)/\($0)" }
                }
                if slug == "chrome" {
                    paths += ["ShaderCache", "GrShaderCache", "GraphiteDawnCache"].map {
                        "Application Support/\(browser)/\($0)"
                    }
                }
            }
        }
        if slug == "wechat" {
            let prefix = "Containers/com.tencent.xinWeChat/Data/Documents/xwechat_files"
            let root = base.appendingPathComponent("Library/" + prefix)
            if Self.physical(root, base) {
                for account in children(root) where Identity(account)?.directory == true {
                    let name = account.lastPathComponent
                    guard !name.hasPrefix("."), name != "all_users" else { continue }
                    paths += ["cache", "temp/head_image"].map { "\(prefix)/\(name)/\($0)" }
                }
            }
        }
        return paths
    }

    static func physical(_ url: URL, _ base: URL) -> Bool {
        url.inside(base) && url.standardizedFileURL.path == url.resolvingSymlinksInPath().path
    }
    static func allowedWeChatCache(_ relative: String) -> Bool {
        relative.wholeMatch(
            of:
                #/Library\/Containers\/com\.tencent\.xinWeChat\/Data\/Documents\/xwechat_files\/[^\/]+\/(cache|temp\/head_image)/#
        ) != nil
    }
}

extension AppRule {
    static func leftovers(bundleID: String, appPath: String, base: URL = home) -> [Entry] {
        guard bundleID.wholeMatch(of: #/[A-Za-z0-9_-]+(\.[A-Za-z0-9_-]+)+/#) != nil else { return [] }
        let rule = match(bundleID)
        guard rule?.vendor != true else { return [] }
        let ids = rule?.ids ?? [bundleID]
        let token = ScanToken()
        var found: [Entry] = []
        var seen = Set<String>()
        func check(_ path: String, _ kind: FilePolicy.Kind, _ note: String) {
            let relative = path.hasPrefix(".") ? path : "Library/" + path
            let policyKind: FilePolicy.Kind = retainCache(relative) ? .keep : kind
            let url = base.appendingPathComponent(relative)
            guard seen.insert(relative).inserted, Identity(url) != nil, physical(url, base) else { return }
            let policy = FilePolicy(kind: policyKind, bundleIDs: ids, applicationPath: appPath)
            if let item = token.item(url, "关联文件", policyKind == kind ? note : "可能含离线内容或工具活动数据，保留", policy: policy) {
                found.append(item)
            }
        }
        for id in ids {
            check("Caches/" + id, .cache, "退出应用后可重建")
            check("Caches/" + id + ".ShipIt", .cache, "更新器缓存")
            check("Logs/" + id, .log, "移除后无法查看历史诊断信息")
            check("Preferences/" + id + ".plist", .state, "会重置偏好设置")
            check("HTTPStorages/" + id, .state, "可能需要重新登录")
            check("HTTPStorages/" + id + ".binarycookies", .state, "可能需要重新登录")
            check("WebKit/" + id, .state, "会清除内嵌网页的本机状态")
            check("Saved Application State/" + id + ".savedState", .state, "不再恢复上次的窗口状态")
            check("Application Support/" + id, .keep, "可能含有未同步的数据")
        }
        if let rule {
            for path in rule.cachePaths(base: base) { check(path, .cache, "退出应用后可重建") }
            for name in rule.logs { check("Logs/" + name, .log, "移除后无法查看历史诊断信息") }
            for path in rule.preserve { check(path, .keep, rule.advice) }
        }
        return found
    }
}
