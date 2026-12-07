#if SETAPP
import Setapp
#endif

/// Setapp 版才有的调用；普通构建里都是空操作。框架在 macOS 上自动初始化，不用 start()。
enum SetappSupport {
    /// 启动后：更新过的话弹 Setapp 的更新说明窗口。
    @MainActor static func didFinishLaunching() {
        #if SETAPP
        SetappManager.shared.showReleaseNotesWindowIfNeeded()
        #endif
    }

    /// 菜单栏面板打开时：菜单栏 App 要手动报一次使用，Setapp 按使用量分成。
    @MainActor static func userInteracted() {
        #if SETAPP
        SetappManager.shared.reportUsageEvent(.userInteraction)
        #endif
    }
}
