import Foundation

/// 磁盘构成的大类（概览环形图的每一段）。
public enum CompositionGroup: String, CaseIterable, Sendable, Codable, Hashable {
    case apps, appData, chat, media, documents, developer, caches, other, system

    public var title: LText {
        switch self {
        case .apps: LText("应用", "Apps")
        case .appData: LText("应用数据", "App data")
        case .chat: LText("聊天", "Messaging")
        case .media: LText("照片视频音乐", "Photos, video & music")
        case .documents: LText("文稿与下载", "Documents & downloads")
        case .developer: LText("开发", "Developer")
        case .caches: LText("缓存与日志", "Caches & logs")
        case .other: LText("其他用户数据", "Other user data")
        case .system: LText("系统数据", "System data")
        }
    }
}

public struct Composition: Sendable, Hashable {
    public var bytes: [CompositionGroup: Int64]
    /// 每个叶子目录的大小（给增长追踪用）。
    public var leafBytes: [String: Int64] = [:]
    public var space: VolumeSpace
    /// 读不了的条目数（没给完全磁盘访问权限时会有）。
    public var unreadable: Int
    public var duration: TimeInterval

    public var used: Int64 { space.total - space.availableForImportantUsage }
}

/// 一遍扫完整个 home，按路径归类，叶子互不重叠（不重复计算）。
public enum DiskComposition {
    /// 相对 home 的路径 → 大类。没列到的归"其他用户数据"。
    static let rules: [(String, CompositionGroup)] = [
        // 应用数据：这三个目录下没被更具体规则认领的都算应用数据
        ("Library/Application Support", .appData), ("Library/Containers", .appData),
        ("Library/Group Containers", .appData),
        // 聊天
        ("Library/Containers/com.tencent.xinWeChat", .chat),
        ("Library/Containers/com.tencent.WeWorkMac", .chat),
        ("Library/Containers/com.tencent.qq", .chat),
        ("Library/Application Support/LarkShell", .chat),
        ("Library/Application Support/Lark", .chat),
        ("Library/Application Support/DingTalkMac", .chat),
        ("Library/Containers/com.alibaba.DingTalkMac", .chat),
        ("Library/Group Containers/6N38VWS5BX.ru.keepcoder.Telegram", .chat),
        ("Library/Containers/ru.keepcoder.Telegram", .chat),
        ("Library/Application Support/Slack", .chat),
        ("Library/Containers/com.tinyspeck.slackmacgap", .chat),
        ("Library/Application Support/discord", .chat),
        ("Library/Containers/net.whatsapp.WhatsApp", .chat),
        ("Library/Group Containers/group.net.whatsapp.WhatsApp.shared", .chat),
        ("Library/Messages", .chat),
        // 媒体
        ("Pictures", .media), ("Movies", .media), ("Music", .media),
        // 文稿
        ("Documents", .documents), ("Desktop", .documents), ("Downloads", .documents),
        // 开发
        ("Library/Developer", .developer), ("Library/Containers/com.docker.docker", .developer),
        ("Library/Android", .developer), ("Library/pnpm", .developer),
        (".gradle", .developer), (".npm", .developer), (".cargo", .developer), (".rustup", .developer),
        ("go", .developer), (".gvm", .developer), (".nvm", .developer), (".bun", .developer),
        (".android", .developer), (".m2", .developer), (".pub-cache", .developer), (".cocoapods", .developer),
        (".orbstack", .developer), (".colima", .developer), (".ollama", .developer),
        ("Library/Containers/com.apple.CoreDevice.CoreDeviceService", .developer),
        // 编辑器 / IDE / 开发工具的数据
        ("Library/Application Support/Code", .developer), ("Library/Application Support/Cursor", .developer),
        ("Library/Application Support/JetBrains", .developer), ("Library/Application Support/Zed", .developer),
        ("Library/Application Support/Postgres", .developer), ("Library/Application Support/微信开发者工具", .developer),
        (".vscode", .developer), (".cursor", .developer), (".dartServer", .developer),
        (".claude", .developer), (".codex", .developer), (".lingma", .developer),
        // 缓存
        ("Library/Caches", .caches), (".cache", .caches), ("Library/Logs", .caches),
    ]

    public struct Leaf: Sendable, Hashable {
        public var path: String
        public var group: CompositionGroup
    }

    /// 算出要计量的叶子。项目根目录（在 home 内的）也归"开发"。
    /// `fullDiskAccess` 为 false 时，受保护位置既不展开也不计量（否则会弹授权框），它们的大小落进"系统数据"。
    public static func plan(home: String, projectRoots: [String], fullDiskAccess: Bool = true) -> [Leaf] {
        var ruleMap: [String: CompositionGroup] = [:]
        for (relative, group) in rules { ruleMap[home + "/" + relative] = group }
        for root in projectRoots {
            let path = URL(fileURLWithPath: root).standardizedFileURL.path
            if path.hasPrefix(home + "/") { ruleMap[path] = .developer }
        }
        // 规则路径的所有祖先都要展开（逐层列子项），这样规则路径才会成为独立叶子。
        var expand: Set<String> = [home]
        for path in ruleMap.keys {
            var parent = (path as NSString).deletingLastPathComponent
            while parent.hasPrefix(home + "/") {
                expand.insert(parent)
                parent = (parent as NSString).deletingLastPathComponent
            }
        }

        var leaves: [Leaf] = []
        func visit(_ directory: String, inherited: CompositionGroup) {
            guard let children = try? FileManager.default.contentsOfDirectory(atPath: directory) else {
                leaves.append(Leaf(path: directory, group: inherited))
                return
            }
            for child in children {
                let path = directory + "/" + child
                if !fullDiskAccess && ProtectedPaths.isProtected(path, home: home) { continue }
                let group = ruleMap[path] ?? inherited
                if expand.contains(path) {
                    visit(path, inherited: group)
                } else {
                    leaves.append(Leaf(path: path, group: group))
                }
            }
        }
        visit(home, inherited: .other)
        return leaves
    }

    /// 计量。`outsidePaths` 是 home 外也算"开发"的目录（Homebrew 等）。应用按 /Applications 算。
    public static func measure(
        home: String = NSHomeDirectory(),
        projectRoots: [String],
        applications: [String] = ["/Applications"],
        fullDiskAccess: Bool = true,
        outsidePaths: [String] = ["/opt/homebrew", "/usr/local", "/Library/Developer",
                                  "/System/Library/AssetsV2/com_apple_MobileAsset_iOSSimulatorRuntime"],
        progress: (@Sendable (Double) -> Void)? = nil
    ) async -> Composition {
        let start = Date()
        let leaves = await offload { plan(home: home, projectRoots: projectRoots, fullDiskAccess: fullDiskAccess) }
        var extra = applications.map { Leaf(path: $0, group: .apps) }
        extra += outsidePaths.filter { FileManager.default.fileExists(atPath: $0) }
            .map { Leaf(path: $0, group: .developer) }
        let all = leaves + extra
        let sizes = await DiskUsage.allocatedSizes(of: all.map(\.path), concurrency: 12) { done, total in
            progress?(Double(done) / Double(max(total, 1)))
        }

        var bytes = Dictionary(uniqueKeysWithValues: CompositionGroup.allCases.map { ($0, Int64(0)) })
        var unreadable = 0
        var leafBytes: [String: Int64] = [:]
        for leaf in all {
            guard let size = sizes[leaf.path] else { continue }
            bytes[leaf.group, default: 0] += size.bytes
            leafBytes[leaf.path] = size.bytes
            unreadable += size.unreadable
        }

        let space = (try? DiskUsage.volumeSpace(at: home))
            ?? VolumeSpace(total: 0, available: 0, availableForImportantUsage: 0)
        let used = space.total - space.availableForImportantUsage
        let counted = bytes.values.reduce(0, +)
        // 剩下的都是系统数据（macOS 本身、APFS 快照、交换文件、其他用户、可清除空间等）。
        bytes[.system] = max(0, used - counted)
        if counted > used {
            // 克隆 / 稀疏文件会让统计略超已用；按比例压回去，保证各段之和 = 已用。
            let scale = Double(used) / Double(counted)
            for group in CompositionGroup.allCases where group != .system {
                bytes[group] = Int64(Double(bytes[group] ?? 0) * scale)
            }
            let drift = used - bytes.values.reduce(0, +)
            bytes[.other, default: 0] += drift
        }
        return Composition(bytes: bytes, leafBytes: leafBytes, space: space, unreadable: unreadable,
                           duration: Date().timeIntervalSince(start))
    }
}
