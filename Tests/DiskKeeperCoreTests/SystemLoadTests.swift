import Testing
@testable import DiskKeeperCore

@Suite struct SystemLoadTests {
    @Test func cpuUsageIsBusyShareOfElapsedTicks() {
        let old = SystemLoad.CPUTicks(user: 100, system: 50, idle: 800, nice: 0)
        let new = SystemLoad.CPUTicks(user: 130, system: 60, idle: 950, nice: 10)
        // busy 30 + 10 + 10 = 50，total 50 + 150 = 200
        #expect(SystemLoad.cpuUsage(from: old, to: new) == 0.25)
    }

    @Test func cpuUsageSurvivesCounterWraparound() {
        let old = SystemLoad.CPUTicks(user: .max - 9, system: 0, idle: .max - 29, nice: 0)
        let new = SystemLoad.CPUTicks(user: 10, system: 0, idle: 30, nice: 0)
        // user 前进 20，idle 前进 60
        #expect(SystemLoad.cpuUsage(from: old, to: new) == 0.25)
    }

    @Test func cpuUsageIsNilWithoutElapsedTicks() {
        let ticks = SystemLoad.CPUTicks(user: 1, system: 2, idle: 3, nice: 4)
        #expect(SystemLoad.cpuUsage(from: ticks, to: ticks) == nil)
    }

    @Test func usedMemoryMatchesActivityMonitorFormula() {
        let pages = SystemLoad.MemoryPages(internal: 1000, purgeable: 100, wired: 200, compressed: 50)
        #expect(SystemLoad.usedBytes(pages, pageSize: 16384) == (900 + 200 + 50) * 16384)
    }

    @Test func purgeableLargerThanInternalDoesNotUnderflow() {
        let pages = SystemLoad.MemoryPages(internal: 10, purgeable: 20, wired: 5, compressed: 0)
        #expect(SystemLoad.usedBytes(pages, pageSize: 4096) == 5 * 4096)
    }

    @Test(arguments: [(Int32(1), SystemLoad.Pressure.normal), (2, .warning), (4, .critical)])
    func pressureLevels(level: Int32, expected: SystemLoad.Pressure) {
        #expect(SystemLoad.Pressure(level: level) == expected)
    }

    @Test func unknownPressureLevelIsNil() {
        #expect(SystemLoad.Pressure(level: 0) == nil)
        #expect(SystemLoad.Pressure(level: 3) == nil)
    }

    @Test func memoryUsesBinaryGigabytes() {
        #expect(SystemLoad.gigabytes(16 * 1_073_741_824) == 16)
    }

    /// 只读系统计数，不改任何东西。
    @Test func readsLiveCounters() {
        #expect(SystemLoad.readCPUTicks() != nil)
        let memory = SystemLoad.readMemory()
        #expect(memory != nil)
        if let memory {
            #expect(memory.used > 0)
            #expect(memory.used <= memory.total)
        }
    }

    // MARK: 负载平均值（ADR 0010）

    @Test func loadRatioIsOneMinuteLoadPerCore() {
        let load = SystemLoad.LoadAverage(one: 7, five: 3, fifteen: 1)
        #expect(SystemLoad.loadRatio(load, cores: 14) == 0.5)
    }

    @Test func loadRatioSurvivesZeroCores() {
        let load = SystemLoad.LoadAverage(one: 3, five: 3, fifteen: 3)
        #expect(SystemLoad.loadRatio(load, cores: 0) == 3)
    }

    @Test(arguments: [(0.0, SystemLoad.Severity.normal), (13.9, .normal), (14.0, .warning),
                      (27.9, .warning), (28.0, .critical), (84.9, .critical)])
    func loadSeverityFollowsOneMinuteLoadPerCore(one: Double, expected: SystemLoad.Severity) {
        // 14 个核心：1 倍以内正常，1–2 倍偏高，2 倍以上很高；只看 1 分钟值，5 / 15 分钟只用来展示趋势
        let load = SystemLoad.LoadAverage(one: one, five: 500, fifteen: 500)
        #expect(SystemLoad.loadSeverity(load, cores: 14) == expected)
    }

    // MARK: 交换空间（ADR 0010）

    @Test(arguments: [(0.0, SystemLoad.Severity.normal), (0.14, .normal), (0.15, .warning),
                      (0.29, .warning), (0.30, .critical), (0.9, .critical)])
    func swapSeverityIsShareOfPhysicalMemory(share: Double, expected: SystemLoad.Severity) {
        let ram: Int64 = 36 * 1_073_741_824
        #expect(SystemLoad.swapSeverity(used: Int64((Double(ram) * share).rounded(.up)), physicalMemory: ram) == expected)
    }

    @Test func swapSeverityIsNormalWithoutKnownMemory() {
        #expect(SystemLoad.swapSeverity(used: 1_000_000_000, physicalMemory: 0) == .normal)
    }

    @Test func pressureMapsToSeverity() {
        #expect(SystemLoad.Pressure.normal.severity == .normal)
        #expect(SystemLoad.Pressure.warning.severity == .warning)
        #expect(SystemLoad.Pressure.critical.severity == .critical)
    }

    /// 只读系统计数，不改任何东西。
    @Test func readsLiveLoadAndSwap() {
        #expect(SystemLoad.coreCount >= 1)
        if let load = SystemLoad.readLoadAverage() {
            #expect(load.one >= 0 && load.five >= 0 && load.fifteen >= 0)
        } else {
            Issue.record("getloadavg 读不到")
        }
        if let swap = SystemLoad.readSwap() {
            #expect(swap.used >= 0)
            #expect(swap.used <= swap.total)
        } else {
            Issue.record("vm.swapusage 读不到")
        }
    }
}
