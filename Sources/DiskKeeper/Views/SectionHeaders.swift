import AppKit
import DiskKeeperCore
import SwiftUI

/// 概览顶部：没有完全磁盘访问权限时提示。
struct FullDiskAccessBanner: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "lock.shield.fill").font(.system(size: 26)).foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 3) {
                Text(L("授予“完全磁盘访问权限”，看清全部空间", "Grant Full Disk Access to see everything")).font(.headline)
                Text(L("否则 iPhone 备份、邮件、信息附件、废纸篓等读不到，会被算进“系统数据”。",
                       "Otherwise iPhone backups, Mail, Messages attachments and the Trash can’t be read and end up as “System data”."))
                    .font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            Button(L("打开系统设置", "Open Settings")) { NSWorkspace.shared.open(FullDiskAccess.settingsURL) }
                .buttonStyle(.borderedProminent).tint(.orange)
            Button(L("已授权，重新检查", "Check Again")) {
                model.hasFullDiskAccess = FullDiskAccess.isGranted()
                if model.hasFullDiskAccess { model.scan() }
            }
            .buttonStyle(.bordered)
        }
        .padding(18)
        .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.orange.opacity(0.3)))
    }
}

/// 系统数据页顶部：总量、能解释的部分、剩下的是什么。
struct SystemDataHeader: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let explained = model.allItems.filter { $0.category == .systemData }.reduce(Int64(0)) { $0 + $1.bytes }
        let total = model.composition?.bytes[.system]
        HStack(alignment: .top, spacing: 16) {
            CategoryIcon(symbol: "gearshape.2.fill", color: Theme.color(DiskKeeperCore.Category.systemData), size: 44)
            VStack(alignment: .leading, spacing: 6) {
                if let total {
                    Text(L("系统数据共 \(Bytes.format(total))", "System data: \(Bytes.format(total))"))
                        .font(.title2.weight(.semibold))
                    Text(L("下面列出能说清楚的 \(Bytes.format(explained))。其余 \(Bytes.format(max(0, total - explained))) 是 macOS 内部数据、其他用户的文件、模拟器系统镜像等，以及没有权限读取的部分。",
                           "\(Bytes.format(explained)) is explained below. The other \(Bytes.format(max(0, total - explained))) is macOS internals, other users’ files, simulator images and places that couldn’t be read."))
                        .foregroundStyle(.secondary)
                } else {
                    Text(L("系统数据", "System data")).font(.title2.weight(.semibold))
                    Text(L("正在分析整块磁盘…", "Analyzing the whole disk…")).foregroundStyle(.secondary)
                }
                Text(L("“系统数据”是 macOS 存储设置里那块说不清的灰色部分。这些大多不能直接删，但知道是什么，就知道该怎么办。",
                       "“System Data” is the gray, unexplained part of macOS Storage settings. Most of it can’t be deleted directly, but knowing what it is tells you what to do."))
                    .font(.callout).foregroundStyle(.tertiary)
                if !model.hasFullDiskAccess {
                    Button(L("授予完全磁盘访问权限，让更多部分可见", "Grant Full Disk Access to reveal more")) {
                        NSWorkspace.shared.open(FullDiskAccess.settingsURL)
                    }
                    .buttonStyle(.link)
                }
            }
            Spacer()
        }
        .padding(20)
        .card()
        .padding([.horizontal, .top], 16)
    }
}

/// 聊天文件页顶部：保留最近多久。
struct ChatKeepBar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        HStack(spacing: 12) {
            Image(systemName: "clock.arrow.circlepath").foregroundStyle(Theme.color(DiskKeeperCore.Category.chat))
            Text(L("图片、视频和文件只保留最近", "Keep images, videos and files from the last"))
            Picker("", selection: $model.chatKeepDays) {
                Text(L("1 个月", "1 month")).tag(30)
                Text(L("3 个月", "3 months")).tag(90)
                Text(L("6 个月", "6 months")).tag(180)
                Text(L("1 年", "1 year")).tag(365)
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .frame(width: 300)
            Spacer()
            Text(L("聊天记录本身不会被删", "Message history is never touched"))
                .font(.callout).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 20).padding(.vertical, 12)
        .background(.bar)
        .overlay(alignment: .bottom) { Divider() }
    }
}

/// 首次启动：一次性说明完全磁盘访问权限，代替一连串系统授权弹框。
struct AccessIntroSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "lock.shield.fill").font(.system(size: 46)).foregroundStyle(Theme.brand)
            Text(L("授权一次，看清整块磁盘", "Grant access once, see your whole disk")).font(.title2.weight(.bold))
            Text(L("磁盘管家需要“完全磁盘访问权限”才能分析下载、文稿、桌面、聊天文件、iPhone 备份和废纸篓。授权后不会再一个个弹框询问。\n\n所有分析都在本机完成，不上传任何文件。",
                   "DiskKeeper needs Full Disk Access to analyze Downloads, Documents, Desktop, messaging files, iPhone backups and the Trash. After that, no more one-by-one permission prompts.\n\nEverything is analyzed on this Mac. Nothing is uploaded."))
                .multilineTextAlignment(.center).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 6) {
                Label(L("点“打开系统设置”", "Click “Open Settings”"), systemImage: "1.circle.fill")
                Label(L("在列表里打开“磁盘管家”的开关", "Turn on DiskKeeper in the list"), systemImage: "2.circle.fill")
                Label(L("按提示重新打开磁盘管家", "Reopen DiskKeeper when asked"), systemImage: "3.circle.fill")
            }
            .font(.callout)
            HStack {
                Button(L("先跳过", "Not Now")) { close() }
                Spacer()
                Button(L("打开系统设置", "Open Settings")) {
                    NSWorkspace.shared.open(FullDiskAccess.settingsURL)
                    close()
                }
                .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }
            .padding(.top, 4)
        }
        .padding(28)
        .frame(width: 460)
    }

    private func close() {
        UserDefaults.standard.set(true, forKey: "accessIntroShown")
        dismiss()
    }
}
