import Foundation
import Testing
@testable import DiskKeeperCore

private func item(_ path: String, action: CleanAction? = nil, guardCondition: Guard? = nil) -> CleanItem {
    CleanItem(id: "t:\(path)", ruleID: "t", category: .projectArtifacts, title: LText("t", "t"),
              bytes: 100, risk: .safe, action: action ?? .delete(path: path),
              guardCondition: guardCondition, note: LText("", ""), path: path)
}

@Suite struct CleanerTests {
    @Test func deletesWhenGuardHolds() async throws {
        let home = try TempDir()
        try home.file("code/p/Cargo.toml", bytes: 1)
        try home.file("code/p/target/x", bytes: 100)
        let cleaner = Cleaner(home: home.path, runner: FakeRunner())
        let report = await cleaner.clean([item(home.path + "/code/p/target", guardCondition: .siblingAnyOf(["Cargo.toml"]))])
        #expect(report.succeededCount == 1)
        #expect(!home.exists("code/p/target"))
    }

    @Test func skipsWhenGuardNoLongerHolds() async throws {
        let home = try TempDir()
        try home.file("code/p/target/x", bytes: 100)
        let cleaner = Cleaner(home: home.path, runner: FakeRunner())
        let report = await cleaner.clean([item(home.path + "/code/p/target", guardCondition: .siblingAnyOf(["Cargo.toml"]))])
        #expect(report.failedCount == 1)
        #expect(home.exists("code/p/target"))
    }

    @Test func refusesUnsafePaths() async throws {
        let home = try TempDir()
        try home.file("Documents/thesis.docx", bytes: 100)
        let cleaner = Cleaner(home: home.path, runner: FakeRunner())
        let report = await cleaner.clean([item(home.path + "/Documents")])
        #expect(report.failedCount == 1)
        #expect(home.exists("Documents/thesis.docx"))
    }

    @Test func deletesReadOnlyTrees() async throws {
        let home = try TempDir()
        try home.file("go/pkg/mod/github.com/x/y@v1/file.go", bytes: 100)
        let dir = home.path + "/go/pkg/mod/github.com/x/y@v1"
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: dir + "/file.go")
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: dir)
        let cleaner = Cleaner(home: home.path, runner: FakeRunner())
        let report = await cleaner.clean([item(home.path + "/go/pkg/mod")])
        #expect(report.succeededCount == 1, "\(report.outcomes)")
        #expect(!home.exists("go/pkg/mod"))
    }

    @Test func deleteContentsKeepsFolder() async throws {
        let home = try TempDir()
        try home.file("Library/Logs/a/1.log", bytes: 100)
        try home.file("Library/Logs/2.log", bytes: 100)
        let cleaner = Cleaner(home: home.path, runner: FakeRunner())
        let report = await cleaner.clean([item(home.path + "/Library/Logs", action: .deleteContents(path: home.path + "/Library/Logs"))])
        #expect(report.succeededCount == 1)
        #expect(home.exists("Library/Logs"))
        #expect(try FileManager.default.contentsOfDirectory(atPath: home.path + "/Library/Logs").isEmpty)
    }

    @Test func deleteContentsPartialFailureIsWarning() async throws {
        let home = try TempDir()
        try home.file("Library/Logs/ok/1.log", bytes: 100)
        try home.file("Library/Logs/locked/inner/2.log", bytes: 100)
        // 父目录不可写 → 里面的东西删不掉。
        let locked = home.path + "/Library/Logs/locked/inner"
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: locked + "/2.log")
        defer { try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: locked + "/2.log") }
        let cleaner = Cleaner(home: home.path, runner: FakeRunner())
        let report = await cleaner.clean([item(home.path + "/Library/Logs", action: .deleteContents(path: home.path + "/Library/Logs"))])
        #expect(report.succeededCount == 1)
        #expect(report.outcomes[0].warning?.contains("locked") == true)
        #expect(!home.exists("Library/Logs/ok"))
    }

    @Test func runsCommandsAndReportsFailures() async throws {
        let home = try TempDir()
        let runner = FakeRunner()
        runner.on("docker builder prune", stdout: "Total reclaimed space: 3.9GB")
        runner.on("docker volume rm", status: 1, stderr: "volume is in use")
        let cleaner = Cleaner(home: home.path, runner: runner)
        let report = await cleaner.clean([
            item("a", action: .command(tool: "docker", args: ["builder", "prune", "-af"])),
            item("b", action: .command(tool: "docker", args: ["volume", "rm", "x"])),
        ])
        #expect(report.outcomes.map(\.succeeded) == [true, false])
        #expect(report.outcomes[1].error?.contains("volume is in use") == true)
        #expect(runner.calls == ["docker builder prune -af", "docker volume rm x"])
    }

    @Test func alreadyGoneCountsAsDoneWithWarning() async throws {
        let home = try TempDir()
        let report = await Cleaner(home: home.path, runner: FakeRunner())
            .clean([item(home.path + "/Library/Caches/gone")])
        #expect(report.succeededCount == 1)
        #expect(report.outcomes[0].warning != nil)
    }

    @Test func infoOnlyItemsAreNotExecuted() async throws {
        let home = try TempDir()
        var info = item("x")
        info.action = nil
        let report = await Cleaner(home: home.path, runner: FakeRunner()).clean([info])
        #expect(report.failedCount == 1)
    }
}

@Suite struct HistoryTests {
    @Test func roundTrips() throws {
        let tmp = try TempDir()
        let history = History(fileURL: tmp.url.appendingPathComponent("sub/history.jsonl"))
        let outcome = ItemOutcome(itemID: "a", ruleID: "r", category: .docker, title: "构建缓存",
                                  estimatedBytes: 10, succeeded: true, error: nil, warning: nil)
        let report = CleanReport(date: Date(timeIntervalSince1970: 1_800_000_000), outcomes: [outcome],
                                 estimatedBytes: 10, measuredFreedBytes: 8, trigger: nil)
        try history.append(report)
        try history.append(report)
        let loaded = history.load()
        #expect(loaded.count == 2)
        #expect(loaded[0] == report)
    }

    @Test func trashedBytesCountOnlySucceededTrashItems() {
        func outcome(_ id: String, _ bytes: Int64, ok: Bool, trash: Bool?) -> ItemOutcome {
            ItemOutcome(itemID: id, ruleID: "r", category: .largeFiles, title: id, estimatedBytes: bytes,
                        succeeded: ok, error: ok ? nil : "x", warning: nil, movedToTrash: trash)
        }
        let report = CleanReport(date: Date(), outcomes: [
            outcome("a", 100, ok: true, trash: true),
            outcome("b", 50, ok: false, trash: true),
            outcome("c", 7, ok: true, trash: nil),
        ], estimatedBytes: 157, measuredFreedBytes: 7, trigger: nil)
        #expect(report.trashedBytes == 100)
    }

    @Test func oldHistoryWithoutTrashFieldStillDecodes() throws {
        let line = #"{"date":"2026-12-07T10:00:00Z","outcomes":[{"itemID":"a","ruleID":"r","category":"docker","title":"t","estimatedBytes":5,"succeeded":true}],"estimatedBytes":5,"measuredFreedBytes":5}"#
        let report = try History.decoder.decode(CleanReport.self, from: Data(line.utf8))
        #expect(report.trashedBytes == 0)
    }
}
