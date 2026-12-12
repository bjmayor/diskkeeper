import Darwin
import Foundation

/// CPU / 内存的瞬时读数，只给菜单栏面板展示（ADR 0008）。不提供任何"释放内存"之类的动作。
public enum SystemLoad {
    // MARK: CPU

    /// 开机以来全部核心加总的 CPU 时钟滴答。内核里是 32 位，会回绕，差值一律用回绕减法。
    public struct CPUTicks: Sendable, Equatable {
        public var user: UInt32
        public var system: UInt32
        public var idle: UInt32
        public var nice: UInt32

        public init(user: UInt32, system: UInt32, idle: UInt32, nice: UInt32) {
            self.user = user
            self.system = system
            self.idle = idle
            self.nice = nice
        }
    }

    /// 两次读数之间的 CPU 占用（0…1）。两次之间没有滴答时返回 nil。
    public static func cpuUsage(from old: CPUTicks, to new: CPUTicks) -> Double? {
        let busy = UInt64(new.user &- old.user) + UInt64(new.system &- old.system) + UInt64(new.nice &- old.nice)
        let total = busy + UInt64(new.idle &- old.idle)
        guard total > 0 else { return nil }
        return min(1, Double(busy) / Double(total))
    }

    public static func readCPUTicks() -> CPUTicks? {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        // 顺序是 CPU_STATE_USER / SYSTEM / IDLE / NICE
        let ticks = info.cpu_ticks
        return CPUTicks(user: ticks.0, system: ticks.1, idle: ticks.2, nice: ticks.3)
    }

    // MARK: 内存

    /// 计算"已使用内存"要用到的页数（来自 vm_statistics64）。
    public struct MemoryPages: Sendable, Equatable {
        public var `internal`: UInt64
        public var purgeable: UInt64
        public var wired: UInt64
        public var compressed: UInt64

        public init(internal: UInt64, purgeable: UInt64, wired: UInt64, compressed: UInt64) {
            self.internal = `internal`
            self.purgeable = purgeable
            self.wired = wired
            self.compressed = compressed
        }
    }

    /// 内存压力，和"活动监视器"的绿 / 黄 / 红对应。
    public enum Pressure: Sendable, Equatable {
        case normal, warning, critical

        /// `kern.memorystatus_vm_pressure_level` 的取值：1 / 2 / 4。
        public init?(level: Int32) {
            switch level {
            case 1: self = .normal
            case 2: self = .warning
            case 4: self = .critical
            default: return nil
            }
        }
    }

    public struct Memory: Sendable, Equatable {
        public var used: Int64
        public var total: Int64
        public var pressure: Pressure?

        public init(used: Int64, total: Int64, pressure: Pressure?) {
            self.used = used
            self.total = total
            self.pressure = pressure
        }
    }

    /// 和"活动监视器"的"已使用内存"同口径：App 内存（internal − purgeable）+ 联动内存 + 被压缩。
    public static func usedBytes(_ pages: MemoryPages, pageSize: UInt64) -> Int64 {
        let app = pages.internal > pages.purgeable ? pages.internal - pages.purgeable : 0
        return Int64(clamping: (app + pages.wired + pages.compressed) * pageSize)
    }

    public static func readMemory() -> Memory? {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        let pages = MemoryPages(internal: UInt64(stats.internal_page_count), purgeable: UInt64(stats.purgeable_count),
                                wired: UInt64(stats.wire_count), compressed: UInt64(stats.compressor_page_count))
        return Memory(used: usedBytes(pages, pageSize: pageSize),
                      total: Int64(clamping: ProcessInfo.processInfo.physicalMemory),
                      pressure: readPressureLevel().flatMap(Pressure.init(level:)))
    }

    /// 内存用 1024 进制（和"关于本机"、活动监视器一致，16 GB 的机器显示 16 而不是 17.2）。
    public static func gigabytes(_ bytes: Int64) -> Double {
        Double(bytes) / 1_073_741_824
    }

    // MARK: 私有

    /// mach_host_self() 每调一次多拿一个端口引用，取一次就够了。
    private static let host = mach_host_self()

    /// vm_statistics64 的页数按内核页大小算（Apple 芯片 16 KB）。
    private static let pageSize: UInt64 = {
        var size: Int64 = 0
        var length = MemoryLayout<Int64>.size
        if sysctlbyname("vm.pagesize", &size, &length, nil, 0) == 0, size > 0 { return UInt64(size) }
        return UInt64(getpagesize())
    }()

    private static func readPressureLevel() -> Int32? {
        var level: Int32 = 0
        var length = MemoryLayout<Int32>.size
        return sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &length, nil, 0) == 0 ? level : nil
    }
}
