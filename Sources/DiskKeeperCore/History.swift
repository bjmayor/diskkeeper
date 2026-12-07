import Foundation

/// 清理历史，JSON Lines，一次清理一行。
public struct History: Sendable {
    public let fileURL: URL

    public init(fileURL: URL = History.defaultURL) {
        self.fileURL = fileURL
    }

    public static var defaultURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/DiskKeeper/history.jsonl")
    }

    public func append(_ report: CleanReport) throws {
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        var line = try Self.encoder.encode(report)
        line.append(0x0A)
        if FileManager.default.fileExists(atPath: fileURL.path) {
            let handle = try FileHandle(forWritingTo: fileURL)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: line)
        } else {
            try line.write(to: fileURL)
        }
    }

    /// 每条规则最近一次成功清理的时间。
    public func lastCleanedByRule() -> [String: Date] {
        var result: [String: Date] = [:]
        for report in load() {
            for outcome in report.outcomes where outcome.succeeded {
                result[outcome.ruleID] = max(result[outcome.ruleID] ?? .distantPast, report.date)
            }
        }
        return result
    }

    /// 读全部记录；坏行跳过。
    public func load() -> [CleanReport] {
        guard let data = try? Data(contentsOf: fileURL) else { return [] }
        return data.split(separator: 0x0A).compactMap { try? Self.decoder.decode(CleanReport.self, from: $0) }
    }

    static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }()

    static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
}
