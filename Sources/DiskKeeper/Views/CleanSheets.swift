import AppKit
import DiskKeeperCore
import SwiftUI

/// 智能清理：列出全部"安全"项，按分类分组，默认全选，可逐项取消。
struct SmartCleanSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var chosen: Set<String> = []
    @State private var expanded: Set<DiskKeeperCore.Category> = []

    var body: some View {
        let items = model.safeItems
        let grouped = Dictionary(grouping: items, by: \.category)
        let categories = DiskKeeperCore.Category.allCases.filter { grouped[$0] != nil }
        let chosenItems = items.filter { chosen.contains($0.id) }
        let chosenBytes = chosenItems.reduce(Int64(0)) { $0 + $1.bytes }

        VStack(spacing: 0) {
            VStack(spacing: 6) {
                Image(systemName: "sparkles").font(.system(size: 30)).foregroundStyle(Theme.sparkle)
                Text(L("智能清理", "Smart Clean")).font(.title2.weight(.bold))
                Text(L("这些都是可以自动重建的内容，清掉不影响你的文件和设置。",
                       "Everything here rebuilds itself. Your files and settings are untouched."))
                    .foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            .padding(24)

            List {
                ForEach(categories, id: \.self) { category in
                    let group = (grouped[category] ?? []).sorted { $0.bytes > $1.bytes }
                    let groupBytes = group.filter { chosen.contains($0.id) }.reduce(Int64(0)) { $0 + $1.bytes }
                    DisclosureGroup(isExpanded: Binding(
                        get: { expanded.contains(category) },
                        set: { if $0 { expanded.insert(category) } else { expanded.remove(category) } })
                    ) {
                        ForEach(group) { item in
                            HStack {
                                CheckCircle(on: chosen.contains(item.id), color: Theme.color(category))
                                    .onTapGesture { toggle(item.id) }
                                Text(item.title.current).lineLimit(1).truncationMode(.middle)
                                Spacer()
                                Text(Bytes.format(item.bytes)).monospacedDigit().foregroundStyle(.secondary)
                            }
                        }
                    } label: {
                        HStack(spacing: 10) {
                            let allOn = group.allSatisfy { chosen.contains($0.id) }
                            CheckCircle(on: allOn, partial: !allOn && groupBytes > 0, color: Theme.color(category))
                                .onTapGesture {
                                    if allOn { chosen.subtract(group.map(\.id)) } else { chosen.formUnion(group.map(\.id)) }
                                }
                            CategoryIcon(symbol: Theme.symbol(category), color: Theme.color(category), size: 24)
                            Text(category.title.current).font(.headline)
                            Text("\(group.count)").font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            Text(Bytes.format(groupBytes)).monospacedDigit().font(.headline)
                        }
                    }
                }
            }
            .listStyle(.inset)
            .frame(minHeight: 260)

            HStack {
                Button(L("取消", "Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button {
                    model.clean(chosenItems)
                    dismiss()
                } label: {
                    Text(L("清理 \(Bytes.format(chosenBytes))", "Clean \(Bytes.format(chosenBytes))"))
                        .frame(minWidth: 140)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .keyboardShortcut(.defaultAction)
                .disabled(chosenItems.isEmpty)
            }
            .padding(20)
        }
        .frame(width: 560, height: 600)
        .onAppear { chosen = Set(items.map(\.id)) }
    }

    private func toggle(_ id: String) {
        if chosen.contains(id) { chosen.remove(id) } else { chosen.insert(id) }
    }
}

struct CheckCircle: View {
    let on: Bool
    var partial = false
    var color: Color = .accentColor

    var body: some View {
        Image(systemName: on ? "checkmark.circle.fill" : partial ? "minus.circle.fill" : "circle")
            .font(.system(size: 18))
            .foregroundStyle(on || partial ? color : Color.secondary.opacity(0.6))
            .contentTransition(.symbolEffect(.replace))
            .contentShape(Rectangle())
    }
}

struct CleaningSheet: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 18) {
            ZStack {
                Circle().stroke(Color.primary.opacity(0.08), lineWidth: 10)
                if let progress = model.cleanProgress {
                    Circle()
                        .trim(from: 0, to: Double(progress.index + 1) / Double(max(progress.total, 1)))
                        .stroke(Theme.sparkle, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .animation(.easeInOut, value: progress.index)
                }
                Image(systemName: "sparkles").font(.system(size: 30)).foregroundStyle(Theme.sparkle)
                    .symbolEffect(.pulse, options: .repeating)
            }
            .frame(width: 110, height: 110)
            Text(L("正在清理…", "Cleaning…")).font(.title3.weight(.semibold))
            if let progress = model.cleanProgress {
                Text("\(progress.index + 1) / \(progress.total) · \(progress.title)")
                    .font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
        }
        .padding(32)
        .frame(width: 420)
        .interactiveDismissDisabled()
    }
}

/// 清理完成：大字显示释放了多少。
struct CelebrationSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var shown: Int64 = 0
    @State private var bounce = false

    var body: some View {
        let report = model.lastCleanReport
        VStack(spacing: 14) {
            Image(systemName: "sparkles")
                .font(.system(size: 54))
                .foregroundStyle(Theme.sparkle)
                .symbolEffect(.bounce, value: bounce)
            Text(L("已释放", "You freed")).font(.title3).foregroundStyle(.secondary)
            Text(Bytes.format(shown))
                .font(.system(size: 56, weight: .bold, design: .rounded))
                .contentTransition(.numericText(value: Double(shown)))
            if let before = model.availableBeforeClean, let after = model.space?.availableForImportantUsage {
                HStack(spacing: 8) {
                    Text(L("可用", "Free")).foregroundStyle(.secondary)
                    Text(Bytes.format(before)).monospacedDigit()
                    Image(systemName: "arrow.right").foregroundStyle(.secondary)
                    Text(Bytes.format(after)).monospacedDigit().fontWeight(.semibold)
                }
            }
            if let report, report.trashedBytes > 0 {
                HStack(spacing: 8) {
                    Image(systemName: "trash").foregroundStyle(.secondary)
                    Text(L("另有 \(Bytes.format(report.trashedBytes)) 已移到废纸篓，清空废纸篓后才会释放",
                           "\(Bytes.format(report.trashedBytes)) more moved to the Trash — empty the Trash to free it"))
                        .font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button(L("打开废纸篓", "Open Trash")) { openTrash() }
                        .controlSize(.small)
                }
            }
            if let report {
                VStack(alignment: .leading, spacing: 4) {
                    Text(L("成功 \(report.succeededCount) 项", "\(report.succeededCount) items cleaned"))
                    ForEach(report.outcomes.filter { !$0.succeeded }, id: \.itemID) { outcome in
                        Text("✕ \(outcome.title)：\(outcome.error ?? "")").foregroundStyle(.red)
                    }
                    ForEach(report.outcomes.filter { $0.warning != nil }, id: \.itemID) { outcome in
                        Text("! \(outcome.title)：\(outcome.warning ?? "")").foregroundStyle(.orange)
                    }
                    if report.outcomes.contains(where: { $0.category == .docker }) {
                        Text(L("Docker 回收空间可能要几分钟才体现出来", "Docker may take a few minutes to return space"))
                            .foregroundStyle(.secondary)
                    }
                }
                .font(.caption)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Button(L("完成", "Done")) { dismiss() }
                .buttonStyle(.borderedProminent).controlSize(.large).keyboardShortcut(.defaultAction)
                .padding(.top, 6)
        }
        .padding(32)
        .frame(width: 440)
        .onAppear {
            bounce.toggle()
            withAnimation(.easeOut(duration: 1.2)) { shown = report?.measuredFreedBytes ?? 0 }
        }
    }

    /// 交给 Finder 打开，本 App 不读废纸篓内容。
    private func openTrash() {
        NSWorkspace.shared.open(URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".Trash"))
    }
}
