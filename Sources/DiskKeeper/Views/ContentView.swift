import DiskKeeperCore
import SwiftUI

struct ContentView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            List(selection: $model.selectedSection) {
                sidebarRow(.overview)
                Section(L("清理", "Clean")) {
                    ForEach(SidebarSection.generalSections.filter { $0 != .devices || model.hasContent($0) }) {
                        sidebarRow($0)
                    }
                }
                if model.showsDeveloper {
                    Section(L("开发者", "Developer")) {
                        ForEach(SidebarSection.developerSections) { sidebarRow($0) }
                    }
                }
                Section {
                    sidebarRow(.history)
                }
            }
            .navigationSplitViewColumnWidth(min: 220, ideal: 236)
            .safeAreaInset(edge: .bottom) { SidebarSpace().padding(14) }
        } detail: {
            let current = model.selectedSection ?? .overview
            VStack(spacing: 0) {
                switch current {
                case .overview: OverviewView(section: $model.selectedSection)
                case .history: HistoryView()
                case .duplicates: DuplicatesView()
                default:
                    if current == .systemData { SystemDataHeader() }
                    if current == .chat { ChatKeepBar() }
                    ItemListView(categories: current.categories)
                }
                if !current.categories.isEmpty && current != .systemData {
                    CleanBar(categories: current.categories)
                }
            }
            .navigationTitle(current.title)
            .toolbar {
                ToolbarItem {
                    if model.isScanning || model.compositionProgress != nil {
                        ProgressView().controlSize(.small)
                    } else {
                        Button { model.scan() } label: { Label(L("重新扫描", "Rescan"), systemImage: "arrow.clockwise") }
                            .disabled(model.isCleaning)
                            .help(L("重新扫描", "Rescan"))
                    }
                }
            }
        }
        .sheet(isPresented: .constant(model.isCleaning)) { CleaningSheet() }
        .sheet(isPresented: $model.showCelebration) { CelebrationSheet() }
        .sheet(isPresented: $model.showAccessIntro) { AccessIntroSheet() }
    }

    private func sidebarRow(_ item: SidebarSection) -> some View {
        HStack {
            Label(item.sidebarTitle, systemImage: item.symbol).lineLimit(1)
            Spacer()
            let bytes = model.cleanableBytes(in: item.categories)
            if bytes > 0 {
                Text(Bytes.format(bytes)).font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
        }
        .tag(item)
    }
}

/// 侧边栏底部的剩余空间。
struct SidebarSpace: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let space = model.space {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Image(systemName: "internaldrive.fill").foregroundStyle(.secondary)
                    Text(L("Macintosh HD", "Macintosh HD")).font(.caption.weight(.medium))
                }
                DiskBar(space: space).frame(height: 6)
                Text(L("可用 \(Bytes.format(space.availableForImportantUsage)) / 共 \(Bytes.format(space.total))",
                       "\(Bytes.format(space.availableForImportantUsage)) free of \(Bytes.format(space.total))"))
                    .font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
        }
    }
}

struct DiskBar: View {
    let space: VolumeSpace

    var body: some View {
        GeometryReader { proxy in
            let used = 1 - Double(space.availableForImportantUsage) / Double(max(space.total, 1))
            ZStack(alignment: .leading) {
                Capsule().fill(.quaternary)
                Capsule()
                    .fill(LinearGradient(colors: used > 0.9 ? [.orange, .red] : [Color(hex: 0x4A5BF0), Color(hex: 0x9A6BFF)],
                                         startPoint: .leading, endPoint: .trailing))
                    .frame(width: proxy.size.width * used)
            }
        }
    }
}

struct RiskBadge: View {
    let item: CleanItem

    var body: some View {
        let (text, color): (String, Color) = item.isCleanable
            ? (item.risk.title.current, Theme.riskColor(item.risk))
            : (L("仅查看", "Info"), .secondary)
        Text(text)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(color.opacity(0.14), in: Capsule())
            .foregroundStyle(color)
    }
}
