import Foundation

/// 可翻译的文字模板。由字符串字面量（含 `\()` 插值）构成：
/// 字面量部分参与翻译，插值部分是参数；插值的是 `LText` 时会按同一语言递归翻译。
public struct LTemplate: Sendable, Hashable, Codable, ExpressibleByStringInterpolation {
    public enum Segment: Sendable, Hashable, Codable {
        case literal(String)
        case plain(String)
        case nested(LText)
    }

    public var segments: [Segment]

    public init(stringLiteral value: String) { segments = value.isEmpty ? [] : [.literal(value)] }
    public init(stringInterpolation: Interpolation) { segments = stringInterpolation.segments }
    /// 不翻译的原文（文件名、路径等）。
    public init(verbatim: String) { segments = [.plain(verbatim)] }

    public struct Interpolation: StringInterpolationProtocol {
        var segments: [Segment] = []
        public init(literalCapacity: Int, interpolationCount: Int) {}
        public mutating func appendLiteral(_ literal: String) {
            if !literal.isEmpty { segments.append(.literal(literal)) }
        }
        public mutating func appendInterpolation(_ text: LText) { segments.append(.nested(text)) }
        public mutating func appendInterpolation<T>(_ value: T) { segments.append(.plain(String(describing: value))) }
    }

    /// 翻译表里的键：字面量原样（% 写成 %%），每个插值是 %@。
    public var key: String {
        segments.map { segment in
            if case .literal(let text) = segment { return text.replacingOccurrences(of: "%", with: "%%") }
            return "%@"
        }.joined()
    }

    var isTranslatable: Bool { segments.contains { if case .literal = $0 { true } else { false } } }

    func arguments(_ language: String) -> [String] {
        segments.compactMap { segment in
            switch segment {
            case .literal: nil
            case .plain(let value): value
            case .nested(let text): text.render(language)
            }
        }
    }

    /// 按源文本渲染（不查表）。
    func renderSource(_ language: String) -> String {
        segments.map { segment in
            switch segment {
            case .literal(let text), .plain(let text): text
            case .nested(let text): text.render(language)
            }
        }.joined()
    }

    /// 用译文格式渲染：%@ 依次取参数，%N$@ 取第 N 个参数，%% 是百分号。
    static func fill(_ format: String, _ arguments: [String]) -> String {
        var result = ""
        var next = 0
        var index = format.startIndex
        while index < format.endIndex {
            let character = format[index]
            guard character == "%" else {
                result.append(character)
                index = format.index(after: index)
                continue
            }
            let rest = format[format.index(after: index)...]
            if rest.hasPrefix("%") {
                result.append("%")
                index = format.index(index, offsetBy: 2)
            } else if rest.hasPrefix("@") {
                result += next < arguments.count ? arguments[next] : ""
                next += 1
                index = format.index(index, offsetBy: 2)
            } else if let dollar = rest.firstIndex(of: "$"), let position = Int(rest[rest.startIndex..<dollar]),
                      format[format.index(after: dollar)...].hasPrefix("@") {
                result += position - 1 < arguments.count ? arguments[position - 1] : ""
                index = format.index(dollar, offsetBy: 2)
            } else {
                result.append(character)
                index = format.index(after: index)
            }
        }
        return result
    }
}

/// 界面文字。源码里写中文和英文两份；其他语言按英文键查翻译表（Translations.swift，由 scripts/l10n.py 生成）。
public struct LText: Sendable, Hashable, Codable {
    struct Piece: Sendable, Hashable, Codable {
        var zh: LTemplate
        var en: LTemplate

        func render(_ language: String) -> String {
            switch language {
            case "zh-Hans": return zh.renderSource(language)
            case "en": return en.renderSource(language)
            default:
                guard en.isTranslatable, let format = Translations.lookup(language: language, key: en.key) else {
                    return en.renderSource(language)
                }
                return LTemplate.fill(format, en.arguments(language))
            }
        }
    }

    var pieces: [Piece]

    public init(_ zh: LTemplate, _ en: LTemplate) {
        pieces = [Piece(zh: zh, en: en)]
    }

    /// 不翻译的原文（文件名、路径、型号等）。
    public init(verbatim: String) {
        let template = LTemplate(verbatim: verbatim)
        pieces = [Piece(zh: template, en: template)]
    }

    private init(pieces: [Piece]) { self.pieces = pieces }

    public func render(_ language: String) -> String { pieces.map { $0.render(language) }.joined() }

    /// 当前界面语言下的文字。
    public var current: String { render(Localization.language) }
    public var zh: String { render("zh-Hans") }
    public var en: String { render("en") }

    public func appending(_ other: LText) -> LText { LText(pieces: pieces + other.pieces) }

    public static func joined(_ parts: [LText], separator: String = " · ") -> LText {
        var pieces: [Piece] = []
        for (index, part) in parts.enumerated() {
            if index > 0 { pieces += LText(verbatim: separator).pieces }
            pieces += part.pieces
        }
        return LText(pieces: pieces)
    }
}

/// 界面语言：跟系统首选语言走，不支持的回落到英文。
public enum Localization {
    public static let supported = ["en", "zh-Hans", "zh-Hant", "ja", "ko", "de", "fr", "es", "pt-BR", "it"]

    public static let language: String = resolve(Locale.preferredLanguages)

    static func resolve(_ preferred: [String]) -> String {
        for identifier in preferred {
            let lower = identifier.lowercased()
            if lower.hasPrefix("zh-hant") || lower.hasPrefix("zh-tw") || lower.hasPrefix("zh-hk") || lower.hasPrefix("zh-mo") {
                return "zh-Hant"
            }
            if lower.hasPrefix("zh") { return "zh-Hans" }
            if lower.hasPrefix("pt") { return "pt-BR" }
            let code = String(lower.prefix { $0 != "-" && $0 != "_" })
            if supported.contains(code) { return code }
        }
        return "en"
    }
}

public enum Category: String, Sendable, Hashable, Codable, CaseIterable {
    case systemData
    case chat
    case largeFiles
    case devices
    case projectArtifacts
    case xcode
    case simulators
    case docker
    case packageCaches
    case systemCaches

    public var title: LText {
        switch self {
        case .systemData: LText("系统数据", "System data")
        case .chat: LText("聊天文件", "Messaging files")
        case .largeFiles: LText("大文件与安装包", "Large files & installers")
        case .devices: LText("iPhone 与 iPad", "iPhone & iPad")
        case .projectArtifacts: LText("项目构建产物", "Project build artifacts")
        case .xcode: LText("Xcode", "Xcode")
        case .simulators: LText("模拟器", "Simulators")
        case .docker: LText("Docker", "Docker")
        case .packageCaches: LText("包管理缓存", "Package manager caches")
        case .systemCaches: LText("系统与应用缓存", "System & app caches")
        }
    }
}

/// 风险等级。安全项默认勾选；危险项永远不能自动执行。
public enum Risk: String, Sendable, Hashable, Codable, Comparable {
    case safe
    case caution
    case danger

    private var rank: Int {
        switch self {
        case .safe: 0
        case .caution: 1
        case .danger: 2
        }
    }

    public static func < (lhs: Risk, rhs: Risk) -> Bool { lhs.rank < rhs.rank }

    public var title: LText {
        switch self {
        case .safe: LText("安全", "Safe")
        case .caution: LText("谨慎", "Caution")
        case .danger: LText("危险", "Danger")
        }
    }
}

public enum CleanAction: Sendable, Hashable, Codable {
    /// 直接删除这个路径（文件或目录）。
    case delete(path: String)
    /// 删除目录里的每一项，保留目录本身（如废纸篓、Logs）。
    case deleteContents(path: String)
    /// 移到废纸篓。
    case trash(path: String)
    /// 删除目录下修改时间早于 N 天的文件（之后清掉空目录），目录本身保留。用于"聊天图片只留最近 3 个月"。
    case deleteOlderThan(path: String, days: Int)
    /// 删除 Cargo 构建目录里过期的构建单元（ADR 0007）。每个单元必须是 target 下
    /// `[<三元组>/]<profile>/build/<包>/<hash>` 的形状；执行时持有 cargo 的构建锁，正在编译就跳过。
    case deleteCargoUnits(target: String, units: [String])
    /// 执行外部命令（docker / xcrun / brew …）。tool 是命令名，由 CommandRunner 解析路径。
    case command(tool: String, args: [String])
}

/// 执行前必须仍然成立的条件，防止扫描后文件被换。
public enum Guard: Sendable, Hashable, Codable {
    /// 目标旁边（同一父目录）至少存在其中一个文件，如 Cargo.toml。支持 "*.xcodeproj" 这种后缀通配。
    case siblingAnyOf([String])
}

public struct CleanItem: Sendable, Identifiable, Hashable, Codable {
    public var id: String
    public var ruleID: String
    public var category: Category
    public var title: LText
    /// 附加说明，如"项目 shop · 1 个容器在用"。
    public var detail: LText?
    public var bytes: Int64
    /// 大小只是估算（如 pnpm store prune 实际只删没被引用的）。
    public var isEstimate: Bool
    public var risk: Risk
    public var lastUsed: Date?
    /// nil 表示只展示、不能清理（比如正在被容器使用的 Docker 卷）。
    public var action: CleanAction?
    public var guardCondition: Guard?
    /// 清了会怎样。
    public var note: LText
    /// 用于"在 Finder 中显示"。
    public var path: String?

    public init(
        id: String, ruleID: String, category: Category, title: LText, detail: LText? = nil,
        bytes: Int64, isEstimate: Bool = false, risk: Risk, lastUsed: Date? = nil,
        action: CleanAction?, guardCondition: Guard? = nil, note: LText, path: String? = nil
    ) {
        self.id = id
        self.ruleID = ruleID
        self.category = category
        self.title = title
        self.detail = detail
        self.bytes = bytes
        self.isEstimate = isEstimate
        self.risk = risk
        self.lastUsed = lastUsed
        self.action = action
        self.guardCondition = guardCondition
        self.note = note
        self.path = path
    }

    public var isCleanable: Bool { action != nil }
    public var selectedByDefault: Bool { isCleanable && risk == .safe }
}

public enum RuleStatus: Sendable, Hashable, Codable {
    case ok
    /// 工具没装、没运行、没权限等。
    case unavailable(LText)
}

public struct RuleReport: Sendable, Hashable, Codable {
    public var ruleID: String
    public var category: Category
    public var title: LText
    public var status: RuleStatus
    public var items: [CleanItem]
    /// 规则级补充信息，如 "Docker 虚拟磁盘实占 113 GB"。
    public var summary: LText?

    public init(ruleID: String, category: Category, title: LText, status: RuleStatus = .ok,
                items: [CleanItem] = [], summary: LText? = nil) {
        self.ruleID = ruleID
        self.category = category
        self.title = title
        self.status = status
        self.items = items
        self.summary = summary
    }
}
