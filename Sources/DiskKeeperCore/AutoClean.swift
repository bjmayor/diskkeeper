import Foundation

/// 自动清理（ADR 0005）。这里只做决定（什么时候跑、能碰哪些项），执行仍然走 `Cleaner`。
public enum AutoClean {
    public enum Trigger: String, Sendable, Codable, CaseIterable {
        /// 可用空间低于阈值。
        case lowSpace
        /// 距上次自动清理满一周。
        case weekly
    }

    public struct Settings: Sendable, Hashable, Codable {
        public var whenLow: Bool
        public var weekly: Bool
        /// true = 只发通知让用户确认；false = 直接清。
        public var askFirst: Bool

        public init(whenLow: Bool = false, weekly: Bool = false, askFirst: Bool = false) {
            self.whenLow = whenLow
            self.weekly = weekly
            self.askFirst = askFirst
        }

        public var isEnabled: Bool { whenLow || weekly }
    }

    /// 低空间触发后，至少隔这么久才会再触发（清完还不够时别反复跑）。
    public static let lowSpaceCooldown: TimeInterval = 20 * 3600
    public static let week: TimeInterval = 7 * 86400
    /// 可清的少于这个就不动手、不打扰。
    public static let minimumBytes: Int64 = 500_000_000

    /// 现在该不该跑。`lastRun` = 上次自动清理；`weeklySince` = 打开"每周"开关的时间（还没自动清过时从这天算一周）。
    public static func due(_ settings: Settings, lastRun: Date?, weeklySince: Date?, available: Int64, threshold: Int64,
                           now: Date = Date()) -> Trigger? {
        func elapsed(_ date: Date?) -> TimeInterval { date.map { now.timeIntervalSince($0) } ?? .infinity }
        if settings.whenLow && available < threshold && elapsed(lastRun) >= lowSpaceCooldown { return .lowSpace }
        if settings.weekly && elapsed(lastRun ?? weeklySince) >= week { return .weekly }
        return nil
    }

    /// 自动清理能碰的项：只有"安全"、有动作、不是移废纸篓；正在运行的应用的缓存跳过。
    /// "谨慎""危险"永远不进自动清理（设计 §4，在 Core 层强制）。
    public static func eligible(_ items: [CleanItem], runningAppIDs: Set<String>) -> [CleanItem] {
        let running = Set(runningAppIDs.map { $0.lowercased() })
        return items.filter { item in
            guard item.risk == .safe, let action = item.action else { return false }
            if case .trash = action { return false }
            if let path = item.path {
                let components = Set(path.lowercased().split(separator: "/").map(String.init))
                // ~/Library/Caches/<bundle id>、~/Library/Containers/<bundle id>/… 属于正在运行的应用
                if !components.isDisjoint(with: running) { return false }
                // ~/Library/Caches/Google 这种按厂商命名的目录：和正在运行的应用的厂商名（com.google.Chrome → google）对上也跳过
                if let name = path.lowercased().split(separator: "/").last.map(String.init),
                   running.contains(where: { $0.split(separator: ".").dropFirst().dropLast().contains(Substring(name)) }) {
                    return false
                }
            }
            if let keywords = chatAppKeywords[item.ruleID],
               running.contains(where: { id in keywords.contains { id.contains($0) } }) {
                return false
            }
            return true
        }
    }

    /// 聊天应用的数据目录不一定带 bundle ID，用关键字认它们的进程。
    static let chatAppKeywords: [String: [String]] = [
        "chat.wechat": ["xinwechat"],
        "chat.qq": ["com.tencent.qq"],
        "chat.lark": ["lark", "feishu"],
        "chat.telegram": ["telegram", "keepcoder"],
    ]
}
