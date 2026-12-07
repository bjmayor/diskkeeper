import Foundation

/// Xcode 的 DeviceSupport：每个设备型号只保留最高系统版本，其余列为可删。
public struct DeviceSupportRule: CleanRule {
    public let id = "xcode.deviceSupport"
    public let category = Category.xcode
    public let title = LText("旧的设备支持文件", "Old device support files")

    static let folders = ["iOS", "watchOS", "tvOS", "visionOS", "macOS"]
        .map { "Library/Developer/Xcode/\($0) DeviceSupport" }

    public init() {}

    public func claimedPaths(home: String) -> [String] { Self.folders.map { home + "/" + $0 } }

    public func scan(_ context: ScanContext) async -> RuleReport {
        var removable: [(path: String, name: String)] = []
        for folder in Self.folders {
            let full = context.path(folder)
            guard let names = try? FileManager.default.contentsOfDirectory(atPath: full) else { continue }
            let parsed = names.compactMap(Self.parse)
            let grouped = Dictionary(grouping: parsed, by: \.model)
            for (_, entries) in grouped {
                guard let newest = entries.max(by: { $0.version.lexicographicallyPrecedes($1.version) })
                else { continue }
                for entry in entries where entry.name != newest.name {
                    removable.append((full + "/" + entry.name, entry.name))
                }
            }
        }
        let sizes = await DiskUsage.allocatedSizes(of: removable.map(\.path))
        let items = removable.compactMap { entry -> CleanItem? in
            guard let size = sizes[entry.path], size.bytes > 0 else { return nil }
            return CleanItem(
                id: itemID(entry.path), ruleID: id, category: category, title: LText(verbatim: entry.name),
                detail: LText("同型号已有更新的系统版本", "A newer OS version exists for this device model"),
                bytes: size.bytes, risk: .safe, action: .delete(path: entry.path),
                note: LText("再连接这个系统版本的设备时，Xcode 会重新准备（几分钟）",
                            "Xcode re-prepares it (a few minutes) if a device on this OS version connects again"),
                path: entry.path)
        }
        return report(items: items)
    }

    struct Entry {
        var name: String
        var model: String
        var version: [Int]
    }

    /// "iPhone13,2 18.5 (22F76)" → model "iPhone13,2", version [18, 5]；老格式 "17.0 (21A329)" → model ""。
    static func parse(_ name: String) -> Entry? {
        var tokens = name.split(separator: " ").map(String.init)
        var model = ""
        if let first = tokens.first, first.contains(",") {
            model = first
            tokens.removeFirst()
        }
        guard let versionToken = tokens.first else { return nil }
        let parts = versionToken.split(separator: ".").compactMap { Int($0) }
        guard !parts.isEmpty, parts.count == versionToken.split(separator: ".").count else { return nil }
        return Entry(name: name, model: model, version: parts)
    }
}
