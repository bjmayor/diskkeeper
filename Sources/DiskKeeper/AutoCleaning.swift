import AppKit
import DiskKeeperCore
import UserNotifications

/// 自动清理（ADR 0005）：App 常驻时每 10 分钟看一次，到点就后台扫一遍、只清 `AutoClean.eligible` 认可的项。
extension AppModel {
    static let autoCleanKey = "autoClean"
    static let autoCleanLastRunKey = "autoCleanLastRun"
    static let autoCleanWeeklySinceKey = "autoCleanWeeklySince"

    static func loadAutoClean() -> AutoClean.Settings {
        guard let data = UserDefaults.standard.data(forKey: autoCleanKey),
              let settings = try? JSONDecoder().decode(AutoClean.Settings.self, from: data) else { return .init() }
        return settings
    }

    func saveAutoClean(old: AutoClean.Settings) {
        if autoClean.weekly && !old.weekly {
            UserDefaults.standard.set(Date(), forKey: Self.autoCleanWeeklySinceKey)
        }
        if let data = try? JSONEncoder().encode(autoClean) {
            UserDefaults.standard.set(data, forKey: Self.autoCleanKey)
        }
    }

    var lastAutoCleanRun: Date? { UserDefaults.standard.object(forKey: Self.autoCleanLastRunKey) as? Date }

    /// 到点就开始一次；返回 true 表示开始了（这一轮就不再单独发低空间提醒）。
    func checkAutoClean() -> Bool {
        guard autoClean.isEnabled, !isScanning, !isCleaning, !isAutoCleaning, let space else { return false }
        let weeklySince = UserDefaults.standard.object(forKey: Self.autoCleanWeeklySinceKey) as? Date
        guard let trigger = AutoClean.due(autoClean, lastRun: lastAutoCleanRun, weeklySince: weeklySince,
                                          available: space.availableForImportantUsage,
                                          threshold: lowSpaceThresholdBytes) else { return false }
        UserDefaults.standard.set(Date(), forKey: Self.autoCleanLastRunKey)
        runAutoClean(trigger)
        return true
    }

    func runAutoClean(_ trigger: AutoClean.Trigger) {
        isAutoCleaning = true
        var context = ScanContext(home: home, projectRoots: projectRoots, runner: runner,
                                  fullDiskAccess: FullDiskAccess.isGranted())
        context.lastCleaned = History().lastCleanedByRule()
        // 单独扫一遍，不动界面上的扫描结果
        let scanner = Scanner(rules: Catalog.defaultRules(chatKeepDays: chatKeepDays), context: context)
        let askFirst = autoClean.askFirst
        Task {
            defer { isAutoCleaning = false }
            var items: [CleanItem] = []
            for await report in scanner.reports() { items += report.items }
            let running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
            let chosen = AutoClean.eligible(items, runningAppIDs: running)
            let bytes = chosen.reduce(0) { $0 + $1.bytes }
            guard bytes >= AutoClean.minimumBytes else { return }

            if askFirst {
                notify(id: "autoClean", open: "smartClean",
                       title: L("可以清理 \(Bytes.format(bytes))", "\(Bytes.format(bytes)) ready to clean"),
                       body: L("都是可自动重建的缓存和日志。点这里查看并确认。",
                               "All caches and logs that rebuild automatically. Click to review and confirm."))
                return
            }
            guard !isCleaning else { return }   // 用户刚好在手动清理
            isCleaning = true
            let report = await Cleaner(home: home, runner: runner).clean(chosen, trigger: trigger.rawValue)
            try? History().append(report)
            history.insert(report, at: 0)
            isCleaning = false
            refreshSpace()
            let freed = report.measuredFreedBytes
            notify(id: "autoClean", open: "history",
                   title: L("已自动清理", "Cleaned up automatically"),
                   body: freed > 0
                       ? L("从缓存和日志中释放了 \(Bytes.format(freed))。", "Freed \(Bytes.format(freed)) from caches and logs.")
                       : L("缓存和日志已清理：\(report.succeededCount) 项。", "Caches and logs cleaned: \(report.succeededCount)."))
            if !reports.isEmpty { scanRules() }
        }
    }

    /// 发通知。第一次真要发时才请求权限（不在启动时弹）。`open` = 点通知后去哪。
    func notify(id: String, open: String, title: String, body: String) {
        Task {
            let center = UNUserNotificationCenter.current()
            guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true else { return }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.userInfo = ["open": open]
            try? await center.add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
        }
    }

    /// 点通知：把主窗口叫出来，按需打开智能清理 / 历史；新版本通知弹更新窗口。
    func handleNotification(open target: String?) {
        // 新版本通知：直接弹更新窗口，不用叫出主窗口
        if target == "update" {
            if let release = updater.available { updater.present(release) } else { updater.checkNow() }
            return
        }
        NSApp.setActivationPolicy(.regular)
        if let window = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix("main") == true }) {
            window.makeKeyAndOrderFront(nil)
        } else {
            openMainWindow?()
        }
        NSApp.activate()
        if reports.isEmpty { scan() }
        switch target {
        case "smartClean": selectedSection = .overview; showSmartClean = true
        case "history": selectedSection = .history
        default: selectedSection = .overview
        }
    }
}

/// 通知点击 / 前台展示。必须在启动早期设成 delegate，点通知启动 App 时才收得到。
@MainActor
final class NotificationRouter: NSObject, UNUserNotificationCenterDelegate {
    var onOpen: ((String?) -> Void)?

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        let target = response.notification.request.content.userInfo["open"] as? String
        Task { @MainActor in self.onOpen?(target) }
        completionHandler()
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }
}
