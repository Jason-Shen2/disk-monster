import SwiftUI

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
        RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
            .fill(Color(hex: 0xFBF9F3))
            .frame(width: size, height: size)
            .overlay {
                Image(nsImage: Self.icon).resizable().frame(width: size * 1.06, height: size * 1.06)
            }
            .clipShape(RoundedRectangle(cornerRadius: size * 0.24, style: .continuous))
    }
}

struct Primary: ButtonStyle {
    var accent: Color = MonsterTheme.amber
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(Color(hex: 0x101318))
            .padding(.horizontal, 22)
            .frame(minWidth: 168, minHeight: 38)
            .background(accent, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .shadow(color: accent.opacity(0.28), radius: 12, y: 4)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
    }
}

struct SecondaryActionStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12.5, weight: .medium))
            .foregroundStyle(.primary)
            .padding(.horizontal, 16)
            .frame(minHeight: 36)
            .background(MonsterTheme.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(MonsterTheme.border, lineWidth: 1)
            )
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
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
    var close: (() -> Void)? = nil
    var body: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 20, weight: .semibold))
                Text(subtitle).font(.system(size: 11.5)).foregroundStyle(.secondary)
            }
            Spacer()
            if let close {
                Close(action: close)
            }
        }
        .padding(.horizontal, 22)
        .padding(.top, 20)
        .padding(.bottom, 12)
    }
}

struct Busy: View {
    @ObservedObject var scan: Scan
    var body: some View {
        VStack(spacing: 16) {
            MonsterMascot(mood: .scanning, size: 92, active: true)
            ProgressView().controlSize(.small)
            Text(scan.progress ?? "").lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
            Button(L10n.tr("clean.action.cancel")) { scan.cancel() }
                .buttonStyle(SecondaryActionStyle())
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct AboutView: View {
    @EnvironmentObject var state: Workspace
    @EnvironmentObject var l10n: LocalizationStore
    @ObservedObject private var updater = AppUpdater.shared
    @Environment(\.dismiss) var dismiss

    var body: some View {
        VStack(spacing: 16) {
            HStack(alignment: .top, spacing: 14) {
                MonsterMascot(mood: .ready, size: 68)
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Text(L10n.tr("app.name")).font(.system(size: 24, weight: .bold, design: .rounded))
                    }
                    if let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String {
                        Text("\(L10n.tr("app.subtitle")) · v\(version)").foregroundStyle(.secondary)
                    } else {
                        Text(L10n.tr("app.subtitle")).foregroundStyle(.secondary)
                    }
                    Text(L10n.tr("app.tagline")).font(.caption).foregroundStyle(.secondary)
                    Link(L10n.tr("about.source"), destination: URL(string: "https://github.com/Jason-Shen2/disk-monster")!)
                        .font(.caption)
                }
                Spacer()
                Close { dismiss() }
            }

            Divider()

            VStack(spacing: 8) {
                ForEach(Page.allCases) { page in
                    Button {
                        state.navigate(page)
                        dismiss()
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: page.symbol)
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(page.tint)
                                .frame(width: 30, height: 30)
                                .background(page.tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 8))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(page.label).font(.subheadline.weight(.semibold))
                                Text(page.hint).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary)
                        }
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(MonsterTheme.card, in: RoundedRectangle(cornerRadius: 9))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(L10n.tr("about.built_with")).font(.caption).foregroundStyle(.secondary)
                Text(L10n.tr("about.safety_note")).font(.caption2).foregroundStyle(.tertiary)
                updateStatusRow
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack {
                SettingsLink { Label(L10n.tr("sidebar.settings"), systemImage: "gearshape") }
                Button(L10n.tr("updater.button")) {
                    Task { await updater.check() }
                }
                .disabled(updater.state == .checking)
                Spacer()
                RuleCatalogButton()
            }
        }
        .padding(26)
        .frame(width: 490)
        .background(MonsterTheme.canvas)
    }

    @ViewBuilder
    private var updateStatusRow: some View {
        switch updater.state {
        case .idle:
            EmptyView()
        case .checking:
            Text(L10n.tr("updater.checking")).font(.caption2).foregroundStyle(.secondary)
        case .upToDate(let current):
            Text(L10n.tr("updater.up_to_date", current)).font(.caption2).foregroundStyle(MonsterTheme.mint)
        case .available(let info):
            HStack(spacing: 8) {
                Text(L10n.tr("updater.available", info.version)).font(.caption2).foregroundStyle(MonsterTheme.amber)
                if let url = info.downloadURL {
                    Link(L10n.tr("updater.download"), destination: url).font(.caption2)
                }
            }
        case .unconfigured:
            Text(L10n.tr("updater.unconfigured")).font(.caption2).foregroundStyle(.tertiary)
        case .failed(let message):
            Text(L10n.tr("updater.failed", message)).font(.caption2).foregroundStyle(MonsterTheme.coral)
        }
    }
}

struct Preferences: View {
    @AppStorage("menu") var menu = true
    @EnvironmentObject var state: Workspace
    @EnvironmentObject var l10n: LocalizationStore

    var body: some View {
        TabView {
            Form {
                Section(L10n.tr("lang.section")) {
                    Picker(L10n.tr("lang.picker"), selection: $l10n.languageRaw) {
                        ForEach(AppLanguage.allCases) { lang in
                            Text(lang.label).tag(lang.rawValue)
                        }
                    }
                }
                Section(L10n.tr("prefs.display.section")) {
                    Toggle(L10n.tr("prefs.display.menubar"), isOn: $menu)
                    if menu { BarPreferences() }
                }
            }
            .formStyle(.grouped)
            .tabItem { Label(L10n.tr("prefs.tab.general"), systemImage: "gearshape") }

            Form {
                Section(L10n.tr("prefs.tab.protection")) {
                    if state.protected.isEmpty {
                        Text(L10n.tr("prefs.protection.empty")).foregroundStyle(.secondary)
                    }
                    ForEach(state.protected, id: \.self) { path in
                        HStack {
                            Text(URL(fileURLWithPath: path).short).lineLimit(1).truncationMode(.middle).help(path)
                            Spacer()
                            Button(L10n.tr("prefs.protection.remove")) { state.protected.removeAll { $0 == path } }
                        }
                    }
                    Button(L10n.tr("prefs.protection.add")) {
                        let dialog = NSOpenPanel()
                        dialog.canChooseDirectories = true
                        dialog.allowsMultipleSelection = true
                        if dialog.runModal() == .OK {
                            for url in dialog.urls where !state.protected.contains(url.path) { state.protect(url) }
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .tabItem { Label(L10n.tr("prefs.tab.protection"), systemImage: "shield") }

            LegalView()
                .tabItem { Label(L10n.tr("prefs.tab.legal"), systemImage: "doc.text") }
        }
        .frame(width: 580, height: 480)
    }
}

struct ConfirmTrash: View {
    @EnvironmentObject var state: Workspace
    @State private var active = Set<String>()
    var chosen: [Entry] { state.pending.filter { active.contains($0.id) } }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L10n.tr("trash.confirm.title")).font(.title2.bold())
            Text(L10n.tr("trash.confirm.subtitle")).foregroundStyle(.secondary)
            List(state.pending) { entry in
                HStack {
                    Toggle(
                        "",
                        isOn: Binding(
                            get: { active.contains(entry.id) },
                            set: { if $0 { active.insert(entry.id) } else { active.remove(entry.id) } })
                    ).labelsHidden()
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.url.short).font(.system(size: 11, design: .monospaced)).lineLimit(1).truncationMode(
                            .middle)
                        if !entry.hint.isEmpty { Text(entry.hint).font(.caption).foregroundStyle(.secondary) }
                    }
                    Spacer()
                    Text(bytes(entry.size)).monospacedDigit()
                }
            }.frame(height: 300)
            HStack {
                Text(L10n.tr("trash.confirm.summary", chosen.count, bytes(chosen.reduce(0) { $0 + $1.size })))
                Spacer()
                Button(L10n.tr("trash.confirm.cancel")) { state.pending = [] }.keyboardShortcut(.cancelAction)
                Button(L10n.tr("trash.confirm.action")) {
                    state.pending = chosen
                    state.remove()
                }
                .buttonStyle(.borderedProminent).disabled(chosen.isEmpty || state.removing)
            }
        }.padding(22).frame(width: 580).onAppear { active = Set(state.pending.map(\.id)) }
    }
}
