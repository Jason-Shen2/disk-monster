import SwiftUI

struct LegalView: View {
    @EnvironmentObject var l10n: LocalizationStore
    @State private var tab = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("", selection: $tab) {
                Text(L10n.tr("legal.tab.privacy")).tag(0)
                Text(L10n.tr("legal.tab.opensource")).tag(1)
            }
            .labelsHidden()
            .pickerStyle(.segmented)

            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    Text(tab == 0 ? privacyText : L10n.tr("legal.opensource.summary"))
                        .foregroundStyle(.secondary)
                        .lineSpacing(4)
                        .textSelection(.enabled)
                    if tab == 1 {
                        Link("GNU GPL v3.0", destination: URL(
                            string: "https://github.com/Jason-Shen2/disk-monster/blob/main/LICENSE")!)
                        Link("Mole", destination: URL(string: "https://github.com/tw93/Mole")!)
                    }
                }
                .font(.system(size: 12))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
            }
            .background(MonsterTheme.card, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(MonsterTheme.border, lineWidth: 1))
        }
        .padding(18)
    }

    private var privacyText: String {
        if L10n.isEnglish {
            return """
            Disk Monster Privacy Policy

            1. Local-First Processing
            Disk scanning, file size analysis, app leftover detection, system maintenance checks, and hardware telemetry run entirely on your Mac. Disk Monster does not upload your file contents, directory listings, chat histories, or process names to any remote server.

            2. Optional Local Storage
            - Space Map caches recent directory metadata under ~/Library/Caches/local.diskmonster.app/Analysis.
            - If you opt in to 30-day per-process network traffic history, aggregated minute-level counters are stored locally in ~/Library/Application Support/local.diskmonster.app/Traffic.sqlite and can be cleared anytime.
            - Database vacuum backups are stored locally in ~/Library/Application Support/local.diskmonster.app/Database Backups.

            3. Optional Network Requests
            Network access is triggered by actions such as checking for updates, running a speed test, or opening an external link.
            - Checking for third-party app updates (HTTPS Sparkle feeds or local Homebrew CLI) or Disk Monster app updates (Appcast URL).
            - Running a network speed test via macOS system tools.

            """
        }
        return """
        Disk Monster 隐私政策

        1. 本地优先处理
        磁盘扫描、空间占用分析、应用残留检测、系统维护巡检与硬件遥测全部在您的 Mac 本地执行。Disk Monster 不会向任何远程服务器上传您的文件内容、目录清单、聊天记录或进程列表。

        2. 可选的本机数据存储
        - 空间分析会在 ~/Library/Caches/local.diskmonster.app/Analysis 缓存最近目录的元数据以加速二次打开。
        - 仅在您主动开启“网络流量历史”后，应用才会按分钟汇总进程流量并保存在本机 ~/Library/Application Support/local.diskmonster.app/Traffic.sqlite（最多保留 30 天，随时可一键清空）。
        - 执行邮件/信息 SQLite 数据库整理前，备份会保存在本机 ~/Library/Application Support/local.diskmonster.app/Database Backups。

        3. 按需访问网络
        - 检查第三方软件更新（HTTPS Sparkle 源或本机 Homebrew）或检查 Disk Monster 自身版本更新。
        - 主动发起 macOS 系统网络测速或打开外部链接。

        """
    }
}
