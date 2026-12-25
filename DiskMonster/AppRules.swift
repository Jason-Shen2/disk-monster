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

/// Disk Monster's built-in offline app safety policy catalog.
/// Rules separate rebuildable caches from user data, profiles, and shared vendor directories.
struct AppRule: Identifiable {
    let id: String
    let name: String
    let englishName: String
    let ids: [String]
    let advice: String
    let englishAdvice: String
    var engine: String?
    var browser: String?
    var extraCaches: [String] = []
    var preserve: [String] = []
    var logs: [String] = []
    var vendor = false

    var displayName: String { L10n.isEnglish ? englishName : name }
    var localizedAdvice: String { L10n.isEnglish ? englishAdvice : advice }

    static let catalog: [AppRule] = [
        .init(
            id: "vscode", name: "VS Code", englishName: "VS Code",
            ids: ["com.microsoft.VSCode"],
            advice: "请先保存编辑中的内容。保留 Code/User、扩展和项目内的 .vscode 配置。",
            englishAdvice: "Save open editors first. User settings, extensions, and workspace .vscode configs are preserved.",
            engine: "Code", preserve: ["Application Support/Code/User", ".vscode/extensions"]),
        .init(
            id: "cursor", name: "Cursor", englishName: "Cursor",
            ids: ["com.todesktop.230313mzl4w4u92"],
            advice: "保留工作区状态、扩展和项目规则。卸载编辑器不会移除 Cursor CLI。",
            englishAdvice: "Workspace state, extensions, and rules are preserved. Removing the app does not touch Cursor CLI.",
            engine: "Cursor", extraCaches: ["Caches/cursor-compile-cache"],
            preserve: ["Application Support/Cursor/User", ".cursor/extensions"]),
        .init(
            id: "claude", name: "Claude", englishName: "Claude",
            ids: ["com.anthropic.claudefordesktop"],
            advice: "保留桌面 MCP 配置。Claude Code 的设置和会话独立于桌面应用。",
            englishAdvice: "Desktop MCP configuration is preserved. Claude Code CLI settings and sessions remain untouched.",
            engine: "Claude",
            preserve: ["Application Support/Claude/claude_desktop_config.json"]),
        .init(
            id: "chatgpt", name: "ChatGPT", englishName: "ChatGPT",
            ids: ["com.openai.chat", "com.openai.codex"],
            advice: "请先核实对话已同步。本地对话和 Codex 命令行数据会保留。",
            englishAdvice: "Verify chats are synced. Local chat storage and Codex CLI directories are preserved.",
            extraCaches: ["Caches/ChatGPTHelper"],
            preserve: ["Application Support/com.openai.chat"]),
        .init(
            id: "notion", name: "Notion", englishName: "Notion",
            ids: ["notion.id"],
            advice: "请在网页端核实最近编辑已同步。离线页面和本地设置会保留。",
            englishAdvice: "Confirm recent edits are synced online. Offline pages and local settings are preserved.",
            engine: "Notion",
            extraCaches: ["Application Support/Caches/notion-updater"], logs: ["Notion"]),
        .init(
            id: "slack", name: "Slack", englishName: "Slack",
            ids: ["com.tinyspeck.slackmacgap"],
            advice: "保留本地工作区和沙盒数据。卸载前请确认可重新登录工作区。",
            englishAdvice: "Local workspace state and sandbox data are preserved. Ensure you can re-authenticate before uninstalling.",
            engine: "Slack", logs: ["Slack"]),
        .init(
            id: "discord", name: "Discord", englishName: "Discord",
            ids: ["com.hnc.Discord"],
            advice: "本地设置和登录数据会保留，旧更新器缓存单独列出。",
            englishAdvice: "Local settings and login tokens are preserved; updater caches are listed separately.",
            engine: "discord",
            extraCaches: ["Caches/com.discord.discord.ShipIt"]),
        .init(
            id: "obsidian", name: "Obsidian", englishName: "Obsidian",
            ids: ["md.obsidian"],
            advice: "只检查应用缓存。不会扫描笔记库或其中的 .obsidian 配置。",
            englishAdvice: "Only checks Electron app caches. Your markdown vaults and .obsidian settings are never touched.",
            engine: "obsidian"),
        .init(
            id: "figma", name: "Figma", englishName: "Figma",
            ids: ["com.figma.Desktop"],
            advice: "请先同步草稿并退出 FigmaAgent。保留字体助手和本地文档。",
            englishAdvice: "Sync drafts and quit FigmaAgent first. Font helper and local documents are preserved.",
            engine: "Figma",
            extraCaches: ["Caches/com.figma.agent"]),
        .init(
            id: "chrome", name: "Google Chrome", englishName: "Google Chrome",
            ids: ["com.google.Chrome"],
            advice: "个人资料、书签、密码和其他 Google 软件共用的更新服务会保留。",
            englishAdvice: "Profiles, bookmarks, passwords, and shared Google updater services are preserved.",
            browser: "Google/Chrome", extraCaches: ["Caches/Google/Chrome"]),
        .init(
            id: "microsoft-edge", name: "Microsoft Edge", englishName: "Microsoft Edge",
            ids: ["com.microsoft.edgemac"],
            advice: "收藏夹、密码、扩展和其他 Microsoft 软件的数据会保留。",
            englishAdvice: "Favorites, passwords, extensions, and shared Microsoft folders are preserved.",
            browser: "Microsoft Edge", extraCaches: ["Caches/Microsoft Edge"]),
        .init(
            id: "brave", name: "Brave", englishName: "Brave",
            ids: ["com.brave.Browser"],
            advice: "先备份钱包恢复信息。保留个人资料、钱包和奖励数据。",
            englishAdvice: "Back up wallet recovery phrases first. Profiles, wallet, and rewards data are preserved.",
            browser: "BraveSoftware/Brave-Browser", extraCaches: ["Caches/BraveSoftware/Brave-Browser"]),
        .init(
            id: "arc", name: "Arc", englishName: "Arc",
            ids: ["company.thebrowser.Browser"],
            advice: "请另行备份侧边栏、扩展和密码。个人资料不会当作缓存处理。",
            englishAdvice: "Back up spaces, extensions, and passwords separately. User profiles are never treated as caches.",
            browser: "Arc/User Data", extraCaches: ["Caches/Arc", "Caches/CloudKit/company.thebrowser.Browser"]),
        .init(
            id: "firefox", name: "Firefox", englishName: "Firefox",
            ids: ["org.mozilla.firefox"],
            advice: "保留书签、扩展、密码和 Mozilla 共用目录。",
            englishAdvice: "Bookmarks, extensions, passwords, and shared Mozilla directories are preserved.",
            extraCaches: ["Caches/Firefox", "Caches/Mozilla/updates/Applications/Firefox"],
            preserve: ["Application Support/Firefox/Profiles"]),
        .init(
            id: "wechat", name: "微信", englishName: "WeChat",
            ids: ["com.tencent.xinWeChat"],
            advice: "微信 4 只检查各账号的缓存和头像。聊天数据库、收到的文件和媒体会保留。请先验证聊天备份。",
            englishAdvice: "Only inspects per-account cache and avatar temp folders. Chat databases, attachments, and media stay protected."),
        .init(
            id: "spotify", name: "Spotify", englishName: "Spotify",
            ids: ["com.spotify.client"],
            advice: "离线歌曲和播客位于支持目录，重装后可能需要重新下载。",
            englishAdvice: "Offline tracks and podcasts live in Application Support and would need re-downloading if removed.",
            extraCaches: ["Caches/com.spotify.client.helper"], preserve: ["Application Support/Spotify"]),
        .init(
            id: "ollama", name: "Ollama", englishName: "Ollama",
            ids: ["com.electron.ollama", "com.ollama.ollama"],
            advice: "先停止推理服务。保留模型，不跟随 OLLAMA_MODELS 到其他目录。",
            englishAdvice: "Stop the inference daemon first. Local model weights are kept read-only.",
            preserve: [".ollama/models"]),
        .init(
            id: "lm-studio", name: "LM Studio", englishName: "LM Studio",
            ids: ["ai.elementlabs.lmstudio"],
            advice: "先关闭推理服务。保留模型与自定义存储位置。",
            englishAdvice: "Stop the local server first. Downloaded models and custom model folders stay protected.",
            preserve: [".lmstudio/models"]),
        .init(
            id: "telegram", name: "Telegram", englishName: "Telegram",
            ids: ["ru.keepcoder.Telegram"],
            advice: "先核实本地下载和私密聊天。保留沙盒和共享容器。",
            englishAdvice: "Verify local downloads and secret chats before uninstalling. Sandbox containers are preserved."),
        .init(
            id: "1password", name: "1Password", englishName: "1Password",
            ids: ["com.1password.1password", "com.agilebits.onepassword7"],
            advice: "先在其他设备验证可访问保险库。密钥、共享数据和沙盒均保留。",
            englishAdvice: "Confirm vault access on another device first. Keys, shared containers, and vaults stay protected.",
            logs: ["1Password"]),
        .init(
            id: "docker", name: "Docker Desktop", englishName: "Docker Desktop",
            ids: ["com.docker.docker"],
            advice: "先备份并验证数据卷和镜像。请打开 Docker Desktop，在 Troubleshoot 中使用 Uninstall。保留共享 CLI 配置。",
            englishAdvice: "Back up volumes and images first, then run Uninstall from Docker Desktop → Troubleshoot.",
            vendor: true),
        .init(
            id: "zoom", name: "Zoom", englishName: "Zoom",
            ids: ["us.zoom.xos"],
            advice: "请先备份本地录像，再打开 Zoom，在应用菜单中选择卸载，以一并处理系统辅助工具。",
            englishAdvice: "Back up local recordings first, then use Zoom's built-in Uninstall menu item to remove helpers cleanly.",
            vendor: true),
    ]

    static func match(_ id: String) -> Self? { catalog.first { $0.ids.contains(id) } }

    /// Standard Chromium / Electron cache subdirectories that can be rebuilt safely.
    static let commonCaches = ["Cache", "Code Cache", "GPUCache", "DawnGraphiteCache", "DawnWebGPUCache"]

    /// macOS apps and runtimes known to store live offline media, indexes, or toolchain state inside ~/Library/Caches.
    private static let offlineMediaCaches: Set<String> = ["com.spotify.client"]
    private static let developerRuntimeCaches: Set<String> = ["deno", "typescript"]
    private static let activeAppStateCaches: Set<String> = [
        "com.raycast.macos", "mullvadbrowser", "buzz", "mbx", "com.ardia.browser",
    ]
    static let retainedCacheRoots: Set<String> =
        offlineMediaCaches.union(developerRuntimeCaches).union(activeAppStateCaches)

    static func retainCache(_ relative: String) -> Bool {
        let parts = relative.lowercased().split(separator: "/")
        guard parts.count >= 3, parts[0] == "library", parts[1] == "caches" else { return false }
        return retainedCacheRoots.contains(String(parts[2]))
            || (parts[2] == "homebrew" && (parts.count < 4 || parts[3] != "downloads"))
    }

    /// Multi-app vendor parent containers under ~/Library/Caches that must never be deleted wholesale.
    static let sharedParents: Set<String> = [
        "google", "mozilla", "bravesoftware", "cloudkit", "microsoft", "adobe", "com.apple.cloudkit",
        "com.apple.bird",
    ]

    /// All relative paths below are statically compiled into the app with no remote scripts or wildcards.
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
                    let shaders = id == "chrome" ? ["DawnCache", "GrShaderCache", "GraphiteDawnCache"] : []
                    paths += (Self.commonCaches + shaders).map { "Application Support/\(browser)/\(name)/\($0)" }
                }
                if id == "chrome" {
                    paths += ["ShaderCache", "GrShaderCache", "GraphiteDawnCache"].map {
                        "Application Support/\(browser)/\($0)"
                    }
                }
            }
        }
        if id == "wechat" {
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
            for path in rule.preserve { check(path, .keep, rule.localizedAdvice) }
        }
        return found
    }
}
