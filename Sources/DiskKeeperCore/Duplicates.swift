import CryptoKit
import Darwin
import Foundation

public struct DuplicateFile: Sendable, Hashable, Identifiable {
    public var path: String
    public var bytes: Int64
    public var modified: Date?
    /// 删掉它实际能省的空间。APFS 克隆副本和别的文件共用数据块，这个值接近 0。
    public var freeableBytes: Int64
    public var id: String { path }
}

public struct DuplicateGroup: Sendable, Hashable, Identifiable {
    public var id: String          // 内容哈希
    public var files: [DuplicateFile]
    /// 建议保留的那一份（偏好目录 → 最早 → 路径最短）。
    public var keeper: String
    public var bytesPerFile: Int64

    /// 除了保留的那份，其余都删能省多少。
    public var reclaimableBytes: Int64 {
        files.filter { $0.path != keeper }.reduce(0) { $0 + $1.freeableBytes }
    }
}

public enum DuplicateError: Error, Equatable {
    /// 某组被全部勾选了：每组至少要留一份。
    case wouldRemoveAllCopies(groupID: String)
}

/// 找内容完全相同的文件：按大小分组 → 头尾 64KB 哈希 → 全量 SHA-256。
public enum DuplicateFinder {
    public static let defaultRoots = ["Downloads", "Documents", "Desktop", "Movies", "Pictures", "Music"]

    public static func find(
        roots: [String], minimumBytes: Int64 = 1_000_000, preferred: [String] = [],
        progress: (@Sendable (Double) -> Void)? = nil
    ) async -> [DuplicateGroup] {
        // 1. 收集文件，硬链接（同 inode）只留一个。
        var bySize: [Int64: [Candidate]] = [:]
        var seenInodes = Set<String>()
        for root in roots {
            for candidate in await offload({ collect(root, minimumBytes: minimumBytes) }) {
                guard seenInodes.insert(candidate.inodeKey).inserted else { continue }
                bySize[candidate.size, default: []].append(candidate)
            }
        }
        let sizeGroups = bySize.values.filter { $0.count > 1 }
        let total = Double(max(sizeGroups.count, 1))

        // 2、3. 分批并发算哈希。
        var groups: [DuplicateGroup] = []
        var done = 0
        await withTaskGroup(of: [DuplicateGroup].self) { taskGroup in
            var iterator = sizeGroups.makeIterator()
            func addNext() -> Bool {
                guard let next = iterator.next() else { return false }
                taskGroup.addTask { await offload { confirm(next, preferred: preferred) } }
                return true
            }
            for _ in 0..<6 where addNext() {}
            while let result = await taskGroup.next() {
                groups += result
                done += 1
                progress?(Double(done) / total)
                _ = addNext()
            }
        }
        return groups.sorted { $0.reclaimableBytes > $1.reclaimableBytes }
    }

    /// 把要删的路径转成 CleanItem（移废纸篓）。任何一组被全选就拒绝。
    public static func removalItems(groups: [DuplicateGroup], removing paths: Set<String>) throws -> [CleanItem] {
        var items: [CleanItem] = []
        for group in groups {
            let removing = group.files.filter { paths.contains($0.path) }
            if !removing.isEmpty && removing.count == group.files.count {
                throw DuplicateError.wouldRemoveAllCopies(groupID: group.id)
            }
            for file in removing {
                let name = (file.path as NSString).lastPathComponent
                items.append(CleanItem(
                    id: "duplicates:\(file.path)", ruleID: "duplicates", category: .largeFiles,
                    title: LText(verbatim: name), bytes: file.freeableBytes, risk: .caution,
                    action: .trash(path: file.path),
                    note: LText("内容相同的另一份会保留", "An identical copy is kept"), path: file.path))
            }
        }
        return items
    }

    // MARK: - 内部

    struct Candidate {
        var path: String
        var size: Int64
        var allocated: Int64
        var modified: Date?
        var inodeKey: String
    }

    static func collect(_ root: String, minimumBytes: Int64) -> [Candidate] {
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey, .totalFileAllocatedSizeKey,
                                      .contentModificationDateKey, .fileResourceIdentifierKey]
        guard let enumerator = FileManager.default.enumerator(
            at: URL(fileURLWithPath: root), includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles, .skipsPackageDescendants])
        else { return [] }
        var result: [Candidate] = []
        for case let url as URL in enumerator {
            guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true,
                  let size = values.fileSize, Int64(size) >= minimumBytes else { continue }
            var st = stat()
            guard lstat(url.path, &st) == 0 else { continue }
            result.append(Candidate(
                path: url.path, size: Int64(size), allocated: Int64(values.totalFileAllocatedSize ?? size),
                modified: values.contentModificationDate, inodeKey: "\(st.st_dev):\(st.st_ino)"))
        }
        return result
    }

    /// 同样大小的一组文件 → 内容真正相同的若干组。
    static func confirm(_ candidates: [Candidate], preferred: [String]) -> [DuplicateGroup] {
        let byPartial = Dictionary(grouping: candidates) { partialHash($0.path, size: $0.size) ?? UUID().uuidString }
        var groups: [DuplicateGroup] = []
        for (_, partialGroup) in byPartial where partialGroup.count > 1 {
            let byFull = Dictionary(grouping: partialGroup) { fullHash($0.path) ?? UUID().uuidString }
            for (hash, same) in byFull where same.count > 1 {
                let files = same.map {
                    DuplicateFile(path: $0.path, bytes: $0.allocated, modified: $0.modified,
                                  freeableBytes: privateSize($0.path) ?? $0.allocated)
                }
                groups.append(DuplicateGroup(id: hash, files: files.sorted { $0.path < $1.path },
                                             keeper: chooseKeeper(files, preferred: preferred),
                                             bytesPerFile: same[0].allocated))
            }
        }
        return groups
    }

    static func chooseKeeper(_ files: [DuplicateFile], preferred: [String]) -> String {
        let ranked = files.sorted { a, b in
            let aPreferred = preferred.contains { a.path.hasPrefix($0 + "/") }
            let bPreferred = preferred.contains { b.path.hasPrefix($0 + "/") }
            if aPreferred != bPreferred { return aPreferred }
            let aDate = a.modified ?? .distantFuture
            let bDate = b.modified ?? .distantFuture
            if aDate != bDate { return aDate < bDate }
            return a.path.count < b.path.count
        }
        return ranked[0].path
    }

    static let chunk = 64 * 1024

    static func partialHash(_ path: String, size: Int64) -> String? {
        guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        var hasher = SHA256()
        guard let head = try? handle.read(upToCount: chunk) else { return nil }
        hasher.update(data: head)   // 空文件已被最小大小过滤
        if size > Int64(chunk * 2) {
            try? handle.seek(toOffset: UInt64(size) - UInt64(chunk))
            if let tail = try? handle.read(upToCount: chunk) { hasher.update(data: tail) }
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    static func fullHash(_ path: String) -> String? {
        guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            // 读到文件尾时返回 nil 或空数据；读错误才是 throw。
            let data: Data?
            do { data = try handle.read(upToCount: 4 * 1024 * 1024) } catch { return nil }
            guard let data, !data.isEmpty else { break }
            hasher.update(data: data)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// APFS：这个文件独占的数据块大小（删了实际能省的）。不支持时返回 nil。
    static func privateSize(_ path: String) -> Int64? {
        var request = attrlist()
        request.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        request.forkattr = attrgroup_t(ATTR_CMNEXT_PRIVATESIZE)
        // 返回：u_int32_t 长度 + off_t 值
        var buffer = [UInt8](repeating: 0, count: 64)
        let status = buffer.withUnsafeMutableBytes { raw in
            getattrlist(path, &request, raw.baseAddress, raw.count, UInt32(FSOPT_ATTR_CMN_EXTENDED | FSOPT_NOFOLLOW))
        }
        guard status == 0 else { return nil }
        return buffer.withUnsafeBytes { raw in
            raw.loadUnaligned(fromByteOffset: MemoryLayout<UInt32>.size, as: Int64.self)
        }
    }
}
