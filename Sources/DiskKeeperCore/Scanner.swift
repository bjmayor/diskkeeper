import Foundation

/// 并发跑所有规则，按完成顺序流式回报。
public struct Scanner: Sendable {
    public let rules: [any CleanRule]
    public let context: ScanContext

    public init(rules: [any CleanRule] = Catalog.defaultRules(), context: ScanContext) {
        self.rules = rules
        var context = context
        context.claimedPaths.formUnion(rules.flatMap { $0.claimedPaths(home: context.home) })
        self.context = context
    }

    public func reports() -> AsyncStream<RuleReport> {
        let rules = self.rules
        let context = self.context
        return AsyncStream { continuation in
            let task = Task {
                await withTaskGroup(of: RuleReport.self) { group in
                    for rule in rules {
                        group.addTask { await rule.scan(context) }
                    }
                    for await report in group {
                        continuation.yield(report)
                    }
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// 全部扫完再返回，按规则表顺序排。
    public func scanAll() async -> [RuleReport] {
        var collected: [String: RuleReport] = [:]
        for await report in reports() { collected[report.ruleID] = report }
        return rules.compactMap { collected[$0.id] }
    }
}
