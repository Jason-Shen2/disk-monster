import SwiftUI

struct MountedVolume: Identifiable {
    let url: URL
    let name: String
    let total: Int64
    let available: Int64
    let internalDrive: Bool
    let local: Bool
    let ejectable: Bool
    let identity: Identity?
    var canEject: Bool {
        local && ejectable && !internalDrive && identity != nil && url.path.hasPrefix("/Volumes/")
            && !home.inside(url)
    }
    var id: String { url.path }

    static func read() -> [Self] {
        let keys: Set<URLResourceKey> = [
            .volumeLocalizedNameKey, .volumeTotalCapacityKey, .volumeAvailableCapacityKey, .volumeIsInternalKey,
            .volumeIsLocalKey, .volumeIsBrowsableKey, .volumeIsEjectableKey,
        ]
        let urls =
            FileManager.default.mountedVolumeURLs(
                includingResourceValuesForKeys: Array(keys),
                options: [.skipHiddenVolumes]) ?? []
        var seen = Set<String>()
        return ([URL(fileURLWithPath: "/")] + urls).compactMap { url in
            guard seen.insert(url.path).inserted, let values = try? url.resourceValues(forKeys: keys),
                url.path == "/" || values.volumeIsBrowsable != false
            else { return nil }
            return Self(
                url: url, name: values.volumeLocalizedName ?? url.lastPathComponent,
                total: Int64(values.volumeTotalCapacity ?? 0),
                available: Int64(values.volumeAvailableCapacity ?? 0),
                internalDrive: values.volumeIsInternal == true, local: values.volumeIsLocal != false,
                ejectable: values.volumeIsEjectable == true,
                identity: values.volumeIsLocal == true ? Identity(url) : nil)
        }
    }
}

struct VolumePicker: View {
    let analyze: (URL) -> Void
    let chooseFolder: () -> Void
    @State private var volumes: [MountedVolume] = []
    @State private var loading = true
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("选择扫描位置").font(.title2.bold())
                Spacer()
                Close { dismiss() }
            }
            HStack {
                Button("个人文件夹") { open(home) }
                Button("其他文件夹…") {
                    dismiss()
                    DispatchQueue.main.async { chooseFolder() }
                }
                Spacer()
                if loading { ProgressView().controlSize(.small) }
                Button {
                    Task { await refresh() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .help("刷新磁盘").disabled(loading)
            }
            ScrollView {
                LazyVStack(spacing: 6) {
                    ForEach(volumes) { volume in
                        Button {
                            open(volume.url)
                        } label: {
                            HStack(spacing: 12) {
                                Image(
                                    systemName: volume.internalDrive
                                        ? "internaldrive" : volume.local ? "externaldrive" : "network")
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(volume.name).fontWeight(.medium)
                                    Text(volume.url.path == "/" ? "启动磁盘" : volume.url.path)
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if volume.total > 0 {
                                    VStack(alignment: .trailing, spacing: 4) {
                                        Text(bytes(volume.available) + " 可用").monospacedDigit()
                                        ProgressView(
                                            value: max(
                                                0, min(1, 1 - Double(volume.available) / Double(volume.total)))
                                        )
                                        .frame(width: 95)
                                        .accessibilityHidden(true)
                                    }
                                }
                                Image(systemName: "chevron.right").font(.caption)
                            }.padding(10).contentShape(Rectangle()).panel()
                        }.buttonStyle(.plain).accessibilityLabel(volume.name)
                            .accessibilityValue(volume.url.path == "/" ? "启动磁盘" : volume.url.path)
                    }
                }
            }.frame(height: 245)
        }.padding(22).frame(width: 470)
            .task { await refresh() }
    }

    private func open(_ url: URL) {
        dismiss()
        analyze(url)
    }

    private func refresh() async {
        loading = true
        volumes = await Task.detached(priority: .utility) { MountedVolume.read() }.value
        loading = false
    }
}
