import SwiftUI

struct Landing: View {
    @EnvironmentObject var state: Workspace
    @ObservedObject var scan: Scan
    var body: some View {
        GeometryReader { geo in
            let h = geo.size.height
            let busy = scan.busy
            let done = scan.finished
            Globe(.clean, size: min(300, h * 0.316), spinning: busy)
                .position(x: geo.size.width / 2, y: h * 0.443)
            VStack(spacing: 9) {
                if busy {
                    ProgressView().controlSize(.small)
                    Text(scan.progress ?? "").lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                } else if done {
                    Text("共 " + bytes(scan.total)).font(.system(size: 24, weight: .semibold)).monospacedDigit()
                    HStack(spacing: 5) {
                        Text("\(scan.entries.count) 项 \(Set(scan.entries.map(\.group)).count) 类 ·").foregroundStyle(
                            .secondary)
                        Button("重新扫描") { scan.start(.clean) }.buttonStyle(.plain).foregroundStyle(Page.clean.tint)
                    }.font(.system(size: 11))
                } else {
                    Text("扫描缓存与日志，找回磁盘空间")
                        .font(.custom("Songti SC", size: 15)).tracking(1.2).foregroundStyle(.white.opacity(0.86))
                }
            }.frame(maxWidth: 420).position(x: geo.size.width / 2, y: h * 0.731)
            Button(busy ? "取消扫描" : done ? "查看结果" : "扫描 Mac") {
                if busy {
                    scan.cancel()
                } else if done {
                    state.details = true
                } else {
                    scan.start(.clean)
                }
            }.buttonStyle(Primary()).position(x: geo.size.width / 2, y: h * 0.816)
        }
    }
}

struct Results: View {
    @EnvironmentObject var state: Workspace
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
                title: isAI ? "AI 清理与维护" : "扫描结果",
                subtitle: "\(scan.entries.count) 项   ·   共 \(bytes(scan.total))   ·   仅统计可读取的内容"
            ) { state.navigate(.clean) }
            if scan.busy {
                Busy(scan: scan)
            } else {
                HStack {
                    TextField("搜索名称或路径", text: $query).textFieldStyle(.roundedBorder).frame(width: 210)
                    Button {
                        refresh()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }.buttonStyle(.plain).help("重新扫描")
                    Spacer()
                    if isAI {
                        Menu("会话保留期") {
                            Picker("Codex", selection: $codexDays) { retentionOptions(codexDays) }
                            Picker("Claude Code", selection: $claudeDays) { retentionOptions(claudeDays) }
                        }.fixedSize()
                        Button {
                            let report = filtered.map { "- \($0.group) | \(bytes($0.size)) | \($0.url.short)" }
                                .joined(separator: "\n")
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString("# AI 清理与维护\n\n" + report, forType: .string)
                        } label: {
                            Image(systemName: "document.on.document")
                        }
                        .help("复制当前清单").disabled(filtered.isEmpty)
                    } else {
                        Button("本地快照…") { advanced = true }
                    }
                    GuideButton()
                    SettingsLink { Label("保护清单", systemImage: "shield") }
                }.padding(.horizontal, 20).padding(.bottom, 10)
                if filtered.isEmpty {
                    ContentUnavailableView(
                        scan.finished ? "没有匹配的项目" : "扫描已取消", systemImage: "magnifyingglass",
                        description: Text("可以更改筛选条件或重新扫描。"))
                } else {
                    ScrollView {
                        LazyVStack(spacing: 12) {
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
                                                        ).font(.caption).foregroundStyle(.secondary)
                                                    }
                                                    Text(items.first?.hint ?? "").font(.caption).foregroundStyle(
                                                        .secondary)
                                                }
                                                Spacer()
                                                Text(bytes(total(group))).monospacedDigit()
                                                Image(systemName: open ? "chevron.up" : "chevron.down").font(
                                                    .caption)
                                            }.contentShape(Rectangle())
                                        }.buttonStyle(.plain)
                                    }.padding(14)
                                    if open {
                                        ForEach(items) { entry in
                                            Divider().padding(.horizontal, 12)
                                            EntryLine(entry: entry, selection: $scan.selected)
                                        }
                                    }
                                }.background(.white.opacity(0.047), in: RoundedRectangle(cornerRadius: 11))
                            }
                        }.padding(.horizontal, 20).padding(.vertical, 8)
                    }
                }
                HStack {
                    Text("已选 \(selected.count) 项")
                    if !selected.isEmpty {
                        Button("取消选择") { scan.selected = [] }.buttonStyle(.plain).foregroundStyle(state.page.tint)
                    }
                    Spacer()
                    Button("清理 · " + bytes(selected.reduce(0) { $0 + $1.size })) { state.pending = selected }
                        .buttonStyle(Primary()).disabled(selected.isEmpty).opacity(selected.isEmpty ? 0.5 : 1)
                }.padding(.horizontal, 20).frame(height: 68)
            }
        }.onAppear { if isAI && !scan.finished && !scan.busy { refresh() } }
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
