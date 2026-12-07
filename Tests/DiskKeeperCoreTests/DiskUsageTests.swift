import Foundation
import Testing
@testable import DiskKeeperCore

@Suite struct DiskUsageTests {
    @Test func sumsAllocatedSizeOfTree() throws {
        let tmp = try TempDir()
        try tmp.file("a/one.bin", bytes: 100_000)
        try tmp.file("a/b/two.bin", bytes: 200_000)
        let size = DiskUsage.allocatedSize(of: tmp.url.appendingPathComponent("a").path)
        // 实占按 4K 块向上取整，至少是逻辑大小。
        #expect(size.bytes >= 300_000)
        #expect(size.bytes < 340_000)
        #expect(size.unreadable == 0)
    }

    @Test func countsHardLinksOnce() throws {
        let tmp = try TempDir()
        let original = try tmp.file("a/big.bin", bytes: 1_000_000)
        try FileManager.default.linkItem(
            at: original, to: tmp.url.appendingPathComponent("a/link.bin"))
        let size = DiskUsage.allocatedSize(of: tmp.url.appendingPathComponent("a").path)
        #expect(size.bytes < 1_100_000)
    }

    @Test func singleFile() throws {
        let tmp = try TempDir()
        let file = try tmp.file("one.bin", bytes: 50_000)
        #expect(DiskUsage.allocatedSize(of: file.path).bytes >= 50_000)
    }

    @Test func missingPathIsZero() {
        let size = DiskUsage.allocatedSize(of: "/nonexistent/\(UUID().uuidString)")
        #expect(size.bytes == 0)
        #expect(size.exists == false)
    }

    @Test func reportsUnreadableDirectories() throws {
        let tmp = try TempDir()
        try tmp.file("a/locked/secret.bin", bytes: 10_000)
        let locked = tmp.url.appendingPathComponent("a/locked").path
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: locked)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked) }
        let size = DiskUsage.allocatedSize(of: tmp.url.appendingPathComponent("a").path)
        #expect(size.unreadable >= 1)
    }

    @Test func volumeSpaceIsSane() throws {
        let space = try DiskUsage.volumeSpace(at: NSTemporaryDirectory())
        #expect(space.total > 0)
        #expect(space.available > 0)
        #expect(space.available <= space.total)
    }
}
