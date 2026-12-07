import Foundation
import Testing
@testable import DiskKeeperCore

@Suite struct GrowthTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    func day(_ n: Double) -> Date { now.addingTimeInterval(-n * 86400) }
    let gb: Int64 = 1_000_000_000

    @Test func notEnoughData() {
        let points = [SpacePoint(date: day(1), available: 100 * gb), SpacePoint(date: day(0), available: 98 * gb)]
        #expect(Growth.forecast(points: points, available: 98 * gb, threshold: 30 * gb, now: now) == nil)
    }

    @Test func steadyConsumption() throws {
        // 10 天每天少 2GB：100 → 80
        let points = (0...10).map { SpacePoint(date: day(Double(10 - $0)), available: (100 - Int64($0) * 2) * gb) }
        let forecast = try #require(Growth.forecast(points: points, available: 80 * gb, threshold: 30 * gb, now: now))
        #expect(abs(forecast.bytesPerDay - 2e9) < 1e6)
        #expect(abs((forecast.daysUntilThreshold ?? 0) - 25) < 0.01)   // (80-30)/2
    }

    @Test func cleanupJumpDoesNotHideConsumption() throws {
        // 每天少 2GB，第 5 天清理多出 40GB：消耗速度仍是 2GB/天
        var points: [SpacePoint] = []
        var available = 100 * gb
        for n in 0...10 {
            if n == 5 { available += 40 * gb }
            points.append(SpacePoint(date: day(Double(10 - n)), available: available))
            available -= 2 * gb
        }
        let forecast = try #require(Growth.forecast(points: points, available: points.last!.available,
                                                    threshold: 30 * gb, now: now))
        #expect(abs(forecast.bytesPerDay - 2e9) < 1e6)
    }

    @Test func stableDiskHasNoDeadline() throws {
        let points = (0...5).map { SpacePoint(date: day(Double(5 - $0)), available: 100 * gb) }
        let forecast = try #require(Growth.forecast(points: points, available: 100 * gb, threshold: 30 * gb, now: now))
        #expect(forecast.daysUntilThreshold == nil)
    }

    @Test func topGrowthComparesWithAWeekAgo() {
        let old = CompositionSnapshot(date: day(8), groups: [:], leaves: ["/a": 10 * gb, "/b": 5 * gb, "/c": gb])
        let mid = CompositionSnapshot(date: day(3), groups: [:], leaves: ["/a": 30 * gb])
        let new = CompositionSnapshot(date: day(0), groups: [:], leaves: ["/a": 22 * gb, "/b": 5 * gb, "/c": 4 * gb, "/d": gb])
        let changes = Growth.topGrowth(snapshots: [new, old, mid], days: 7, now: now)
        #expect(changes.map(\.path) == ["/a", "/c", "/d"])
        #expect(changes[0].delta == 12 * gb)
    }

    @Test func storeRoundTripsAndPrunes() throws {
        let tmp = try TempDir()
        let store = GrowthStore(directory: tmp.url)
        try store.append(SpacePoint(date: day(500), available: 1))
        try store.append(SpacePoint(date: day(1), available: 2))
        try store.append(CompositionSnapshot(date: day(1), groups: ["chat": 5], leaves: ["/x": 9]))
        #expect(store.spacePoints().count == 2)
        try store.prune(keepingDays: 400, now: now)
        #expect(store.spacePoints().map(\.available) == [2])
        #expect(store.snapshots().first?.leaves["/x"] == 9)
        #expect(Growth.snapshotDue(store.snapshots(), now: now) == true)
        #expect(Growth.snapshotDue(store.snapshots(), now: day(0.5)) == false)
    }
}
