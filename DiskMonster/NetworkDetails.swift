import SwiftUI

struct ProcessTraffic: Identifiable {
    let id: pid_t
    let name: String
    let received: Int64
    let sent: Int64

    static func parse(_ output: String) -> [Self] {
        output.split(whereSeparator: \.isNewline).compactMap { line in
            let columns = line.split(separator: ",", omittingEmptySubsequences: false)
            guard columns.count >= 4,
                let received = Int64(columns[columns.count - 3].trimmingCharacters(in: .whitespaces)),
                let sent = Int64(columns[columns.count - 2].trimmingCharacters(in: .whitespaces)),
                received >= 0, sent >= 0
            else { return nil }
            let process = columns.dropLast(3).joined(separator: ",")
            guard let dot = process.lastIndex(of: "."),
                let pid = pid_t(process[process.index(after: dot)...]), pid > 0
            else { return nil }
            return Self(id: pid, name: String(process[..<dot]), received: received, sent: sent)
        }
    }

    static func rates(from older: [Self], to newer: [Self], elapsed: TimeInterval) -> [Self] {
        guard elapsed > 0 else { return [] }
        let baseline = Dictionary(older.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        return newer.compactMap { entry in
            guard let previous = baseline[entry.id], previous.name == entry.name,
                entry.received >= previous.received, entry.sent >= previous.sent
            else { return nil }
            // Network rates cannot exceed the byte counters during the one-second sampling interval.
            let interval = max(1, elapsed)
            let rx = Int64(clamping: UInt64(Double(entry.received - previous.received) / interval))
            let tx = Int64(clamping: UInt64(Double(entry.sent - previous.sent) / interval))
            guard rx > 0 || tx > 0 else { return nil }
            return Self(id: entry.id, name: entry.name, received: rx, sent: tx)
        }.sorted { UInt64($0.received) + UInt64($0.sent) > UInt64($1.received) + UInt64($1.sent) }
    }
}

struct NetworkMeter: View {
    let metric: Metric
    var small = false
    @State private var showing = false
    var body: some View {
        Button {
            showing.toggle()
        } label: {
            Meter(metric: metric, small: small)
        }
        .buttonStyle(.plain)
        .help("查看各进程网络流量")
        .popover(isPresented: $showing) { NetworkDetails() }
    }
}

private struct NetworkDetails: View {
    @State private var rows: [ProcessTraffic] = []
    @State private var loading = true
    @State private var error: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("进程网络流量").font(.headline)
                Spacer()
                if loading { ProgressView().controlSize(.small) }
            }
            if let error {
                Text(error).foregroundStyle(.secondary).textSelection(.enabled)
            } else if rows.isEmpty && !loading {
                Text("本次采样未发现持续传输的进程").foregroundStyle(.secondary)
            } else {
                ScrollView {
                    LazyVStack {
                        ForEach(rows) { row in
                            HStack {
                                Text(row.name).lineLimit(1).help("PID \(row.id)")
                                Spacer()
                                Text("↓ " + bytes(row.received) + "/s").frame(width: 98, alignment: .trailing)
                                Text("↑ " + bytes(row.sent) + "/s").frame(width: 98, alignment: .trailing)
                            }.monospacedDigit()
                        }
                    }
                }
            }
            Text("按进程汇总，包含本机、局域网和互联网连接。").font(.caption).foregroundStyle(.secondary)
        }.padding().frame(width: 410, height: 300)
            .task {
                let arguments = ["-n", "-P", "-L", "1", "-J", "bytes_in,bytes_out", "-x"]
                var previous: [ProcessTraffic] = []
                var lastTime = ProcessInfo.processInfo.systemUptime
                while !Task.isCancelled {
                    let result = await execute("/usr/bin/nettop", arguments, timeout: 8)
                    if Task.isCancelled { return }
                    guard result.code == 0 else {
                        error = result.output.isEmpty ? "macOS 无法读取进程流量" : result.output
                        loading = false
                        return
                    }
                    let reading = ProcessTraffic.parse(result.output)
                    let now = ProcessInfo.processInfo.systemUptime
                    if !previous.isEmpty {
                        rows = ProcessTraffic.rates(from: previous, to: reading, elapsed: now - lastTime)
                        loading = false
                    } else if reading.isEmpty {
                        loading = false
                    }
                    previous = reading
                    lastTime = now
                    do { try await Task.sleep(for: .seconds(2)) } catch { return }
                }
            }
    }
}

struct BatteryMeter: View {
    let metric: Metric
    let batteries: [AccessoryBattery]
    var small = false
    @State private var showing = false
    var body: some View {
        Button {
            showing.toggle()
        } label: {
            Meter(metric: metric, small: small)
        }
        .buttonStyle(.plain)
        .help("查看电源与配件")
        .popover(isPresented: $showing) {
            VStack(alignment: .leading, spacing: 10) {
                Text("电源与配件").font(.headline)
                LabeledContent("本机", value: metric.value + " · " + metric.note)
                ForEach(Array(batteries.enumerated()), id: \.offset) { _, battery in
                    LabeledContent(battery.name, value: "\(battery.percent) %")
                }
                if batteries.isEmpty {
                    Text("macOS 当前未报告外部配件电量。").font(.caption).foregroundStyle(.secondary)
                }
            }.padding().frame(width: 290)
        }
    }
}
