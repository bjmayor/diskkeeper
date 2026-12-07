import Foundation

public struct ScanContext: Sendable {
    public var home: String
    /// 找项目构建产物的根目录。
    public var projectRoots: [String]
    public var runner: CommandRunner
    public var now: Date
    /// 多少天内动过算"最近在用"（项目产物标谨慎）。
    public var recentDays: Double
    /// 通用目录规则里小于这个大小的不显示。
    public var minimumItemBytes: Int64
    /// 被专门规则认领的路径；通用规则（Caches 子目录等）跳过它们。
    public var claimedPaths: Set<String>
    /// 是否有完全磁盘访问权限。没有时规则不得碰 ProtectedPaths（否则会弹授权框）。
    public var fullDiskAccess: Bool
    /// 各规则最近一次清理成功的时间（来自历史）。用于"清过之后一段时间内不再提示"的估算项。
    public var lastCleaned: [String: Date] = [:]

    public init(home: String = NSHomeDirectory(), projectRoots: [String] = [],
                runner: CommandRunner, now: Date = Date(), recentDays: Double = 14,
                minimumItemBytes: Int64 = 10_000_000, claimedPaths: Set<String> = [],
                fullDiskAccess: Bool = true) {
        self.home = home
        self.projectRoots = projectRoots
        self.runner = runner
        self.now = now
        self.recentDays = recentDays
        self.minimumItemBytes = minimumItemBytes
        self.claimedPaths = claimedPaths
        self.fullDiskAccess = fullDiskAccess
    }

    /// 这个路径现在能不能碰（不会触发授权弹框）。
    public func canAccess(_ path: String) -> Bool {
        fullDiskAccess || !ProtectedPaths.isProtected(path, home: home)
    }

    static let needsFullDiskAccess = LText("需要“完全磁盘访问权限”才能查看", "Full Disk Access is needed to see this")

    func path(_ relative: String) -> String { home + "/" + relative }

    func daysSince(_ date: Date?) -> Double? {
        date.map { now.timeIntervalSince($0) / 86400 }
    }
}

public protocol CleanRule: Sendable {
    var id: String { get }
    var category: Category { get }
    var title: LText { get }
    /// 这条规则负责的路径（绝对路径），通用规则会跳过。
    func claimedPaths(home: String) -> [String]
    func scan(_ context: ScanContext) async -> RuleReport
}

extension CleanRule {
    public func claimedPaths(home: String) -> [String] { [] }

    func report(status: RuleStatus = .ok, items: [CleanItem] = [], summary: LText? = nil) -> RuleReport {
        RuleReport(ruleID: id, category: category, title: title, status: status,
                   items: items.sorted { $0.bytes > $1.bytes }, summary: summary)
    }

    func itemID(_ key: String) -> String { "\(id):\(key)" }
}

enum RelativeTime {
    static func describe(days: Double) -> LText {
        switch days {
        case ..<1: LText("今天", "today")
        case ..<2: LText("昨天", "yesterday")
        case ..<14: LText("\(Int(days)) 天前", "\(Int(days)) days ago")
        case ..<60: LText("\(Int(days / 7)) 周前", "\(Int(days / 7)) weeks ago")
        case ..<730: LText("\(Int(days / 30)) 个月前", "\(Int(days / 30)) months ago")
        default: LText("\(Int(days / 365)) 年前", "\(Int(days / 365)) years ago")
        }
    }
}
