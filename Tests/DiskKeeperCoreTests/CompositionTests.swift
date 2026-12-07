import Foundation
import Testing
@testable import DiskKeeperCore

@Suite struct CompositionTests {
    func makeHome() throws -> TempDir {
        let home = try TempDir()
        try home.file("Library/Containers/com.tencent.xinWeChat/Data/msg.db", bytes: 300_000)
        try home.file("Library/Containers/com.apple.Notes/Data/n.db", bytes: 50_000)
        try home.file("Library/Containers/com.docker.docker/Data/Docker.raw", bytes: 400_000)
        try home.file("Library/Caches/com.google.Chrome/cache", bytes: 70_000)
        try home.file("Library/Developer/Xcode/DerivedData/x", bytes: 90_000)
        try home.file("Library/Preferences/a.plist", bytes: 5_000)
        try home.file("Movies/trip.mov", bytes: 200_000)
        try home.file("Downloads/setup.dmg", bytes: 120_000)
        try home.file("data/code/app/main.swift", bytes: 60_000)
        try home.file("data/notes/todo.txt", bytes: 8_000)
        try home.file("loose.bin", bytes: 10_000)
        return home
    }

    @Test func classifiesLeaves() throws {
        let home = try makeHome()
        let plan = DiskComposition.plan(home: home.path, projectRoots: [home.path + "/data/code"])
        let groups = Dictionary(plan.map { ($0.path.replacingOccurrences(of: home.path + "/", with: ""), $0.group) },
                                uniquingKeysWith: { a, _ in a })
        #expect(groups["Library/Containers/com.tencent.xinWeChat"] == .chat)
        #expect(groups["Library/Containers/com.apple.Notes"] == .appData)
        #expect(groups["Library/Containers/com.docker.docker"] == .developer)
        #expect(groups["Library/Caches"] == .caches)
        #expect(groups["Library/Developer"] == .developer)
        #expect(groups["Library/Preferences"] == .other)
        #expect(groups["Movies"] == .media)
        #expect(groups["Downloads"] == .documents)
        #expect(groups["data/code"] == .developer)
        #expect(groups["data/notes"] == .other)
        #expect(groups["loose.bin"] == .other)
    }

    @Test func leavesDoNotOverlapAndCoverHome() async throws {
        let home = try makeHome()
        let plan = DiskComposition.plan(home: home.path, projectRoots: [home.path + "/data/code"])
        let paths = plan.map(\.path)
        // 没有一个叶子是另一个叶子的祖先。
        for a in paths {
            for b in paths where a != b {
                #expect(!b.hasPrefix(a + "/"), "\(a) contains \(b)")
            }
        }
        let leafSum = await DiskUsage.allocatedSizes(of: paths).values.reduce(Int64(0)) { $0 + $1.bytes }
        let homeTotal = DiskUsage.allocatedSize(of: home.path).bytes
        // 叶子之和 ≈ home 总量（差的只是被展开目录本身的目录块）。
        #expect(leafSum <= homeTotal)
        #expect(homeTotal - leafSum < 200_000)
    }

    @Test func measureSplitsUsedSpace() async throws {
        let home = try makeHome()
        let composition = await DiskComposition.measure(
            home: home.path, projectRoots: [home.path + "/data/code"], applications: [], outsidePaths: [])
        #expect(composition.bytes[.chat]! >= 300_000)
        #expect(composition.bytes[.developer]! >= 550_000)
        #expect(composition.bytes[.media]! >= 200_000)
        // 系统数据 = 已用 − 统计到的；对临时目录来说就是整块盘的其余部分。
        #expect(composition.bytes[.system]! > 0)
        let total = CompositionGroup.allCases.reduce(Int64(0)) { $0 + (composition.bytes[$1] ?? 0) }
        #expect(total == composition.space.total - composition.space.availableForImportantUsage)
    }
}
