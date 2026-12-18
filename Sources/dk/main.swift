import AppKit
import DiskKeeperCore
import Foundation

// 开发期调试用 CLI：在真机上验证 Core。不对外发布。
//
//   dk scan  [--roots a,b] [--json] [--limit N]
//   dk clean (--safe | --rule ID ... | --item ID ...) [--roots a,b] [--yes]
//   dk auto  只列出自动清理此刻会清哪些（不执行）
//   dk cargo-stale <target 目录> [--min-age 秒]   只列出过期的 Cargo 构建单元（不删）
//   dk load  读一次 CPU / 负载 / 内存 / 交换空间（和菜单栏面板同口径，用来对照 top、sysctl vm.swapusage）
//   dk update [--current 版本]   查一次 GitHub 上的最新版本（和 App 的检查更新同口径，ADR 0009）

let home = NSHomeDirectory()
var arguments = Array(CommandLine.arguments.dropFirst())

@MainActor func takeOption(_ name: String) -> String? {
    guard let index = arguments.firstIndex(of: name), index + 1 < arguments.count else { return nil }
    let value = arguments[index + 1]
    arguments.removeSubrange(index...(index + 1))
    return value
}

@MainActor func takeAll(_ name: String) -> [String] {
    var values: [String] = []
    while let value = takeOption(name) { values.append(value) }
    return values
}

@MainActor func takeFlag(_ name: String) -> Bool {
    guard let index = arguments.firstIndex(of: name) else { return false }
    arguments.remove(at: index)
    return true
}

func defaultRoots() -> [String] {
    ["Developer", "Projects", "code", "src", "workspace", "dev", "repos", "git", "GitHub"]
        .map { home + "/" + $0 }
        .filter { FileManager.default.fileExists(atPath: $0) }
}

func pad(_ text: String, _ width: Int) -> String {
    // 中文按两个宽度算。
    let visual = text.reduce(0) { $0 + ($1.unicodeScalars.first!.value > 0x2E80 ? 2 : 1) }
    return text + String(repeating: " ", count: max(0, width - visual))
}

func printSpace() {
    if let space = try? DiskUsage.volumeSpace(at: home) {
        print("可用 \(Bytes.format(space.availableForImportantUsage))（真正空闲 \(Bytes.format(space.available))）/ 共 \(Bytes.format(space.total))")
    }
}

func scan(roots: [String]) async -> (reports: [RuleReport], seconds: Double) {
    let context = ScanContext(home: home, projectRoots: roots, runner: ProcessRunner(home: home))
    let start = Date()
    let reports = await Scanner(context: context).scanAll()
    return (reports, Date().timeIntervalSince(start))
}

func riskMark(_ item: CleanItem) -> String {
    guard item.isCleanable else { return "[信息]" }
    switch item.risk {
    case .safe: return "[x 安全]"
    case .caution: return "[ 谨慎]"
    case .danger: return "[ 危险]"
    }
}

let command = arguments.first ?? "scan"
if !arguments.isEmpty { arguments.removeFirst() }
let roots = takeOption("--roots").map { $0.split(separator: ",").map(String.init) } ?? defaultRoots()

switch command {
case "scan":
    let asJSON = takeFlag("--json")
    let limit = Int(takeOption("--limit") ?? "12") ?? 12
    let (reports, seconds) = await scan(roots: roots)
    if asJSON {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        FileHandle.standardOutput.write(try encoder.encode(reports))
        break
    }
    printSpace()
    print("项目根目录：\(roots.joined(separator: ", "))")
    print("扫描耗时 \(String(format: "%.1f", seconds)) 秒\n")
    var byCategory: [DiskKeeperCore.Category: Int64] = [:]
    var defaultTotal: Int64 = 0
    for category in DiskKeeperCore.Category.allCases {
        let group = reports.filter { $0.category == category }
        let items = group.flatMap(\.items)
        let cleanable = items.filter(\.isCleanable).reduce(Int64(0)) { $0 + $1.bytes }
        byCategory[category] = cleanable
        print("══ \(category.title.zh)  可清理 \(Bytes.format(cleanable))")
        for report in group {
            if case .unavailable(let reason) = report.status {
                print("   · \(report.title.zh)：\(reason.zh)")
            }
            if let summary = report.summary { print("   · \(report.title.zh)：\(summary.zh)") }
        }
        for item in items.sorted(by: { $0.bytes > $1.bytes }).prefix(limit) {
            let size = (item.isEstimate ? "≤" : "") + Bytes.format(item.bytes)
            print("  \(pad(riskMark(item), 9)) \(pad(size, 10)) \(item.title.zh)")
            if let detail = item.detail { print("  \(String(repeating: " ", count: 20))\(detail.zh)") }
        }
        if items.count > limit { print("  … 另有 \(items.count - limit) 项") }
        defaultTotal += items.filter(\.selectedByDefault).reduce(Int64(0)) { $0 + $1.bytes }
        print("")
    }
    let allCleanable = byCategory.values.reduce(0, +)
    print("合计可清理 \(Bytes.format(allCleanable))；其中默认勾选（安全项）\(Bytes.format(defaultTotal))")

case "clean":
    let safe = takeFlag("--safe")
    let yes = takeFlag("--yes")
    let ruleIDs = takeAll("--rule")
    let itemIDs = takeAll("--item")
    guard safe || !ruleIDs.isEmpty || !itemIDs.isEmpty else {
        print("用法：dk clean (--safe | --rule ID ... | --item ID ...) [--yes]")
        exit(2)
    }
    let (reports, _) = await scan(roots: roots)
    let all = reports.flatMap(\.items).filter(\.isCleanable)
    let selected = all.filter { item in
        (safe && item.selectedByDefault)
            || ruleIDs.contains(item.ruleID)
            || itemIDs.contains { item.id == $0 || item.id.hasPrefix($0) }
    }
    guard !selected.isEmpty else {
        print("没有匹配的可清理项")
        exit(0)
    }
    printSpace()
    print("将清理 \(selected.count) 项，预计释放 \(Bytes.format(selected.reduce(0) { $0 + $1.bytes }))：")
    for item in selected {
        print("  \(pad(riskMark(item), 9)) \(pad(Bytes.format(item.bytes), 10)) \(item.title.zh)  [\(item.id)]")
    }
    if !yes {
        print("确认执行？输入 yes 继续：", terminator: "")
        guard readLine()?.trimmingCharacters(in: .whitespaces) == "yes" else {
            print("已取消")
            exit(1)
        }
    }
    let cleaner = Cleaner(home: home, runner: ProcessRunner(home: home))
    let report = await cleaner.clean(selected) { event in
        switch event {
        case .started(let item, let index, let total):
            print("(\(index + 1)/\(total)) \(item.title.zh) …", terminator: "")
            fflush(stdout)
        case .finished(let outcome):
            if outcome.succeeded {
                print(outcome.warning.map { " 完成（\($0)）" } ?? " 完成")
            } else {
                print(" 失败：\(outcome.error ?? "")")
            }
        }
    }
    try? History().append(report)
    print("\n成功 \(report.succeededCount) / 失败 \(report.failedCount)；实际释放 \(Bytes.format(report.measuredFreedBytes))（Docker 可能延迟回收）")
    printSpace()

case "composition":
    if let group = takeOption("--top").flatMap(CompositionGroup.init(rawValue:)) {
        let leaves = DiskComposition.plan(home: home, projectRoots: roots).filter { $0.group == group }
        let sizes = await DiskUsage.allocatedSizes(of: leaves.map(\.path), concurrency: 12)
        for (path, size) in sizes.sorted(by: { $0.value.bytes > $1.value.bytes }).prefix(25) {
            print("  \(pad(Bytes.format(size.bytes), 10)) \(path.replacingOccurrences(of: home + "/", with: "~/"))")
        }
        break
    }
    let composition = await DiskComposition.measure(projectRoots: roots)
    print("耗时 \(String(format: "%.1f", composition.duration)) 秒，无权限条目 \(composition.unreadable)")
    print("已用 \(Bytes.format(composition.used)) / 共 \(Bytes.format(composition.space.total))，可用 \(Bytes.format(composition.space.availableForImportantUsage))")
    for group in CompositionGroup.allCases.sorted(by: { (composition.bytes[$0] ?? 0) > (composition.bytes[$1] ?? 0) }) {
        print("  \(pad(group.title.zh, 14)) \(Bytes.format(composition.bytes[group] ?? 0))")
    }

case "cargo-stale":
    let minimumAge = takeOption("--min-age").flatMap(Double.init) ?? 3600
    guard let target = arguments.first else { print("用法：dk cargo-stale <target 目录> [--min-age 秒]"); exit(2) }
    let units = CargoBuildUnits.units(inTarget: target)
    let stale = CargoBuildUnits.stale(units, minimumAge: minimumAge)
    let sizes = await DiskUsage.allocatedSizes(of: stale.map(\.path))
    let total = stale.reduce(Int64(0)) { $0 + (sizes[$1.path]?.bytes ?? 0) }
    print("单元 \(units.count)，过期 \(stale.count)，共 \(Bytes.format(total))")
    for unit in stale.sorted(by: { $0.path < $1.path }) {
        print("  \(pad(Bytes.format(sizes[unit.path]?.bytes ?? 0), 10)) \(unit.path.dropFirst(target.count + 1))")
    }

case "auto":
    let (reports, _) = await scan(roots: roots)
    let running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
    let all = reports.flatMap(\.items)
    let chosen = AutoClean.eligible(all, runningAppIDs: running)
    let skipped = all.filter(\.selectedByDefault).filter { item in !chosen.contains { $0.id == item.id } }
    for item in chosen.sorted(by: { $0.bytes > $1.bytes }) {
        print("  \(pad(Bytes.format(item.bytes), 10)) \(pad(item.category.title.zh, 10)) \(item.title.zh)")
    }
    let total = chosen.reduce(Int64(0)) { $0 + $1.bytes }
    print("自动清理会清 \(chosen.count) 项，共 \(Bytes.format(total))\(total < AutoClean.minimumBytes ? "（不到 500 MB，不会动手）" : "")")
    print("智能清理里有、但自动清理跳过的 \(skipped.count) 项（\(Bytes.format(skipped.reduce(Int64(0)) { $0 + $1.bytes }))）：")
    for item in skipped.sorted(by: { $0.bytes > $1.bytes }).prefix(15) {
        print("  \(pad(Bytes.format(item.bytes), 10)) \(item.title.zh)\(item.path.map { "  " + $0.replacingOccurrences(of: home + "/", with: "~/") } ?? "")")
    }

case "load":
    guard let before = SystemLoad.readCPUTicks() else { print("读不到 CPU 计数"); exit(1) }
    try? await Task.sleep(for: .seconds(1))
    if let after = SystemLoad.readCPUTicks(), let usage = SystemLoad.cpuUsage(from: before, to: after) {
        print("CPU  \(Int((usage * 100).rounded()))%（1 秒内，全部核心平均）")
    }
    if let load = SystemLoad.readLoadAverage() {
        let cores = SystemLoad.coreCount
        print(String(format: "负载 %.1f / %.1f / %.1f（1 / 5 / 15 分钟），%d 核，1 分钟是核心数的 %.1f 倍，%@",
                     load.one, load.five, load.fifteen, cores, SystemLoad.loadRatio(load, cores: cores),
                     "\(SystemLoad.loadSeverity(load, cores: cores))"))
    }
    if let memory = SystemLoad.readMemory() {
        let pressure = memory.pressure.map { "\($0)" } ?? "未知"
        print(String(format: "内存 %.2f / %.0f GB（1024 进制），压力 %@",
                     SystemLoad.gigabytes(memory.used), SystemLoad.gigabytes(memory.total), pressure))
    }
    if let swap = SystemLoad.readSwap() {
        let severity = SystemLoad.swapSeverity(used: swap.used, physicalMemory: Int64(clamping: ProcessInfo.processInfo.physicalMemory))
        print(String(format: "交换 已用 %.2f GB（系统当前分配 %.2f GB），%@",
                     SystemLoad.gigabytes(swap.used), SystemLoad.gigabytes(swap.total), "\(severity)"))
    }

case "update":
    let currentText = takeOption("--current") ?? "0.0.0"
    guard let current = UpdateCheck.Version(currentText) else { print("版本号不对：\(currentText)"); exit(2) }
    do {
        let outcome = try await UpdateCheck.check(current: current) { url in
            var request = URLRequest(url: url, timeoutInterval: 20)
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            request.setValue("DiskKeeper-dk", forHTTPHeaderField: "User-Agent")
            let (data, response) = try await URLSession.shared.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard status == 200 else { throw NSError(domain: "HTTP", code: status) }
            return data
        }
        switch outcome {
        case .upToDate(let latest):
            print("已是最新：当前 \(current)，GitHub 最新 \(latest)")
        case .available(let release):
            print("有新版本 \(release.version)（当前 \(current)）：\(release.pageURL.absoluteString)")
            print(UpdateCheck.changes(fromNotes: release.notes) ?? "（正文里没有变更列表）")
        }
        print("Homebrew 安装：\(UpdateCheck.installedViaHomebrew() ? "是（提示 \(UpdateCheck.brewUpgradeCommand)）" : "否")")
    } catch {
        print("检查失败：\(error)")
        exit(1)
    }

default:
    print("用法：dk scan | dk clean | dk composition | dk auto | dk cargo-stale | dk load | dk update")
    exit(2)
}
