import Foundation

/// 是否已获得"完全磁盘访问权限"。POSIX 权限检查没用（TCC 在其上），只能真去读受保护的东西。
public enum FullDiskAccess {
    public static func isGranted(home: String = NSHomeDirectory()) -> Bool {
        let tcc = "/Library/Application Support/com.apple.TCC/TCC.db"
        if let handle = FileHandle(forReadingAtPath: tcc) {
            try? handle.close()
            return true
        }
        // 退路：Safari 目录也受保护。
        let safari = home + "/Library/Safari"
        if FileManager.default.fileExists(atPath: safari) {
            return (try? FileManager.default.contentsOfDirectory(atPath: safari)) != nil
        }
        return false
    }

    /// 系统设置里"完全磁盘访问权限"那一页。
    public static let settingsURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!
}
