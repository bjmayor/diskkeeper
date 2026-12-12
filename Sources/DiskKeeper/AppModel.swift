import AppKit
import DiskKeeperCore
import Foundation
import Observation
import ServiceManagement
import UserNotifications

func L(_ zh: LTemplate, _ en: LTemplate) -> String { LText(zh, en).current }

enum SidebarSection: String, CaseIterable, Identifiable, Hashable {
    case overview, systemData, chat, largeFiles, duplicates, devices, caches, devCleanup, docker, simulators, history

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: L("概览", "Overview")
        case .systemData: L("系统数据", "System Data")
        case .chat: L("聊天文件", "Messaging Files")
        case .largeFiles: L("大文件与安装包", "Large Files & Installers")
        case .duplicates: L("重复文件", "Duplicates")
        case .devices: L("iPhone 与 iPad", "iPhone & iPad")
        case .caches: L("缓存与垃圾", "Caches & Junk")
        case .devCleanup: L("项目与工具链", "Projects & Toolchains")
        case .docker: L("Docker", "Docker")
        case .simulators: L("模拟器", "Simulators")
        case .history: L("清理历史", "History")
        }
    }

    /// 侧边栏用的短标题（德语、法语等长标题会被截断）。页面标题仍用 title。
    var sidebarTitle: String {
        switch self {
        case .chat: L("聊天文件", "Messaging")
        case .largeFiles: L("大文件与安装包", "Large Files")
        case .caches: L("缓存与垃圾", "Caches")
        case .devCleanup: L("项目与工具链", "Projects")
        default: title
        }
    }

    var symbol: String {
        switch self {
        case .overview: "chart.pie.fill"
        case .systemData: "gearshape.2.fill"
        case .chat: "bubble.left.and.bubble.right.fill"
        case .largeFiles: "doc.zipper"
        case .duplicates: "doc.on.doc.fill"
        case .devices: "iphone.gen3"
        case .caches: "tray.full.fill"
        case .devCleanup: "hammer.fill"
        case .docker: "shippingbox.fill"
        case .simulators: "iphone"
        case .history: "clock.arrow.circlepath"
        }
    }

    /// 这个页面管哪些分类（列表和底部清理条都只看这些）。
    var categories: [DiskKeeperCore.Category] {
        switch self {
        case .systemData: [.systemData]
        case .chat: [.chat]
        case .largeFiles: [.largeFiles]
        case .devices: [.devices]
        case .caches: [.systemCaches]
        case .devCleanup: [.projectArtifacts, .xcode, .packageCaches]
        case .docker: [.docker]
        case .simulators: [.simulators]
        case .overview, .history, .duplicates: []
        }
    }

    static let developerSections: [SidebarSection] = [.devCleanup, .docker, .simulators]
    static let generalSections: [SidebarSection] = [.systemData, .chat, .largeFiles, .duplicates, .devices, .caches]
}

@MainActor
@Observable
final class AppModel {
    var reports: [RuleReport] = []
    var isScanning = false
    var lastScanDuration: TimeInterval?
    var selection: Set<String> = []
    var space: VolumeSpace?

    var composition: Composition?
    /// 0…1；nil 表示没在量。
    var compositionProgress: Double?

    var isCleaning = false
    var cleanProgress: (index: Int, total: Int, title: String)?
    var lastCleanReport: CleanReport?
    var availableBeforeClean: Int64?
    var showCelebration = false
    var history: [CleanReport] = []

    var projectRoots: [String] {
        didSet { UserDefaults.standard.set(projectRoots, forKey: "projectRoots") }
    }

    /// 聊天图片 / 视频 / 文件保留最近多少天。
    var chatKeepDays: Int {
        didSet {
            UserDefaults.standard.set(chatKeepDays, forKey: "chatKeepDays")
            rescan(rules: ChatAppRule.all(keepDays: chatKeepDays))
        }
    }

    var hasFullDiskAccess = FullDiskAccess.isGranted()

    // 增长追踪
    let growthStore = GrowthStore()
    var forecast: Forecast?
    var topGrowth: [Growth.Change] = []
    /// 记录了多少天的可用空间（还不够预测时显示进度）。
    var trackedDays: Double = 0
    /// 智能清理弹窗（菜单栏也能打开）。
    var showSmartClean = false

    /// 低于这个值提醒（GB）。
    var lowSpaceThresholdGB: Int {
        didSet { UserDefaults.standard.set(lowSpaceThresholdGB, forKey: "lowSpaceThresholdGB"); updateForecast() }
    }
    var lowSpaceThresholdBytes: Int64 { Int64(lowSpaceThresholdGB) * 1_000_000_000 }

    /// 自动清理开关（默认全关，见 AutoCleaning.swift）。
    var autoClean: AutoClean.Settings {
        didSet { saveAutoClean(old: oldValue) }
    }
    var isAutoCleaning = false
    /// 侧边栏当前页（点通知时要能跳过去）。
    var selectedSection: SidebarSection? = .overview
    /// 菜单栏标签注入的 openWindow（主窗口被关掉后靠它重新打开）。
    var openMainWindow: (() -> Void)?
    let notificationRouter = NotificationRouter()
    /// 检查更新（ADR 0009）。
    let updater = Updater()

    var launchAtLogin: Bool = SMAppService.mainApp.status == .enabled {
        didSet {
            guard launchAtLogin != (SMAppService.mainApp.status == .enabled) else { return }
            do {
                if launchAtLogin { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            } catch {
                launchAtLogin = SMAppService.mainApp.status == .enabled
            }
        }
    }

    private var ticker: Task<Void, Never>?
    /// 首次启动、没有完全磁盘访问权限时，说明一次（之后只留概览顶部的提示条）。
    var showAccessIntro = !FullDiskAccess.isGranted() && !UserDefaults.standard.bool(forKey: "accessIntroShown")

    // 重复文件（按需查找，比较耗 I/O）
    var duplicateGroups: [DuplicateGroup]?
    var duplicateProgress: Double?
    /// 勾选要删除的路径。
    var duplicateRemoval: Set<String> = []

    let home = NSHomeDirectory()
    let runner: ProcessRunner

    init() {
        runner = ProcessRunner(home: NSHomeDirectory())
        if let saved = UserDefaults.standard.stringArray(forKey: "projectRoots") {
            projectRoots = saved
        } else {
            projectRoots = ["Developer", "Projects", "code", "src", "workspace", "dev", "repos", "git", "GitHub"]
                .map { NSHomeDirectory() + "/" + $0 }
                .filter { FileManager.default.fileExists(atPath: $0) }
        }
        let savedThreshold = UserDefaults.standard.integer(forKey: "lowSpaceThresholdGB")
        lowSpaceThresholdGB = savedThreshold > 0 ? savedThreshold : 30
        let savedKeep = UserDefaults.standard.integer(forKey: "chatKeepDays")
        chatKeepDays = savedKeep > 0 ? savedKeep : 90
        autoClean = Self.loadAutoClean()
        UNUserNotificationCenter.current().delegate = notificationRouter
        notificationRouter.onOpen = { [weak self] target in self?.handleNotification(open: target) }
        updater.onFound = { [weak self] release in
            self?.notify(id: "update", open: "update",
                         title: L("DiskKeeper \(release.version.description) 已发布", "DiskKeeper \(release.version.description) is available"),
                         body: L("点这里查看更新内容。", "Click to see what’s new."))
        }
        refreshSpace()
        history = History().load().reversed()
    }

    /// 某个页面是否有内容可显示（没有就不在侧边栏出现）。
    func hasContent(_ section: SidebarSection) -> Bool {
        reports.contains { section.categories.contains($0.category) && (!$0.items.isEmpty || $0.status != .ok) }
    }

    // MARK: - 派生数据

    var allItems: [CleanItem] { reports.flatMap(\.items) }

    func cleanableBytes(in category: DiskKeeperCore.Category) -> Int64 {
        allItems.filter { $0.category == category && $0.isCleanable }.reduce(0) { $0 + $1.bytes }
    }

    func cleanableBytes(in categories: [DiskKeeperCore.Category]) -> Int64 {
        categories.reduce(0) { $0 + cleanableBytes(in: $1) }
    }

    func selectedItems(in categories: [DiskKeeperCore.Category]) -> [CleanItem] {
        allItems.filter { categories.contains($0.category) && selection.contains($0.id) && $0.isCleanable }
    }

    var safeItems: [CleanItem] { allItems.filter(\.selectedByDefault) }
    var safeBytes: Int64 { safeItems.reduce(0) { $0 + $1.bytes } }

    /// 能清、但要用户逐项确认的（谨慎 / 危险）。智能清理不碰，但概览要让人看见——
    /// 最近在用的构建产物往往才是大头，只显示"可安全释放"会让人以为没什么可清。
    var reviewItems: [CleanItem] { allItems.filter { $0.isCleanable && !$0.selectedByDefault } }
    var reviewBytes: Int64 { reviewItems.reduce(0) { $0 + $1.bytes } }

    /// 有开发者内容才显示开发者分组。
    var showsDeveloper: Bool {
        let developerCategories = Set(SidebarSection.developerSections.flatMap(\.categories))
        if reports.contains(where: { developerCategories.contains($0.category) && !$0.items.isEmpty }) { return true }
        return (composition?.bytes[.developer] ?? 0) > 2_000_000_000
    }

    // MARK: - 动作

    func refreshSpace() {
        space = try? DiskUsage.volumeSpace(at: home)
    }

    /// 规则扫描 + 磁盘构成，同时开始。
    func scan() {
        scanRules()
        measureComposition()
    }

    private var scanTask: Task<Void, Never>?
    private var scanGeneration = 0
    private var compositionGeneration = 0

    /// 重新扫描：正在扫的会被取消，结果以最新一次为准（清理后必须真的重扫，不能因为"正在扫"就跳过）。
    func scanRules() {
        scanTask?.cancel()
        scanGeneration += 1
        let generation = scanGeneration
        isScanning = true
        let started = Date()
        reports = []
        hasFullDiskAccess = FullDiskAccess.isGranted()
        var context = ScanContext(home: home, projectRoots: projectRoots, runner: runner,
                                  fullDiskAccess: hasFullDiskAccess)
        context.lastCleaned = History().lastCleanedByRule()
        let scanner = Scanner(rules: Catalog.defaultRules(chatKeepDays: chatKeepDays), context: context)
        let order = scanner.rules.map(\.id)
        scanTask = Task {
            for await report in scanner.reports() {
                guard generation == scanGeneration else { return }
                reports.append(report)
                reports.sort { (order.firstIndex(of: $0.ruleID) ?? 0) < (order.firstIndex(of: $1.ruleID) ?? 0) }
                selection.formUnion(report.items.filter(\.selectedByDefault).map(\.id))
            }
            guard generation == scanGeneration else { return }
            lastScanDuration = Date().timeIntervalSince(started)
            isScanning = false
            refreshSpace()
        }
    }

    // MARK: - 后台：每 10 分钟看一次空间，每小时记一个点，每天一次快照，低空间提醒

    func startBackgroundWork() {
        guard ticker == nil else { return }
        try? growthStore.prune()
        tick()
        updateGrowth()
        ticker = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(600))
                tick()
            }
        }
    }

    private func tick() {
        refreshSpace()
        guard let space else { return }
        let points = growthStore.spacePoints()
        if (points.last?.date).map({ Date().timeIntervalSince($0) >= 55 * 60 }) ?? true {
            try? growthStore.append(SpacePoint(date: Date(), available: space.availableForImportantUsage))
        }
        updateForecast()
        if !checkAutoClean() { checkLowSpace() }
        updater.checkIfDue()
        // 一天一次快照（窗口没开也做；量一次约一分钟，低优先级）
        if Growth.snapshotDue(growthStore.snapshots()) && compositionProgress == nil {
            measureComposition()
        }
    }

    func updateForecast() {
        let points = growthStore.spacePoints()
        if let first = points.first?.date { trackedDays = Date().timeIntervalSince(first) / 86400 }
        guard let available = space?.availableForImportantUsage else { return }
        forecast = Growth.forecast(points: points, available: available,
                                   threshold: Int64(lowSpaceThresholdGB) * 1_000_000_000,
                                   cleanups: History().load())
    }

    private func updateGrowth() {
        topGrowth = Growth.topGrowth(snapshots: growthStore.snapshots())
        updateForecast()
    }

    private func checkLowSpace() {
        guard let available = space?.availableForImportantUsage,
              available < Int64(lowSpaceThresholdGB) * 1_000_000_000 else { return }
        let last = UserDefaults.standard.double(forKey: "lastLowSpaceAlert")
        guard Date().timeIntervalSince1970 - last > 20 * 3600 else { return }
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "lastLowSpaceAlert")
        let safe = safeBytes
        notify(id: "lowSpace", open: safe > 0 ? "smartClean" : "overview",
               title: L("磁盘空间不足", "Your disk is almost full"),
               body: safe > 0
                   ? L("只剩 \(Bytes.format(available))。可以安全释放 \(Bytes.format(safe))，点这里查看。",
                       "Only \(Bytes.format(available)) left. \(Bytes.format(safe)) can be safely freed — click to review.")
                   : L("只剩 \(Bytes.format(available))。点这里看看是什么占了空间。",
                       "Only \(Bytes.format(available)) left. Click to see what’s using it."))
    }

    func findDuplicates() {
        guard duplicateProgress == nil else { return }
        duplicateProgress = 0
        let roots = DuplicateFinder.defaultRoots.map { home + "/" + $0 }
            .filter { hasFullDiskAccess || !ProtectedPaths.isProtected($0, home: home) }
        let throttle = ProgressThrottle()
        Task {
            let groups = await DuplicateFinder.find(roots: roots) { fraction in
                guard throttle.shouldReport(fraction) else { return }
                Task { @MainActor in self.duplicateProgress = max(self.duplicateProgress ?? 0, fraction) }
            }
            duplicateGroups = groups
            // 默认勾选每组里除保留那份以外的、删了真能省空间的副本。
            duplicateRemoval = Set(groups.flatMap { group in
                group.files.filter { $0.path != group.keeper && $0.freeableBytes > group.bytesPerFile / 2 }.map(\.path)
            })
            duplicateProgress = nil
        }
    }

    /// 勾 / 取消一个副本；不允许把一组全勾上。
    func toggleDuplicate(_ path: String, in group: DuplicateGroup) {
        if duplicateRemoval.contains(path) {
            duplicateRemoval.remove(path)
        } else {
            let alreadyRemoving = group.files.filter { duplicateRemoval.contains($0.path) }.count
            guard alreadyRemoving + 1 < group.files.count else { return }
            duplicateRemoval.insert(path)
        }
    }

    var duplicateRemovalBytes: Int64 {
        (duplicateGroups ?? []).flatMap(\.files).filter { duplicateRemoval.contains($0.path) }
            .reduce(0) { $0 + $1.freeableBytes }
    }

    func cleanDuplicates() {
        guard let groups = duplicateGroups,
              let items = try? DuplicateFinder.removalItems(groups: groups, removing: duplicateRemoval)
        else { return }
        clean(items)
    }

    /// 清理后把已删掉的文件从重复结果里拿掉。
    private func pruneDuplicates(after report: CleanReport) {
        let removed = Set(report.outcomes.filter { $0.succeeded && $0.ruleID == "duplicates" }
            .map { String($0.itemID.dropFirst("duplicates:".count)) })
        guard !removed.isEmpty, var groups = duplicateGroups else { return }
        for index in groups.indices { groups[index].files.removeAll { removed.contains($0.path) } }
        duplicateGroups = groups.filter { $0.files.count > 1 }
        duplicateRemoval.subtract(removed)
    }

    /// 只重扫某几条规则（比如改了聊天保留时间）。
    func rescan(rules: [any CleanRule]) {
        let ids = Set(rules.map(\.id))
        let context = ScanContext(home: home, projectRoots: projectRoots, runner: runner,
                                  fullDiskAccess: hasFullDiskAccess)
        let scanner = Scanner(rules: rules, context: context)
        Task {
            let fresh = await scanner.scanAll()
            let staleItemIDs = reports.filter { ids.contains($0.ruleID) }.flatMap(\.items).map(\.id)
            selection.subtract(staleItemIDs)
            for report in fresh {
                if let index = reports.firstIndex(where: { $0.ruleID == report.ruleID }) {
                    reports[index] = report
                } else {
                    reports.append(report)
                }
                selection.formUnion(report.items.filter(\.selectedByDefault).map(\.id))
            }
        }
    }

    func measureComposition() {
        compositionGeneration += 1
        let generation = compositionGeneration
        compositionProgress = 0
        let roots = projectRoots
        let home = self.home
        let fullDiskAccess = hasFullDiskAccess
        let throttle = ProgressThrottle()
        Task {
            let result = await DiskComposition.measure(home: home, projectRoots: roots,
                                                       fullDiskAccess: fullDiskAccess) { fraction in
                guard throttle.shouldReport(fraction) else { return }
                Task { @MainActor in
                    guard generation == self.compositionGeneration else { return }
                    self.compositionProgress = max(self.compositionProgress ?? 0, fraction)
                }
            }
            guard generation == compositionGeneration else { return }
            composition = result
            compositionProgress = nil
            space = result.space
            if Growth.snapshotDue(growthStore.snapshots()) {
                try? growthStore.append(CompositionSnapshot(result))
            }
            updateGrowth()
        }
    }

    func toggle(_ item: CleanItem) {
        guard item.isCleanable else { return }
        if selection.contains(item.id) { selection.remove(item.id) } else { selection.insert(item.id) }
    }

    func setSelection(_ items: [CleanItem], selected: Bool) {
        for item in items where item.isCleanable {
            if selected { selection.insert(item.id) } else { selection.remove(item.id) }
        }
    }

    /// 只清当前页面（这些分类）里选中的项。
    func cleanSelected(in categories: [DiskKeeperCore.Category]) {
        clean(selectedItems(in: categories))
    }

    func clean(_ items: [CleanItem]) {
        guard !items.isEmpty, !isCleaning else { return }
        isCleaning = true
        lastCleanReport = nil
        refreshSpace()
        availableBeforeClean = space?.availableForImportantUsage
        let cleaner = Cleaner(home: home, runner: runner)
        Task {
            let report = await cleaner.clean(items) { event in
                if case .started(let item, let index, let total) = event {
                    Task { @MainActor in self.cleanProgress = (index, total, item.title.current) }
                }
            }
            try? History().append(report)
            history.insert(report, at: 0)
            lastCleanReport = report
            cleanProgress = nil
            isCleaning = false
            let done = Set(report.outcomes.filter(\.succeeded).map(\.itemID))
            selection.subtract(done)
            for index in reports.indices { reports[index].items.removeAll { done.contains($0.id) } }
            pruneDuplicates(after: report)
            refreshSpace()
            showCelebration = true
            // 清理完重新扫，界面反映真实状态。
            scan()
        }
    }
}

/// 进度回调来自后台线程，每涨 1% 才往主线程报一次。
private final class ProgressThrottle: @unchecked Sendable {
    private let lock = NSLock()
    private var last = -1
    func shouldReport(_ fraction: Double) -> Bool {
        let percent = Int(fraction * 100)
        return lock.withLock {
            guard percent > last else { return false }
            last = percent
            return true
        }
    }
}
