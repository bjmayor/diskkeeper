import Foundation

public struct SafetyViolation: Error, Sendable, Hashable, CustomStringConvertible {
    public var path: String
    public var reason: LText
    public var description: String { "\(path): \(reason.current)" }
}

/// 删除 / 移废纸篓前的最后一道闸。规则写错了也不能删到这些地方。
public struct SafetyPolicy: Sendable {
    public let home: String

    /// home 下的这些目录本身（及它们的祖先，即 home）不能删。
    static let protectedRoots = [
        "Documents", "Desktop", "Downloads", "Pictures", "Movies", "Music", "Public",
        "Applications", "Library", "Library/Caches", "Library/Application Support",
        "Library/Containers", "Library/Group Containers", "Library/Developer",
        "Library/Developer/Xcode", "Library/Developer/CoreSimulator", "Library/Mobile Documents",
        "Library/CloudStorage", "Library/Preferences", "Library/Logs", ".Trash", ".cache",
        ".config", ".local", ".cargo", ".npm", ".gradle", "go",
    ]

    /// 这些目录里的任何东西都不能删。
    static let forbiddenTrees = [
        ".ssh", ".gnupg", "Library/Keychains", "Library/Mail", "Library/Messages",
        "Library/Mobile Documents", "Library/CloudStorage", "Library/Preferences",
        "Library/Photos", "Pictures/Photos Library.photoslibrary",
    ]

    public init(home: String) {
        self.home = Self.normalize(URL(fileURLWithPath: home).resolvingSymlinksInPath().path)
    }

    /// 校验通过才能删。抛 SafetyViolation 说明原因。
    public func validate(_ path: String) throws {
        let standardized = Self.normalize(URL(fileURLWithPath: path).standardizedFileURL.path)

        guard let relative = relativeToHome(standardized) else {
            throw violation(path, LText("不在用户目录内", "Outside the home folder"))
        }
        let components = relative.split(separator: "/")
        if components.count < 2 {
            throw violation(path, LText("离用户目录太近", "Too close to the home folder"))
        }
        if Self.protectedRoots.contains(relative) {
            throw violation(path, LText("受保护的目录", "Protected folder"))
        }
        for tree in Self.forbiddenTrees where relative == tree || relative.hasPrefix(tree + "/") {
            throw violation(path, LText("受保护的目录", "Protected folder"))
        }

        // 父路径解析符号链接后必须仍在 home 内（目标本身是链接没关系，删的是链接）。
        let parent = (standardized as NSString).deletingLastPathComponent
        let resolvedParent = Self.normalize(URL(fileURLWithPath: parent).resolvingSymlinksInPath().path)
        guard relativeToHome(resolvedParent) != nil || resolvedParent == home else {
            throw violation(path, LText("路径经符号链接指向用户目录之外", "Path escapes the home folder via a symlink"))
        }

        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: standardized, isDirectory: &isDirectory),
           isDirectory.boolValue,
           FileManager.default.fileExists(atPath: standardized + "/.git")
        {
            throw violation(path, LText("这是一个 git 仓库根目录", "This is a git repository root"))
        }
    }

    /// home 之外唯一允许"移到废纸篓"的东西：/Applications 下的 macOS 安装器（每个十几 GB）。
    public static func isAllowedExternalTrash(_ path: String) -> Bool {
        let standardized = URL(fileURLWithPath: path).standardizedFileURL.path
        let parent = (standardized as NSString).deletingLastPathComponent
        let name = (standardized as NSString).lastPathComponent
        return parent == "/Applications" && name.hasPrefix("Install macOS ") && name.hasSuffix(".app")
            && !name.contains("/")
    }

    /// 守卫条件是否仍然成立。
    public static func guardHolds(_ condition: Guard, for path: String) -> Bool {
        switch condition {
        case .siblingAnyOf(let names):
            let parent = (path as NSString).deletingLastPathComponent
            let siblings = (try? FileManager.default.contentsOfDirectory(atPath: parent)) ?? []
            return names.contains { name in
                if name.hasPrefix("*") {
                    let suffix = String(name.dropFirst())
                    return siblings.contains { $0.hasSuffix(suffix) }
                }
                return siblings.contains(name)
            }
        }
    }

    private func relativeToHome(_ path: String) -> String? {
        guard path.hasPrefix(home + "/") else { return nil }
        let relative = String(path.dropFirst(home.count + 1))
        return relative.isEmpty ? nil : relative
    }

    private func violation(_ path: String, _ reason: LText) -> SafetyViolation {
        SafetyViolation(path: path, reason: reason)
    }

    static func normalize(_ path: String) -> String {
        var p = path
        while p.count > 1 && p.hasSuffix("/") { p.removeLast() }
        return p
    }
}
