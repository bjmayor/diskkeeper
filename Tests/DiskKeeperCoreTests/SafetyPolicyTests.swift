import Foundation
import Testing
@testable import DiskKeeperCore

@Suite struct SafetyPolicyTests {
    @Test func allowsDeepPathsInsideHome() throws {
        let home = try TempDir()
        let target = try home.dir("Library/Caches/com.example.app")
        let policy = SafetyPolicy(home: home.path)
        #expect(throws: Never.self) { try policy.validate(target.path) }
    }

    @Test(arguments: [
        "", "Documents", "Desktop", "Downloads", "Pictures", "Movies", "Music",
        "Library", "Library/Caches", "Library/Application Support", "Library/Containers",
        "Library/Developer", ".ssh", ".gnupg", "Library/Keychains",
    ])
    func rejectsProtectedDirectories(relative: String) throws {
        let home = try TempDir()
        let target = relative.isEmpty ? home.url : try home.dir(relative)
        let policy = SafetyPolicy(home: home.path)
        #expect(throws: SafetyViolation.self) { try policy.validate(target.path) }
    }

    @Test func rejectsAnythingInsideSshOrKeychains() throws {
        let home = try TempDir()
        let key = try home.file(".ssh/id_ed25519", bytes: 10)
        let chain = try home.file("Library/Keychains/login.keychain-db", bytes: 10)
        let policy = SafetyPolicy(home: home.path)
        #expect(throws: SafetyViolation.self) { try policy.validate(key.path) }
        #expect(throws: SafetyViolation.self) { try policy.validate(chain.path) }
    }

    @Test func rejectsDepthOneUnderHome() throws {
        let home = try TempDir()
        let target = try home.dir("somefolder")
        #expect(throws: SafetyViolation.self) { try SafetyPolicy(home: home.path).validate(target.path) }
    }

    @Test func rejectsOutsideHome() throws {
        let home = try TempDir()
        #expect(throws: SafetyViolation.self) { try SafetyPolicy(home: home.path).validate("/usr/local/bin") }
        #expect(throws: SafetyViolation.self) {
            try SafetyPolicy(home: home.path).validate(home.path + "/../other/thing")
        }
    }

    @Test func rejectsParentSymlinkEscapingHome() throws {
        let home = try TempDir()
        let outside = try TempDir()
        try outside.dir("victim/data")
        try home.dir("Library")
        try FileManager.default.createSymbolicLink(
            atPath: home.path + "/Library/link", withDestinationPath: outside.path + "/victim")
        #expect(throws: SafetyViolation.self) {
            try SafetyPolicy(home: home.path).validate(home.path + "/Library/link/data")
        }
    }

    @Test func rejectsGitRepositoryRoot() throws {
        let home = try TempDir()
        try home.dir("code/project/.git")
        #expect(throws: SafetyViolation.self) {
            try SafetyPolicy(home: home.path).validate(home.path + "/code/project")
        }
        // 仓库里面的产物目录可以删。
        let target = try home.dir("code/project/target")
        #expect(throws: Never.self) { try SafetyPolicy(home: home.path).validate(target.path) }
    }

    @Test func guardChecksSiblings() throws {
        let home = try TempDir()
        try home.file("code/app/Cargo.toml", bytes: 1)
        try home.dir("code/app/target")
        try home.dir("code/ios/App.xcodeproj")
        try home.dir("code/ios/build")
        let target = home.path + "/code/app/target"
        #expect(SafetyPolicy.guardHolds(.siblingAnyOf(["Cargo.toml"]), for: target))
        #expect(!SafetyPolicy.guardHolds(.siblingAnyOf(["package.json"]), for: target))
        #expect(SafetyPolicy.guardHolds(.siblingAnyOf(["*.xcodeproj"]), for: home.path + "/code/ios/build"))
    }
}
