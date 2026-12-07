import Foundation

/// iOS 模拟器：不可用设备、久未启动的设备、可抹掉的设备、旧 runtime；每台设备列出装了哪些 App。
public struct SimulatorRule: CleanRule {
    public let id = "simulators"
    public let category = Category.simulators
    public let title = LText("模拟器", "Simulators")

    /// 多少天没启动算"久未使用"。
    public var staleDays: Double = 30

    public init(staleDays: Double = 30) { self.staleDays = staleDays }

    public func scan(_ context: ScanContext) async -> RuleReport {
        guard let devicesResult = try? await context.runner.run(
            "xcrun", ["simctl", "list", "devices", "-j"], timeout: 60),
            devicesResult.succeeded,
            let list = try? JSONDecoder().decode(DeviceList.self, from: Data(devicesResult.stdout.utf8))
        else {
            return report(status: .unavailable(LText("没有找到 Xcode 命令行工具", "Xcode command line tools not found")))
        }

        var items: [CleanItem] = []
        var unavailable: [(Device, Int64)] = []
        let iso = ISO8601DateFormatter()

        for (runtimeKey, devices) in list.devices {
            let runtimeName = Self.runtimeName(runtimeKey)
            for device in devices {
                let bytes = device.dataPathSize ?? DiskUsage.allocatedSize(of: device.dataPath ?? "").bytes
                if device.isAvailable == false {
                    unavailable.append((device, bytes))
                    continue
                }
                guard bytes > 0 else { continue }
                let lastBoot = device.lastBootedAt.flatMap { iso.date(from: $0) }
                let days = context.daysSince(lastBoot)
                let apps = device.dataPath.map { Self.installedApps(dataPath: $0) } ?? []

                var detailParts: [LText] = []
                if !apps.isEmpty {
                    let list = apps.prefix(4).joined(separator: ", ") + (apps.count > 4 ? "…" : "")
                    detailParts.append(LText("装了 \(list)", "Apps: \(list)"))
                }
                detailParts.append(days.map {
                    LText("上次启动 ", "Last booted ").appending(RelativeTime.describe(days: $0))
                } ?? LText("从没启动过", "Never booted"))

                let title = LText("\(device.name) · \(runtimeName)", "\(device.name) · \(runtimeName)")
                let base = CleanItem(
                    id: itemID(device.udid), ruleID: id, category: category, title: title,
                    detail: LText.joined(detailParts), bytes: bytes, risk: .caution, lastUsed: lastBoot,
                    action: nil, note: LText("", ""), path: device.dataPath)

                var item = base
                if device.state == "Booted" {
                    item.note = LText("正在运行，先关掉再清理", "Running; shut it down before cleaning")
                } else if days == nil || days! >= staleDays {
                    item.action = .command(tool: "xcrun", args: ["simctl", "delete", device.udid])
                    item.note = LText("删除这台模拟器和里面的 App 数据；需要时在 Xcode 里重建",
                                      "Deletes this simulator and its app data; recreate it in Xcode if needed")
                } else {
                    item.action = .command(tool: "xcrun", args: ["simctl", "erase", device.udid])
                    item.isEstimate = true
                    item.note = LText("抹掉里面的 App 和数据，设备保留（会剩一点系统数据）",
                                      "Erases its apps and data but keeps the device (some system data remains)")
                }
                items.append(item)
            }
        }

        if !unavailable.isEmpty {
            let total = unavailable.reduce(Int64(0)) { $0 + $1.1 }
            items.append(CleanItem(
                id: itemID("unavailable"), ruleID: id, category: category,
                title: LText("不可用的模拟器（\(unavailable.count) 台）", "Unavailable simulators (\(unavailable.count))"),
                detail: LText("对应的系统版本已卸载", "Their OS runtimes are no longer installed"),
                bytes: total, risk: .safe,
                action: .command(tool: "xcrun", args: ["simctl", "delete", "unavailable"]),
                note: LText("已经无法启动，删了没有影响", "They can no longer boot; removing them has no downside")))
        }

        items += await runtimeItems(context)
        return report(items: items)
    }

    /// 每个平台保留最新的 runtime，其余列为可删。
    private func runtimeItems(_ context: ScanContext) async -> [CleanItem] {
        guard let result = try? await context.runner.run("xcrun", ["simctl", "runtime", "list", "-j"], timeout: 60),
              result.succeeded,
              let runtimes = try? JSONDecoder().decode([String: Runtime].self, from: Data(result.stdout.utf8))
        else { return [] }
        let grouped = Dictionary(grouping: runtimes.values, by: { $0.platformIdentifier ?? "" })
        var items: [CleanItem] = []
        for (_, group) in grouped {
            let sorted = group.sorted { Self.versionParts($0.version).lexicographicallyPrecedes(Self.versionParts($1.version)) }
            for runtime in sorted.dropLast() where runtime.deletable != false {
                let name = Self.runtimeName(runtime.runtimeIdentifier ?? "") + " (\(runtime.build ?? ""))"
                items.append(CleanItem(
                    id: itemID("runtime:\(runtime.identifier)"), ruleID: id, category: category,
                    title: LText("模拟器系统 \(name)", "Simulator runtime \(name)"),
                    detail: LText("同平台有更新的版本", "A newer runtime is installed"),
                    bytes: runtime.sizeBytes ?? 0, risk: .caution,
                    action: .command(tool: "xcrun", args: ["simctl", "runtime", "delete", runtime.identifier]),
                    note: LText("用这个系统版本的模拟器将无法启动；需要时在 Xcode 设置里重新下载",
                                "Simulators on this OS version stop working; re-download in Xcode settings if needed")))
            }
        }
        return items
    }

    // MARK: - 解析

    struct DeviceList: Decodable {
        var devices: [String: [Device]]
    }

    struct Device: Decodable {
        var udid: String
        var name: String
        var state: String?
        var isAvailable: Bool?
        var dataPath: String?
        var dataPathSize: Int64?
        var lastBootedAt: String?
    }

    struct Runtime: Decodable {
        var identifier: String
        var version: String?
        var build: String?
        var platformIdentifier: String?
        var runtimeIdentifier: String?
        var sizeBytes: Int64?
        var deletable: Bool?
    }

    /// "com.apple.CoreSimulator.SimRuntime.iOS-26-1" → "iOS 26.1"
    static func runtimeName(_ key: String) -> String {
        let last = key.split(separator: ".").last.map(String.init) ?? key
        let parts = last.split(separator: "-")
        guard let platform = parts.first, parts.count > 1 else { return last }
        return "\(platform) " + parts.dropFirst().joined(separator: ".")
    }

    static func versionParts(_ version: String?) -> [Int] {
        (version ?? "").split(separator: ".").compactMap { Int($0) }
    }

    /// 读设备数据目录里装的 App 名字（排除 UI 测试 Runner）。
    static func installedApps(dataPath: String) -> [String] {
        let bundleRoot = dataPath + "/Containers/Bundle/Application"
        guard let containers = try? FileManager.default.contentsOfDirectory(atPath: bundleRoot) else { return [] }
        var names: [String] = []
        for container in containers {
            let containerPath = bundleRoot + "/" + container
            let entries = (try? FileManager.default.contentsOfDirectory(atPath: containerPath)) ?? []
            for entry in entries where entry.hasSuffix(".app") && !entry.hasSuffix("-Runner.app") {
                let plistPath = containerPath + "/" + entry + "/Info.plist"
                let info = NSDictionary(contentsOfFile: plistPath)
                let name = info?["CFBundleDisplayName"] as? String
                    ?? info?["CFBundleName"] as? String
                    ?? String(entry.dropLast(4))
                names.append(name)
            }
        }
        return names.sorted()
    }
}
