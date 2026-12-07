import Foundation

/// macOS 隐私保护（TCC）管着的位置。没有完全磁盘访问权限时一碰就会弹授权框，
/// 所以没授权时整块跳过，不读、不列目录、不计量。
public enum ProtectedPaths {
    /// 相对 home。
    static let relative = [
        "Desktop", "Documents", "Downloads",
        "Library/Containers", "Library/Group Containers", "Library/Daemon Containers",
        "Library/Mail", "Library/Messages", "Library/Safari", "Library/Cookies",
        "Library/Application Support/MobileSync", "Library/Mobile Documents", "Library/CloudStorage",
        "Library/Calendars", "Library/Reminders", "Library/HomeKit", "Library/Suggestions",
        "Library/Application Support/AddressBook", "Library/Application Support/CallHistoryDB",
        "Library/Application Support/com.apple.TCC", "Library/Application Support/Knowledge",
        "Library/Metadata/CoreSpotlight", "Library/Biome", "Library/IdentityServices",
        "Library/Sharing", "Library/Accounts", "Library/PersonalizationPortrait", ".Trash",
    ]

    /// path 是否在受保护位置里（或就是它）。
    public static func isProtected(_ path: String, home: String) -> Bool {
        relative.contains { protected in
            let full = home + "/" + protected
            return path == full || path.hasPrefix(full + "/")
        }
    }

    /// path 是否包含受保护位置（比如 home、Library 本身）。展开这类目录时要逐个子项判断。
    public static func containsProtected(_ path: String, home: String) -> Bool {
        relative.contains { (home + "/" + $0).hasPrefix(path + "/") }
    }
}
