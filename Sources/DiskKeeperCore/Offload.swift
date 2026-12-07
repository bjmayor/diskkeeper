import Foundation

/// 把阻塞的磁盘 I/O（fts 遍历、哈希）挪到 GCD 线程上跑。
/// 直接在 Swift 并发的协作线程池里阻塞会把池子占满（只有 CPU 核数那么多线程），
/// 其他只是在等命令返回的任务就没法恢复，整个扫描被拖慢。
public func offload<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
    await withCheckedContinuation { continuation in
        DispatchQueue.global(qos: .utility).async {
            continuation.resume(returning: work())
        }
    }
}
