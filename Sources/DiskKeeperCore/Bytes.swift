import Foundation

/// 字节数解析与格式化。统一用 SI（1000 进制），和 Finder、docker 一致。
public enum Bytes {
    /// 解析 docker 输出的大小，如 "63.73GB"、"536.6kB"、"0B"、"12.3GB (45%)"。解析不了返回 0。
    public static func parseDocker(_ text: String) -> Int64 {
        let head = text.split(separator: " ").first.map(String.init) ?? ""
        guard !head.isEmpty else { return 0 }
        let numberPart = head.prefix { $0.isNumber || $0 == "." }
        let unit = head.dropFirst(numberPart.count).uppercased()
        guard let value = Double(numberPart) else { return 0 }
        let multiplier: Double
        switch unit {
        case "B", "": multiplier = 1
        case "KB": multiplier = 1e3
        case "MB": multiplier = 1e6
        case "GB": multiplier = 1e9
        case "TB": multiplier = 1e12
        default: return 0
        }
        return Int64((value * multiplier).rounded())
    }

    /// 格式化成 "63.7 GB"；≥100 的不带小数。
    public static func format(_ bytes: Int64) -> String {
        let units = ["B", "KB", "MB", "GB", "TB", "PB"]
        var value = Double(bytes)
        var index = 0
        while value >= 1000, index < units.count - 1 {
            value /= 1000
            index += 1
        }
        if index == 0 { return "\(bytes) B" }
        let text = value >= 100 ? String(format: "%.0f", value) : String(format: "%.1f", value)
        return "\(text) \(units[index])"
    }
}
