import Foundation
import Testing
@testable import DiskKeeperCore

@Suite struct UpdateCheckTests {
    typealias Version = UpdateCheck.Version

    private func fixture(_ name: String) throws -> Data {
        let url = try #require(Bundle.module.url(forResource: name, withExtension: nil, subdirectory: "Fixtures"))
        return try Data(contentsOf: url)
    }

    private func release(_ version: String) -> UpdateCheck.Release {
        UpdateCheck.Release(version: Version(version)!, tag: "v" + version,
                            pageURL: URL(string: "https://example.com/v" + version)!, notes: "")
    }

    // MARK: 版本号

    @Test(arguments: [("v0.1.4", [0, 1, 4]), ("0.2", [0, 2]), ("1.10.0", [1, 10, 0]), (" V2.0.1 ", [2, 0, 1])])
    func parsesVersions(text: String, numbers: [Int]) {
        #expect(Version(text)?.numbers == numbers)
    }

    @Test(arguments: ["", "v", "latest", "1..2", "1.2.", "1.-2", "1.2.3.4.5", "1.2-", "１.2"])
    func rejectsNonVersions(text: String) {
        #expect(Version(text) == nil)
    }

    @Test func comparesNumerically() {
        #expect(Version("0.1.10")! > Version("0.1.9")!)
        #expect(Version("1.0")! > Version("0.99.99")!)
        #expect(Version("0.2")! == Version("0.2.0")!)
        #expect(!(Version("0.2.0")! > Version("0.2")!))
    }

    @Test func prereleaseSortsBeforeFinal() {
        #expect(Version("1.0.0-beta.1")! < Version("1.0.0")!)
        #expect(Version("1.0.0-beta.2")! < Version("1.0.0-beta.10")!)
        #expect(Version("1.0.0-beta.1")!.prerelease == "beta.1")
        #expect(Version("1.0.0-rc.1")!.description == "1.0.0-rc.1")
    }

    // MARK: 解析 GitHub 返回

    @Test func parsesLatestReleaseFixture() throws {
        let release = try UpdateCheck.parseLatest(try fixture("github_release_latest.json"))
        #expect(release.version == Version("0.2.0")!)
        #expect(release.tag == "v0.2.0")
        #expect(release.pageURL.absoluteString == "https://github.com/bjmayor/diskkeeper/releases/tag/v0.2.0")
        #expect(release.publishedAt == ISO8601DateFormatter().date(from: "2026-12-13T06:06:15Z"))
        #expect(release.notes.contains("Check for updates"))
    }

    @Test func rejectsDraftsAndPrereleases() {
        let json = #"{"tag_name":"v9.0.0","html_url":"https://example.com","body":"","draft":false,"prerelease":true}"#
        #expect(throws: UpdateCheck.Failure.notAFinalRelease) { try UpdateCheck.parseLatest(Data(json.utf8)) }
        let draft = #"{"tag_name":"v9.0.0","html_url":"https://example.com","draft":true,"prerelease":false}"#
        #expect(throws: UpdateCheck.Failure.notAFinalRelease) { try UpdateCheck.parseLatest(Data(draft.utf8)) }
    }

    @Test func rejectsUnrecognizedTag() {
        let json = #"{"tag_name":"nightly","html_url":"https://example.com","body":null}"#
        #expect(throws: UpdateCheck.Failure.unrecognizedTag("nightly")) { try UpdateCheck.parseLatest(Data(json.utf8)) }
    }

    @Test func missingBodyIsEmptyNotes() throws {
        let json = #"{"tag_name":"v1.0.0","html_url":"https://example.com"}"#
        #expect(try UpdateCheck.parseLatest(Data(json.utf8)).notes == "")
    }

    @Test func rateLimitErrorBodyFailsToParse() {
        // GitHub 超出匿名限额时返回 {"message": "API rate limit exceeded …"}
        let json = #"{"message":"API rate limit exceeded","documentation_url":"https://docs.github.com"}"#
        #expect(throws: (any Error).self) { try UpdateCheck.parseLatest(Data(json.utf8)) }
    }

    // MARK: 结果

    @Test func newerReleaseIsAvailable() async throws {
        let data = try fixture("github_release_latest.json")
        var requested: URL?
        let outcome = try await UpdateCheck.check(current: Version("0.1.4")!) { url in
            requested = url
            return data
        }
        #expect(requested == UpdateCheck.latestReleaseURL)
        guard case .available(let release) = outcome else { Issue.record("expected available"); return }
        #expect(release.version == Version("0.2.0")!)
    }

    @Test func sameOrOlderReleaseIsUpToDate() {
        #expect(UpdateCheck.outcome(current: Version("0.2.0")!, latest: release("0.2.0")) == .upToDate(latest: Version("0.2.0")!))
        // 本地开发版比最新发布还新
        #expect(UpdateCheck.outcome(current: Version("0.3.0")!, latest: release("0.2.0")) == .upToDate(latest: Version("0.2.0")!))
    }

    @Test func fetchErrorsPropagate() async {
        struct Offline: Error {}
        await #expect(throws: Offline.self) {
            _ = try await UpdateCheck.check(current: Version("0.1.0")!) { _ in throw Offline() }
        }
    }

    // MARK: 自动检查的节奏

    @Test func dueOncePerDay() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        #expect(UpdateCheck.due(lastCheck: nil, now: now))
        #expect(!UpdateCheck.due(lastCheck: now.addingTimeInterval(-23 * 3600), now: now))
        #expect(UpdateCheck.due(lastCheck: now.addingTimeInterval(-24 * 3600), now: now))
        // 时钟被往回拨：上次检查在"未来"，也当作到点
        #expect(UpdateCheck.due(lastCheck: now.addingTimeInterval(3600), now: now))
    }

    @Test func notifiesOncePerVersionAndRespectsSkip() {
        let latest = release("0.2.0")
        #expect(UpdateCheck.shouldNotify(latest, skipped: nil, alreadyNotified: nil))
        #expect(!UpdateCheck.shouldNotify(latest, skipped: "0.2.0", alreadyNotified: nil))
        #expect(!UpdateCheck.shouldNotify(latest, skipped: nil, alreadyNotified: "0.2.0"))
        // 跳过的是旧版本，新版本照样提醒
        #expect(UpdateCheck.shouldNotify(latest, skipped: "0.1.9", alreadyNotified: "0.1.9"))
    }

    // MARK: 更新说明

    @Test func extractsChangesAboveSeparator() throws {
        let release = try UpdateCheck.parseLatest(try fixture("github_release_latest.json"))
        let changes = try #require(UpdateCheck.changes(fromNotes: release.notes))
        #expect(changes == "- Check for updates from GitHub Releases (ADR 0009)\n- Show read-only CPU and memory usage in the menu bar panel (ADR 0008)")
    }

    @Test func oldReleaseNotesHaveNoChanges() {
        let boilerplate = "下载 dmg，拖进应用程序。\n\n- 在设置里打开开机启动。\n\n变更见提交记录。\n"
        #expect(UpdateCheck.changes(fromNotes: boilerplate) == nil)
        #expect(UpdateCheck.changes(fromNotes: "## Changes\n\n---\nfoo") == nil)
        #expect(UpdateCheck.changes(fromNotes: "- a\r\n- b\r\n---\r\nfoo") == "- a\n- b")
    }

    // MARK: Homebrew

    @Test func detectsHomebrewCask() {
        #expect(UpdateCheck.installedViaHomebrew { $0 == "/opt/homebrew/Caskroom/diskkeeper" })
        #expect(UpdateCheck.installedViaHomebrew { $0 == "/usr/local/Caskroom/diskkeeper" })
        #expect(!UpdateCheck.installedViaHomebrew { _ in false })
    }
}
