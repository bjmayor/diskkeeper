import Darwin
import Foundation

/// 极简路径通配：每一段可以含 `*` / `?`（fnmatch），不支持 `**`。
/// 例："Library/Containers/com.tencent.xinWeChat/Data/Documents/xwechat_files/*/msg/attach"。
public enum PathGlob {
    /// 返回匹配到的、真实存在的绝对路径（按字母序）。`pattern` 相对 `base`。
    public static func expand(_ pattern: String, base: String) -> [String] {
        var current = [base]
        for component in pattern.split(separator: "/").map(String.init) {
            var next: [String] = []
            for directory in current {
                if component.contains("*") || component.contains("?") {
                    let names = (try? FileManager.default.contentsOfDirectory(atPath: directory)) ?? []
                    for name in names.sorted() where !name.hasPrefix(".") && fnmatch(component, name, 0) == 0 {
                        next.append(directory + "/" + name)
                    }
                } else {
                    let path = directory + "/" + component
                    if FileManager.default.fileExists(atPath: path) { next.append(path) }
                }
            }
            current = next
            if current.isEmpty { break }
        }
        return current
    }
}
