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
}
