import Darwin
import Foundation

public struct SizeResult: Sendable, Hashable {
    /// 实际占用磁盘的字节数（st_blocks × 512）。
    public var bytes: Int64
    /// 读不了的条目数（没权限等）。> 0 时界面要标"部分无权限"。
    public var unreadable: Int
    public var exists: Bool
    /// 树里最新的修改时间（只看第一层子项，便宜）。
    public var newestChildModification: Date?
}

public struct VolumeSpace: Sendable, Hashable {
    public var total: Int64
    /// 真正空闲的字节（不含可清除空间），用来算"实际释放"。
    public var available: Int64
    /// Finder 显示的"可用"（含系统可自动清除的空间）。
    public var availableForImportantUsage: Int64
}

public enum DiskUsage {
    /// 用 fts 遍历求实占大小。不跟随符号链接、不跨卷；硬链接（同 inode）只算一次。
    /// `modifiedBefore` 不为 nil 时只算修改时间早于它的文件（不算目录本身）。
    public static func allocatedSize(of path: String, modifiedBefore: Date? = nil) -> SizeResult {
        let cutoff = modifiedBefore.map { Int($0.timeIntervalSince1970) }
        var result = SizeResult(bytes: 0, unreadable: 0, exists: false, newestChildModification: nil)
        var st = stat()
        guard lstat(path, &st) == 0 else { return result }
        result.exists = true

        var seen = Set<HardLinkKey>()
        var newest: timespec?

        let duplicated = strdup(path)
        defer { free(duplicated) }
        var argv: [UnsafeMutablePointer<CChar>?] = [duplicated, nil]
        guard let fts = fts_open(&argv, FTS_PHYSICAL | FTS_XDEV | FTS_NOCHDIR, nil) else {
            result.unreadable += 1
            return result
        }
        defer { fts_close(fts) }

        while let entry = fts_read(fts) {
            let info = Int32(entry.pointee.fts_info)
            switch info {
            case FTS_D:
                // 目录在后序（FTS_DP）时再计，避免重复。
                continue
            case FTS_DNR, FTS_ERR, FTS_NS:
                result.unreadable += 1
                continue
            default:
                guard let statp = entry.pointee.fts_statp else { continue }
                let s = statp.pointee
                let isDirectory = (s.st_mode & S_IFMT) == S_IFDIR
                if let cutoff, isDirectory || Int(s.st_mtimespec.tv_sec) >= cutoff { continue }
                if !isDirectory && s.st_nlink > 1 {
                    let key = HardLinkKey(device: s.st_dev, inode: s.st_ino)
                    if !seen.insert(key).inserted { continue }
                }
                result.bytes += Int64(s.st_blocks) * 512
                if entry.pointee.fts_level == 1 {
                    let m = s.st_mtimespec
                    if newest == nil || m.tv_sec > newest!.tv_sec { newest = m }
                }
            }
        }
        if let newest {
            result.newestChildModification = Date(timeIntervalSince1970: TimeInterval(newest.tv_sec))
        }
        return result
    }

    /// 并发计量多个路径（最多 `concurrency` 个同时跑）。
    public static func allocatedSizes(of paths: [String], concurrency: Int = 8,
                                      progress: (@Sendable (Int, Int) -> Void)? = nil) async -> [String: SizeResult] {
        await withTaskGroup(of: (String, SizeResult).self) { group in
            var results: [String: SizeResult] = [:]
            var iterator = paths.makeIterator()
            for _ in 0..<concurrency {
                guard let path = iterator.next() else { break }
                group.addTask { (path, await offload { allocatedSize(of: path) }) }
            }
            while let (path, size) = await group.next() {
                results[path] = size
                progress?(results.count, paths.count)
                if let next = iterator.next() {
                    group.addTask { (next, await offload { allocatedSize(of: next) }) }
                }
            }
            return results
        }
    }

    public static func volumeSpace(at path: String) throws -> VolumeSpace {
        let values = try URL(fileURLWithPath: path).resourceValues(forKeys: [
            .volumeTotalCapacityKey, .volumeAvailableCapacityKey,
            .volumeAvailableCapacityForImportantUsageKey,
        ])
        return VolumeSpace(
            total: Int64(values.volumeTotalCapacity ?? 0),
            available: Int64(values.volumeAvailableCapacity ?? 0),
            availableForImportantUsage: values.volumeAvailableCapacityForImportantUsage ?? 0
        )
    }

    /// 路径的修改时间（lstat，不跟随链接）。
    public static func modificationDate(of path: String) -> Date? {
        var st = stat()
        guard lstat(path, &st) == 0 else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(st.st_mtimespec.tv_sec))
    }
}

private struct HardLinkKey: Hashable {
    var device: dev_t
    var inode: ino_t
}
