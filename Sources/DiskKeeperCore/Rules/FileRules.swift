import Foundation

/// 用户目录里的大文件（默认 ≥ 500MB），移到废纸篓。不进照片图库等"包"内部。
public struct LargeFilesRule: CleanRule {
    public let id = "files.large"
    public let category = Category.largeFiles
    public let title = LText("大文件", "Large files")
    public var minimumBytes: Int64
    public var roots: [String]

    public init(minimumBytes: Int64 = 500_000_000,
                roots: [String] = ["Downloads", "Desktop", "Documents", "Movies", "Music", "Pictures"]) {
        self.minimumBytes = minimumBytes
        self.roots = roots
    }

    public func scan(_ context: ScanContext) async -> RuleReport {
        var items: [CleanItem] = []
        var skipped: [String] = []
        for root in roots {
            let rootPath = context.path(root)
            guard context.canAccess(rootPath) else {
                skipped.append(root)
                continue
            }
            let files = await offload { FileWalker.files(under: rootPath) }
            for file in files where file.bytes >= minimumBytes {
                // 下载目录里的安装包归 InstallersRule。
                if root == "Downloads" && InstallersRule.isInstaller(file.path) { continue }
                let relative = String(file.path.dropFirst(context.home.count + 1))
                let folder = (relative as NSString).deletingLastPathComponent
                var detailParts = [LText("在 \(folder)", "In \(folder)")]
                if let days = context.daysSince(file.modified) {
                    detailParts.append(LText("修改于 ", "Modified ").appending(RelativeTime.describe(days: days)))
                }
                items.append(CleanItem(
                    id: itemID(file.path), ruleID: id, category: category,
                    title: LText(verbatim: (file.path as NSString).lastPathComponent),
                    detail: LText.joined(detailParts), bytes: file.bytes, risk: .caution, lastUsed: file.modified,
                    action: .trash(path: file.path),
                    note: LText("移到废纸篓；清空废纸篓后才真正释放", "Moved to the Trash; space is freed when you empty it"),
                    path: file.path))
            }
        }
        return report(items: items, summary: Self.skippedSummary(skipped))
    }

    static func skippedSummary(_ skipped: [String]) -> LText? {
        guard !skipped.isEmpty else { return nil }
        return LText("没有完全磁盘访问权限，跳过了 \(skipped.joined(separator: "、"))",
                     "Skipped \(skipped.joined(separator: ", ")) (needs Full Disk Access)")
    }
}

/// 安装包：下载目录 / 桌面的 dmg、pkg、xip、ipsw，iTunes 里的 iOS 固件，/Applications 里的 macOS 安装器。
public struct InstallersRule: CleanRule {
    public let id = "files.installers"
    public let category = Category.largeFiles
    public let title = LText("安装包", "Installers")

    static let extensions: Set<String> = ["dmg", "pkg", "mpkg", "xip", "ipsw"]

    public init() {}

    static func isInstaller(_ path: String) -> Bool {
        extensions.contains((path as NSString).pathExtension.lowercased())
    }

    public func scan(_ context: ScanContext) async -> RuleReport {
        var items: [CleanItem] = []
        var skipped: [String] = []
        for root in ["Downloads", "Desktop"] {
            let rootPath = context.path(root)
            guard context.canAccess(rootPath) else {
                skipped.append(root)
                continue
            }
            for file in await offload({ FileWalker.files(under: rootPath, maxDepth: 3) })
            where Self.isInstaller(file.path) && file.bytes >= 5_000_000 {
                let days = context.daysSince(file.modified) ?? 0
                let name = (file.path as NSString).lastPathComponent
                items.append(CleanItem(
                    id: itemID(file.path), ruleID: id, category: category, title: LText(verbatim: name),
                    detail: LText("在 \(root) · 下载于 ", "In \(root) · downloaded ").appending(RelativeTime.describe(days: days)),
                    bytes: file.bytes, risk: days >= 7 ? .safe : .caution, lastUsed: file.modified,
                    action: .delete(path: file.path),
                    note: LText("装完就用不到了；需要时可以重新下载", "Not needed after installing; download again if needed"),
                    path: file.path))
            }
        }
        // iTunes / 访达下载的 iOS 固件
        for file in FileWalker.files(under: context.path("Library/iTunes/iPhone Software Updates"), maxDepth: 1)
        where file.path.hasSuffix(".ipsw") {
            let name = (file.path as NSString).lastPathComponent
            items.append(CleanItem(
                id: itemID(file.path), ruleID: id, category: category, title: LText(verbatim: name),
                detail: LText("iOS 固件", "iOS firmware"), bytes: file.bytes, risk: .safe, action: .delete(path: file.path),
                note: LText("更新时会重新下载", "Downloaded again when updating"), path: file.path))
        }
        // macOS 安装器（"安装 macOS xxx.app"）
        let names = (try? FileManager.default.contentsOfDirectory(atPath: "/Applications")) ?? []
        for name in names where name.hasPrefix("Install macOS ") && name.hasSuffix(".app") {
            let path = "/Applications/" + name
            let size = DiskUsage.allocatedSize(of: path)
            items.append(CleanItem(
                id: itemID(path), ruleID: id, category: category, title: LText(verbatim: name),
                detail: LText("macOS 安装器", "macOS installer"), bytes: size.bytes, risk: .caution,
                action: .trash(path: path),
                note: LText("只在重装或升级系统时用到；可从 App Store 重新下载", "Only needed to reinstall macOS; re-download from the App Store"),
                path: path))
        }
        return report(items: items, summary: LargeFilesRule.skippedSummary(skipped))
    }
}

/// iPhone / iPad 本地备份（访达 / iTunes）。每台设备最新的备份标危险。需要完全磁盘访问权限。
public struct DeviceBackupRule: CleanRule {
    public let id = "devices.backups"
    public let category = Category.devices
    public let title = LText("iPhone / iPad 备份", "iPhone / iPad backups")

    static let folder = "Library/Application Support/MobileSync/Backup"

    public init() {}

    public func scan(_ context: ScanContext) async -> RuleReport {
        let base = context.path(Self.folder)
        guard context.canAccess(base) else { return report(status: .unavailable(ScanContext.needsFullDiskAccess)) }
        guard FileManager.default.fileExists(atPath: base) else { return report() }
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: base) else {
            return report(status: .unavailable(LText(
                "需要“完全磁盘访问权限”才能查看设备备份", "Full Disk Access is needed to see device backups")))
        }
        struct Backup { var path: String; var device: String; var deviceID: String; var date: Date?; var model: String? }
        var backups: [Backup] = []
        for name in names where !name.hasPrefix(".") {
            let path = base + "/" + name
            let info = NSDictionary(contentsOfFile: path + "/Info.plist")
            backups.append(Backup(
                path: path,
                device: info?["Device Name"] as? String ?? name,
                deviceID: info?["Unique Identifier"] as? String ?? info?["Target Identifier"] as? String ?? name,
                date: info?["Last Backup Date"] as? Date,
                model: info?["Product Name"] as? String))
        }
        let newestPerDevice = Dictionary(grouping: backups, by: \.deviceID).compactMapValues { group in
            group.max { ($0.date ?? .distantPast) < ($1.date ?? .distantPast) }?.path
        }
        let sizes = await DiskUsage.allocatedSizes(of: backups.map(\.path))
        let items = backups.compactMap { backup -> CleanItem? in
            guard let size = sizes[backup.path], size.bytes > 0 else { return nil }
            let newest = newestPerDevice[backup.deviceID] == backup.path
            var detailParts: [LText] = []
            if let model = backup.model { detailParts.append(LText(verbatim: model)) }
            if let days = context.daysSince(backup.date) {
                detailParts.append(LText("备份于 ", "Backed up ").appending(RelativeTime.describe(days: days)))
            }
            return CleanItem(
                id: itemID(backup.path), ruleID: id, category: category,
                title: LText(verbatim: backup.device), detail: LText.joined(detailParts),
                bytes: size.bytes, risk: newest ? .danger : .caution, lastUsed: backup.date,
                action: .delete(path: backup.path),
                note: newest
                    ? LText("这是这台设备最新的本地备份，删了就没有本地备份了（iCloud 备份不受影响）",
                            "The newest local backup of this device; deleting leaves no local backup (iCloud backups unaffected)")
                    : LText("同一台设备有更新的备份", "A newer backup of this device exists"),
                path: backup.path)
        }
        return report(items: items)
    }
}

/// 遍历目录下的普通文件（跳过隐藏文件和包内部，如 .photoslibrary、.app）。
enum FileWalker {
    struct File {
        var path: String
        var bytes: Int64
        var modified: Date?
    }

    static func files(under root: String, maxDepth: Int = 12) -> [File] {
        let keys: [URLResourceKey] = [.isRegularFileKey, .totalFileAllocatedSizeKey, .contentModificationDateKey]
        guard let enumerator = FileManager.default.enumerator(
            at: URL(fileURLWithPath: root), includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles, .skipsPackageDescendants])
        else { return [] }
        var files: [File] = []
        for case let url as URL in enumerator {
            if enumerator.level > maxDepth { enumerator.skipDescendants(); continue }
            guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true else { continue }
            files.append(File(path: url.path, bytes: Int64(values.totalFileAllocatedSize ?? 0),
                              modified: values.contentModificationDate))
        }
        return files
    }
}
