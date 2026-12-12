import AppKit
import DiskKeeperCore
import Foundation
import Observation

/// 检查更新（ADR 0009）：手动「检查更新…」+ 每天自动查一次 GitHub Releases。
/// 只提示、给下载页（Homebrew 装的给 `brew upgrade` 命令），不自动下载或替换 App。
/// Setapp 版由 Setapp 负责更新（而且不允许自带更新器），整个关掉。
@MainActor
@Observable
final class Updater {
    typealias Version = UpdateCheck.Version

    private static let automaticKey = "updateAutomatic"
    private static let lastCheckKey = "updateLastCheck"
    private static let skippedKey = "updateSkippedVersion"
    private static let notifiedKey = "updateNotifiedVersion"

    /// Info.plist 里的版本号；`swift run` 直接跑没有 bundle，取不到就不检查。
    static let currentVersion: Version? =
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String).flatMap(Version.init)

    static var isSupported: Bool {
        #if SETAPP
        false
        #else
        currentVersion != nil
        #endif
    }

    /// 自动检查（默认开）。
    var automatic: Bool {
        didSet { UserDefaults.standard.set(automatic, forKey: Self.automaticKey) }
    }
    private(set) var lastCheck: Date? {
        didSet { UserDefaults.standard.set(lastCheck, forKey: Self.lastCheckKey) }
    }
    /// 最近一次查到的新版本（没有新版是 nil）。
    private(set) var available: UpdateCheck.Release?
    private(set) var isChecking = false
    /// 自动检查发现新版时调用（AppModel 用它发通知）。
    var onFound: ((UpdateCheck.Release) -> Void)?

    /// 菜单栏面板要显示的新版本：用户跳过的不显示。
    var visibleUpdate: UpdateCheck.Release? {
        guard let available, available.version.description != skippedVersion else { return nil }
        return available
    }

    /// 存储属性（不是直接读 UserDefaults），跳过后菜单栏面板才会立即刷新。
    private var skippedVersion: String? {
        didSet { UserDefaults.standard.set(skippedVersion, forKey: Self.skippedKey) }
    }

    init() {
        automatic = UserDefaults.standard.object(forKey: Self.automaticKey) as? Bool ?? true
        lastCheck = UserDefaults.standard.object(forKey: Self.lastCheckKey) as? Date
        skippedVersion = UserDefaults.standard.string(forKey: Self.skippedKey)
    }

    /// 后台定时调用：开了自动检查、到点了才真的查。
    func checkIfDue() {
        guard Self.isSupported, automatic, !isChecking, UpdateCheck.due(lastCheck: lastCheck) else { return }
        Task { await check(userInitiated: false) }
    }

    /// 菜单「检查更新…」/ 设置里的按钮：结果一律弹窗告诉用户。
    func checkNow() {
        guard Self.isSupported, !isChecking else { return }
        Task { await check(userInitiated: true) }
    }

    private func check(userInitiated: Bool) async {
        guard let current = Self.currentVersion else { return }
        isChecking = true
        defer { isChecking = false }
        do {
            let outcome = try await UpdateCheck.check(current: current, fetch: Self.fetch)
            lastCheck = Date()
            switch outcome {
            case .upToDate(let latest):
                available = nil
                if userInitiated { showUpToDate(current: current, latest: latest) }
            case .available(let release):
                available = release
                if userInitiated {
                    present(release)
                } else if UpdateCheck.shouldNotify(release, skipped: skippedVersion,
                                                   alreadyNotified: UserDefaults.standard.string(forKey: Self.notifiedKey)) {
                    UserDefaults.standard.set(release.version.description, forKey: Self.notifiedKey)
                    onFound?(release)
                }
            }
        } catch {
            if userInitiated {
                showFailure(error)
            } else {
                // 自动检查失败（离线、限流）不打扰；一小时后再试，而不是等满一天
                lastCheck = Date().addingTimeInterval(3600 - UpdateCheck.interval)
            }
        }
    }

    private static func fetch(_ url: URL) async throws -> Data {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("DiskKeeper/\(currentVersion?.description ?? "0")", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw HTTPStatus(code: status) }
        return data
    }

    private struct HTTPStatus: Error { var code: Int }

    // MARK: - 弹窗

    /// 显示新版本：更新内容 + 下载（或拷贝 brew 命令）/ 以后再说 / 跳过这个版本。
    func present(_ release: UpdateCheck.Release) {
        let viaHomebrew = UpdateCheck.installedViaHomebrew()
        let alert = NSAlert()
        alert.messageText = L("DiskKeeper \(release.version.description) 已发布", "DiskKeeper \(release.version.description) is available")
        var info = L("你现在用的是 \(Self.currentVersion?.description ?? "?")。", "You have \(Self.currentVersion?.description ?? "?").")
        if viaHomebrew {
            info += "\n\n" + L("你是用 Homebrew 安装的，请在终端运行：", "You installed it with Homebrew. Run this in Terminal:")
                + "\n" + UpdateCheck.brewUpgradeCommand
        }
        alert.informativeText = info
        if let changes = UpdateCheck.changes(fromNotes: release.notes) {
            alert.accessoryView = Self.notesView(changes)
        }
        alert.addButton(withTitle: viaHomebrew ? L("拷贝命令", "Copy Command") : L("下载", "Download"))
        alert.addButton(withTitle: L("以后再说", "Later"))
        alert.addButton(withTitle: L("跳过这个版本", "Skip This Version"))
        NSApp.activate()
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            if viaHomebrew {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(UpdateCheck.brewUpgradeCommand, forType: .string)
            } else {
                NSWorkspace.shared.open(release.pageURL)
            }
        case .alertThirdButtonReturn:
            skippedVersion = release.version.description
        default:
            break
        }
    }

    private func showUpToDate(current: Version, latest: Version) {
        let alert = NSAlert()
        alert.messageText = L("已是最新版本", "You’re up to date")
        alert.informativeText = L("DiskKeeper \(current.description) 是目前的最新版本。",
                                  "DiskKeeper \(current.description) is the latest version.")
        NSApp.activate()
        alert.runModal()
    }

    private func showFailure(_ error: Error) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = L("无法检查更新", "Couldn’t check for updates")
        alert.informativeText = L("连不上 GitHub，稍后再试，或者直接去发布页看看。",
                                  "Couldn’t reach GitHub. Try again later, or check the releases page.")
        alert.addButton(withTitle: L("好", "OK"))
        alert.addButton(withTitle: L("打开发布页", "Open Releases Page"))
        NSApp.activate()
        if alert.runModal() == .alertSecondButtonReturn {
            NSWorkspace.shared.open(UpdateCheck.releasesPage)
        }
    }

    /// 更新内容（提交标题，英文）放在可滚动的只读文本框里。
    private static func notesView(_ text: String) -> NSView {
        let scroll = NSTextView.scrollableTextView()
        scroll.frame = NSRect(x: 0, y: 0, width: 380, height: 140)
        scroll.borderType = .bezelBorder
        if let textView = scroll.documentView as? NSTextView {
            textView.isEditable = false
            textView.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
            textView.textContainerInset = NSSize(width: 4, height: 6)
            textView.string = text
        }
        return scroll
    }
}
