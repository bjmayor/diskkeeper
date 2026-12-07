import Foundation
import Testing
@testable import DiskKeeperCore

private func context(home: TempDir, runner: FakeRunner = FakeRunner()) -> ScanContext {
    ScanContext(home: home.path, runner: runner)
}

@Suite struct PathGlobTests {
    @Test func expandsWildcardComponents() throws {
        let home = try TempDir()
        try home.dir("x/files/alice/msg/attach")
        try home.dir("x/files/bob/msg/attach")
        try home.dir("x/files/all_users")
        try home.dir("x/files/.hidden/msg/attach")
        let found = PathGlob.expand("x/files/*/msg/attach", base: home.path)
        #expect(found == [home.path + "/x/files/alice/msg/attach", home.path + "/x/files/bob/msg/attach"])
        #expect(PathGlob.expand("x/fil?s/b*", base: home.path) == [home.path + "/x/files/bob"])
        #expect(PathGlob.expand("nothing/*", base: home.path).isEmpty)
    }
}

@Suite struct AgedSizeTests {
    @Test func countsOnlyOldFiles() throws {
        let home = try TempDir()
        try home.file("d/old.bin", bytes: 400_000)
        try home.setModified("d/old.bin", daysAgo: 200)
        try home.file("d/new.bin", bytes: 300_000)
        let old = DiskUsage.allocatedSize(of: home.path + "/d", modifiedBefore: Date().addingTimeInterval(-90 * 86400))
        #expect(old.bytes >= 400_000 && old.bytes < 450_000)
    }
}

@Suite struct ChatAppRuleTests {
    func wechatHome() throws -> TempDir {
        let home = try TempDir()
        let account = "Library/Containers/com.tencent.xinWeChat/Data/Documents/xwechat_files/me_123"
        try home.file(account + "/msg/attach/chat1/2024-01/Img/a.dat", bytes: 3_000_000)
        try home.setModified(account + "/msg/attach/chat1/2024-01/Img/a.dat", daysAgo: 300)
        try home.file(account + "/msg/attach/chat1/2026-12/Img/b.dat", bytes: 2_000_000)
        try home.file(account + "/msg/video/2026-12/v.mp4", bytes: 2_000_000)   // 都是新的
        try home.file(account + "/cache/2026-11/Sns/x", bytes: 1_500_000)
        try home.file(account + "/db_storage/message/msg.db", bytes: 5_000_000)
        return home
    }

    @Test func agedImagesAndCache() async throws {
        let home = try wechatHome()
        let rule = ChatAppRule.all(keepDays: 90).first { $0.id == "chat.wechat" }!
        let report = await rule.scan(context(home: home))
        let images = try #require(report.items.first { $0.id.contains(":images:") })
        #expect(images.bytes >= 3_000_000 && images.bytes < 3_200_000)
        #expect(images.risk == .caution)
        if case .deleteOlderThan(_, let days) = images.action { #expect(days == 90) } else { Issue.record("wrong action") }
        // 视频都是新的 → 不出现
        #expect(!report.items.contains { $0.id.contains(":videos:") })
        let cache = try #require(report.items.first { $0.id.contains(":cache:") })
        #expect(cache.risk == .safe)
        // 聊天记录数据库绝不出现
        #expect(!report.items.contains { ($0.path ?? "").contains("db_storage") })
    }

    @Test func cleanerDeletesOnlyOldFilesAndEmptyDirs() async throws {
        let home = try wechatHome()
        let rule = ChatAppRule.all(keepDays: 90).first { $0.id == "chat.wechat" }!
        let images = try #require(await rule.scan(context(home: home)).items.first { $0.id.contains(":images:") })
        let report = await Cleaner(home: home.path, runner: FakeRunner()).clean([images])
        #expect(report.succeededCount == 1)
        let account = "Library/Containers/com.tencent.xinWeChat/Data/Documents/xwechat_files/me_123"
        #expect(!home.exists(account + "/msg/attach/chat1/2024-01"))
        #expect(home.exists(account + "/msg/attach/chat1/2026-12/Img/b.dat"))
        #expect(home.exists(account + "/msg/attach"))
        #expect(home.exists(account + "/db_storage/message/msg.db"))
    }
}

@Suite struct FileRuleTests {
    @Test func largeFilesSkipPackagesAndInstallers() async throws {
        let home = try TempDir()
        try home.file("Movies/trip.mov", bytes: 3_000_000)
        try home.file("Movies/small.mov", bytes: 100_000)
        try home.file("Pictures/Photos Library.photoslibrary/originals/big.heic", bytes: 3_000_000)
        try home.file("Downloads/Xcode.xip", bytes: 3_000_000)
        try home.file("Downloads/backup.zip", bytes: 3_000_000)
        let report = await LargeFilesRule(minimumBytes: 1_000_000).scan(context(home: home))
        #expect(Set(report.items.map(\.title.en)) == ["trip.mov", "backup.zip"])
        #expect(report.items.allSatisfy { if case .trash = $0.action { true } else { false } })
        #expect(report.items.allSatisfy { $0.risk == .caution })
    }

    @Test func installersOldAreSafeNewAreCaution() async throws {
        let home = try TempDir()
        try home.file("Downloads/old.dmg", bytes: 6_000_000)
        try home.setModified("Downloads/old.dmg", daysAgo: 30)
        try home.file("Downloads/sub/new.pkg", bytes: 6_000_000)
        try home.file("Downloads/notes.txt", bytes: 6_000_000)
        let report = await InstallersRule().scan(context(home: home))
        let risks = Dictionary(uniqueKeysWithValues: report.items.map { ($0.title.en, $0.risk) })
        #expect(risks["old.dmg"] == .safe)
        #expect(risks["new.pkg"] == .caution)
        #expect(risks["notes.txt"] == nil)
    }

    @Test func deviceBackupsNewestIsDanger() async throws {
        let home = try TempDir()
        let base = "Library/Application Support/MobileSync/Backup/"
        func backup(_ dir: String, date: Date) throws {
            let plist = try PropertyListSerialization.data(fromPropertyList: [
                "Device Name": "小明的 iPhone", "Unique Identifier": "UDID-1", "Last Backup Date": date,
                "Product Name": "iPhone 12",
            ], format: .xml, options: 0)
            try home.file(base + dir + "/Info.plist", contents: plist)
            try home.file(base + dir + "/Manifest.db", bytes: 200_000)
        }
        try backup("old", date: Date().addingTimeInterval(-200 * 86400))
        try backup("new", date: Date().addingTimeInterval(-2 * 86400))
        let report = await DeviceBackupRule().scan(context(home: home))
        let risks = Dictionary(uniqueKeysWithValues: report.items.map { (($0.path! as NSString).lastPathComponent, $0.risk) })
        #expect(risks == ["old": .caution, "new": .danger])
    }

    @Test func externalTrashOnlyForMacOSInstallers() {
        #expect(SafetyPolicy.isAllowedExternalTrash("/Applications/Install macOS Sequoia.app"))
        #expect(!SafetyPolicy.isAllowedExternalTrash("/Applications/Safari.app"))
        #expect(!SafetyPolicy.isAllowedExternalTrash("/Applications/Install macOS Sequoia.app/Contents"))
        #expect(!SafetyPolicy.isAllowedExternalTrash("/Applications/../System/Install macOS x.app"))
        #expect(!SafetyPolicy.isAllowedExternalTrash("/Users/x/Install macOS Sequoia.app"))
    }
}

@Suite struct SystemDataRuleTests {
    @Test func explainsSwapMacOSAndTemp() async throws {
        let home = try TempDir()
        try home.file("tmpdir/a", bytes: 50_000)
        try home.file("syscache/b", bytes: 70_000)
        let runner = FakeRunner()
        runner.on("diskutil info -plist /", stdout: """
            <?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict>
            <key>APFSContainerReference</key><string>disk3</string></dict></plist>
            """)
        runner.on("diskutil apfs list -plist", stdout: try fixture("apfs_list.plist"))
        runner.on("sysctl -n vm.swapusage", stdout: "total = 24576.00M  used = 23842.31M  free = 733.69M  (encrypted)")
        runner.on("tmutil listlocalsnapshots /", stdout: "Snapshots for disk /:\ncom.apple.TimeMachine.2026-12-01-101010.local\n")
        runner.on("getconf DARWIN_USER_TEMP_DIR", stdout: home.path + "/tmpdir/\n")
        runner.on("getconf DARWIN_USER_CACHE_DIR", stdout: "/nonexistent\n")
        let rule = SystemDataRule(systemCachePaths: [home.path + "/syscache"])
        let report = await rule.scan(context(home: home, runner: runner))
        let byKey = Dictionary(uniqueKeysWithValues: report.items.map { ($0.id, $0) })
        #expect(byKey["system.data:swap"]?.bytes == 25_777_340_416)
        #expect(byKey["system.data:swap"]?.detail?.en.contains("in use") == true)
        // System + Preboot + Recovery + Update（disk3 容器）
        let expectedOS: Int64 = 12_645_584_896 + 7_657_431_040 + 1_300_045_824 + 40_157_184
        #expect(byKey["system.data:macos"]?.bytes == expectedOS)
        #expect(byKey["system.data:snapshots"]?.title.en.contains("(1)") == true)
        #expect((byKey["system.data:temp"]?.bytes ?? 0) >= 50_000)
        #expect((byKey["system.data:systemCaches"]?.bytes ?? 0) >= 70_000)
        #expect(report.items.allSatisfy { !$0.isCleanable })
    }

    @Test func parsesSwap() {
        let swap = SystemDataRule.parseSwap("total = 2048.00M  used = 1024.50M  free = 1023.50M  (encrypted)")
        #expect(swap?.total == 2_147_483_648)
        #expect(swap?.used == Int64(1024.5 * 1_048_576))
    }
}

/// 没有完全磁盘访问权限时，受保护位置一律不碰（否则会弹授权框）。
@Suite struct NoFullDiskAccessTests {
    func makeHome() throws -> TempDir {
        let home = try TempDir()
        try home.file("Downloads/setup.dmg", bytes: 6_000_000)
        try home.file("Movies/trip.mov", bytes: 3_000_000)
        try home.file("Library/Containers/com.tencent.xinWeChat/Data/Documents/xwechat_files/me/cache/x", bytes: 2_000_000)
        try home.file("Library/Caches/com.example/blob", bytes: 20_000_000)
        try home.file(".Trash/old.zip", bytes: 2_000_000)
        return home
    }

    @Test func rulesSkipProtectedLocations() async throws {
        let home = try makeHome()
        let context = ScanContext(home: home.path, runner: FakeRunner(), minimumItemBytes: 1_000, fullDiskAccess: false)
        let installers = await InstallersRule().scan(context)
        #expect(!installers.items.contains { $0.title.en == "setup.dmg" })
        #expect(installers.summary?.en.contains("Downloads") == true)
        let large = await LargeFilesRule(minimumBytes: 1_000_000).scan(context)
        #expect(large.items.map(\.title.en) == ["trip.mov"])
        let wechat = await ChatAppRule.all().first { $0.id == "chat.wechat" }!.scan(context)
        if case .unavailable = wechat.status {} else { Issue.record("wechat should be unavailable") }
        let trash = await PathRule(id: "t", category: .systemCaches, title: LText("t", "t"), paths: [".Trash"],
                                   mode: .contents, note: LText("", "")).scan(context)
        if case .unavailable = trash.status {} else { Issue.record("trash should be unavailable") }
        let caches = await PathRule(id: "c", category: .systemCaches, title: LText("c", "c"), paths: ["Library/Caches"],
                                    mode: .eachChild, note: LText("", ""), claims: false).scan(context)
        #expect(caches.items.count == 1)   // 不受保护的照常
        #expect(home.exists("Downloads"))
    }

    @Test func compositionSkipsProtectedLeaves() throws {
        let home = try makeHome()
        let leaves = DiskComposition.plan(home: home.path, projectRoots: [], fullDiskAccess: false).map(\.path)
        #expect(!leaves.contains { ProtectedPaths.isProtected($0, home: home.path) })
        #expect(leaves.contains(home.path + "/Movies"))
        let withAccess = DiskComposition.plan(home: home.path, projectRoots: [], fullDiskAccess: true).map(\.path)
        #expect(withAccess.contains(home.path + "/Downloads"))
    }
}
