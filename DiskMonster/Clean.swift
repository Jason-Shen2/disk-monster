import SwiftUI

struct Landing: View {
    @EnvironmentObject var state: Workspace
    @EnvironmentObject var l10n: LocalizationStore
    @ObservedObject var scan: Scan

    private var mood: MonsterMood {
        if scan.busy { return .scanning }
        if scan.finished && scan.total > 0 { return .hungry }
        return .ready
    }

    private var capabilities: [(String, String, Color)] {
        [
            ("internaldrive", L10n.tr("clean.chip.caches"), MonsterTheme.amber),
            ("hammer.fill", L10n.tr("clean.chip.dev"), MonsterTheme.sky),
            ("doc.text.magnifyingglass", L10n.tr("clean.chip.logs"), MonsterTheme.violet),
            ("shippingbox.fill", L10n.tr("clean.chip.installers"), MonsterTheme.coral),
            ("shield.checkered", L10n.tr("clean.chip.rules", AppRule.catalog.count), MonsterTheme.mint),
        ]
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 26) {
                // Hero workbench card
                VStack(spacing: 20) {
                    MonsterMascot(mood: mood, size: 136, active: scan.busy)

                    VStack(spacing: 8) {
                        if scan.busy {
                            Text(L10n.tr("monster.mood.scanning"))
                                .font(.system(size: 20, weight: .semibold, design: .rounded))
                            HStack(spacing: 8) {
                                ProgressView().controlSize(.small)
                                Text(scan.progress ?? "")
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                    .foregroundStyle(.secondary)
                            }
                            .font(.callout)
                        } else if scan.finished {
                            Text(L10n.tr("clean.summary.found", bytes(scan.total)))
                                .font(.system(size: 28, weight: .bold, design: .rounded))
                                .monospacedDigit()
                            Text(
                                L10n.tr(
                                    "clean.summary.meta",
                                    scan.entries.count,
                                    Set(scan.entries.map(\.group)).count
                                )
                            )
                            .font(.callout)
                            .foregroundStyle(.secondary)
                        } else {
                            Text(L10n.tr("clean.hero.title"))
                                .font(.system(size: 24, weight: .bold, design: .rounded))
                            Text(L10n.tr("clean.hero.subtitle"))
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                                .frame(maxWidth: 480)
                        }
                    }

                    HStack(spacing: 12) {
                        Button(
                            scan.busy
                                ? L10n.tr("clean.action.cancel")
                                : scan.finished
                                    ? L10n.tr("clean.action.review")
                                    : L10n.tr("clean.action.scan")
                        ) {
                            if scan.busy {
                                scan.cancel()
                            } else if scan.finished {
                                state.details = true
                            } else {
                                scan.start(.clean)
                            }
                        }
                        .buttonStyle(Primary(accent: scan.busy ? MonsterTheme.coral : MonsterTheme.amber))

                        if scan.finished && !scan.busy {
                            Button(L10n.tr("clean.action.rescan")) {
                                scan.start(.clean)
                            }
                            .buttonStyle(SecondaryActionStyle())
                        }
                    }
                }
                .padding(.vertical, 36)
                .padding(.horizontal, 28)
                .frame(maxWidth: 680)
                .background(MonsterTheme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(MonsterTheme.border, lineWidth: 1)
                )

                // Capability chips grid
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 180), spacing: 10)], spacing: 10) {
                    ForEach(capabilities.indices, id: \.self) { idx in
                        let item = capabilities[idx]
                        HStack(spacing: 10) {
                            Image(systemName: item.0)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(item.2)
                                .frame(width: 28, height: 28)
                                .background(item.2.opacity(0.14), in: RoundedRectangle(cornerRadius: 7))
                            Text(item.1)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .padding(10)
                        .background(MonsterTheme.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(MonsterTheme.border, lineWidth: 1)
                        )
                    }
                }
                .frame(maxWidth: 680)
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 28)
            .padding(.top, 56)
            .padding(.bottom, 32)
        }
    }
}

struct Results: View {
    @EnvironmentObject var state: Workspace
    @EnvironmentObject var l10n: LocalizationStore
    @ObservedObject var scan: Scan
    let isAI: Bool
    @AppStorage("historyDays") private var codexDays = 0
    @AppStorage("claudeHistoryDays") private var claudeDays = 0
    @State private var advanced = false
    @State private var expanded = Set<String>()
    @State private var query = ""

    var groups: [String] {
        let order = ["缓存与临时文件", "Codex 旧会话", "Claude Code 旧会话", "工作树（仅查看）", "工具与模型（仅查看）"]
        return Set(filtered.map(\.group)).sorted { a, b in
            if isAI { return (order.firstIndex(of: a) ?? 9) < (order.firstIndex(of: b) ?? 9) }
            return total(a) > total(b)
        }
    }

    var filtered: [Entry] {
        query.isEmpty
            ? scan.entries
            : scan.entries.filter {
                $0.url.path.localizedCaseInsensitiveContains(query) || $0.group.contains(query)
            }
    }

    func total(_ group: String) -> Int64 { filtered.filter { $0.group == group }.reduce(0) { $0 + $1.size } }

    var selected: [Entry] {
        scan.entries.filter { scan.selected.contains($0.id) && Safety.canTrash($0, protected: state.protected) }
    }

    func refresh() { scan.start(isAI ? .ai(codexDays, claude: claudeDays) : .clean) }

    var body: some View {
        VStack(spacing: 0) {
            Heading(
                title: isAI ? L10n.tr("results.ai.title") : L10n.tr("results.clean.title"),
                subtitle: L10n.tr("results.subtitle", scan.entries.count, bytes(scan.total)),
                close: isAI ? nil : { state.details = false }
            )
            if scan.busy {
                Busy(scan: scan)
            } else {
                HStack {
                    TextField(L10n.tr("results.search"), text: $query)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 220)
                    Button {
                        refresh()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .buttonStyle(.plain)
                    .help(L10n.tr("clean.action.rescan"))
                    Spacer()
                    if isAI {
                        Menu("会话保留期") {
                            Picker("Codex", selection: $codexDays) { retentionOptions(codexDays) }
                            Picker("Claude Code", selection: $claudeDays) { retentionOptions(claudeDays) }
                        }
                        .fixedSize()
                        Button {
                            let report = filtered.map { "- \($0.group) | \(bytes($0.size)) | \($0.url.short)" }
                                .joined(separator: "\n")
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString("# AI Workspace Cleanup\n\n" + report, forType: .string)
                        } label: {
                            Image(systemName: "document.on.document")
                        }
                        .help("复制当前清单")
                        .disabled(filtered.isEmpty)
                    } else {
                        Button(L10n.tr("results.snapshots")) { advanced = true }
                    }
                    RuleCatalogButton()
                    SettingsLink { Label(L10n.tr("results.protection"), systemImage: "shield") }
                }
                .padding(.horizontal, 22)
                .padding(.bottom, 10)

                if filtered.isEmpty {
                    ContentUnavailableView(
                        scan.finished ? L10n.tr("results.empty.title") : L10n.tr("results.cancelled.title"),
                        systemImage: "magnifyingglass",
                        description: Text(L10n.tr("results.empty.desc"))
                    )
                } else {
                    ScrollView {
                        LazyVStack(spacing: 10) {
                            ForEach(groups, id: \.self) { group in
                                let items = filtered.filter { $0.group == group }
                                let ids = Set(
                                    items.filter { Safety.canTrash($0, protected: state.protected) }.map(\.id))
                                let open = expanded.contains(group)
                                VStack(spacing: 0) {
                                    HStack(spacing: 12) {
                                        Toggle(
                                            "",
                                            isOn: Binding(
                                                get: { !ids.isEmpty && ids.isSubset(of: scan.selected) },
                                                set: {
                                                    if $0 {
                                                        scan.selected.formUnion(ids)
                                                    } else {
                                                        scan.selected.subtract(ids)
                                                    }
                                                })
                                        )
                                        .labelsHidden().disabled(ids.isEmpty).accessibilityLabel("选择\(group)")
                                        Button {
                                            if open { expanded.remove(group) } else { expanded.insert(group) }
                                        } label: {
                                            HStack {
                                                VStack(alignment: .leading, spacing: 3) {
                                                    HStack {
                                                        Text(group).fontWeight(.semibold)
                                                        Text(
                                                            "已选 \(ids.intersection(scan.selected).count) / \(items.count)"
                                                        )
                                                        .font(.caption)
                                                        .foregroundStyle(.secondary)
                                                    }
                                                    Text(items.first?.hint ?? "")
                                                        .font(.caption)
                                                        .foregroundStyle(.secondary)
                                                }
                                                Spacer()
                                                Text(bytes(total(group))).monospacedDigit()
                                                Image(systemName: open ? "chevron.up" : "chevron.down").font(.caption)
                                            }
                                            .contentShape(Rectangle())
                                        }
                                        .buttonStyle(.plain)
                                    }
                                    .padding(14)
                                    if open {
                                        ForEach(items) { entry in
                                            Divider().padding(.horizontal, 12)
                                            EntryLine(entry: entry, selection: $scan.selected)
                                        }
                                    }
                                }
                                .background(MonsterTheme.card, in: RoundedRectangle(cornerRadius: 11))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 11)
                                        .strokeBorder(MonsterTheme.border, lineWidth: 1)
                                )
                            }
                        }
                        .padding(.horizontal, 22)
                        .padding(.vertical, 8)
                    }
                }
                HStack {
                    Text(L10n.tr("results.selected", selected.count))
                    if !selected.isEmpty {
                        Button(L10n.tr("results.clear_selection")) { scan.selected = [] }
                            .buttonStyle(.plain)
                            .foregroundStyle(state.page.tint)
                    }
                    Spacer()
                    Button(L10n.tr("results.clean_button", bytes(selected.reduce(0) { $0 + $1.size }))) {
                        state.pending = selected
                    }
                    .buttonStyle(Primary(accent: isAI ? MonsterTheme.violet : MonsterTheme.amber))
                    .disabled(selected.isEmpty)
                    .opacity(selected.isEmpty ? 0.45 : 1)
                }
                .padding(.horizontal, 22)
                .frame(height: 66)
            }
        }
        .onAppear { if isAI && !scan.finished && !scan.busy { refresh() } }
        .onChange(of: codexDays) { if isAI { refresh() } }
        .onChange(of: claudeDays) { if isAI { refresh() } }
        .sheet(isPresented: $advanced) { AdvancedMaintenanceView(snapshotsOnly: true) }
    }

    @ViewBuilder private func retentionOptions(_ current: Int) -> some View {
        Text("不列出旧会话").tag(0)
        ForEach(Set([15, 30, 60, 90, 120, 180, 365, current]).filter { $0 > 0 }.sorted(), id: \.self) { days in
            Text("\(days) 天").tag(days)
        }
    }
}

struct EntryLine: View {
    @EnvironmentObject var state: Workspace
    let entry: Entry
    @Binding var selection: Set<String>
    var body: some View {
        HStack(spacing: 10) {
            Toggle(
                "",
                isOn: Binding(
                    get: { selection.contains(entry.id) && Safety.canTrash(entry, protected: state.protected) },
                    set: { if $0 { selection.insert(entry.id) } else { selection.remove(entry.id) } })
            )
            .labelsHidden().controlSize(.small).disabled(!Safety.canTrash(entry, protected: state.protected))
            .accessibilityLabel(entry.name)
            Text(entry.url.short).font(.system(size: 11, design: .monospaced)).lineLimit(1).truncationMode(.middle)
                .help(entry.hint.isEmpty ? entry.id : entry.id + "\n" + entry.hint)
            Spacer()
            if entry.policy?.locked == true { Image(systemName: "lock.fill").help("仅查看，无法通过此处移除") }
            if entry.skipped > 0 {
                Image(systemName: "exclamationmark.triangle").help("有 \(entry.skipped) 项不可读，大小为估计值")
            }
            Text(bytes(entry.size)).monospacedDigit()
            Button {
                state.preview = entry.url
            } label: {
                Image(systemName: "eye")
            }.help("快速预览")
            Button {
                entry.url.reveal()
            } label: {
                Image(systemName: "magnifyingglass")
            }.help("在访达中显示")
            Button {
                state.protect(entry.url)
            } label: {
                Image(systemName: Safety.protected(entry.url, by: state.protected) ? "shield.fill" : "shield")
            }
            .help(state.protected.contains(entry.id) ? "解除保护" : "加入保护清单")
        }.font(.system(size: 12)).buttonStyle(.plain).padding(.horizontal, 18).padding(.vertical, 8)
    }
}
