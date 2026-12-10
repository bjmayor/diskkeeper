import DiskKeeperCore
import SwiftUI

struct OverviewView: View {
    @Environment(AppModel.self) private var model
    @Binding var section: SidebarSection?
    @State private var highlighted: String?

    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                if !model.hasFullDiskAccess { FullDiskAccessBanner() }
                compositionCard
                growthCard
                smartCleanCard
                quickCards
            }
            .padding(28)
            .frame(maxWidth: 900)
            .frame(maxWidth: .infinity)
        }
        .background(alignment: .top) {
            LinearGradient(colors: [Color(hex: 0x4A5BF0).opacity(0.10), .clear], startPoint: .top, endPoint: .bottom)
                .frame(height: 320)
                .ignoresSafeArea()
        }
        .sheet(isPresented: Binding(get: { model.showSmartClean }, set: { model.showSmartClean = $0 })) {
            SmartCleanSheet()
        }
    }

    // MARK: - 环形图 + 图例

    private var groups: [(group: CompositionGroup, bytes: Int64)] {
        guard let composition = model.composition else { return [] }
        return CompositionGroup.allCases
            .map { ($0, composition.bytes[$0] ?? 0) }
            .filter { $0.1 > 0 }
            .sorted { $0.1 > $1.1 }
    }

    private var segments: [RingSegment] {
        guard let composition = model.composition, composition.space.total > 0 else { return [] }
        let total = Double(composition.space.total)
        return groups.map { RingSegment(id: $0.group.rawValue, fraction: Double($0.bytes) / total,
                                        color: Theme.color($0.group)) }
    }

    private var compositionCard: some View {
        HStack(alignment: .center, spacing: 36) {
            RingChart(segments: segments, highlighted: $highlighted) { ringCenter }
                .frame(width: 300, height: 300)
            VStack(alignment: .leading, spacing: 10) {
                Text(L("磁盘构成", "What’s on your disk")).font(.title3.weight(.semibold))
                if groups.isEmpty {
                    legendPlaceholder
                } else {
                    ForEach(groups, id: \.group) { entry in legendRow(entry.group, entry.bytes) }
                    if let unreadable = model.composition?.unreadable, unreadable > 0 {
                        Label(L("有 \(unreadable) 处没有权限读取，算进了系统数据", "\(unreadable) places couldn’t be read and count as system data"),
                              systemImage: "lock.fill")
                            .font(.caption).foregroundStyle(.secondary).padding(.top, 4)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(28)
        .card()
    }

    @ViewBuilder private var ringCenter: some View {
        if let id = highlighted, let group = CompositionGroup(rawValue: id),
           let bytes = model.composition?.bytes[group], let total = model.composition?.space.total {
            VStack(spacing: 4) {
                Text(group.title.current).font(.headline).foregroundStyle(Theme.color(group))
                Text(Bytes.format(bytes)).font(.system(size: 34, weight: .semibold, design: .rounded))
                Text(String(format: "%.1f%%", Double(bytes) / Double(max(total, 1)) * 100))
                    .font(.callout).foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.center)
        } else if let space = model.space {
            VStack(spacing: 2) {
                Text(Bytes.format(space.availableForImportantUsage))
                    .font(.system(size: 40, weight: .bold, design: .rounded))
                    .contentTransition(.numericText())
                Text(L("可用 · 共 \(Bytes.format(space.total))", "free of \(Bytes.format(space.total))"))
                    .font(.callout).foregroundStyle(.secondary)
                if let days = model.forecast?.daysUntilThreshold {
                    Text(days <= 0 ? L("空间已经不够用", "Space is low now")
                         : days < 1 ? L("1 天内不够用", "Low within a day")
                         : L("约 \(Int(days.rounded())) 天后不够用", "Full in ~\(Int(days.rounded())) days"))
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(days < 14 ? .orange : .secondary)
                        .padding(.top, 4)
                }
                if let progress = model.compositionProgress {
                    Text(L("分析中 \(Int(progress * 100))%", "Analyzing \(Int(progress * 100))%"))
                        .font(.caption.monospacedDigit()).foregroundStyle(.tint).padding(.top, 6)
                }
            }
            .multilineTextAlignment(.center)
        }
    }

    private func legendRow(_ group: CompositionGroup, _ bytes: Int64) -> some View {
        HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 3).fill(Theme.color(group)).frame(width: 12, height: 12)
            Text(group.title.current)
            Spacer()
            Text(Bytes.format(bytes)).monospacedDigit().foregroundStyle(.secondary)
        }
        .padding(.vertical, 3).padding(.horizontal, 8)
        .background(highlighted == group.rawValue ? Theme.color(group).opacity(0.12) : .clear,
                    in: RoundedRectangle(cornerRadius: 6))
        .contentShape(Rectangle())
        .onHover { inside in highlighted = inside ? group.rawValue : (highlighted == group.rawValue ? nil : highlighted) }
    }

    private var legendPlaceholder: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(0..<6, id: \.self) { _ in
                RoundedRectangle(cornerRadius: 4).fill(.quaternary).frame(height: 14)
            }
            Text(L("正在分析整块磁盘，大约一分钟…", "Analyzing the whole disk, about a minute…"))
                .font(.caption).foregroundStyle(.secondary)
        }
        .redacted(reason: .placeholder)
    }

    // MARK: - 增长

    private var growthCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(L("空间去向", "Where your space is going")).font(.title3.weight(.semibold))
                Spacer()
            }
            ForecastLine()
            if !model.topGrowth.isEmpty {
                Divider()
                Text(L("本周增长最多", "Grew most this week")).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                ForEach(model.topGrowth, id: \.path) { change in
                    HStack {
                        Text(PathNames.display(change.path, home: model.home)).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Text(Bytes.format(change.bytes)).foregroundStyle(.secondary).monospacedDigit()
                        Text("+" + Bytes.format(change.delta)).monospacedDigit().foregroundStyle(.orange)
                            .frame(width: 90, alignment: .trailing)
                    }
                }
            }
        }
        .padding(22)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    // MARK: - 智能清理

    /// 还有大量要确认的项目时，指给用户看最大的那个，点了跳到它所在的页面。
    @ViewBuilder private var reviewHint: some View {
        if model.reviewBytes >= 1_000_000_000,
           let largest = model.reviewItems.max(by: { $0.bytes < $1.bytes }) {
            let section = SidebarSection.allCases.first { $0.categories.contains(largest.category) }
            Button { if let section { model.selectedSection = section } } label: {
                Text(L("另有 \(Bytes.format(model.reviewBytes)) 需要你确认 · 最大：\(largest.title.current) \(Bytes.format(largest.bytes)) ›",
                       "\(Bytes.format(model.reviewBytes)) more needs your review · largest: \(largest.title.current) \(Bytes.format(largest.bytes)) ›"))
                    .font(.callout.weight(.medium))
                    .lineLimit(1).truncationMode(.middle)
            }
            .buttonStyle(.plain)
            .padding(.top, 2)
        }
    }

    private var smartCleanCard: some View {
        HStack(spacing: 20) {
            Image(systemName: "sparkles")
                .font(.system(size: 34, weight: .semibold))
                .foregroundStyle(.white)
                .symbolEffect(.pulse, options: .repeating, isActive: model.isScanning)
            VStack(alignment: .leading, spacing: 4) {
                if model.isScanning && model.safeBytes == 0 {
                    Text(L("正在寻找可清理的内容…", "Looking for things to clean…")).font(.title2.weight(.semibold))
                } else {
                    Text(L("可安全释放 \(Bytes.format(model.safeBytes))", "\(Bytes.format(model.safeBytes)) can be safely freed"))
                        .font(.title2.weight(.semibold))
                        .contentTransition(.numericText())
                }
                Text(L("缓存、日志、构建产物等，都会自动重建 · \(model.safeItems.count) 项",
                       "Caches, logs and build products that rebuild themselves · \(model.safeItems.count) items"))
                    .font(.callout).opacity(0.85)
                reviewHint
            }
            .foregroundStyle(.white)
            Spacer()
            Button { model.showSmartClean = true } label: {
                Text(L("智能清理", "Smart Clean"))
                    .font(.headline)
                    .padding(.horizontal, 22).padding(.vertical, 11)
                    .background(.white, in: Capsule())
                    .foregroundStyle(Color(hex: 0x2B23B0))
            }
            .buttonStyle(.plain)
            .disabled(model.safeBytes == 0 || model.isCleaning)
            .opacity(model.safeBytes == 0 ? 0.6 : 1)
        }
        .padding(24)
        .background(Theme.brand, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(alignment: .topTrailing) {
            Circle().fill(.white.opacity(0.08)).frame(width: 180).offset(x: 40, y: -90).allowsHitTesting(false)
        }
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .shadow(color: Color(hex: 0x2B23B0).opacity(0.25), radius: 16, y: 8)
        .animation(.default, value: model.safeBytes)
    }

    // MARK: - 分类入口

    private var quickCards: some View {
        let general = SidebarSection.generalSections.filter { $0 != .systemData && ($0 != .devices || model.hasContent($0)) }
        let sections: [SidebarSection] = general + (model.showsDeveloper ? SidebarSection.developerSections : [])
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: 190), spacing: 14)], spacing: 14) {
            ForEach(sections) { item in
                Button { section = item } label: {
                    VStack(alignment: .leading, spacing: 12) {
                        CategoryIcon(symbol: item.symbol,
                                     color: item.categories.first.map(Theme.color) ?? Color(hex: 0xFF5E6D), size: 34)
                        Text(item.title).font(.headline).foregroundStyle(.primary)
                        Text(item == .duplicates
                             ? (model.duplicateGroups.map { groups in
                                    L("可省 ", "Save ") + Bytes.format(groups.reduce(0) { $0 + $1.reclaimableBytes })
                                } ?? L("点击查找", "Click to scan"))
                             : L("可清理 ", "Reclaimable ") + Bytes.format(model.cleanableBytes(in: item.categories)))
                            .font(.callout).foregroundStyle(.secondary).monospacedDigit()
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
                    .card()
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }
}
