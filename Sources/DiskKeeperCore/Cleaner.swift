import Foundation

public struct ItemOutcome: Sendable, Hashable, Codable {
    public var itemID: String
    public var ruleID: String
    public var category: Category
    public var title: String
    public var estimatedBytes: Int64
    public var succeeded: Bool
    public var error: String?
    /// 成功但有部分子项没删掉（如清空日志时个别目录无权限）。
    public var warning: String?
    /// 移到了废纸篓：要清空废纸篓才真正释放（旧历史记录里没有这个字段）。
    public var movedToTrash: Bool? = nil
}

public struct CleanReport: Sendable, Hashable, Codable {
    public var date: Date
    public var outcomes: [ItemOutcome]
    public var estimatedBytes: Int64
    /// 清理前后卷可用空间的差（真实释放量）。Docker 等可能延迟回收。
    public var measuredFreedBytes: Int64
    /// 自动策略触发的为策略名，手动为 nil。
    public var trigger: String?

    public var succeededCount: Int { outcomes.filter(\.succeeded).count }
    public var failedCount: Int { outcomes.count - succeededCount }
    /// 成功移到废纸篓的预计大小：清空废纸篓后才会变成可用空间。
    public var trashedBytes: Int64 {
        outcomes.filter { $0.succeeded && $0.movedToTrash == true }.reduce(0) { $0 + $1.estimatedBytes }
    }
}

public enum CleanProgress: Sendable {
    case started(CleanItem, index: Int, total: Int)
    case finished(ItemOutcome)
}

/// 执行清理。每一项执行前再校验：安全策略、守卫条件、路径仍存在。
public struct Cleaner: Sendable {
    public let policy: SafetyPolicy
    public let runner: CommandRunner
    public let volumePath: String

    public init(home: String = NSHomeDirectory(), runner: CommandRunner) {
        self.policy = SafetyPolicy(home: home)
        self.runner = runner
        self.volumePath = home
    }

    public func clean(_ items: [CleanItem], trigger: String? = nil,
                      progress: (@Sendable (CleanProgress) -> Void)? = nil) async -> CleanReport {
        let before = (try? DiskUsage.volumeSpace(at: volumePath))?.available ?? 0
        var outcomes: [ItemOutcome] = []
        for (index, item) in items.enumerated() {
            progress?(.started(item, index: index, total: items.count))
            var outcome: ItemOutcome
            do {
                let warning = try await perform(item)
                outcome = makeOutcome(item, error: nil)
                outcome.warning = warning
            } catch CleanError.missing {
                // 已经不在了（比如刚清过）：目标达成，不算失败。
                outcome = makeOutcome(item, error: nil)
                outcome.warning = CleanError.missing.message.current
            } catch {
                outcome = makeOutcome(item, error: Self.describe(error))
            }
            outcomes.append(outcome)
            progress?(.finished(outcome))
        }
        let after = (try? DiskUsage.volumeSpace(at: volumePath))?.available ?? 0
        return CleanReport(
            date: Date(), outcomes: outcomes,
            estimatedBytes: items.reduce(0) { $0 + $1.bytes },
            measuredFreedBytes: max(0, after - before), trigger: trigger)
    }

    /// 返回值是警告（部分子项失败），抛错表示整项失败。
    @discardableResult
    func perform(_ item: CleanItem) async throws -> String? {
        guard let action = item.action else {
            throw CleanError.notCleanable
        }
        switch action {
        case .delete(let path):
            try checkPath(path, item: item)
            try Self.removeForcibly(path)
        case .deleteContents(let path):
            let children = try FileManager.default.contentsOfDirectory(atPath: path)
            var failures: [(String, Error)] = []
            for child in children {
                let childPath = path + "/" + child
                do {
                    try policy.validate(childPath)
                    try Self.removeForcibly(childPath)
                } catch {
                    failures.append((child, error))
                }
            }
            // 全部失败才算失败；删掉了一部分算成功并带警告。
            if let first = failures.first {
                if failures.count == children.count { throw first.1 }
                let names = failures.map(\.0).prefix(3).joined(separator: ", ")
                return LText("\(failures.count) 项没删掉（\(names)）", "\(failures.count) entries could not be removed (\(names))").current
            }
        case .trash(let path):
            if SafetyPolicy.isAllowedExternalTrash(path) {
                guard FileManager.default.fileExists(atPath: path) else { throw CleanError.missing }
            } else {
                try checkPath(path, item: item)
            }
            try FileManager.default.trashItem(at: URL(fileURLWithPath: path), resultingItemURL: nil)
        case .deleteOlderThan(let path, let days):
            try checkPath(path, item: item)
            return try Self.deleteFiles(in: path, olderThanDays: days)
        case .deleteCargoUnits(let target, let units):
            try checkPath(target, item: item)
            return try deleteCargoUnits(units, inTarget: target)
        case .command(let tool, let args):
            let result = try await runner.run(tool, args, timeout: 900)
            guard result.succeeded else {
                let message = (result.stderr.isEmpty ? result.stdout : result.stderr)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                throw CleanError.commandFailed(String(message.suffix(500)))
            }
        }
        return nil
    }

    private func checkPath(_ path: String, item: CleanItem) throws {
        var st = stat()
        guard lstat(path, &st) == 0 else { throw CleanError.missing }
        try policy.validate(path)
        if let condition = item.guardCondition, !SafetyPolicy.guardHolds(condition, for: path) {
            throw CleanError.guardFailed
        }
    }

    /// 删过期的 Cargo 构建单元。先对涉及的每个 profile 目录拿 cargo 的锁（拿不到 = 正在编译，整项跳过），
    /// 删完才放，免得删到一半 cargo 开始编译。每个单元再查一遍形状和 SafetyPolicy。
    private func deleteCargoUnits(_ units: [String], inTarget target: String) throws -> String? {
        let existing = units.filter { FileManager.default.fileExists(atPath: $0) }
        guard !existing.isEmpty else { throw CleanError.missing }
        for unit in existing where !CargoBuildUnits.isUnitPath(unit, inTarget: target) {
            throw SafetyViolation(path: unit, reason: LText("不是 Cargo 构建单元", "Not a Cargo build unit"))
        }
        var locks: [Int32] = []
        defer { for fd in locks { flock(fd, LOCK_UN); close(fd) } }
        for profile in Set(existing.map(CargoBuildUnits.profileDirectory(ofUnit:))) {
            for name in CargoBuildUnits.lockNames {
                let fd = open(profile + "/" + name, O_RDONLY | O_CLOEXEC)
                guard fd >= 0 else { continue }
                if flock(fd, LOCK_EX | LOCK_NB) != 0 {
                    close(fd)
                    throw CleanError.busy
                }
                locks.append(fd)
            }
        }
        var failures = 0
        for unit in existing {
            do {
                try policy.validate(unit)
                try Self.removeForcibly(unit)
            } catch {
                failures += 1
            }
        }
        if failures == existing.count { throw CleanError.commandFailed(LText("一个也没删掉", "Nothing could be removed").current) }
        return failures > 0
            ? LText("\(failures) 个单元没删掉", "\(failures) units could not be removed").current : nil
    }

    /// 删除目录下修改时间早于 N 天的普通文件，再清掉变空的子目录。不跟随符号链接。
    static func deleteFiles(in root: String, olderThanDays days: Int) throws -> String? {
        let cutoff = Date().addingTimeInterval(-Double(days) * 86400)
        let rootURL = URL(fileURLWithPath: root)
        let keys: [URLResourceKey] = [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .contentModificationDateKey]
        guard let enumerator = FileManager.default.enumerator(at: rootURL, includingPropertiesForKeys: keys) else {
            throw CleanError.missing
        }
        var directories: [URL] = []
        var failures = 0
        for case let url as URL in enumerator {
            guard let values = try? url.resourceValues(forKeys: Set(keys)) else { continue }
            if values.isDirectory == true && values.isSymbolicLink != true {
                directories.append(url)
                continue
            }
            guard values.isRegularFile == true, let modified = values.contentModificationDate, modified < cutoff
            else { continue }
            do { try FileManager.default.removeItem(at: url) } catch { failures += 1 }
        }
        // 深的先删；只删空目录。
        for directory in directories.sorted(by: { $0.path.count > $1.path.count }) {
            if (try? FileManager.default.contentsOfDirectory(atPath: directory.path))?.isEmpty == true {
                try? FileManager.default.removeItem(at: directory)
            }
        }
        return failures > 0 ? LText("\(failures) 个文件没删掉", "\(failures) files could not be removed").current : nil
    }

    /// 删除；遇到只读文件 / 目录（如 Go 模块缓存）时加上写权限再删。
    static func removeForcibly(_ path: String) throws {
        do {
            try FileManager.default.removeItem(atPath: path)
        } catch {
            makeWritable(path)
            try FileManager.default.removeItem(atPath: path)
        }
    }

    private static func makeWritable(_ path: String) {
        guard let enumerator = FileManager.default.enumerator(atPath: path) else { return }
        chmodAddWrite(path)
        while let relative = enumerator.nextObject() as? String {
            chmodAddWrite(path + "/" + relative)
        }
    }

    private static func chmodAddWrite(_ path: String) {
        var st = stat()
        guard lstat(path, &st) == 0, (st.st_mode & S_IFMT) != S_IFLNK else { return }
        var mode = (st.st_mode & 0o7777) | S_IWUSR
        if (st.st_mode & S_IFMT) == S_IFDIR { mode |= S_IXUSR | S_IRUSR }
        chmod(path, mode)
    }

    private func makeOutcome(_ item: CleanItem, error: String?) -> ItemOutcome {
        ItemOutcome(itemID: item.id, ruleID: item.ruleID, category: item.category, title: item.title.current,
                    estimatedBytes: item.bytes, succeeded: error == nil, error: error, warning: nil,
                    movedToTrash: { if case .trash = item.action { true } else { nil } }())
    }

    static func describe(_ error: Error) -> String {
        switch error {
        case let violation as SafetyViolation: return violation.reason.current
        case let clean as CleanError: return clean.message.current
        case CommandError.notFound(let tool): return LText("找不到命令 \(tool)", "Command not found: \(tool)").current
        case CommandError.timedOut: return LText("命令超时", "Command timed out").current
        default: return error.localizedDescription
        }
    }
}

public enum CleanError: Error, Sendable, Equatable {
    case notCleanable
    case missing
    case guardFailed
    case commandFailed(String)
    /// 正在被别的程序使用（如 cargo 正在编译），这次跳过。
    case busy

    var message: LText {
        switch self {
        case .busy: LText("正在编译，这次跳过", "A build is running; skipped this time")
        case .notCleanable: LText("这一项只能查看，不能清理", "This item is informational only")
        case .missing: LText("已经不存在了", "No longer exists")
        case .guardFailed: LText("扫描后项目结构变了，为安全起见跳过", "Project changed since the scan; skipped for safety")
        case .commandFailed(let output): LText("命令失败：\(output)", "Command failed: \(output)")
        }
    }
}
