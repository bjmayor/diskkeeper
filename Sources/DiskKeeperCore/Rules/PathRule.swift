import Foundation

/// 基于固定路径的规则：整个目录 / 每个子目录 / 清空目录内容。
public struct PathRule: CleanRule {
    public enum Mode: Sendable {
        /// 每个存在的路径一项。
        case whole
        /// 路径下每个子项一项（跳过被认领的、小于最小值的）。
        case eachChild
        /// 一项：清空目录里的东西，保留目录。
        case contents
    }

    public let id: String
    public let category: Category
    public let title: LText
    /// 相对 home 的路径。
    public let paths: [String]
    public let mode: Mode
    public let risk: Risk
    public let note: LText
    /// 是否认领这些路径（通用规则不再列它们）。
    public let claims: Bool

    public init(id: String, category: Category, title: LText, paths: [String], mode: Mode = .whole,
                risk: Risk = .safe, note: LText, claims: Bool = true) {
        self.id = id
        self.category = category
        self.title = title
        self.paths = paths
        self.mode = mode
        self.risk = risk
        self.note = note
        self.claims = claims
    }

    public func claimedPaths(home: String) -> [String] {
        claims ? paths.map { home + "/" + $0 } : []
    }

    public func scan(_ context: ScanContext) async -> RuleReport {
        var candidates: [(path: String, title: LText)] = []
        var deniedPaths: [String] = []

        for relative in paths {
            let full = context.path(relative)
            guard context.canAccess(full) else {
                deniedPaths.append(full)
                continue
            }
            guard FileManager.default.fileExists(atPath: full) else { continue }
            switch mode {
            case .whole, .contents:
                // 单路径用规则名；多路径加上路径区分。
                let name = paths.count == 1 ? title : title.appending(LText(" · \(relative)", " · \(relative)"))
                candidates.append((full, name))
            case .eachChild:
                guard let children = try? FileManager.default.contentsOfDirectory(atPath: full) else {
                    deniedPaths.append(full)
                    continue
                }
                for child in children where child != ".DS_Store" {
                    let childPath = full + "/" + child
                    if context.claimedPaths.contains(childPath) || !context.canAccess(childPath) { continue }
                    candidates.append((childPath, LText(verbatim: child)))
                }
            }
        }

        if mode == .contents {
            // 清空类：目录不可读多半是没完全磁盘访问权限（如 ~/.Trash）。
            for candidate in candidates
            where (try? FileManager.default.contentsOfDirectory(atPath: candidate.path)) == nil {
                deniedPaths.append(candidate.path)
            }
            candidates.removeAll { deniedPaths.contains($0.path) }
        }

        let sizes = await DiskUsage.allocatedSizes(of: candidates.map(\.path))
        var items: [CleanItem] = []
        for candidate in candidates {
            guard let size = sizes[candidate.path], size.exists else { continue }
            let minimum = mode == .eachChild ? context.minimumItemBytes : 1
            guard size.bytes >= minimum else { continue }
            let modified = size.newestChildModification ?? DiskUsage.modificationDate(of: candidate.path)
            let action: CleanAction = mode == .contents
                ? .deleteContents(path: candidate.path) : .delete(path: candidate.path)
            var detail: LText?
            if let days = context.daysSince(modified) {
                detail = LText.joined([LText("最近修改", "Modified"), RelativeTime.describe(days: days)],
                                      separator: " ")
            }
            if size.unreadable > 0 {
                let warning = LText("部分无权限读取", "Partly unreadable")
                detail = detail.map { LText.joined([$0, warning]) } ?? warning
            }
            items.append(CleanItem(
                id: itemID(candidate.path), ruleID: id, category: category, title: candidate.title,
                detail: detail, bytes: size.bytes, risk: risk, lastUsed: modified, action: action,
                note: note, path: candidate.path))
        }

        if items.isEmpty && !deniedPaths.isEmpty {
            return report(status: .unavailable(LText(
                "没有权限读取，需要在系统设置里给“完全磁盘访问权限”",
                "No permission to read. Grant Full Disk Access in System Settings")))
        }
        return report(items: items)
    }
}
