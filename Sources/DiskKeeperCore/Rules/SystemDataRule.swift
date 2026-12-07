import Foundation

/// 把"系统数据"讲清楚：交换文件、macOS 本身、本地快照、临时文件、系统级缓存。几乎都只能看，不能清。
public struct SystemDataRule: CleanRule {
    public let id = "system.data"
    public let category = Category.systemData
    public let title = LText("系统数据", "System data")

    /// 系统级缓存目录（测试可替换）。
    public var systemCachePaths: [String]

    public init(systemCachePaths: [String] = ["/Library/Caches", "/private/var/log", "/Library/Logs"]) {
        self.systemCachePaths = systemCachePaths
    }

    public func scan(_ context: ScanContext) async -> RuleReport {
        var items: [CleanItem] = []
        let volumes = await apfsVolumes(context.runner)

        // 交换文件
        if let vm = volumes.first(where: { $0.roles.contains("VM") }), vm.bytes > 0 {
            var detail = LText("内存不够用时，macOS 把内存内容暂存到磁盘", "macOS moves memory to disk when RAM runs short")
            if let swap = await swapUsage(context.runner) {
                detail = LText.joined([detail, LText("当前已用 \(Bytes.format(swap.used)) / \(Bytes.format(swap.total))",
                                                     "\(Bytes.format(swap.used)) of \(Bytes.format(swap.total)) in use")])
            }
            items.append(info("swap", LText("交换文件（虚拟内存）", "Swap (virtual memory)"), vm.bytes, detail: detail,
                              note: LText("重启电脑后会释放。如果一直很大，说明常同时开很多应用或内存偏小",
                                          "Freed when you restart. If it stays large, you often run many apps at once or RAM is tight")))
        }

        // macOS 本身
        let systemRoles: Set<String> = ["System", "Preboot", "Recovery", "Update"]
        let osBytes = volumes.filter { !$0.roles.isEmpty && $0.roles.allSatisfy(systemRoles.contains) }
            .reduce(Int64(0)) { $0 + $1.bytes }
        if osBytes > 0 {
            items.append(info("macos", LText("macOS 系统", "macOS itself"), osBytes,
                              detail: LText("系统、启动和恢复分区", "System, boot and recovery volumes"),
                              note: LText("系统本身，不能也不需要清理", "The operating system; cannot and need not be cleaned")))
        }

        // 本地快照
        if let result = try? await context.runner.run("tmutil", ["listlocalsnapshots", "/"], timeout: 30), result.succeeded {
            let count = result.stdout.split(separator: "\n").filter { $0.contains("com.apple") }.count
            if count > 0 {
                items.append(info("snapshots", LText("时间机器本地快照（\(count) 个）", "Time Machine local snapshots (\(count))"), 0,
                                  detail: LText("大小系统不公开", "macOS does not report their size"),
                                  note: LText("空间不足时系统会自动删除；也可在终端运行 tmutil deletelocalsnapshots /",
                                              "Removed automatically when space runs low; or run tmutil deletelocalsnapshots / in Terminal")))
            }
        }

        // 临时文件
        var tempBytes: Int64 = 0
        for name in ["DARWIN_USER_TEMP_DIR", "DARWIN_USER_CACHE_DIR"] {
            if let result = try? await context.runner.run("getconf", [name], timeout: 10), result.succeeded {
                let path = result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
                if !path.isEmpty { tempBytes += DiskUsage.allocatedSize(of: path).bytes }
            }
        }
        if tempBytes > 0 {
            items.append(info("temp", LText("应用临时文件", "App temporary files"), tempBytes,
                              detail: LText("应用运行时放的临时文件和缓存", "Temporary files and caches apps create while running"),
                              note: LText("正在用的应用需要它们；重启后系统会清理一部分", "Running apps need them; macOS clears some on restart")))
        }

        // 系统级缓存与日志
        let systemCaches = systemCachePaths.reduce(Int64(0)) { $0 + DiskUsage.allocatedSize(of: $1).bytes }
        if systemCaches > 0 {
            items.append(info("systemCaches", LText("系统级缓存与日志", "System-wide caches & logs"), systemCaches,
                              detail: LText("所有用户共用，归系统管理", "Shared by all users and managed by macOS"),
                              note: LText("需要管理员权限，macOS 会自动管理", "Requires admin rights; macOS manages them")))
        }
        return report(items: items)
    }

    private func info(_ key: String, _ title: LText, _ bytes: Int64, detail: LText, note: LText) -> CleanItem {
        CleanItem(id: itemID(key), ruleID: id, category: category, title: title, detail: detail, bytes: bytes,
                  risk: .safe, action: nil, note: note)
    }

    // MARK: - 解析

    struct Volume {
        var name: String
        var roles: [String]
        var bytes: Int64
    }

    /// 根目录所在 APFS 容器里的各卷。
    func apfsVolumes(_ runner: CommandRunner) async -> [Volume] {
        guard let info = try? await runner.run("diskutil", ["info", "-plist", "/"], timeout: 30), info.succeeded,
              let infoPlist = Self.plist(info.stdout) as? [String: Any],
              let container = infoPlist["APFSContainerReference"] as? String,
              let list = try? await runner.run("diskutil", ["apfs", "list", "-plist"], timeout: 30), list.succeeded
        else { return [] }
        return Self.volumes(inContainer: container, listPlist: list.stdout)
    }

    static func volumes(inContainer container: String, listPlist: String) -> [Volume] {
        guard let root = plist(listPlist) as? [String: Any],
              let containers = root["Containers"] as? [[String: Any]],
              let match = containers.first(where: { $0["ContainerReference"] as? String == container }),
              let volumes = match["Volumes"] as? [[String: Any]]
        else { return [] }
        return volumes.map {
            Volume(name: $0["Name"] as? String ?? "", roles: $0["Roles"] as? [String] ?? [],
                   bytes: ($0["CapacityInUse"] as? NSNumber)?.int64Value ?? 0)
        }
    }

    private func swapUsage(_ runner: CommandRunner) async -> (used: Int64, total: Int64)? {
        guard let result = try? await runner.run("sysctl", ["-n", "vm.swapusage"], timeout: 10), result.succeeded
        else { return nil }
        return Self.parseSwap(result.stdout)
    }

    /// "total = 24576.00M  used = 23842.31M  free = 733.69M  (encrypted)"
    static func parseSwap(_ text: String) -> (used: Int64, total: Int64)? {
        func value(_ key: String) -> Int64? {
            guard let range = text.range(of: key + " = ") else { return nil }
            let token = text[range.upperBound...].prefix { !$0.isWhitespace }
            let unit = token.last
            guard let number = Double(token.dropLast()) else { return nil }
            let multiplier: Double = unit == "G" ? 1_073_741_824 : unit == "K" ? 1024 : 1_048_576
            return Int64(number * multiplier)
        }
        guard let used = value("used"), let total = value("total") else { return nil }
        return (used, total)
    }

    static func plist(_ text: String) -> Any? {
        try? PropertyListSerialization.propertyList(from: Data(text.utf8), format: nil)
    }
}
