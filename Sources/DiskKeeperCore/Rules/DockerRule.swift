import Foundation

/// Docker：构建缓存、未用镜像、停止的容器、卷，并把卷 / 容器归属到 compose 项目。
public struct DockerRule: CleanRule {
    public let id = "docker"
    public let category = Category.docker
    public let title = LText("Docker", "Docker")

    static let diskImagePaths = [
        "Library/Containers/com.docker.docker/Data/vms/0/data/Docker.raw",
        "Library/Containers/com.docker.docker/Data/vms/0/data/Docker.qcow2",
    ]

    public init() {}

    public func scan(_ context: ScanContext) async -> RuleReport {
        guard await context.runner.locate("docker") != nil else {
            return report(status: .unavailable(LText("没有安装 Docker", "Docker is not installed")))
        }
        let result: CommandResult
        do {
            result = try await context.runner.run("docker", ["system", "df", "-v", "--format", "json"], timeout: 90)
        } catch {
            return report(status: .unavailable(LText("Docker 没有响应", "Docker did not respond")))
        }
        guard result.succeeded, let usage = try? JSONDecoder().decode(
            DockerUsage.self, from: Data(result.stdout.utf8))
        else {
            return report(status: .unavailable(LText("Docker 没有运行", "Docker is not running")))
        }

        var items: [CleanItem] = []
        items += buildCacheItems(usage)
        items += imageItems(usage)
        items += containerItems(usage)
        items += volumeItems(usage)
        return report(items: items, summary: summary(usage, context: context))
    }

    // MARK: - 各类

    private func buildCacheItems(_ usage: DockerUsage) -> [CleanItem] {
        // Shared 的条目和镜像层共用，已算在镜像里；只算独占的（与 docker system df 一致）。
        let idle = usage.BuildCache.filter { $0.InUse != "true" && $0.Shared != "true" }
        let bytes = idle.reduce(Int64(0)) { $0 + Bytes.parseDocker($1.Size) }
        guard bytes > 0 else { return [] }
        return [CleanItem(
            id: itemID("buildcache"), ruleID: id, category: category,
            title: LText("构建缓存", "Build cache"),
            detail: LText("\(idle.count) 条", "\(idle.count) entries"),
            bytes: bytes, risk: .safe, action: .command(tool: "docker", args: ["builder", "prune", "-af"]),
            note: LText("下次 docker build 会重新拉取 / 构建这些层", "The next docker build re-creates these layers"))]
    }

    private func imageItems(_ usage: DockerUsage) -> [CleanItem] {
        usage.Images.filter { ($0.Containers ?? "0") == "0" }.compactMap { image in
            let dangling = image.Repository == "<none>"
            let name = dangling ? String(image.ID.replacingOccurrences(of: "sha256:", with: "").prefix(12))
                                : "\(image.Repository):\(image.Tag ?? "latest")"
            let bytes = Bytes.parseDocker(image.UniqueSize ?? image.Size)
            guard bytes > 0 else { return nil }
            var detailParts = [dangling ? LText("悬空镜像", "Dangling image") : LText("没有容器在用", "Not used by any container")]
            if let created = Self.parseDate(image.CreatedAt) {
                let days = Date().timeIntervalSince(created) / 86400
                detailParts.append(LText("创建于 \(RelativeTime.describe(days: days))", "Created \(RelativeTime.describe(days: days))"))
            }
            return CleanItem(
                id: itemID("image:\(image.ID):\(name)"), ruleID: id, category: category,
                title: LText("镜像 \(name)", "Image \(name)"), detail: LText.joined(detailParts),
                bytes: bytes, risk: dangling ? .safe : .caution,
                action: .command(tool: "docker", args: ["rmi", dangling ? image.ID : name]),
                note: dangling
                    ? LText("没有名字的旧层，没人用", "Untagged old layers nobody uses")
                    : LText("需要时要重新拉取或构建", "Must be pulled or rebuilt when needed again"))
        }
    }

    private func containerItems(_ usage: DockerUsage) -> [CleanItem] {
        usage.Containers.filter { $0.State != "running" && $0.State != "paused" }.map { container in
            let project = Self.label("com.docker.compose.project", in: container.Labels)
            var detailParts: [LText] = []
            if let project { detailParts.append(LText("项目 \(project)", "Project \(project)")) }
            detailParts.append(LText(verbatim: container.Status))
            return CleanItem(
                id: itemID("container:\(container.ID)"), ruleID: id, category: category,
                title: LText("已停止的容器 \(container.Names)", "Stopped container \(container.Names)"),
                detail: LText.joined(detailParts), bytes: Bytes.parseDocker(container.Size), risk: .caution,
                action: .command(tool: "docker", args: ["rm", container.ID]),
                note: LText("删除容器本身（卷保留）；compose 项目可用 up 重建",
                            "Removes the container (volumes stay); compose can recreate it"))
        }
    }

    private func volumeItems(_ usage: DockerUsage) -> [CleanItem] {
        usage.Volumes.compactMap { volume in
            let bytes = Bytes.parseDocker(volume.Size)
            guard bytes >= 1_000_000 else { return nil }
            let project = Self.label("com.docker.compose.project", in: volume.Labels)
            let users = usage.Containers.filter { Self.mounts($0.Mounts).contains(volume.Name) }
            let links = Int(volume.Links) ?? users.count
            var detailParts: [LText] = []
            if let project { detailParts.append(LText("项目 \(project)", "Project \(project)")) }

            if links > 0 || !users.isEmpty {
                let names = users.map { "\($0.Names)（\($0.State)）" }.joined(separator: ", ")
                let namesEn = users.map { "\($0.Names) (\($0.State))" }.joined(separator: ", ")
                detailParts.append(users.isEmpty
                    ? LText("\(links) 个容器在用", "Used by \(links) container(s)")
                    : LText("被 \(names) 使用", "Used by \(namesEn)"))
                return CleanItem(
                    id: itemID("volume:\(volume.Name)"), ruleID: id, category: category,
                    title: LText("卷 \(volume.Name)", "Volume \(volume.Name)"),
                    detail: LText.joined(detailParts), bytes: bytes, risk: .danger, action: nil,
                    note: LText("正在被容器使用。确定不要了，先删掉用它的容器 / compose 项目",
                                "In use. If you no longer need it, remove its containers / compose project first"))
            }

            let anonymous = Self.isAnonymous(volume)
            detailParts.append(LText("没有容器在用", "Not used by any container"))
            return CleanItem(
                id: itemID("volume:\(volume.Name)"), ruleID: id, category: category,
                title: LText("卷 \(volume.Name)", "Volume \(volume.Name)"),
                detail: LText.joined(detailParts), bytes: bytes, risk: anonymous ? .caution : .danger,
                action: .command(tool: "docker", args: ["volume", "rm", volume.Name]),
                note: anonymous
                    ? LText("匿名卷，通常是删容器时遗留的", "Anonymous volume, usually left behind by a removed container")
                    : LText("卷里可能是数据库等数据，删了无法恢复", "May hold database data; deletion is permanent"))
        }
    }

    private func summary(_ usage: DockerUsage, context: ScanContext) -> LText? {
        let volumes = usage.Volumes.reduce(Int64(0)) { $0 + Bytes.parseDocker($1.Size) }
        let images = usage.Images.reduce(Int64(0)) { $0 + Bytes.parseDocker($1.UniqueSize ?? $1.Size) }
        var parts = [LText("镜像 \(Bytes.format(images))", "Images \(Bytes.format(images))"),
                     LText("卷 \(Bytes.format(volumes))", "Volumes \(Bytes.format(volumes))")]
        for relative in Self.diskImagePaths where context.canAccess(context.path(relative)) {
            let size = DiskUsage.allocatedSize(of: context.path(relative))
            if size.exists {
                parts.insert(LText("虚拟磁盘实占 \(Bytes.format(size.bytes))",
                                   "Disk image uses \(Bytes.format(size.bytes))"), at: 0)
                break
            }
        }
        return LText.joined(parts)
    }

    // MARK: - 解析

    /// "a=b,c=d" 形式的 label 串。
    static func label(_ key: String, in labels: String?) -> String? {
        guard let labels else { return nil }
        for pair in labels.split(separator: ",") {
            let parts = pair.split(separator: "=", maxSplits: 1)
            if parts.count == 2, parts[0] == key { return String(parts[1]) }
        }
        return nil
    }

    static func mounts(_ text: String?) -> [String] {
        (text ?? "").split(separator: ",").map { String($0) }
    }

    /// docker 的时间格式："2026-11-13 15:05:41 +1200 +12"（取前三段）。
    static func parseDate(_ text: String?) -> Date? {
        guard let text else { return nil }
        let parts = text.split(separator: " ").prefix(3).joined(separator: " ")
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss Z"
        return formatter.date(from: parts)
    }

    static func isAnonymous(_ volume: DockerUsage.Volume) -> Bool {
        let hex = volume.Name.count == 64 && volume.Name.allSatisfy(\.isHexDigit)
        return hex && label("com.docker.compose.project", in: volume.Labels) == nil
    }
}

/// `docker system df -v --format json` 的结构（字段都是字符串）。
struct DockerUsage: Decodable {
    var Images: [Image] = []
    var Containers: [Container] = []
    var Volumes: [Volume] = []
    var BuildCache: [Cache] = []

    struct Image: Decodable {
        var ID: String
        var Repository: String
        var Tag: String?
        var Size: String
        var UniqueSize: String?
        var Containers: String?
        var CreatedSince: String?
        var CreatedAt: String?
    }

    struct Container: Decodable {
        var ID: String
        var Names: String
        var State: String
        var Status: String
        var Size: String
        var Labels: String?
        var Mounts: String?
    }

    struct Volume: Decodable {
        var Name: String
        var Size: String
        var Links: String
        var Labels: String?
    }

    struct Cache: Decodable {
        var Size: String
        var InUse: String?
        var Shared: String?
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: Keys.self)
        Images = try container.decodeIfPresent([Image].self, forKey: .Images) ?? []
        Containers = try container.decodeIfPresent([Container].self, forKey: .Containers) ?? []
        Volumes = try container.decodeIfPresent([Volume].self, forKey: .Volumes) ?? []
        BuildCache = try container.decodeIfPresent([Cache].self, forKey: .BuildCache) ?? []
    }

    enum Keys: String, CodingKey { case Images, Containers, Volumes, BuildCache }
}
