import Foundation
import Testing
@testable import DiskKeeperCore

/// 按 cargo 1.100 新布局造一个构建单元：fingerprint/<名字>（小端十六进制指纹）+ <名字>.json（deps）+ out/。
@discardableResult
func cargoUnit(_ home: TempDir, _ relative: String, name: String = "lib-app", fingerprint: UInt64,
               deps: [UInt64] = [], profile: UInt64 = 1, features: String = "[]",
               daysAgo: Double = 2, outBytes: Int = 1_000) throws -> String {
    var hex = ""
    for index in 0..<8 { hex += String(format: "%02x", (fingerprint >> (8 * UInt64(index))) & 0xff) }
    let depsJSON = deps.map { "[123,\"dep\",false,\($0)]" }.joined(separator: ",")
    let json = """
    {"rustc":42,"features":\(String(reflecting: features)),"declared_features":"[]","target":7,"profile":\(profile),\
    "path":9,"deps":[\(depsJSON)],"local":[],"rustflags":[],"config":3,"compile_kind":0}
    """
    try home.file("\(relative)/fingerprint/\(name)", contents: Data(hex.utf8))
    try home.file("\(relative)/fingerprint/\(name).json", contents: Data(json.utf8))
    try home.file("\(relative)/fingerprint/invoked.timestamp", bytes: 0)
    try home.file("\(relative)/out/artifact", bytes: outBytes)
    for file in ["fingerprint/\(name)", "fingerprint/\(name).json", "fingerprint/invoked.timestamp", "out/artifact"] {
        try home.setModified("\(relative)/\(file)", daysAgo: daysAgo)
    }
    return home.path + "/" + relative
}

@Suite struct CargoBuildUnitsTests {
    @Test func decodesLittleEndianFingerprints() {
        #expect(CargoBuildUnits.littleEndianHex("bb44a336c050232f") == 0x2f23_50c0_36a3_44bb)
        #expect(CargoBuildUnits.littleEndianHex("0100000000000000") == 1)
        #expect(CargoBuildUnits.littleEndianHex("xyz") == nil)
        #expect(CargoBuildUnits.littleEndianHex("zz00000000000000") == nil)
    }

    /// 版本号升级：工作区自己的 lib / bin 换了 hash，旧的过期；共用的依赖、另一种模式（check）的顶层都还在用。
    @Test func versionBumpLeavesOldCopiesStale() throws {
        let home = try TempDir()
        try home.file("code/app/target/debug/.cargo-build-lock")
        let build = "code/app/target/debug/build"
        // 指纹超过 Int64 上限，确认 JSON 里的大数解析没丢精度。
        let dep: UInt64 = 17_394_867_486_791_228_247
        try cargoUnit(home, "\(build)/serde/aaaa", name: "lib-serde", fingerprint: dep, daysAgo: 9)
        let oldLib = try cargoUnit(home, "\(build)/app/a1", fingerprint: 200, deps: [dep], daysAgo: 3)
        let oldBin = try cargoUnit(home, "\(build)/app/b1", name: "bin-app", fingerprint: 201, deps: [200], daysAgo: 3)
        try cargoUnit(home, "\(build)/app/a2", fingerprint: 300, deps: [dep], daysAgo: 1)
        try cargoUnit(home, "\(build)/app/b2", name: "bin-app", fingerprint: 301, deps: [300], daysAgo: 1)
        // clippy / check：profile 不同，是另一个角色；它自己没有更新的版本，留着。
        try cargoUnit(home, "\(build)/app/c1", fingerprint: 400, deps: [dep], profile: 2, daysAgo: 5)

        let units = CargoBuildUnits.units(inTarget: home.path + "/code/app/target")
        #expect(units.count == 6)
        let stale = Set(CargoBuildUnits.stale(units).map(\.path))
        #expect(stale == [oldLib, oldBin])
    }

    @Test func featureVariantsAreSeparateRoles() throws {
        let home = try TempDir()
        try home.file("t/target/debug/.cargo-lock")
        try cargoUnit(home, "t/target/debug/build/app/x1", fingerprint: 1, features: "[]", daysAgo: 5)
        try cargoUnit(home, "t/target/debug/build/app/x2", fingerprint: 2, features: "[\"shots\"]", daysAgo: 1)
        #expect(CargoBuildUnits.stale(CargoBuildUnits.units(inTarget: home.path + "/t/target")).isEmpty)
    }

    @Test func recentlyWrittenUnitsAreNeverStale() throws {
        let home = try TempDir()
        try home.file("t/target/debug/.cargo-lock")
        try cargoUnit(home, "t/target/debug/build/app/old", fingerprint: 1, daysAgo: 10 / 1440.0)   // 10 分钟前
        try cargoUnit(home, "t/target/debug/build/app/new", fingerprint: 2, daysAgo: 0)
        let units = CargoBuildUnits.units(inTarget: home.path + "/t/target")
        #expect(CargoBuildUnits.stale(units).isEmpty)
        #expect(CargoBuildUnits.stale(units, minimumAge: 60).count == 1)
    }

    @Test func unparseableUnitsAreIgnored() throws {
        let home = try TempDir()
        try home.file("t/target/debug/.cargo-lock")
        try home.file("t/target/debug/build/app/nofp/out/x", bytes: 10)
        try home.file("t/target/debug/build/app/badjson/fingerprint/lib-app", contents: Data("0100000000000000".utf8))
        try home.file("t/target/debug/build/app/badjson/fingerprint/lib-app.json", contents: Data("{".utf8))
        #expect(CargoBuildUnits.units(inTarget: home.path + "/t/target").isEmpty)
    }

    @Test func findsTripleProfilesAndIgnoresNonProfiles() throws {
        let home = try TempDir()
        try home.file("t/target/aarch64-apple-darwin/release/.cargo-lock")
        try cargoUnit(home, "t/target/aarch64-apple-darwin/release/build/app/h1", fingerprint: 1)
        // 没有 cargo 锁文件的目录不是 profile（比如 doc），不碰。
        try cargoUnit(home, "t/target/doc/build/app/h2", fingerprint: 2)
        let units = CargoBuildUnits.units(inTarget: home.path + "/t/target")
        #expect(units.map(\.path) == [home.path + "/t/target/aarch64-apple-darwin/release/build/app/h1"])
    }

    @Test func recognizesUnitPathsOnly() throws {
        let home = try TempDir()
        let target = home.path + "/t/target"
        let unit = try cargoUnit(home, "t/target/debug/build/app/h1", fingerprint: 1)
        let tripleUnit = try cargoUnit(home, "t/target/x86_64-apple-darwin/debug/build/app/h2", fingerprint: 2)
        try home.file("t/src/main.rs", bytes: 10)
        #expect(CargoBuildUnits.isUnitPath(unit, inTarget: target))
        #expect(CargoBuildUnits.isUnitPath(tripleUnit, inTarget: target))
        #expect(!CargoBuildUnits.isUnitPath(target, inTarget: target))
        #expect(!CargoBuildUnits.isUnitPath(target + "/debug/build/app", inTarget: target))
        #expect(!CargoBuildUnits.isUnitPath(home.path + "/t/src", inTarget: target))
        #expect(!CargoBuildUnits.isUnitPath(target + "/debug/build/app/../../../../src", inTarget: target))
        // 没有 fingerprint 的同形状目录也不认。
        try home.dir("t/target/debug/build/app/h3")
        #expect(!CargoBuildUnits.isUnitPath(target + "/debug/build/app/h3", inTarget: target))
    }
}

@Suite struct CargoUnitCleaningTests {
    private func staleItem(_ home: TempDir, units: [String]) -> CleanItem {
        let target = home.path + "/code/app/target"
        return CleanItem(id: "u", ruleID: "project.artifacts", category: .projectArtifacts, title: LText("t", "t"),
                         bytes: 1, risk: .safe, action: .deleteCargoUnits(target: target, units: units),
                         guardCondition: .siblingAnyOf(["Cargo.toml"]), note: LText("", ""), path: target)
    }

    @Test func deletesOnlyTheListedUnits() async throws {
        let home = try TempDir()
        try home.file("code/app/Cargo.toml", bytes: 1)
        try home.file("code/app/target/debug/.cargo-build-lock")
        let old = try cargoUnit(home, "code/app/target/debug/build/app/old", fingerprint: 1)
        try cargoUnit(home, "code/app/target/debug/build/app/new", fingerprint: 2)
        let report = await Cleaner(home: home.path, runner: FakeRunner()).clean([staleItem(home, units: [old])])
        #expect(report.succeededCount == 1)
        #expect(!home.exists("code/app/target/debug/build/app/old"))
        #expect(home.exists("code/app/target/debug/build/app/new"))
    }

    @Test func skipsWhileCargoHoldsTheLock() async throws {
        let home = try TempDir()
        try home.file("code/app/Cargo.toml", bytes: 1)
        let lock = try home.file("code/app/target/debug/.cargo-build-lock")
        let old = try cargoUnit(home, "code/app/target/debug/build/app/old", fingerprint: 1)
        // 模拟 cargo 正在编译：另开一个描述符拿住排他锁。
        let fd = open(lock.path, O_RDONLY)
        #expect(flock(fd, LOCK_EX | LOCK_NB) == 0)
        defer { flock(fd, LOCK_UN); close(fd) }
        let report = await Cleaner(home: home.path, runner: FakeRunner()).clean([staleItem(home, units: [old])])
        #expect(report.failedCount == 1)
        #expect(home.exists("code/app/target/debug/build/app/old"))
    }

    @Test func refusesPathsThatAreNotUnits() async throws {
        let home = try TempDir()
        try home.file("code/app/Cargo.toml", bytes: 1)
        try home.file("code/app/target/debug/.cargo-build-lock")
        let unit = try cargoUnit(home, "code/app/target/debug/build/app/old", fingerprint: 1)
        try home.file("code/app/src/main.rs", bytes: 10)
        let report = await Cleaner(home: home.path, runner: FakeRunner())
            .clean([staleItem(home, units: [unit, home.path + "/code/app/src"])])
        #expect(report.failedCount == 1)
        #expect(home.exists("code/app/src/main.rs"))
        #expect(home.exists("code/app/target/debug/build/app/old"))
    }

    @Test func skipsWhenTheProjectIsGone() async throws {
        let home = try TempDir()
        try home.file("code/app/target/debug/.cargo-build-lock")   // 没有 Cargo.toml 了
        let unit = try cargoUnit(home, "code/app/target/debug/build/app/old", fingerprint: 1)
        let report = await Cleaner(home: home.path, runner: FakeRunner()).clean([staleItem(home, units: [unit])])
        #expect(report.failedCount == 1)
        #expect(home.exists("code/app/target/debug/build/app/old"))
    }
}
