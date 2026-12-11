import Foundation

/// Cargo 1.100 起的构建目录布局：`<target>/[<三元组>/]<profile>/build/<包>/<hash>/{fingerprint,out}`。
///
/// 版本号、依赖、feature、编译器一变，同一个包就多一份新 hash 的单元，旧的 cargo 永远不删
/// （一个天天发版的项目一天能攒几十 GB）。这里找出"已经没有任何当前构建在用"的单元（ADR 0007）：
///
/// 1. 每个单元的 fingerprint 文件里有它自己的指纹（16 位十六进制，小端），`*.json` 的 `deps`
///    里有它依赖的单元的指纹（十进制），据此连成依赖图。
/// 2. 没有被任何单元依赖的是"顶层"（bin、test、工作区自己的 lib、check 产物…）。顶层按
///    "角色"（包 + 产物名 + profile + features + 编译目标）分组，每组只留最新的一个——
///    同一角色的旧单元就是版本号 / 依赖变化前留下的。
/// 3. 从留下的顶层沿依赖走到的单元都在用；走不到的就是过期的。
///
/// 一小时内动过的单元一律不算过期（可能是正在进行的构建刚写的）。
/// 解析不了的单元（没有 fingerprint、JSON 坏了）一律保留。
public enum CargoBuildUnits {
    public struct Unit: Sendable, Hashable {
        public var path: String
        public var package: String
        /// 这个单元自己的指纹（一个单元通常一个）。
        var fingerprints: Set<UInt64>
        /// 依赖的单元的指纹。
        var dependencies: Set<UInt64>
        /// 同一角色的单元互相替代：版本号 / 依赖变了只会换 hash，角色不变。
        var role: String
        /// fingerprint 目录里最新的修改时间（单元被重新编译时会写）。
        public var modified: Date
    }

    /// 找出 target 目录下所有新布局的单元。没有新布局（旧版 cargo）返回空。
    public static func units(inTarget target: String) -> [Unit] {
        buildDirectories(inTarget: target).flatMap { build -> [Unit] in
            let packages = (try? FileManager.default.contentsOfDirectory(atPath: build)) ?? []
            return packages.flatMap { package -> [Unit] in
                let packageDir = build + "/" + package
                let hashes = (try? FileManager.default.contentsOfDirectory(atPath: packageDir)) ?? []
                return hashes.compactMap { unit(at: packageDir + "/" + $0, package: package, scope: build) }
            }
        }
    }

    /// `<target>/<profile>/build` 和 `<target>/<三元组>/<profile>/build`。
    static func buildDirectories(inTarget target: String) -> [String] {
        var result: [String] = []
        for first in subdirectories(of: target) {
            if isDirectory(first + "/build") && isCargoProfile(first) {
                result.append(first + "/build")
            }
            for second in subdirectories(of: first) where isDirectory(second + "/build") && isCargoProfile(second) {
                result.append(second + "/build")
            }
        }
        return result
    }

    /// cargo 在每个 profile 目录放锁文件；用它区分真正的 profile 目录和别的东西（如 doc、tmp）。
    static func isCargoProfile(_ directory: String) -> Bool {
        lockNames.contains { FileManager.default.fileExists(atPath: directory + "/" + $0) }
    }

    /// cargo 编译时持有的锁（新旧版本名字不同，都试）。
    static let lockNames = [".cargo-build-lock", ".cargo-lock"]

    private static func unit(at path: String, package: String, scope: String) -> Unit? {
        let fingerprintDir = path + "/fingerprint"
        guard isDirectory(fingerprintDir),
              let names = try? FileManager.default.contentsOfDirectory(atPath: fingerprintDir) else { return nil }
        var fingerprints: Set<UInt64> = []
        var dependencies: Set<UInt64> = []
        var roles: [String] = []
        var modified = Date.distantPast
        for name in names {
            let file = fingerprintDir + "/" + name
            if let date = DiskUsage.modificationDate(of: file), date > modified { modified = date }
            if name.hasSuffix(".json") {
                guard let data = FileManager.default.contents(atPath: file),
                      let json = try? JSONDecoder().decode(FingerprintJSON.self, from: data) else { return nil }
                dependencies.formUnion(json.deps?.map(\.fingerprint) ?? [])
                roles.append([String(name.dropLast(5)), json.profile?.text ?? "", json.features?.text ?? "",
                              json.target?.text ?? "", json.compile_kind?.text ?? ""].joined(separator: "|"))
            } else if !name.hasPrefix("dep-") && !name.hasPrefix("output-") && !name.hasSuffix(".timestamp") {
                guard let data = FileManager.default.contents(atPath: file),
                      let text = String(data: data, encoding: .utf8),
                      let value = littleEndianHex(text.trimmingCharacters(in: .whitespacesAndNewlines))
                else { return nil }
                fingerprints.insert(value)
            }
        }
        guard !fingerprints.isEmpty, !roles.isEmpty else { return nil }
        let role = ([scope, package] + roles.sorted()).joined(separator: "\n")
        return Unit(path: path, package: package, fingerprints: fingerprints, dependencies: dependencies,
                    role: role, modified: modified)
    }

    /// 过期的单元。`now` 往前 `minimumAge` 内动过的不算。
    public static func stale(_ units: [Unit], now: Date = Date(), minimumAge: TimeInterval = 3600) -> [Unit] {
        var byFingerprint: [UInt64: [Int]] = [:]
        for (index, unit) in units.enumerated() {
            for fingerprint in unit.fingerprints { byFingerprint[fingerprint, default: []].append(index) }
        }
        var depended = Set<Int>()
        for unit in units {
            for fingerprint in unit.dependencies { depended.formUnion(byFingerprint[fingerprint] ?? []) }
        }
        // 顶层按角色分组，每组留最新的。
        var newestByRole: [String: Int] = [:]
        for index in units.indices where !depended.contains(index) {
            let role = units[index].role
            if let current = newestByRole[role], units[current].modified >= units[index].modified { continue }
            newestByRole[role] = index
        }
        // 从留下的顶层沿依赖标记在用的。
        var live = Set<Int>()
        var stack = Array(newestByRole.values)
        while let index = stack.popLast() {
            guard live.insert(index).inserted else { continue }
            for fingerprint in units[index].dependencies { stack += byFingerprint[fingerprint] ?? [] }
        }
        let cutoff = now.addingTimeInterval(-minimumAge)
        return units.indices
            .filter { !live.contains($0) && units[$0].modified < cutoff }
            .map { units[$0] }
    }

    /// 单元路径是否长成 `<target>/[<三元组>/]<profile>/build/<包>/<hash>`，且里面有 fingerprint。Cleaner 删之前再查一遍。
    public static func isUnitPath(_ path: String, inTarget target: String) -> Bool {
        let standardized = URL(fileURLWithPath: path).standardizedFileURL.path
        let base = URL(fileURLWithPath: target).standardizedFileURL.path
        guard standardized.hasPrefix(base + "/") else { return false }
        let components = standardized.dropFirst(base.count + 1).split(separator: "/").map(String.init)
        guard components.count == 4 || components.count == 5,
              components[components.count - 3] == "build",
              !components.contains(where: { $0 == ".." || $0 == "." || $0.isEmpty }) else { return false }
        var st = stat()
        guard lstat(standardized, &st) == 0, (st.st_mode & S_IFMT) == S_IFDIR else { return false }
        return isDirectory(standardized + "/fingerprint")
    }

    /// 单元所在的 profile 目录（加锁用）。
    static func profileDirectory(ofUnit path: String) -> String {
        var url = URL(fileURLWithPath: path)
        for _ in 0..<3 { url.deleteLastPathComponent() }
        return url.path
    }

    /// cargo 的指纹文件：u64 小端字节的十六进制。
    static func littleEndianHex(_ text: String) -> UInt64? {
        guard text.count == 16, let bytes = Optional(Array(text.utf8)) else { return nil }
        var value: UInt64 = 0
        for index in 0..<8 {
            guard let byte = UInt8(String(decoding: bytes[index * 2..<index * 2 + 2], as: UTF8.self), radix: 16)
            else { return nil }
            value |= UInt64(byte) << (8 * UInt64(index))
        }
        return value
    }

    // MARK: - 私有

    private struct FingerprintJSON: Decodable {
        var profile: Scalar?
        var features: Scalar?
        var target: Scalar?
        var compile_kind: Scalar?
        var deps: [Dependency]?
    }

    /// `[包 ID 哈希, 名字, 是否 public, 依赖单元的指纹]`
    private struct Dependency: Decodable {
        var fingerprint: UInt64
        init(from decoder: Decoder) throws {
            var container = try decoder.unkeyedContainer()
            _ = try container.decode(UInt64.self)
            _ = try container.decode(String.self)
            _ = try container.decode(Bool.self)
            fingerprint = try container.decode(UInt64.self)
        }
    }

    /// JSON 里的数字或字符串，原样转成文字比较（不关心含义，只用来分组）。
    private struct Scalar: Decodable {
        var text: String
        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let value = try? container.decode(UInt64.self) { text = String(value) }
            else if let value = try? container.decode(Int64.self) { text = String(value) }
            else if let value = try? container.decode(String.self) { text = value }
            else if let value = try? container.decode(Bool.self) { text = String(value) }
            else { text = "?" }
        }
    }

    private static func subdirectories(of path: String) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: path)) ?? [])
            .map { path + "/" + $0 }
            .filter(isDirectory)
    }

    private static func isDirectory(_ path: String) -> Bool {
        var st = stat()
        return lstat(path, &st) == 0 && (st.st_mode & S_IFMT) == S_IFDIR
    }
}
