import Darwin
import Foundation
import Testing
@testable import DiskKeeperCore

@Suite struct DuplicateTests {
    func random(_ count: Int, seed: UInt8) -> Data {
        Data((0..<count).map { UInt8(truncatingIfNeeded: $0 * 31 + Int(seed)) })
    }

    @Test func findsIdenticalFilesOnly() async throws {
        let home = try TempDir()
        let content = random(300_000, seed: 1)
        try home.file("Downloads/report.pdf", contents: content)
        try home.file("Documents/old/report copy.pdf", contents: content)
        // 同样大小、头尾相同、中间不同 → 不算重复
        var tricky = content
        tricky[150_000] ^= 0xFF
        try home.file("Documents/other.pdf", contents: tricky)
        try home.file("Downloads/unique.bin", contents: random(300_000, seed: 9))
        let groups = await DuplicateFinder.find(roots: [home.path + "/Downloads", home.path + "/Documents"],
                                                minimumBytes: 100_000)
        #expect(home.exists("Downloads"))   // 让临时目录活到这里（ARC 可能提前释放）
        try #require(groups.count == 1)
        #expect(Set(groups[0].files.map { ($0.path as NSString).lastPathComponent }) == ["report.pdf", "report copy.pdf"])
    }

    @Test func hardLinksAreNotDuplicates() async throws {
        let home = try TempDir()
        let original = try home.file("Downloads/a.bin", contents: random(200_000, seed: 2))
        try FileManager.default.linkItem(at: original, to: home.url.appendingPathComponent("Downloads/b.bin"))
        let groups = await DuplicateFinder.find(roots: [home.path + "/Downloads"], minimumBytes: 100_000)
        #expect(home.exists("Downloads"))
        #expect(groups.isEmpty)
    }

    @Test func clonesFreeNothing() async throws {
        let home = try TempDir()
        let original = try home.file("Downloads/a.bin", contents: random(500_000, seed: 3))
        let clonePath = home.path + "/Downloads/a-clone.bin"
        #expect(clonefile(original.path, clonePath, 0) == 0)
        let groups = await DuplicateFinder.find(roots: [home.path + "/Downloads"], minimumBytes: 100_000)
        #expect(home.exists("Downloads"))
        let group = try #require(groups.first)
        // 克隆共享数据块：删哪个都几乎不省空间。
        #expect(group.reclaimableBytes < 100_000)
    }

    @Test func keeperPrefersPreferredThenOldest() throws {
        let files = [
            DuplicateFile(path: "/u/Downloads/x.mov", bytes: 1, modified: Date(timeIntervalSince1970: 100), freeableBytes: 1),
            DuplicateFile(path: "/u/Movies/x.mov", bytes: 1, modified: Date(timeIntervalSince1970: 200), freeableBytes: 1),
        ]
        #expect(DuplicateFinder.chooseKeeper(files, preferred: []) == "/u/Downloads/x.mov")
        #expect(DuplicateFinder.chooseKeeper(files, preferred: ["/u/Movies"]) == "/u/Movies/x.mov")
    }

    @Test func refusesToRemoveEveryCopy() throws {
        let group = DuplicateGroup(id: "h", files: [
            DuplicateFile(path: "/u/a", bytes: 10, modified: nil, freeableBytes: 10),
            DuplicateFile(path: "/u/b", bytes: 10, modified: nil, freeableBytes: 10),
        ], keeper: "/u/a", bytesPerFile: 10)
        #expect(throws: DuplicateError.wouldRemoveAllCopies(groupID: "h")) {
            try DuplicateFinder.removalItems(groups: [group], removing: ["/u/a", "/u/b"])
        }
        let items = try DuplicateFinder.removalItems(groups: [group], removing: ["/u/b"])
        #expect(items.map(\.path) == ["/u/b"])
        #expect(items[0].action == .trash(path: "/u/b"))
    }
}
