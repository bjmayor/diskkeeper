import Foundation
import Testing
@testable import DiskKeeperCore

private func item(_ id: String, rule: String = "r", risk: Risk = .safe, action: CleanAction? = .delete(path: "/u/x"),
                  path: String? = "/u/x") -> CleanItem {
    CleanItem(id: id, ruleID: rule, category: .systemCaches, title: LText(verbatim: id), bytes: 100,
              risk: risk, action: action, note: LText("", ""), path: path)
}

@Suite struct AutoCleanTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let gb: Int64 = 1_000_000_000

    @Test func nothingWhenDisabled() {
        #expect(AutoClean.due(.init(), lastRun: nil, weeklySince: nil, available: 1, threshold: 30 * gb, now: now) == nil)
    }

    @Test func lowSpaceTriggersBelowThresholdWithCooldown() {
        let s = AutoClean.Settings(whenLow: true)
        #expect(AutoClean.due(s, lastRun: nil, weeklySince: nil, available: 20 * gb, threshold: 30 * gb, now: now) == .lowSpace)
        #expect(AutoClean.due(s, lastRun: nil, weeklySince: nil, available: 40 * gb, threshold: 30 * gb, now: now) == nil)
        let hourAgo = now.addingTimeInterval(-3600)
        #expect(AutoClean.due(s, lastRun: hourAgo, weeklySince: nil, available: 20 * gb, threshold: 30 * gb, now: now) == nil)
        let dayAgo = now.addingTimeInterval(-86400)
        #expect(AutoClean.due(s, lastRun: dayAgo, weeklySince: nil, available: 20 * gb, threshold: 30 * gb, now: now) == .lowSpace)
    }

    @Test func weeklyWaitsAWeek() {
        let s = AutoClean.Settings(weekly: true)
        #expect(AutoClean.due(s, lastRun: nil, weeklySince: now.addingTimeInterval(-6 * 86400), available: 500 * gb, threshold: 30 * gb, now: now) == nil)
        #expect(AutoClean.due(s, lastRun: nil, weeklySince: now.addingTimeInterval(-7 * 86400), available: 500 * gb, threshold: 30 * gb, now: now) == .weekly)
    }

    @Test func turningOnWeeklyDoesNotBlockLowSpace() {
        let s = AutoClean.Settings(whenLow: true, weekly: true)
        #expect(AutoClean.due(s, lastRun: nil, weeklySince: now, available: 10 * gb, threshold: 30 * gb, now: now) == .lowSpace)
        #expect(AutoClean.due(s, lastRun: nil, weeklySince: now, available: 90 * gb, threshold: 30 * gb, now: now) == nil)
    }

    @Test func onlySafeActionableNonTrashItems() {
        let items = [
            item("safe"),
            item("caution", risk: .caution),
            item("danger", risk: .danger),
            item("info", action: nil),
            item("trash", action: .trash(path: "/u/x")),
            item("command", action: .command(tool: "brew", args: ["cleanup"]), path: nil),
        ]
        #expect(AutoClean.eligible(items, runningAppIDs: []).map(\.id) == ["safe", "command"])
    }

    @Test func skipsCachesOfRunningApps() {
        let items = [
            item("chrome", path: "/u/Library/Caches/com.google.Chrome"),
            item("slack", path: "/u/Library/Caches/com.tinyspeck.slackmacgap"),
            item("wechatCache", rule: "chat.wechat", path: "/u/Library/Containers/com.tencent.xinWeChat/Data/x"),
            item("larkLogs", rule: "chat.lark", path: "/u/Library/Application Support/LarkShell/sdk_storage/log"),
        ]
        let running: Set<String> = ["com.google.Chrome", "com.electron.lark"]
        #expect(AutoClean.eligible(items, runningAppIDs: running).map(\.id) == ["slack", "wechatCache"])
        #expect(AutoClean.eligible(items, runningAppIDs: ["com.tencent.xinWeChat"]).map(\.id) == ["chrome", "slack", "larkLogs"])
    }

    @Test func skipsVendorNamedCacheOfRunningApp() {
        let items = [item("google", path: "/u/Library/Caches/Google"), item("geo", path: "/u/Library/Caches/GeoServices")]
        #expect(AutoClean.eligible(items, runningAppIDs: ["com.google.Chrome", "com.apple.finder"]).map(\.id) == ["geo"])
    }
}
