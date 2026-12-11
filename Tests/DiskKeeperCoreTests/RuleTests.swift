import Foundation
import Testing
@testable import DiskKeeperCore

private func context(home: TempDir, roots: [String] = [], runner: FakeRunner = FakeRunner(),
                     now: Date = Date()) -> ScanContext {
    ScanContext(home: home.path, projectRoots: roots, runner: runner, now: now, minimumItemBytes: 1_000)
}

@Suite struct PathRuleTests {
    @Test func listsChildrenSkippingClaimedAndTiny() async throws {
        let home = try TempDir()
        try home.file("Library/Caches/com.big.app/blob", bytes: 50_000)
        try home.file("Library/Caches/Yarn/pkg", bytes: 50_000)
        try home.file("Library/Caches/tiny/x", bytes: 10)
        var ctx = context(home: home)
        ctx.minimumItemBytes = 20_000
        ctx.claimedPaths = [home.path + "/Library/Caches/Yarn"]
        let rule = PathRule(id: "t", category: .systemCaches, title: LText("t", "t"),
                            paths: ["Library/Caches"], mode: .eachChild, note: LText("", ""), claims: false)
        let report = await rule.scan(ctx)
        #expect(report.items.map(\.title.en) == ["com.big.app"])
        #expect(report.items.first?.action == .delete(path: home.path + "/Library/Caches/com.big.app"))
    }

    @Test func wholeModeSkipsMissingPaths() async throws {
        let home = try TempDir()
        try home.file(".npm/_cacache/index", bytes: 20_000)
        let rule = PathRule(id: "npm", category: .packageCaches, title: LText("npm", "npm"),
                            paths: [".npm/_cacache", ".nothing/here"], note: LText("", ""))
        let report = await rule.scan(context(home: home))
        #expect(report.items.count == 1)
        #expect(report.items[0].risk == .safe)
        #expect(report.items[0].selectedByDefault)
    }

    @Test func contentsModeUsesDeleteContents() async throws {
        let home = try TempDir()
        try home.file("Library/Logs/app/log.txt", bytes: 5_000)
        let rule = PathRule(id: "logs", category: .systemCaches, title: LText("l", "l"),
                            paths: ["Library/Logs"], mode: .contents, note: LText("", ""))
        let report = await rule.scan(context(home: home))
        #expect(report.items.first?.action == .deleteContents(path: home.path + "/Library/Logs"))
    }
}

@Suite struct DeviceSupportTests {
    @Test func keepsNewestPerModel() async throws {
        let home = try TempDir()
        let base = "Library/Developer/Xcode/iOS DeviceSupport/"
        try home.file(base + "iPhone13,2 18.5 (22F76)/Symbols/a", bytes: 10_000)
        try home.file(base + "iPhone13,2 27.2.1 (24B156)/Symbols/a", bytes: 10_000)
        try home.file(base + "iPhone11,8 18.7.12 (22H390)/Symbols/a", bytes: 10_000)
        try home.file(base + "16.4 (20E247)/a", bytes: 10_000)
        try home.file(base + "17.0 (21A329)/a", bytes: 10_000)
        let report = await DeviceSupportRule().scan(context(home: home))
        #expect(Set(report.items.map(\.title.en)) == ["iPhone13,2 18.5 (22F76)", "16.4 (20E247)"])
    }

    @Test func parsesNames() {
        #expect(DeviceSupportRule.parse("iPhone13,2 18.5 (22F76)")?.version == [18, 5])
        #expect(DeviceSupportRule.parse("iPhone13,2 18.5 (22F76)")?.model == "iPhone13,2")
        #expect(DeviceSupportRule.parse("17.0 (21A329)")?.model == "")
        #expect(DeviceSupportRule.parse(".DS_Store") == nil)
    }
}

@Suite struct ProjectArtifactsTests {
    @Test func findsArtifactsByMarker() async throws {
        let home = try TempDir()
        try home.file("code/rusty/Cargo.toml", bytes: 10)
        try home.file("code/rusty/target/debug/big", bytes: 2_000_000)
        try home.file("code/web/package.json", bytes: 10)
        try home.file("code/web/node_modules/left-pad/index.js", bytes: 2_000_000)
        try home.file("code/web/node_modules/left-pad/node_modules/x/i.js", bytes: 10)
        try home.file("code/app/ios/project.yml", bytes: 10)
        try home.file("code/app/ios/.build/out", bytes: 2_000_000)
        // 没有标记文件的 build/ 不能当产物（可能是 Godot 导出之类的成品）。
        try home.file("code/game/build/game.pck", bytes: 2_000_000)
        let report = await ProjectArtifactsRule().scan(context(home: home, roots: [home.path + "/code"]))
        let names = Set(report.items.map(\.title.en))
        #expect(names == ["code/rusty/target", "code/web/node_modules", "code/app/ios/.build"])
        let rust = try #require(report.items.first { $0.title.en == "code/rusty/target" })
        #expect(rust.guardCondition == .siblingAnyOf(["Cargo.toml"]))
    }

    @Test func recentArtifactsAreCaution() async throws {
        let home = try TempDir()
        try home.file("code/old/Cargo.toml", bytes: 10)
        try home.file("code/old/target/big", bytes: 2_000_000)
        try home.setModified("code/old/target/big", daysAgo: 40)
        try home.file("code/new/Cargo.toml", bytes: 10)
        try home.file("code/new/target/big", bytes: 2_000_000)
        let report = await ProjectArtifactsRule().scan(context(home: home, roots: [home.path + "/code"]))
        let risks = Dictionary(uniqueKeysWithValues: report.items.map { ($0.title.en, $0.risk) })
        #expect(risks["code/old/target"] == .safe)
        #expect(risks["code/new/target"] == .caution)
    }

    @Test func recentRustTargetListsStaleUnitsSeparately() async throws {
        let home = try TempDir()
        try home.file("code/app/Cargo.toml", bytes: 10)
        try home.file("code/app/target/debug/.cargo-build-lock")
        let build = "code/app/target/debug/build/app"
        let old = try cargoUnit(home, "\(build)/old", fingerprint: 1, daysAgo: 1, outBytes: 3_000_000)
        try cargoUnit(home, "\(build)/new", fingerprint: 2, daysAgo: 0.5, outBytes: 2_000_000)
        let report = await ProjectArtifactsRule(minimumStaleBytes: 1_000_000)
            .scan(context(home: home, roots: [home.path + "/code"]))
        let whole = try #require(report.items.first { $0.action == .delete(path: home.path + "/code/app/target") })
        let stale = try #require(report.items.first { if case .deleteCargoUnits = $0.action { true } else { false } })
        #expect(whole.risk == .caution)
        #expect(stale.risk == .safe)
        #expect(stale.action == .deleteCargoUnits(target: home.path + "/code/app/target", units: [old]))
        #expect(stale.bytes >= 3_000_000)
        // 整个 target 那项扣掉过期部分，合计不重复。
        #expect(whole.bytes >= 2_000_000 && whole.bytes < 3_000_000)
        #expect(AutoClean.eligible([stale], runningAppIDs: []).count == 1)
    }

    @Test func oldRustTargetHasNoSeparateStaleItem() async throws {
        let home = try TempDir()
        try home.file("code/app/Cargo.toml", bytes: 10)
        try home.file("code/app/target/debug/.cargo-build-lock")
        try cargoUnit(home, "code/app/target/debug/build/app/old", fingerprint: 1, daysAgo: 40, outBytes: 3_000_000)
        try cargoUnit(home, "code/app/target/debug/build/app/new", fingerprint: 2, daysAgo: 30, outBytes: 2_000_000)
        try home.setModified("code/app/target/debug/.cargo-build-lock", daysAgo: 30)
        try home.setModified("code/app/target/debug", daysAgo: 30)   // "最近构建"看的是第一层子项
        let report = await ProjectArtifactsRule(minimumStaleBytes: 1_000_000)
            .scan(context(home: home, roots: [home.path + "/code"]))
        // 整个 target 已经是安全项，不另列。
        #expect(report.items.count == 1)
        #expect(report.items.first?.risk == .safe)
    }

    @Test func skipsDirectoriesTrackedByGit() async throws {
        let home = try TempDir()
        try home.file("code/proj/Cargo.toml", bytes: 10)
        try home.file("code/proj/target/big", bytes: 2_000_000)
        let runner = FakeRunner()
        runner.on("git -C \(home.path)/code/proj ls-files --error-unmatch -- target", status: 0, stdout: "target/big")
        let report = await ProjectArtifactsRule().scan(context(home: home, roots: [home.path + "/code"], runner: runner))
        #expect(report.items.isEmpty)
    }
}

@Suite struct SvnTrackingTests {
    @Test func skipsDirectoriesTrackedBySvn() async throws {
        let home = try TempDir()
        try home.dir("svn/wc/.svn")
        try home.file("svn/wc/app/build.gradle", bytes: 10)
        try home.file("svn/wc/app/build/out.bin", bytes: 2_000_000)
        try home.file("svn/wc/lib/build.gradle", bytes: 10)
        try home.file("svn/wc/lib/build/out.bin", bytes: 2_000_000)
        let runner = FakeRunner()
        runner.on("git", status: 128)
        runner.on("svn info -- \(home.path)/svn/wc/app/build", status: 0)
        runner.on("svn info -- \(home.path)/svn/wc/lib/build", status: 1, stderr: "W155010: not found")
        let ctx = ScanContext(home: home.path, projectRoots: [home.path + "/svn"], runner: runner)
        let report = await ProjectArtifactsRule().scan(ctx)
        #expect(report.items.map(\.title.en) == ["svn/wc/lib/build"])
    }
}

@Suite struct DockerRuleTests {
    func scan() async throws -> RuleReport {
        let home = try TempDir()
        let runner = FakeRunner()
        runner.on("docker system df", stdout: try fixture("docker_df.json"))
        return await DockerRule().scan(context(home: home, runner: runner))
    }

    @Test func buildCacheSumsIdleEntries() async throws {
        let item = try #require(try await scan().items.first { $0.id == "docker:buildcache" })
        #expect(item.bytes == 3_891_000_000)
        #expect(item.risk == .safe)
        #expect(item.action == .command(tool: "docker", args: ["builder", "prune", "-af"]))
    }

    @Test func unusedImagesOnly() async throws {
        let items = try await scan().items.filter { $0.title.en.hasPrefix("Image") }
        #expect(items.count == 2)
        let dangling = try #require(items.first { $0.bytes == 1_200_000_000 })
        #expect(dangling.risk == .safe)
        let tagged = try #require(items.first { $0.bytes == 737_000_000 })
        #expect(tagged.risk == .caution)
        #expect(tagged.action == .command(tool: "docker", args: ["rmi", "shop-local-php:20261113"]))
    }

    @Test func volumesAttributedAndRiskRated() async throws {
        let items = try await scan().items.filter { $0.title.en.hasPrefix("Volume") }
        let inUse = try #require(items.first { $0.title.en == "Volume shop_mysql-data" })
        #expect(inUse.action == nil)
        #expect(inUse.bytes == 63_730_000_000)
        #expect(inUse.detail?.en.contains("Project shop") == true)
        #expect(inUse.detail?.en.contains("shop-mysql-1") == true)

        let named = try #require(items.first { $0.title.en == "Volume legacy_pgdata" })
        #expect(named.risk == .danger)
        #expect(named.action == .command(tool: "docker", args: ["volume", "rm", "legacy_pgdata"]))

        let anonymous = try #require(items.first { $0.title.en.hasPrefix("Volume 5476") })
        #expect(anonymous.risk == .caution)
        #expect(!items.contains { $0.title.en == "Volume tiny" })
    }

    @Test func onlyStoppedContainers() async throws {
        let containers = try await scan().items.filter { $0.title.en.hasPrefix("Stopped container") }
        #expect(containers.map(\.title.en) == ["Stopped container old-redis"])
    }

    @Test func unavailableWhenNotRunning() async throws {
        let home = try TempDir()
        let runner = FakeRunner()
        runner.on("docker system df", status: 1, stderr: "Cannot connect to the Docker daemon")
        let report = await DockerRule().scan(context(home: home, runner: runner))
        #expect(report.status == .unavailable(LText("Docker 没有运行", "Docker is not running")))
    }

    @Test func unavailableWhenNotInstalled() async throws {
        let home = try TempDir()
        let runner = FakeRunner()
        runner.missing("docker")
        let report = await DockerRule().scan(context(home: home, runner: runner))
        if case .unavailable = report.status {} else { Issue.record("expected unavailable") }
    }
}

@Suite struct SimulatorRuleTests {
    func scan() async throws -> RuleReport {
        let home = try TempDir()
        let runner = FakeRunner()
        runner.on("xcrun simctl list devices -j", stdout: try fixture("sim_devices.json"))
        runner.on("xcrun simctl runtime list -j", stdout: try fixture("sim_runtimes.json"))
        let now = ISO8601DateFormatter().date(from: "2026-12-07T12:00:00Z")!
        return await SimulatorRule().scan(context(home: home, runner: runner, now: now))
    }

    @Test func aggregatesUnavailableDevices() async throws {
        let item = try #require(try await scan().items.first { $0.id == "simulators:unavailable" })
        #expect(item.bytes == 1_500_000_000)
        #expect(item.risk == .safe)
        #expect(item.action == .command(tool: "xcrun", args: ["simctl", "delete", "unavailable"]))
    }

    @Test func staleDevicesDeletedRecentErasedBootedInfoOnly() async throws {
        let items = try await scan().items
        let action = { (udid: String) in items.first { $0.id == "simulators:\(udid)" }?.action }
        #expect(action("STALE-1") == .command(tool: "xcrun", args: ["simctl", "delete", "STALE-1"]))
        #expect(action("NEVER-1") == .command(tool: "xcrun", args: ["simctl", "delete", "NEVER-1"]))
        #expect(action("RECENT-1") == .command(tool: "xcrun", args: ["simctl", "erase", "RECENT-1"]))
        #expect(items.first { $0.id == "simulators:BOOTED-1" } != nil)
        #expect(action("BOOTED-1") == nil)
        #expect(items.first { $0.id == "simulators:RECENT-1" }?.title.en == "iPhone 17 · iOS 26.1")
    }

    @Test func keepsNewestRuntimePerPlatform() async throws {
        let runtimes = try await scan().items.filter { $0.id.hasPrefix("simulators:runtime:") }
        #expect(runtimes.map(\.id) == ["simulators:runtime:R-OLD"])
        #expect(runtimes.first?.bytes == 7_000_000_000)
    }

    @Test func readsInstalledApps() throws {
        let tmp = try TempDir()
        let bundle = "data/Containers/Bundle/Application/X/Fanhou.app/Info.plist"
        let plist = try PropertyListSerialization.data(
            fromPropertyList: ["CFBundleDisplayName": "饭后两小时"], format: .xml, options: 0)
        try tmp.file(bundle, contents: plist)
        try tmp.file("data/Containers/Bundle/Application/Y/FanhouUITests-Runner.app/Info.plist", contents: plist)
        #expect(SimulatorRule.installedApps(dataPath: tmp.path + "/data") == ["饭后两小时"])
    }

    @Test func runtimeNames() {
        #expect(SimulatorRule.runtimeName("com.apple.CoreSimulator.SimRuntime.iOS-26-1") == "iOS 26.1")
        #expect(SimulatorRule.runtimeName("com.apple.CoreSimulator.SimRuntime.watchOS-11-0") == "watchOS 11.0")
    }
}

@Suite struct ToolCacheRuleTests {
    @Test func homebrewParsesDryRun() async throws {
        let home = try TempDir()
        let runner = FakeRunner()
        runner.on("brew cleanup -n", stdout: """
            Would remove: /opt/homebrew/Cellar/foo/1.0 (10 files, 35.6MB)
            ==> This operation would free approximately 355.3MB of disk space.
            """)
        let report = await HomebrewRule().scan(context(home: home, runner: runner))
        #expect(report.items.first?.bytes == 355_300_000)
        #expect(report.items.first?.action == .command(tool: "brew", args: ["cleanup", "-s", "--prune=all"]))
    }

    @Test func homebrewNothingToDo() async throws {
        let home = try TempDir()
        let runner = FakeRunner()
        runner.on("brew cleanup -n", stdout: "")
        #expect(await HomebrewRule().scan(context(home: home, runner: runner)).items.isEmpty)
    }

    @Test func pnpmHiddenRightAfterPrune() async throws {
        let home = try TempDir()
        var ctx = context(home: home, runner: FakeRunner())
        ctx.lastCleaned = ["caches.pnpm": Date().addingTimeInterval(-3600)]
        #expect(await PnpmRule().scan(ctx).items.isEmpty)
    }

    @Test func pnpmIsEstimate() async throws {
        let home = try TempDir()
        try home.file("pnpm-store/v10/files/aa", bytes: 30_000)
        let runner = FakeRunner()
        runner.on("pnpm store path", stdout: home.path + "/pnpm-store/v10\n")
        let item = try #require(await PnpmRule().scan(context(home: home, runner: runner)).items.first)
        #expect(item.isEstimate)
        #expect(item.action == .command(tool: "pnpm", args: ["store", "prune"]))
    }
}
