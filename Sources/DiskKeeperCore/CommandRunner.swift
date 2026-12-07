import Foundation

public struct CommandResult: Sendable, Hashable {
    public var status: Int32
    public var stdout: String
    public var stderr: String

    public init(status: Int32, stdout: String, stderr: String) {
        self.status = status
        self.stdout = stdout
        self.stderr = stderr
    }

    public var succeeded: Bool { status == 0 }
}

public enum CommandError: Error, Sendable, Equatable {
    case notFound(String)
    case timedOut(String)
}

/// 外部命令的抽象。测试用假的，绝不真跑 docker prune。
public protocol CommandRunner: Sendable {
    /// 找到命令的绝对路径，找不到返回 nil。
    func locate(_ tool: String) async -> String?
    func run(_ tool: String, _ args: [String], timeout: TimeInterval) async throws -> CommandResult
}

/// 真正执行命令。从 Finder 启动的 App PATH 很短，所以先查常见目录，再问用户的登录 shell。
public final class ProcessRunner: CommandRunner, @unchecked Sendable {
    private let home: String
    private let lock = NSLock()
    private var cache: [String: String?] = [:]

    public init(home: String = NSHomeDirectory()) {
        self.home = home
    }

    private var searchDirectories: [String] {
        [
            "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin",
            "\(home)/.orbstack/bin", "\(home)/.local/bin", "\(home)/.bun/bin",
            "\(home)/Library/pnpm", "\(home)/Library/pnpm/bin", "\(home)/.cargo/bin",
            "/Applications/Docker.app/Contents/Resources/bin",
        ]
    }

    public func locate(_ tool: String) async -> String? {
        if let cached = lock.withLock({ cache[tool] }) { return cached }
        var found: String?
        for directory in searchDirectories {
            let candidate = "\(directory)/\(tool)"
            if FileManager.default.isExecutableFile(atPath: candidate) {
                found = candidate
                break
            }
        }
        if found == nil, tool.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }) {
            // 交给登录 shell（nvm、gvm 之类只在 shell 配置里加 PATH）。
            let shell = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
            if let result = try? await Self.execute(
                shell, ["-lc", "command -v \(tool)"], timeout: 10, environment: nil),
                result.succeeded
            {
                let path = result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
                if path.hasPrefix("/"), FileManager.default.isExecutableFile(atPath: path) {
                    found = path
                }
            }
        }
        lock.withLock { cache[tool] = found }
        return found
    }

    public func run(_ tool: String, _ args: [String], timeout: TimeInterval) async throws -> CommandResult {
        let executable: String
        if tool.hasPrefix("/") {
            executable = tool
        } else {
            guard let located = await locate(tool) else { throw CommandError.notFound(tool) }
            executable = located
        }
        // 把命令所在目录放进 PATH（docker 会调 docker-credential-* 等同目录工具）。
        var environment = ProcessInfo.processInfo.environment
        let toolDirectory = (executable as NSString).deletingLastPathComponent
        environment["PATH"] = ([toolDirectory] + searchDirectories + [environment["PATH"] ?? ""])
            .joined(separator: ":")
        return try await Self.execute(executable, args, timeout: timeout, environment: environment)
    }

    static func execute(_ executable: String, _ args: [String], timeout: TimeInterval,
                        environment: [String: String]?) async throws -> CommandResult {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: executable)
                process.arguments = args
                if let environment { process.environment = environment }
                let outPipe = Pipe()
                let errPipe = Pipe()
                process.standardOutput = outPipe
                process.standardError = errPipe
                process.standardInput = FileHandle.nullDevice

                // 边跑边读，防止输出太多把管道塞满卡死。
                let outBuffer = DataBuffer()
                let errBuffer = DataBuffer()
                outPipe.fileHandleForReading.readabilityHandler = { outBuffer.append($0.availableData) }
                errPipe.fileHandleForReading.readabilityHandler = { errBuffer.append($0.availableData) }

                do {
                    try process.run()
                } catch {
                    continuation.resume(throwing: CommandError.notFound(executable))
                    return
                }
                let deadline = DispatchTime.now() + timeout
                let finished = DispatchSemaphore(value: 0)
                process.terminationHandler = { _ in finished.signal() }
                if finished.wait(timeout: deadline) == .timedOut {
                    process.terminate()
                    _ = finished.wait(timeout: .now() + 5)
                    outPipe.fileHandleForReading.readabilityHandler = nil
                    errPipe.fileHandleForReading.readabilityHandler = nil
                    continuation.resume(throwing: CommandError.timedOut(
                        ([executable] + args).joined(separator: " ")))
                    return
                }
                outPipe.fileHandleForReading.readabilityHandler = nil
                errPipe.fileHandleForReading.readabilityHandler = nil
                outBuffer.append(outPipe.fileHandleForReading.readDataToEndOfFile())
                errBuffer.append(errPipe.fileHandleForReading.readDataToEndOfFile())
                continuation.resume(returning: CommandResult(
                    status: process.terminationStatus,
                    stdout: String(decoding: outBuffer.data, as: UTF8.self),
                    stderr: String(decoding: errBuffer.data, as: UTF8.self)))
            }
        }
    }
}

private final class DataBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var storage = Data()
    func append(_ chunk: Data) { lock.withLock { storage.append(chunk) } }
    var data: Data { lock.withLock { storage } }
}
