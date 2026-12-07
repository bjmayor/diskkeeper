import AppKit
import DiskKeeperCore
import SwiftUI

/// 规则项列表：按分类 / 规则分组，可勾选。
struct ItemListView: View {
    @Environment(AppModel.self) private var model
    let categories: [DiskKeeperCore.Category]

    var body: some View {
        let reports = model.reports.filter { categories.contains($0.category) }
        List {
            ForEach(categories, id: \.self) { category in
                let group = reports.filter { $0.category == category }
                if !group.isEmpty {
                    Section {
                        ForEach(group, id: \.ruleID) { report in
                            ReportRows(report: report, showRuleHeader: group.count > 1)
                        }
                    } header: {
                        CategoryHeader(category: category, items: group.flatMap(\.items))
                    }
                }
            }
            if reports.isEmpty && model.isScanning {
                HStack { ProgressView().controlSize(.small); Text(L("扫描中…", "Scanning…")) }
                    .foregroundStyle(.secondary)
            }
        }
        .listStyle(.inset)
        .scrollContentBackground(.hidden)
    }
}

private struct CategoryHeader: View {
    @Environment(AppModel.self) private var model
    let category: DiskKeeperCore.Category
    let items: [CleanItem]

    var body: some View {
        let cleanable = items.filter(\.isCleanable)
        let allSelected = !cleanable.isEmpty && cleanable.allSatisfy { model.selection.contains($0.id) }
        HStack(spacing: 10) {
            CategoryIcon(symbol: Theme.symbol(category), color: Theme.color(category), size: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text(category.title.current).font(.title3.weight(.semibold)).foregroundStyle(.primary)
                Text(L("可清理 ", "Reclaimable ") + Bytes.format(cleanable.reduce(0) { $0 + $1.bytes }))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if !cleanable.isEmpty {
                Button(allSelected ? L("全不选", "Select None") : L("全选", "Select All")) {
                    model.setSelection(cleanable, selected: !allSelected)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .padding(.vertical, 8)
    }
}

private struct ReportRows: View {
    let report: RuleReport
    let showRuleHeader: Bool
    @State private var expanded = false

    private static let collapsedLimit = 8

    var body: some View {
        if showRuleHeader && (report.items.count > 1 || report.status != .ok) {
            HStack(alignment: .firstTextBaseline) {
                Text(report.title.current).font(.subheadline.weight(.semibold))
                if let summary = report.summary {
                    Text(summary.current).font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(.top, 8)
        } else if let summary = report.summary {
            Label(summary.current, systemImage: "info.circle")
                .font(.callout).foregroundStyle(.secondary).padding(.vertical, 4)
        }
        if case .unavailable(let reason) = report.status {
            Label(reason.current, systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange).font(.callout)
        }
        let items = report.items
        let visible = expanded ? items : Array(items.prefix(Self.collapsedLimit))
        ForEach(visible) { item in ItemRow(item: item) }
        if items.count > Self.collapsedLimit {
            Button(expanded ? L("收起", "Show Less")
                            : L("再显示 \(items.count - Self.collapsedLimit) 项", "Show \(items.count - Self.collapsedLimit) More")) {
                withAnimation { expanded.toggle() }
            }
            .buttonStyle(.link)
            .padding(.leading, 30)
        }
    }
}

struct ItemRow: View {
    @Environment(AppModel.self) private var model
    let item: CleanItem
    @State private var hovering = false

    var body: some View {
        let selected = model.selection.contains(item.id)
        HStack(alignment: .top, spacing: 12) {
            Group {
                if item.isCleanable {
                    CheckCircle(on: selected, color: Theme.color(item.category))
                } else {
                    Image(systemName: "eye").font(.system(size: 14)).foregroundStyle(.tertiary).frame(width: 18)
                }
            }
            .padding(.top, 1)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(item.title.current).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                    RiskBadge(item: item)
                }
                if let detail = item.detail {
                    Text(detail.current).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
                if !item.note.current.isEmpty {
                    Text(item.note.current).font(.caption).foregroundStyle(.tertiary).lineLimit(2)
                }
            }
            Spacer(minLength: 12)
            Text((item.isEstimate ? "≤ " : "") + Bytes.format(item.bytes))
                .font(.body.weight(.semibold)).monospacedDigit()
                .foregroundStyle(item.isCleanable ? .primary : .secondary)
        }
        .padding(.vertical, 6).padding(.horizontal, 6)
        .background(hovering ? Color.primary.opacity(0.04) : .clear, in: RoundedRectangle(cornerRadius: 8))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture { model.toggle(item) }
        .contextMenu {
            if let path = item.path {
                Button(L("在 Finder 中显示", "Show in Finder")) {
                    NSWorkspace.shared.selectFile(path, inFileViewerRootedAtPath: "")
                }
                Button(L("拷贝路径", "Copy Path")) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(path, forType: .string)
                }
            }
        }
    }
}

/// 底部：本页已选多少，清理按钮（带确认）。
struct CleanBar: View {
    @Environment(AppModel.self) private var model
    let categories: [DiskKeeperCore.Category]
    @State private var confirming = false

    var body: some View {
        let selected = model.selectedItems(in: categories)
        let count = selected.count
        let bytes = selected.reduce(Int64(0)) { $0 + $1.bytes }
        HStack {
            VStack(alignment: .leading, spacing: 1) {
                Text(Bytes.format(bytes)).font(.title3.weight(.semibold)).monospacedDigit()
                    .contentTransition(.numericText())
                Text(L("已选 \(count) 项", "\(count) selected")).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button { confirming = true } label: {
                Label(L("清理", "Clean"), systemImage: "sparkles").frame(minWidth: 90)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(count == 0 || model.isScanning || model.isCleaning)
        }
        .padding(.horizontal, 20).padding(.vertical, 12)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
        .animation(.default, value: bytes)
        .confirmationDialog(
            L("清理 \(count) 项，预计释放 \(Bytes.format(bytes))？", "Clean \(count) items and free about \(Bytes.format(bytes))?"),
            isPresented: $confirming
        ) {
            Button(L("清理", "Clean"), role: .destructive) { model.cleanSelected(in: categories) }
        } message: {
            let risky = selected.filter { $0.risk != .safe }.count
            Text(risky > 0
                 ? L("其中 \(risky) 项不是“安全”级，请确认已看过说明。", "\(risky) of them are not marked Safe — make sure you read their notes.")
                 : L("都是可自动重建的内容。", "All of them are rebuilt automatically."))
        }
    }
}
