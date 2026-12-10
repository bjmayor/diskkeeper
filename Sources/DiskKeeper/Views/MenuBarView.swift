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
