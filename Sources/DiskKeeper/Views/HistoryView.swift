import AppKit
import DiskKeeperCore
import SwiftUI

struct HistoryView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if model.history.isEmpty {
            ContentUnavailableView(L("还没有清理记录", "No cleanups yet"), systemImage: "clock")
        } else {
            List(model.history, id: \.date) { report in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(report.date.formatted(date: .abbreviated, time: .shortened)).font(.headline)
                        if let trigger = report.trigger.flatMap(AutoClean.Trigger.init(rawValue:)) {
                            Text(trigger.label)
                                .font(.caption).padding(.horizontal, 6).padding(.vertical, 2)
                                .background(.tint.opacity(0.15), in: Capsule())
                        }
                        Spacer()
                        Text(L("释放 ", "Freed ") + Bytes.format(report.measuredFreedBytes)).monospacedDigit()
                    }
                    Text(L("成功 \(report.succeededCount) 项，失败 \(report.failedCount) 项 · 预计 \(Bytes.format(report.estimatedBytes))",
                           "\(report.succeededCount) succeeded, \(report.failedCount) failed · estimated \(Bytes.format(report.estimatedBytes))"))
                        .font(.caption).foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
            }
        }
    }
}

struct SettingsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Form {
            Section(L("常驻与提醒", "Menu bar & alerts")) {
                Toggle(L("开机时启动（常驻菜单栏）", "Open at login (stays in the menu bar)"), isOn: $model.launchAtLogin)
                Stepper(value: $model.lowSpaceThresholdGB, in: 5...500, step: 5) {
                    Text(L("可用空间低于 \(model.lowSpaceThresholdGB) GB 时提醒", "Alert when free space drops below \(model.lowSpaceThresholdGB) GB"))
                }
            }
            Section {
                Toggle(L("空间低于 \(model.lowSpaceThresholdGB) GB 时自动清理", "Clean up when free space drops below \(model.lowSpaceThresholdGB) GB"),
                       isOn: $model.autoClean.whenLow)
                Toggle(L("每周自动清理一次", "Clean up once a week"), isOn: $model.autoClean.weekly)
                Picker(L("方式", "How"), selection: $model.autoClean.askFirst) {
                    Text(L("直接清理，完成后通知我", "Clean, then notify me")).tag(false)
                    Text(L("先通知我，确认后再清", "Notify me first and let me confirm")).tag(true)
                }
                .disabled(!model.autoClean.isEnabled)
                if let last = model.lastAutoCleanRun, model.autoClean.isEnabled {
                    Text(L("上次检查：\(last.formatted(date: .abbreviated, time: .shortened))",
                           "Last check: \(last.formatted(date: .abbreviated, time: .shortened))"))
                        .font(.caption).foregroundStyle(.secondary)
                }
            } header: {
                Text(L("自动清理", "Automatic cleanup"))
            } footer: {
                Text(L("只清能自动重建的缓存、日志和旧更新包；不会删你的文件、聊天图片，也不会移到废纸篓。正在运行的应用的缓存会跳过。可清的不到 500 MB 时不动手。需要磁盘管家在菜单栏常驻。",
                       "Only caches, logs and old update packages that rebuild automatically — never your files or chat photos, and nothing goes to the Trash. Caches of running apps are skipped. Does nothing if less than 500 MB can be freed. DiskKeeper must be running in the menu bar."))
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if Updater.isSupported {
                UpdateSettingsSection(updater: model.updater)
            }
            Section(L("项目根目录（在这些目录下找构建产物）", "Project folders (searched for build artifacts)")) {
                ForEach(model.projectRoots, id: \.self) { root in
                    HStack {
                        Text(root).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Button(role: .destructive) {
                            model.projectRoots.removeAll { $0 == root }
                        } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.borderless)
                    }
                }
                Button(L("添加文件夹…", "Add Folder…")) { addFolder() }
            }
        }
        .formStyle(.grouped)
        .frame(width: 560, height: 620)
    }

    private func addFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        for url in panel.urls where !model.projectRoots.contains(url.path) {
            model.projectRoots.append(url.path)
        }
    }
}

/// 设置里的「更新」（ADR 0009）。
struct UpdateSettingsSection: View {
    @Bindable var updater: Updater

    var body: some View {
        Section {
            Toggle(L("自动检查更新（每天一次）", "Check for updates automatically (daily)"), isOn: $updater.automatic)
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("当前版本 \(Updater.currentVersion?.description ?? "?")", "Current version \(Updater.currentVersion?.description ?? "?")"))
                    if let last = updater.lastCheck {
                        Text(L("上次检查：\(last.formatted(date: .abbreviated, time: .shortened))",
                               "Last check: \(last.formatted(date: .abbreviated, time: .shortened))"))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if updater.isChecking { ProgressView().controlSize(.small) }
                Button(L("立即检查", "Check Now")) { updater.checkNow() }
                    .disabled(updater.isChecking)
            }
            if let release = updater.available {
                Button(L("查看新版本 \(release.version.description)", "See what’s new in \(release.version.description)")) {
                    updater.present(release)
                }
            }
        } header: {
            Text(L("更新", "Updates"))
        } footer: {
            Text(L("只向 GitHub 查询最新的版本号，不发送任何其他信息。有新版只提醒，不会自动下载安装。",
                   "Only asks GitHub for the latest version number — nothing else is sent. New versions are announced, never installed automatically."))
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

extension AutoClean.Trigger {
    var label: String {
        switch self {
        case .lowSpace: L("自动 · 空间不足", "Auto · Low space")
        case .weekly: L("自动 · 每周", "Auto · Weekly")
        }
    }
}
