import AppKit
import DiskKeeperCore
import SwiftUI

/// 菜单栏里的那一小块：剩余空间。
struct MenuBarLabel: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: isLow ? "externaldrive.fill.badge.exclamationmark" : "internaldrive")
            if let space = model.space {
                Text(Self.short(space.availableForImportantUsage))
            }
        }
        .task {
            // 菜单栏标签一直在，借它的 openWindow 给"点通知打开主窗口"用
            model.openMainWindow = { openWindow(id: "main") }
            model.startBackgroundWork()
        }
    }

    private var isLow: Bool {
        (model.space?.availableForImportantUsage ?? .max) < Int64(model.lowSpaceThresholdGB) * 1_000_000_000
    }

    /// 菜单栏要短："133G"。
    static func short(_ bytes: Int64) -> String {
        let gb = Double(bytes) / 1e9
        return gb >= 10 ? "\(Int(gb))G" : String(format: "%.1fG", gb)
    }
}

/// 点开菜单栏图标后的面板。
struct MenuBarPanel: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let space = model.space {
                HStack(alignment: .firstTextBaseline) {
                    Text(Bytes.format(space.availableForImportantUsage))
                        .font(.system(size: 28, weight: .bold, design: .rounded))
                    Text(L("可用", "free")).foregroundStyle(.secondary)
                    Spacer()
                    Text(L("共 \(Bytes.format(space.total))", "of \(Bytes.format(space.total))"))
                        .font(.caption).foregroundStyle(.secondary)
                }
                DiskBar(space: space).frame(height: 6)
            }
            ForecastLine().font(.callout)

            Divider()
            SystemLoadSection().font(.callout)

            if !model.topGrowth.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text(L("本周增长最多", "Grew most this week")).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    ForEach(model.topGrowth.prefix(3), id: \.path) { change in
                        HStack {
                            Text(PathNames.display(change.path, home: model.home)).lineLimit(1).truncationMode(.middle)
                            Spacer()
                            Text("+" + Bytes.format(change.delta)).monospacedDigit().foregroundStyle(.orange)
                        }
                        .font(.callout)
                    }
                }
            }

            Divider()
            if model.safeBytes > 0 {
                Button {
                    open()
                    model.showSmartClean = true
                } label: {
                    Label(L("智能清理 \(Bytes.format(model.safeBytes))", "Smart Clean \(Bytes.format(model.safeBytes))"),
                          systemImage: "sparkles")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            }
            if let release = model.updater.visibleUpdate {
                Button {
                    model.updater.present(release)
                } label: {
                    Label(L("新版本 \(release.version.description) 可用", "Version \(release.version.description) available"),
                          systemImage: "arrow.down.circle")
                }
                .buttonStyle(.borderless)
            }
            HStack {
                Button(L("打开磁盘管家", "Open DiskKeeper")) { open() }
                Spacer()
                Button(L("退出", "Quit")) { NSApp.terminate(nil) }
            }
            .buttonStyle(.borderless)
        }
        .padding(16)
        .frame(width: 300)
        .onAppear { SetappSupport.userInteracted() }
    }

    private func open() {
        NSApp.setActivationPolicy(.regular)
        openWindow(id: "main")
        NSApp.activate()
        if model.reports.isEmpty { model.scan() }
    }
}

/// 面板里的 CPU / 负载 / 内存 / 交换空间（ADR 0008、0010）。只在面板打开时每 2 秒读一次，关掉面板 .task 取消，不常驻采样。
struct SystemLoadSection: View {
    @State private var lastTicks: SystemLoad.CPUTicks?
    @State private var cpuHistory: [Double] = []
    @State private var load: SystemLoad.LoadAverage?
    @State private var loadHistory: [Double] = []
    @State private var memory: SystemLoad.Memory?
    @State private var swap: SystemLoad.Swap?

    private static let historyLength = 30

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label("CPU", systemImage: "cpu")
                Spacer()
                Sparkline(values: cpuHistory)
                    .stroke(Color.accentColor, lineWidth: 1.2)
                    .frame(width: 70, height: 14)
                Text(cpuHistory.last.map { "\(Int(($0 * 100).rounded()))%" } ?? "—")
                    .monospacedDigit()
                    .frame(width: 40, alignment: .trailing)
            }
            loadRow
            HStack {
                Label(L("内存", "Memory"), systemImage: "memorychip")
                Spacer()
                if let memory {
                    if let pressure = memory.pressure {
                        Text(pressureText(pressure)).font(.caption).foregroundStyle(color(pressure.severity))
                    }
                    Text(String(format: "%.1f / %.0f GB",
                                SystemLoad.gigabytes(memory.used), SystemLoad.gigabytes(memory.total)))
                        .monospacedDigit()
                } else {
                    Text("—")
                }
            }
            swapRow
        }
        .task {
            lastTicks = SystemLoad.readCPUTicks()
            memory = SystemLoad.readMemory()
            swap = SystemLoad.readSwap()
            appendLoad()
            // 第一次隔 0.5 秒就出 CPU 数，之后每 2 秒
            var interval = Duration.milliseconds(500)
            while !Task.isCancelled {
                try? await Task.sleep(for: interval)
                interval = .seconds(2)
                sample()
            }
        }
    }

    /// 负载 = 1 分钟负载平均值 ÷ 核心数（1× 表示每个核心刚好排着一个线程）。
    /// 负载平均值把卡在磁盘 I/O、换页上的线程也算进去，CPU 没满时也能看出机器在排队。
    private var loadRow: some View {
        let severity = load.map { SystemLoad.loadSeverity($0, cores: SystemLoad.coreCount) } ?? .normal
        // 折线以"核心数的 2 倍"为满格，超过的话按历史最大值缩放，免得顶到头后看不出起伏
        let scale = max(2, loadHistory.max() ?? 2)
        return VStack(alignment: .leading, spacing: 2) {
            HStack {
                Label(L("负载", "Load"), systemImage: "gauge.with.dots.needle.50percent")
                Spacer()
                if severity != .normal {
                    Text(severityText(severity)).font(.caption).foregroundStyle(color(severity))
                }
                Sparkline(values: loadHistory.map { $0 / scale })
                    .stroke(severity == .normal ? Color.accentColor : color(severity), lineWidth: 1.2)
                    .frame(width: 70, height: 14)
                Text(loadHistory.last.map { String(format: "%.1f×", $0) } ?? "—")
                    .monospacedDigit()
                    .foregroundStyle(severity == .normal ? Color.primary : color(severity))
                    .frame(width: 48, alignment: .trailing)
            }
            if let load {
                let one = String(format: "%.1f", load.one), five = String(format: "%.1f", load.five)
                let fifteen = String(format: "%.1f", load.fifteen), cores = SystemLoad.coreCount
                Text(L("1 / 5 / 15 分钟：\(one) / \(five) / \(fifteen)，\(cores) 核",
                       "1 / 5 / 15 min: \(one) / \(five) / \(fifteen), \(cores) cores"))
                    .font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
        }
    }

    /// 交换空间只展示"已用"：macOS 的交换文件按需增减，总量不是固定容量。
    /// 内存压力显示正常时，交换空间已经很大，照样会卡。
    private var swapRow: some View {
        let severity = swap.map {
            SystemLoad.swapSeverity(used: $0.used, physicalMemory: Int64(clamping: ProcessInfo.processInfo.physicalMemory))
        } ?? .normal
        return HStack {
            Label(L("交换空间", "Swap"), systemImage: "arrow.left.arrow.right")
            Spacer()
            if let swap {
                if severity != .normal {
                    Text(severityText(severity)).font(.caption).foregroundStyle(color(severity))
                }
                let used = String(format: "%.1f", SystemLoad.gigabytes(swap.used))
                Text(L("已用 \(used) GB", "\(used) GB used"))
                    .monospacedDigit()
                    .foregroundStyle(severity == .normal ? Color.primary : color(severity))
            } else {
                Text("—")
            }
        }
    }

    private func appendLoad() {
        load = SystemLoad.readLoadAverage()
        guard let load else { return }
        loadHistory.append(SystemLoad.loadRatio(load, cores: SystemLoad.coreCount))
        if loadHistory.count > Self.historyLength { loadHistory.removeFirst(loadHistory.count - Self.historyLength) }
    }

    private func sample() {
        memory = SystemLoad.readMemory()
        swap = SystemLoad.readSwap()
        appendLoad()
        guard let ticks = SystemLoad.readCPUTicks() else { return }
        if let lastTicks, let usage = SystemLoad.cpuUsage(from: lastTicks, to: ticks) {
            cpuHistory.append(usage)
            if cpuHistory.count > Self.historyLength { cpuHistory.removeFirst(cpuHistory.count - Self.historyLength) }
        }
        lastTicks = ticks
    }

    private func pressureText(_ pressure: SystemLoad.Pressure) -> String {
        switch pressure {
        case .normal: L("压力正常", "Normal pressure")
        case .warning: L("压力偏高", "Elevated pressure")
        case .critical: L("压力很高", "High pressure")
        }
    }

    private func severityText(_ severity: SystemLoad.Severity) -> String {
        switch severity {
        case .normal: ""
        case .warning: L("偏高", "Elevated")
        case .critical: L("很高", "High")
        }
    }

    private func color(_ severity: SystemLoad.Severity) -> Color {
        switch severity {
        case .normal: .secondary
        case .warning: .orange
        case .critical: .red
        }
    }
}

/// 0…1 的折线，横向铺满，最新的在右边。
struct Sparkline: Shape {
    var values: [Double]

    func path(in rect: CGRect) -> Path {
        var path = Path()
        guard values.count > 1 else { return path }
        let step = rect.width / CGFloat(values.count - 1)
        for (index, value) in values.enumerated() {
            let point = CGPoint(x: rect.minX + CGFloat(index) * step,
                                y: rect.maxY - CGFloat(min(max(value, 0), 1)) * rect.height)
            index == 0 ? path.move(to: point) : path.addLine(to: point)
        }
        return path
    }
}

/// "约 N 天后低于 30 GB" / "还在收集数据"。
struct ForecastLine: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let forecast = model.forecast {
            if let days = forecast.daysUntilThreshold {
                let threshold = Bytes.format(Int64(model.lowSpaceThresholdGB) * 1_000_000_000)
                // days == 0 才是已经低于（forecast 里 max(0, …)）；0 到 1 之间是"一天之内"，不能说已低于。
                Label(days <= 0
                      ? L("已低于 \(threshold)", "Below \(threshold) now")
                      : days < 1
                      ? L("按现在的速度，1 天内低于 \(threshold)", "At this pace, below \(threshold) within a day")
                      : L("按现在的速度，约 \(Int(days.rounded())) 天后低于 \(threshold)",
                          "At this pace, below \(threshold) in about \(Int(days.rounded())) days"),
                      systemImage: "chart.line.downtrend.xyaxis")
                    .foregroundStyle(days < 14 ? .orange : .secondary)
                Text(L("每天约用掉 \(Bytes.format(Int64(forecast.bytesPerDay)))",
                       "Using about \(Bytes.format(Int64(forecast.bytesPerDay))) a day"))
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Label(L("最近空间稳定，没有在减少", "Space has been stable lately"), systemImage: "checkmark.circle")
                    .foregroundStyle(.green)
            }
        } else {
            let remaining = max(1, Int((Growth.minimumSpanDays - model.trackedDays).rounded(.up)))
            Label(L("正在了解你的用量，约 \(remaining) 天后开始预测", "Learning your usage — forecast in about \(remaining) days"),
                  systemImage: "hourglass")
                .foregroundStyle(.secondary)
        }
    }
}

/// 路径的友好名字：Containers/<bundle id> → App 名，home → ~。
enum PathNames {
    static func display(_ path: String, home: String) -> String {
        let parts = path.split(separator: "/").map(String.init)
        if let index = parts.firstIndex(where: { $0 == "Containers" || $0 == "Group Containers" }), index + 1 < parts.count {
            let identifier = parts[index + 1]
            let bundleID = identifier.split(separator: ".").count > 3 && identifier.first?.isNumber == false
                ? identifier : identifier.split(separator: ".").dropFirst().joined(separator: ".")
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
                return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
            }
        }
        if let index = parts.firstIndex(of: "Application Support"), index + 1 < parts.count {
            return parts[index + 1]
        }
        return path.replacingOccurrences(of: home, with: "~")
    }
}
