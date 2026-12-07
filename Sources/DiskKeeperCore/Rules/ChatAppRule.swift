import Foundation

/// 聊天应用（微信、QQ、飞书、Telegram）的文件。
/// 图片 / 视频 / 文件只删 N 天前的（聊天记录数据库不碰）；缓存、日志、旧更新包整块清。
public struct ChatAppRule: CleanRule {
    public enum Kind: String, Sendable {
        case images, videos, files, media, cache, logs, updates

        /// 按时间清（只删旧的）还是整块清。
        var isAged: Bool { [.images, .videos, .files, .media].contains(self) }

        var title: LText {
            switch self {
            case .images: LText("聊天图片", "Chat images")
            case .videos: LText("聊天视频", "Chat videos")
            case .files: LText("收到的文件", "Received files")
            case .media: LText("聊天媒体", "Chat media")
            case .cache: LText("缓存", "Cache")
            case .logs: LText("日志", "Logs")
            case .updates: LText("旧更新包", "Old update packages")
            }
        }

        var note: LText {
            switch self {
            case .images, .videos:
                LText("删掉后聊天里这些旧内容会显示为已过期；聊天记录本身不受影响",
                      "Old items will show as expired in chats; your message history is untouched")
            case .files:
                LText("别人发来的文件。还需要的请先另存", "Files others sent you. Save anything you still need first")
            case .media:
                LText("云端仍保留，需要时会重新下载", "Still in the cloud; re-downloaded when you open them")
            case .cache:
                LText("朋友圈、表情、网页等缓存，会自动重新下载", "Moments, stickers and web caches; re-downloaded automatically")
            case .logs:
                LText("运行日志，不影响使用", "Diagnostic logs; no effect on use")
            case .updates:
                LText("已经装过的更新安装包", "Installer packages for updates already applied")
            }
        }
    }

    public struct Target: Sendable {
        public var kind: Kind
        /// 相对 home 的通配路径。
        public var patterns: [String]

        public init(_ kind: Kind, _ patterns: String...) {
            self.kind = kind
            self.patterns = patterns
        }
    }

    public let id: String
    public let category = Category.chat
    public let title: LText
    public let targets: [Target]
    /// 按时间清时，保留最近多少天。
    public var keepDays: Int

    public init(id: String, title: LText, targets: [Target], keepDays: Int = 90) {
        self.id = id
        self.title = title
        self.targets = targets
        self.keepDays = keepDays
    }

    public func scan(_ context: ScanContext) async -> RuleReport {
        let cutoff = context.now.addingTimeInterval(-Double(keepDays) * 86400)
        var found: [(kind: Kind, path: String)] = []
        var blocked = false
        for target in targets {
            for pattern in target.patterns {
                guard context.canAccess(context.path(pattern)) else {
                    blocked = true
                    continue
                }
                for path in PathGlob.expand(pattern, base: context.home) { found.append((target.kind, path)) }
            }
        }
        if blocked && found.isEmpty {
            return report(status: .unavailable(ScanContext.needsFullDiskAccess))
        }
        // 多个账号时在标题里区分。
        let accounts = Set(found.compactMap { Self.accountName(in: $0.path) })
        let kindCounts = Dictionary(grouping: found, by: \.kind).mapValues(\.count)
        let entries = found

        let items: [CleanItem] = await withTaskGroup(of: CleanItem?.self) { group in
            for entry in entries {
                group.addTask { await offload {
                    let total = DiskUsage.allocatedSize(of: entry.path)
                    let account = accounts.count > 1 ? Self.accountName(in: entry.path) : nil
                    var title = self.title.appending(LText(" · ", " · ")).appending(entry.kind.title)
                    if let account { title = title.appending(LText("（\(account)）", " (\(account))")) }

                    if entry.kind.isAged {
                        let old = DiskUsage.allocatedSize(of: entry.path, modifiedBefore: cutoff)
                        guard old.bytes >= 1_000_000 else { return nil }
                        let period = Self.describeKeep(self.keepDays)
                        return CleanItem(
                            id: self.itemID("\(entry.kind.rawValue):\(entry.path)"), ruleID: self.id,
                            category: self.category,
                            title: title.appending(LText("（\(period)以前）", " (older than \(period))")),
                            detail: LText("共 \(Bytes.format(total.bytes))，只保留最近\(period)的",
                                          "\(Bytes.format(total.bytes)) in total; keeps the last \(period)"),
                            bytes: old.bytes, risk: .caution, action: .deleteOlderThan(path: entry.path, days: self.keepDays),
                            note: entry.kind.note, path: entry.path)
                    }
                    guard total.bytes >= 1_000_000 else { return nil }
                    // 同类有多个目录时（如飞书的两个更新目录）用目录名区分。
                    let siblings = kindCounts[entry.kind] ?? 1
                    let folder = (entry.path as NSString).lastPathComponent
                    return CleanItem(
                        id: self.itemID("\(entry.kind.rawValue):\(entry.path)"), ruleID: self.id, category: self.category,
                        title: title, detail: siblings > 1 ? LText(verbatim: folder) : nil, bytes: total.bytes, risk: .safe, action: .deleteContents(path: entry.path),
                        note: entry.kind.note, path: entry.path)
                } }
            }
            var collected: [CleanItem] = []
            for await item in group { if let item { collected.append(item) } }
            return collected
        }
        return report(items: items)
    }

    /// 微信 xwechat_files/<账号>/…
    static func accountName(in path: String) -> String? {
        let parts = path.split(separator: "/").map(String.init)
        guard let index = parts.firstIndex(of: "xwechat_files"), index + 1 < parts.count else { return nil }
        return parts[index + 1]
    }

    static func describeKeep(_ days: Int) -> LText {
        switch days {
        case ..<45: return LText("\(days) 天", "\(days) days")
        case ..<330:
            let months = Int((Double(days) / 30).rounded())
            return months == 1 ? LText("1 个月", "1 month") : LText("\(months) 个月", "\(months) months")
        default:
            let years = max(1, Int((Double(days) / 365).rounded()))
            return years == 1 ? LText("1 年", "1 year") : LText("\(years) 年", "\(years) years")
        }
    }

    // MARK: - 各应用（路径都在作者本机核对过；钉钉等没装的暂不做）

    public static func all(keepDays: Int = 90) -> [ChatAppRule] {
        let wechat = "Library/Containers/com.tencent.xinWeChat/Data"
        let wechatAccount = wechat + "/Documents/xwechat_files/*"
        let qq = "Library/Containers/com.tencent.qq/Data/Library/Application Support/QQ"
        return [
            ChatAppRule(id: "chat.wechat", title: LText("微信", "WeChat"), targets: [
                Target(.images, wechatAccount + "/msg/attach"),
                Target(.videos, wechatAccount + "/msg/video"),
                Target(.files, wechatAccount + "/msg/file"),
                Target(.cache, wechatAccount + "/cache", wechat + "/.wxapplet/cache"),
                Target(.logs, wechat + "/Documents/app_data/log"),
            ], keepDays: keepDays),
            ChatAppRule(id: "chat.qq", title: LText("QQ", "QQ"), targets: [
                Target(.images, qq + "/nt_qq_*/nt_data/Pic"),
                Target(.videos, qq + "/nt_qq_*/nt_data/Video"),
                Target(.files, qq + "/nt_qq_*/nt_data/File"),
                Target(.cache, qq + "/Partitions/*/Cache", qq + "/Partitions/*/Code Cache"),
                Target(.logs, qq + "/nt_qq_*/nt_data/log"),
            ], keepDays: keepDays),
            ChatAppRule(id: "chat.lark", title: LText("飞书 / Lark", "Lark / Feishu"), targets: [
                Target(.updates, "Library/Application Support/LarkShell/update/update.noindex",
                       "Library/Application Support/LarkShell/update/update_downloading",
                       "Library/Application Support/Lark/update/update.noindex"),
                Target(.logs, "Library/Application Support/LarkShell/sdk_storage/log",
                       "Library/Application Support/Lark/sdk_storage/log"),
            ], keepDays: keepDays),
            ChatAppRule(id: "chat.telegram", title: LText("Telegram", "Telegram"), targets: [
                Target(.media, "Library/Group Containers/6N38VWS5BX.ru.keepcoder.Telegram/*/account-*/postbox/media"),
            ], keepDays: min(keepDays, 30)),
        ]
    }
}
