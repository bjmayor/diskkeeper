import Foundation

/// 某一时刻的可用空间。
public struct SpacePoint: Sendable, Hashable, Codable {
    public var date: Date
    public var available: Int64

    public init(date: Date, available: Int64) {
        self.date = date
        self.available = available
    }
}

/// 每天一次的磁盘构成快照：各大类 + 各目录（只存 ≥ 100MB 的，文件小）。
public struct CompositionSnapshot: Sendable, Hashable, Codable {
    public var date: Date
    public var groups: [String: Int64]
    public var leaves: [String: Int64]

    public init(date: Date, groups: [String: Int64], leaves: [String: Int64]) {
        self.date = date
        self.groups = groups
        self.leaves = leaves
    }

    public init(_ composition: Composition, date: Date = Date(), minimumLeafBytes: Int64 = 100_000_000) {
        self.date = date
        groups = Dictionary(uniqueKeysWithValues: composition.bytes.map { ($0.key.rawValue, $0.value) })
        leaves = composition.leafBytes.filter { $0.value >= minimumLeafBytes }
    }
}

/// 增长数据存在 ~/Library/Application Support/DiskKeeper/ 下两个 JSON Lines 文件。
public struct GrowthStore: Sendable {
    public let directory: URL

    public init(directory: URL = History.defaultURL.deletingLastPathComponent()) {
        self.directory = directory
    }

    var spaceURL: URL { directory.appendingPathComponent("space.jsonl") }
    var snapshotsURL: URL { directory.appendingPathComponent("snapshots.jsonl") }

    public func append(_ point: SpacePoint) throws { try appendLine(point, to: spaceURL) }
    public func append(_ snapshot: CompositionSnapshot) throws { try appendLine(snapshot, to: snapshotsURL) }

    public func spacePoints() -> [SpacePoint] { readLines(spaceURL) }
    public func snapshots() -> [CompositionSnapshot] { readLines(snapshotsURL) }

    /// 只留最近 `days` 天（文件别无限长）。
    public func prune(keepingDays days: Double = 400, now: Date = Date()) throws {
        let cutoff = now.addingTimeInterval(-days * 86400)
        try rewrite(spacePoints().filter { $0.date >= cutoff }, to: spaceURL)
        try rewrite(snapshots().filter { $0.date >= cutoff }, to: snapshotsURL)
    }

    private func appendLine<T: Encodable>(_ value: T, to url: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var line = try History.encoder.encode(value)
        line.append(0x0A)
        if FileManager.default.fileExists(atPath: url.path) {
            let handle = try FileHandle(forWritingTo: url)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: line)
        } else {
            try line.write(to: url)
        }
    }

    private func readLines<T: Decodable>(_ url: URL) -> [T] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        return data.split(separator: 0x0A).compactMap { try? History.decoder.decode(T.self, from: $0) }
    }

    private func rewrite<T: Encodable>(_ values: [T], to url: URL) throws {
        var data = Data()
        for value in values {
            data.append(try History.encoder.encode(value))
            data.append(0x0A)
        }
        try data.write(to: url, options: .atomic)
    }
}

public struct Forecast: Sendable, Hashable {
    /// 每天平均"吃掉"多少空间（扣除有记录的清理；可用空间在变多时为 0）。
    public var bytesPerDay: Double
    /// 数据覆盖了多少天。
    public var spanDays: Double
    /// 按这个速度，多少天后可用空间低于阈值；nil 表示不会（没在减少）。
    public var daysUntilThreshold: Double?
}

public enum Growth {
    /// 至少要这么多天的数据才预测。
    public static let minimumSpanDays: Double = 3

    /// 用最近 `windowDays` 天的可用空间记录预测。数据不足返回 nil。
    ///
    /// 做法：先把窗口内有记录的清理"加回去"（清理之后的点都减掉当次实际释放量，
    /// 得到"假如没清理"的可用空间），再对时间做最小二乘求斜率。
    /// 不能"只看下降段"：swap、可清除空间会来回波动，丢掉回升段会把速度算高好几倍。
    /// 没记录的清理（Finder 里手动删、清空废纸篓）会让速度偏低——宁可低估，不制造恐慌。
    public static func forecast(points: [SpacePoint], available: Int64, threshold: Int64,
                                cleanups: [CleanReport] = [],
                                windowDays: Double = 14, now: Date = Date()) -> Forecast? {
        let recent = points.filter { $0.date >= now.addingTimeInterval(-windowDays * 86400) }
            .sorted { $0.date < $1.date }
        guard let first = recent.first, let last = recent.last else { return nil }
        let span = last.date.timeIntervalSince(first.date) / 86400
        guard span >= minimumSpanDays else { return nil }
        let freed = cleanups.filter { $0.date > first.date && $0.date <= last.date && $0.measuredFreedBytes > 0 }
        let xs = recent.map { $0.date.timeIntervalSince(first.date) / 86400 }
        let ys = recent.map { point -> Double in
            let cleaned = freed.filter { $0.date <= point.date }.reduce(Int64(0)) { $0 + $1.measuredFreedBytes }
            return Double(point.available - cleaned)
        }
        let meanX = xs.reduce(0, +) / Double(xs.count)
        let meanY = ys.reduce(0, +) / Double(ys.count)
        var sxx = 0.0, sxy = 0.0
        for (x, y) in zip(xs, ys) {
            sxx += (x - meanX) * (x - meanX)
            sxy += (x - meanX) * (y - meanY)
        }
        guard sxx > 0 else { return nil }
        let perDay = max(0, -sxy / sxx)
        var days: Double?
        if perDay > 1_000_000 {   // 每天少于 1MB 视为稳定
            days = max(0, Double(available - threshold) / perDay)
        }
        return Forecast(bytesPerDay: perDay, spanDays: span, daysUntilThreshold: days)
    }

    public struct Change: Sendable, Hashable {
        public var path: String
        public var bytes: Int64
        public var delta: Int64
    }

    /// 和大约 `days` 天前的快照比，涨得最多的目录。
    public static func topGrowth(snapshots: [CompositionSnapshot], days: Double = 7, limit: Int = 5,
                                 minimumDelta: Int64 = 200_000_000, now: Date = Date()) -> [Change] {
        let sorted = snapshots.sorted { $0.date < $1.date }
        guard let latest = sorted.last else { return [] }
        let target = now.addingTimeInterval(-days * 86400)
        // 取不晚于目标时间的最近一个；没有就取最早的（但要比最新的早至少一天）。
        guard let base = sorted.last(where: { $0.date <= target })
                ?? sorted.first(where: { latest.date.timeIntervalSince($0.date) >= 86400 })
        else { return [] }
        return latest.leaves.compactMap { path, bytes -> Change? in
            let delta = bytes - (base.leaves[path] ?? 0)
            return delta >= minimumDelta ? Change(path: path, bytes: bytes, delta: delta) : nil
        }
        .sorted { $0.delta > $1.delta }
        .prefix(limit)
        .map { $0 }
    }

    /// 距上次快照是否已过了大约一天。
    public static func snapshotDue(_ snapshots: [CompositionSnapshot], now: Date = Date()) -> Bool {
        guard let last = snapshots.map(\.date).max() else { return true }
        return now.timeIntervalSince(last) >= 20 * 3600
    }
}
