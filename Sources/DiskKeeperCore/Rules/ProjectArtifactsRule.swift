import Foundation

/// 在项目根目录下找可重建的构建产物（target、node_modules、.build …），靠旁边的标记文件确认。
public struct ProjectArtifactsRule: CleanRule {
    public let id = "project.artifacts"
    public let category = Category.projectArtifacts
    public let title = LText("项目构建产物", "Project build artifacts")

    struct Pattern {
        var directory: String
        var markers: [String]
        var kind: String
    }

    static let patterns: [Pattern] = [
        Pattern(directory: "target", markers: ["Cargo.toml"], kind: "Rust"),
        Pattern(directory: ".build", markers: ["Package.swift", "project.yml", "*.xcodeproj"], kind: "Swift"),
        Pattern(directory: "DerivedData", markers: ["*.xcodeproj", "*.xcworkspace", "project.yml"], kind: "Xcode"),
        Pattern(directory: "node_modules", markers: ["package.json"], kind: "Node"),
        Pattern(directory: ".next", markers: ["next.config.js", "next.config.mjs", "next.config.ts"], kind: "Next.js"),
        Pattern(directory: ".dart_tool", markers: ["pubspec.yaml"], kind: "Dart"),
        Pattern(directory: "build", markers: ["pubspec.yaml"], kind: "Flutter"),
        Pattern(directory: "build", markers: ["build.gradle", "build.gradle.kts"], kind: "Gradle"),
        Pattern(directory: "build", markers: ["*.xcodeproj"], kind: "Xcode"),
        Pattern(directory: ".gradle", markers: ["build.gradle", "build.gradle.kts", "settings.gradle", "settings.gradle.kts"], kind: "Gradle"),
    ]

    static let artifactNames = Set(patterns.map(\.directory))
    /// 不往里走的目录。
    static let skipNames: Set<String> = [".git", ".svn", ".hg", "Library", "Pods", ".venv", "venv", "__pycache__"]
    static let maxDepth = 8

    /// 过期 Cargo 单元至少这么大才列出来，太小不值得打扰。
    let minimumStaleBytes: Int64

    public init(minimumStaleBytes: Int64 = 100_000_000) {
        self.minimumStaleBytes = minimumStaleBytes
    }

    public func scan(_ context: ScanContext) async -> RuleReport {
        let roots = context.projectRoots.filter { context.canAccess($0) }
        let found: [Candidate] = await offload {
            var found: [Candidate] = []
            for root in roots {
                let resolved = URL(fileURLWithPath: root).standardizedFileURL.path
                self.walk(resolved, root: resolved, depth: 0, into: &found)
            }
            return found
        }

        // 被 git 跟踪的目录是源码，不是产物（比如有人把 build/ 提交了）。
        var untracked: [Candidate] = []
        for candidate in found {
            if await isTrackedByGit(candidate.path, runner: context.runner) { continue }
            if await isTrackedBySvn(candidate.path, runner: context.runner) { continue }
            untracked.append(candidate)
        }

        let sizes = await DiskUsage.allocatedSizes(of: untracked.map(\.path))
        var items: [CleanItem] = []
        for candidate in untracked {
            guard let size = sizes[candidate.path], size.bytes >= 1_000_000 else { continue }
            let modified = size.newestChildModification ?? DiskUsage.modificationDate(of: candidate.path)
            let days = context.daysSince(modified)
            let recent = (days ?? 0) < context.recentDays
            var detailParts = [LText(verbatim: candidate.pattern.kind)]
            if let days {
                detailParts.append(LText("最近构建 ", "Last built ").appending(RelativeTime.describe(days: days)))
            }
            // 最近在用的 Rust target：里面不再被引用的旧构建单元单独列成安全项（ADR 0007），
            // 整个 target 那一项扣掉这部分，合计不重复。
            var stale: CleanItem?
            if recent && candidate.pattern.directory == "target" {
                stale = await cargoStaleItem(candidate, now: context.now)
            }
            items.append(CleanItem(
                id: itemID(candidate.path), ruleID: id, category: category,
                title: LText(verbatim: candidate.displayName),
                detail: LText.joined(detailParts), bytes: size.bytes - (stale?.bytes ?? 0),
                risk: recent ? .caution : .safe, lastUsed: modified,
                action: .delete(path: candidate.path),
                guardCondition: .siblingAnyOf(candidate.pattern.markers),
                note: recent
                    ? LText("最近还在用，删了下次构建要重新下载 / 编译", "Used recently; next build re-downloads / recompiles")
                    : LText("下次构建时自动重新生成", "Regenerated on the next build"),
                path: candidate.path))
            if let stale { items.append(stale) }
        }
        return report(items: items)
    }

    private func cargoStaleItem(_ candidate: Candidate, now: Date) async -> CleanItem? {
        let target = candidate.path
        let stale = await offload { CargoBuildUnits.stale(CargoBuildUnits.units(inTarget: target), now: now) }
        guard !stale.isEmpty else { return nil }
        let paths = stale.map(\.path).sorted()
        let sizes = await DiskUsage.allocatedSizes(of: paths)
        let bytes = paths.reduce(Int64(0)) { $0 + (sizes[$1]?.bytes ?? 0) }
        guard bytes >= minimumStaleBytes else { return nil }
        let packages = Set(stale.map(\.package)).count
        return CleanItem(
            id: "\(id).cargoStale:\(target)", ruleID: id, category: category,
            title: LText("\(candidate.displayName) 里的过期构建副本", "Stale build copies in \(candidate.displayName)"),
            detail: LText("Rust · \(stale.count) 份，涉及 \(packages) 个包", "Rust · \(stale.count) copies across \(packages) packages"),
            bytes: bytes, risk: .safe, lastUsed: stale.map(\.modified).max(),
            action: .deleteCargoUnits(target: target, units: paths),
            guardCondition: .siblingAnyOf(candidate.pattern.markers),
            note: LText("版本号、依赖或编译器变了之后留下的旧副本，当前的构建都不再用它们；正在编译时自动跳过",
                        "Left behind when the version, dependencies or compiler changed; no current build uses them. Skipped while a build is running"),
            path: target)
    }

    struct Candidate {
        var path: String
        var displayName: String
        var pattern: Pattern
    }

    private func walk(_ directory: String, root: String, depth: Int, into found: inout [Candidate]) {
        guard depth <= Self.maxDepth,
              let names = try? FileManager.default.contentsOfDirectory(atPath: directory) else { return }
        let siblings = Set(names)
        for name in names {
            let path = directory + "/" + name
            guard isRealDirectory(path) else { continue }
            if Self.artifactNames.contains(name) {
                if let pattern = Self.patterns.first(where: {
                    $0.directory == name && Self.markersPresent($0.markers, in: siblings)
                }) {
                    let rootName = (root as NSString).lastPathComponent
                    let relative = String(path.dropFirst(root.count + 1))
                    found.append(Candidate(path: path, displayName: rootName + "/" + relative, pattern: pattern))
                }
                // 产物目录（不管有没有标记）都不往里走：node_modules 里套 node_modules 没意义。
                continue
            }
            if Self.skipNames.contains(name) || name.hasPrefix(".") || name.hasSuffix(".app")
                || name.hasSuffix(".xcodeproj") || name.hasSuffix(".xcworkspace") { continue }
            walk(path, root: root, depth: depth + 1, into: &found)
        }
    }

    private func isRealDirectory(_ path: String) -> Bool {
        var st = stat()
        guard lstat(path, &st) == 0 else { return false }
        return (st.st_mode & S_IFMT) == S_IFDIR
    }

    static func markersPresent(_ markers: [String], in siblings: Set<String>) -> Bool {
        markers.contains { marker in
            if marker.hasPrefix("*") {
                let suffix = String(marker.dropFirst())
                return siblings.contains { $0.hasSuffix(suffix) }
            }
            return siblings.contains(marker)
        }
    }

    private func isTrackedByGit(_ path: String, runner: CommandRunner) async -> Bool {
        let parent = (path as NSString).deletingLastPathComponent
        let name = (path as NSString).lastPathComponent
        // 不在 git 仓库里（status 128）或没有被跟踪的文件（status 1）都算未跟踪。
        guard let result = try? await runner.run(
            "git", ["-C", parent, "ls-files", "--error-unmatch", "--", name], timeout: 20) else { return false }
        return result.succeeded
    }
}

extension ProjectArtifactsRule {
    /// 只在 SVN 工作副本里（某个上级目录有 .svn）才问 svn，避免每项都起进程。
    func isTrackedBySvn(_ path: String, runner: CommandRunner) async -> Bool {
        var directory = (path as NSString).deletingLastPathComponent
        var insideWorkingCopy = false
        while directory != "/" && !directory.isEmpty {
            if FileManager.default.fileExists(atPath: directory + "/.svn") {
                insideWorkingCopy = true
                break
            }
            directory = (directory as NSString).deletingLastPathComponent
        }
        guard insideWorkingCopy else { return false }
        guard let result = try? await runner.run("svn", ["info", "--", path], timeout: 20) else {
            // 没装 svn 时无法确认，按"被跟踪"处理，宁可漏删。
            return true
        }
        return result.succeeded
    }
}

