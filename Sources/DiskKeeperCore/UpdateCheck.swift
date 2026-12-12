import Foundation

/// 检查新版本（ADR 0009）：只查 GitHub Releases 的最新正式版，有新版提示用户去下载，不自动下载 / 替换 App。
public enum UpdateCheck {
    public static let latestReleaseURL = URL(string: "https://api.github.com/repos/bjmayor/diskkeeper/releases/latest")!
    public static let releasesPage = URL(string: "https://github.com/bjmayor/diskkeeper/releases")!
    /// 自动检查的间隔。
    public static let interval: TimeInterval = 24 * 3600
    /// Homebrew cask 的安装记录（Apple 芯片 / Intel 的默认前缀）。
    public static let caskroomPaths = ["/opt/homebrew/Caskroom/diskkeeper", "/usr/local/Caskroom/diskkeeper"]
    public static let brewUpgradeCommand = "brew upgrade --cask diskkeeper"

    /// 一个正式版。
    public struct Release: Sendable, Equatable {
        public var version: Version
        public var tag: String
        /// Release 页面（下载按钮打开它）。
        public var pageURL: URL
        /// 更新说明（Release 正文，Markdown 原文）。
        public var notes: String
        public var publishedAt: Date?

        public init(version: Version, tag: String, pageURL: URL, notes: String, publishedAt: Date? = nil) {
            self.version = version
            self.tag = tag
            self.pageURL = pageURL
            self.notes = notes
            self.publishedAt = publishedAt
        }
    }

    public enum Outcome: Sendable, Equatable {
        case upToDate(latest: Version)
        case available(Release)
    }

    public enum Failure: Error, Equatable {
        /// 标签不是版本号（比如手误推了别的标签）。
        case unrecognizedTag(String)
        /// 拿到的是草稿或预发布（`/releases/latest` 本不该返回）。
        case notAFinalRelease
    }

    /// 解析 `/releases/latest` 的 JSON。
    public static func parseLatest(_ data: Data) throws -> Release {
        struct Payload: Decodable {
            var tag_name: String
            var html_url: URL
            var body: String?
            var draft: Bool?
            var prerelease: Bool?
            var published_at: Date?
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let payload = try decoder.decode(Payload.self, from: data)
        guard payload.draft != true, payload.prerelease != true else { throw Failure.notAFinalRelease }
        guard let version = Version(payload.tag_name) else { throw Failure.unrecognizedTag(payload.tag_name) }
        return Release(version: version, tag: payload.tag_name, pageURL: payload.html_url,
                       notes: payload.body ?? "", publishedAt: payload.published_at)
    }

    public static func outcome(current: Version, latest: Release) -> Outcome {
        latest.version > current ? .available(latest) : .upToDate(latest: latest.version)
    }

    /// 查一次。`fetch` 由调用方注入（App 里是 URLSession，测试里是假数据）。
    public static func check(current: Version, fetch: (URL) async throws -> Data) async throws -> Outcome {
        outcome(current: current, latest: try parseLatest(try await fetch(latestReleaseURL)))
    }

    /// 自动检查是否到点：没查过，或者距上次超过 `interval`（时钟被往回拨也算到点）。
    public static func due(lastCheck: Date?, now: Date = Date()) -> Bool {
        guard let lastCheck else { return true }
        let elapsed = now.timeIntervalSince(lastCheck)
        return elapsed >= interval || elapsed < 0
    }

    /// 自动检查发现新版时要不要提醒：用户跳过的版本、已经提醒过的版本都不再打扰（手动检查不受影响）。
    public static func shouldNotify(_ release: Release, skipped: String?, alreadyNotified: String?) -> Bool {
        let version = release.version.description
        return version != skipped && version != alreadyNotified
    }

    /// Release 正文里的变更列表：Release 工作流把它写在最前面，用单独一行 `---` 和固定的安装说明隔开。
    /// 去掉开头的 `## …` 标题行。没有分隔线（旧版本的正文只有安装说明）就返回 nil。
    public static func changes(fromNotes notes: String) -> String? {
        let lines = notes.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        guard let separator = lines.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "---" }) else { return nil }
        let text = lines[..<separator]
            .filter { !$0.hasPrefix("#") }
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    /// 是不是用 Homebrew cask 装的（是的话提示 `brew upgrade`，不然 brew 的记录会和实际版本对不上）。
    public static func installedViaHomebrew(fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) -> Bool {
        caskroomPaths.contains(where: fileExists)
    }

    /// 语义化版本号的数字部分："v0.1.4" / "0.2" / "1.0.0-beta.1"（预发布后缀只记下，比较时排在同号正式版之前）。
    public struct Version: Sendable, Hashable, Comparable, CustomStringConvertible {
        public var numbers: [Int]
        public var prerelease: String?

        public init?(_ string: String) {
            var text = string.trimmingCharacters(in: .whitespaces)
            if text.hasPrefix("v") || text.hasPrefix("V") { text.removeFirst() }
            var suffix: String?
            if let dash = text.firstIndex(of: "-") {
                suffix = String(text[text.index(after: dash)...])
                text = String(text[..<dash])
                if suffix?.isEmpty == true { return nil }
            }
            let parts = text.split(separator: ".", omittingEmptySubsequences: false)
            guard !parts.isEmpty, parts.count <= 4 else { return nil }
            var numbers: [Int] = []
            for part in parts {
                guard !part.isEmpty, part.allSatisfy(\.isASCII), let number = Int(part), number >= 0 else { return nil }
                numbers.append(number)
            }
            self.numbers = numbers
            self.prerelease = suffix
        }

        public var description: String {
            numbers.map(String.init).joined(separator: ".") + (prerelease.map { "-" + $0 } ?? "")
        }

        public static func < (lhs: Version, rhs: Version) -> Bool {
            let count = max(lhs.numbers.count, rhs.numbers.count)
            for index in 0..<count {
                let left = index < lhs.numbers.count ? lhs.numbers[index] : 0
                let right = index < rhs.numbers.count ? rhs.numbers[index] : 0
                if left != right { return left < right }
            }
            // 数字相同：预发布 < 正式版；两个都是预发布就按字符串比（够用，不做完整的 semver 规则）
            switch (lhs.prerelease, rhs.prerelease) {
            case (nil, nil), (nil, _?): return false
            case (_?, nil): return true
            case let (left?, right?): return left.compare(right, options: .numeric) == .orderedAscending
            }
        }

        public static func == (lhs: Version, rhs: Version) -> Bool { !(lhs < rhs) && !(rhs < lhs) }

        public func hash(into hasher: inout Hasher) {
            var trimmed = numbers
            while trimmed.last == 0 { trimmed.removeLast() }
            hasher.combine(trimmed)
            hasher.combine(prerelease)
        }
    }
}
