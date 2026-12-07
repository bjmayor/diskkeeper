import Foundation

/// Homebrew：用 `brew cleanup -n` 估算，执行 `brew cleanup -s --prune=all`（会删 Cellar 里的旧版本，不只是下载缓存）。
public struct HomebrewRule: CleanRule {
    public let id = "caches.homebrew"
    public let category = Category.packageCaches
    public let title = LText("Homebrew 旧版本和下载缓存", "Homebrew old versions & downloads")

    public init() {}

    public func claimedPaths(home: String) -> [String] { [home + "/Library/Caches/Homebrew"] }

    public func scan(_ context: ScanContext) async -> RuleReport {
        guard await context.runner.locate("brew") != nil else {
            return report(status: .unavailable(LText("没有安装 Homebrew", "Homebrew is not installed")))
        }
        guard let result = try? await context.runner.run(
            "brew", ["cleanup", "-n", "-s", "--prune=all"], timeout: 180), result.succeeded
        else {
            return report(status: .unavailable(LText("brew 运行失败", "brew failed to run")))
        }
        let bytes = Self.parseWouldFree(result.stdout)
        guard bytes > 0 else { return report() }
        return report(items: [CleanItem(
            id: itemID("cleanup"), ruleID: id, category: category, title: title,
            bytes: bytes, risk: .safe, action: .command(tool: "brew", args: ["cleanup", "-s", "--prune=all"]),
            note: LText("删除已升级软件的旧版本和安装包缓存", "Removes outdated versions and downloaded bottles"),
            path: context.path("Library/Caches/Homebrew"))])
    }

    /// "==> This operation would free approximately 355.3MB of disk space."
    static func parseWouldFree(_ output: String) -> Int64 {
        guard let line = output.split(separator: "\n").last(where: { $0.contains("would free approximately") })
        else { return 0 }
        guard let range = line.range(of: "approximately ") else { return 0 }
        let rest = line[range.upperBound...]
        let token = rest.split(separator: " ").first.map(String.init) ?? ""
        return Bytes.parseDocker(token)
    }
}

/// pnpm store：`pnpm store prune` 只删没被任何项目引用的包，所以大小是上限估算。
public struct PnpmRule: CleanRule {
    public let id = "caches.pnpm"
    public let category = Category.packageCaches
    public let title = LText("pnpm 包仓库（只删没被引用的包）", "pnpm store (unreferenced packages only)")

    public init() {}

    public func claimedPaths(home: String) -> [String] { [home + "/Library/pnpm/store"] }

    public func scan(_ context: ScanContext) async -> RuleReport {
        // prune 只删没被引用的包，仓库本身一直很大；刚清过就别再列出来，否则"可清理"永远清不到 0。
        if let last = context.lastCleaned[id], context.now.timeIntervalSince(last) < 7 * 86400 {
            return report()
        }
        guard await context.runner.locate("pnpm") != nil else {
            return report(status: .unavailable(LText("没有安装 pnpm", "pnpm is not installed")))
        }
        guard let result = try? await context.runner.run("pnpm", ["store", "path"], timeout: 30), result.succeeded
        else { return report(status: .unavailable(LText("pnpm 运行失败", "pnpm failed to run"))) }
        let storePath = result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        let size = DiskUsage.allocatedSize(of: storePath)
        guard size.bytes > 0 else { return report() }
        return report(items: [CleanItem(
            id: itemID("prune"), ruleID: id, category: category, title: title,
            detail: LText("仓库共 \(Bytes.format(size.bytes))，实际释放会少一些",
                          "Store is \(Bytes.format(size.bytes)); actual savings will be smaller"),
            bytes: size.bytes, isEstimate: true, risk: .safe,
            action: .command(tool: "pnpm", args: ["store", "prune"]),
            note: LText("项目在用的包不受影响", "Packages used by your projects are kept"), path: storePath)])
    }
}
