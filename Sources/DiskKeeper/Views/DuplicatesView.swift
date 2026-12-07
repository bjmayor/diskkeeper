import AppKit
import DiskKeeperCore
import SwiftUI

struct DuplicatesView: View {
    @Environment(AppModel.self) private var model
    @State private var confirming = false

    var body: some View {
        VStack(spacing: 0) {
            header
            if let groups = model.duplicateGroups {
                if groups.isEmpty {
                    ContentUnavailableView(L("没有找到重复文件", "No duplicates found"), systemImage: "checkmark.seal",
                                           description: Text(L("下载、文稿、桌面、影片、图片、音乐里都没有内容完全相同的文件",
                                                               "No identical files in Downloads, Documents, Desktop, Movies, Pictures or Music")))
                } else {
                    List {
                        ForEach(groups) { group in
                            Section { ForEach(group.files) { file in row(file, group) } } header: { groupHeader(group) }
                        }
                    }
                    .listStyle(.inset)
                    bottomBar
                }
            } else {
                Spacer()
            }
        }
        .confirmationDialog(
            L("把 \(model.duplicateRemoval.count) 个重复文件移到废纸篓？", "Move \(model.duplicateRemoval.count) duplicates to the Trash?"),
            isPresented: $confirming
        ) {
            Button(L("移到废纸篓", "Move to Trash"), role: .destructive) { model.cleanDuplicates() }
        } message: {
            Text(L("每组都会保留至少一份。清空废纸篓后才真正释放空间。",
                   "At least one copy of each file is kept. Space is freed when you empty the Trash."))
        }
    }

    private var header: some View {
        HStack(spacing: 16) {
            CategoryIcon(symbol: "doc.on.doc.fill", color: Color(hex: 0xFF5E6D), size: 44)
            VStack(alignment: .leading, spacing: 4) {
                Text(L("重复文件", "Duplicate files")).font(.title2.weight(.semibold))
                Text(L("逐字节比对内容完全相同的文件；同一份数据的克隆副本会标出来，删了也不省空间。",
                       "Finds files with byte-for-byte identical content; APFS clones are flagged because deleting them saves nothing."))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if let progress = model.duplicateProgress {
                VStack(spacing: 4) {
                    ProgressView(value: progress).frame(width: 140)
                    Text(L("比对中 \(Int(progress * 100))%", "Comparing \(Int(progress * 100))%"))
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
            } else {
                Button(model.duplicateGroups == nil ? L("查找重复文件", "Find Duplicates") : L("重新查找", "Scan Again")) {
                    model.findDuplicates()
                }
                .buttonStyle(.borderedProminent).controlSize(.large)
            }
        }
        .padding(20)
        .card()
        .padding(16)
    }

    private func groupHeader(_ group: DuplicateGroup) -> some View {
        let name = ((group.files.first?.path ?? "") as NSString).lastPathComponent
        return HStack {
            Text(name).font(.headline).lineLimit(1).truncationMode(.middle)
            Text(L("\(group.files.count) 份 × \(Bytes.format(group.bytesPerFile))",
                   "\(group.files.count) × \(Bytes.format(group.bytesPerFile))"))
                .font(.caption).foregroundStyle(.secondary)
            Spacer()
            Text(L("可省 ", "Save ") + Bytes.format(group.reclaimableBytes)).font(.callout.weight(.semibold))
        }
        .padding(.vertical, 4)
    }

    private func row(_ file: DuplicateFile, _ group: DuplicateGroup) -> some View {
        let removing = model.duplicateRemoval.contains(file.path)
        let isKeeper = file.path == group.keeper
        let isClone = file.freeableBytes < group.bytesPerFile / 2
        let relative = file.path.replacingOccurrences(of: model.home + "/", with: "~/")
        return HStack(spacing: 12) {
            CheckCircle(on: removing, color: .red)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(relative).lineLimit(1).truncationMode(.middle)
                    if isKeeper {
                        Label(L("建议保留", "Keep"), systemImage: "star.fill")
                            .font(.caption2.weight(.semibold)).foregroundStyle(.yellow)
                    }
                    if isClone {
                        Text(L("克隆，删了不省空间", "Clone — no space saved"))
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                }
                if let modified = file.modified {
                    Text(L("修改于 ", "Modified ") + modified.formatted(date: .abbreviated, time: .omitted))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
        }
        .padding(.vertical, 3)
        .contentShape(Rectangle())
        .onTapGesture { model.toggleDuplicate(file.path, in: group) }
        .contextMenu {
            Button(L("在 Finder 中显示", "Show in Finder")) {
                NSWorkspace.shared.selectFile(file.path, inFileViewerRootedAtPath: "")
            }
            Button(L("打开", "Open")) { NSWorkspace.shared.open(URL(fileURLWithPath: file.path)) }
        }
    }

    private var bottomBar: some View {
        HStack {
            VStack(alignment: .leading, spacing: 1) {
                Text(Bytes.format(model.duplicateRemovalBytes)).font(.title3.weight(.semibold)).monospacedDigit()
                Text(L("已选 \(model.duplicateRemoval.count) 个副本", "\(model.duplicateRemoval.count) copies selected"))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button { confirming = true } label: {
                Label(L("移到废纸篓", "Move to Trash"), systemImage: "trash").frame(minWidth: 110)
            }
            .buttonStyle(.borderedProminent).controlSize(.large)
            .disabled(model.duplicateRemoval.isEmpty || model.isCleaning)
        }
        .padding(.horizontal, 20).padding(.vertical, 12)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }
}
