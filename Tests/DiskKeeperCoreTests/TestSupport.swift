import Foundation
@testable import DiskKeeperCore

/// 测试用临时目录，当作假的 home。路径已解析符号链接（/var → /private/var）。
final class TempDir {
    let url: URL
    var path: String { url.path }

    init() throws {
        let base = URL(fileURLWithPath: NSTemporaryDirectory()).resolvingSymlinksInPath()
        url = base.appendingPathComponent("dk-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit {
        // 测试里可能把目录设成只读，清理前恢复写权限。
        _ = try? Process.run(URL(fileURLWithPath: "/bin/chmod"), arguments: ["-R", "u+w", url.path])
            .waitUntilExit()
        try? FileManager.default.removeItem(at: url)
    }

    @discardableResult
    func file(_ relative: String, bytes: Int = 0, contents: Data? = nil) throws -> URL {
        let target = url.appendingPathComponent(relative)
        try FileManager.default.createDirectory(
            at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = contents ?? Data(repeating: 0x61, count: bytes)
        try data.write(to: target)
        return target
    }

    @discardableResult
    func dir(_ relative: String) throws -> URL {
        let target = url.appendingPathComponent(relative)
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        return target
    }

    func exists(_ relative: String) -> Bool {
        FileManager.default.fileExists(atPath: url.appendingPathComponent(relative).path)
    }

    func setModified(_ relative: String, daysAgo: Double) throws {
        let date = Date().addingTimeInterval(-daysAgo * 86400)
        try FileManager.default.setAttributes(
            [.modificationDate: date], ofItemAtPath: url.appendingPathComponent(relative).path)
    }
}

/// 假的命令执行器：按 "tool arg1 arg2" 前缀匹配返回预设结果，并记录调用。
final class FakeRunner: CommandRunner, @unchecked Sendable {
    private let lock = NSLock()
    private var responses: [(prefix: String, result: CommandResult)] = []
    private var missingTools: Set<String> = []
    private(set) var calls: [String] = []

    func on(_ commandPrefix: String, status: Int32 = 0, stdout: String = "", stderr: String = "") {
        lock.withLock {
            responses.append((commandPrefix, CommandResult(status: status, stdout: stdout, stderr: stderr)))
        }
    }

    func missing(_ tool: String) { lock.withLock { _ = missingTools.insert(tool) } }

    func locate(_ tool: String) async -> String? {
        lock.withLock { missingTools.contains(tool) ? nil : "/fake/bin/\(tool)" }
    }

    func run(_ tool: String, _ args: [String], timeout: TimeInterval) async throws -> CommandResult {
        let line = ([tool] + args).joined(separator: " ")
        return try lock.withLock {
            calls.append(line)
            if missingTools.contains(tool) { throw CommandError.notFound(tool) }
            // 最长前缀优先。
            let match = responses.filter { line.hasPrefix($0.prefix) }
                .max { $0.prefix.count < $1.prefix.count }
            guard let match else {
                return CommandResult(status: 127, stdout: "", stderr: "no fake response for \(line)")
            }
            return match.result
        }
    }
}

func fixture(_ name: String) throws -> String {
    guard let url = Bundle.module.url(forResource: name, withExtension: nil, subdirectory: "Fixtures") else {
        throw CocoaError(.fileNoSuchFile)
    }
    return try String(contentsOf: url, encoding: .utf8)
}
