import AppKit
import DiskKeeperCore
import SwiftUI

@main
struct DiskKeeperApp: App {
    @State private var model = AppModel()
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    var body: some Scene {
        WindowGroup(L("磁盘管家", "DiskKeeper"), id: "main") {
            ContentView()
                .environment(model)
                .frame(minWidth: 860, minHeight: 560)
                .task { if model.reports.isEmpty { model.scan() } }
        }
        .commands {
            if Updater.isSupported {
                CommandGroup(after: .appInfo) {
                    Button(L("检查更新…", "Check for Updates…")) { model.updater.checkNow() }
                        .disabled(model.updater.isChecking)
                }
            }
            CommandGroup(after: .newItem) {
                Button(L("重新扫描", "Rescan")) { model.scan() }
                    .keyboardShortcut("r")
                    .disabled(model.isScanning || model.isCleaning)
            }
        }

        MenuBarExtra {
            MenuBarPanel().environment(model)
        } label: {
            MenuBarLabel().environment(model)
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView()
                .environment(model)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
        SetappSupport.didFinishLaunching()
        // 主窗口关掉后留在菜单栏，不占 Dock。
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: .main) { note in
            let closing = note.object as? NSWindow
            MainActor.assumeIsolated {   // queue: .main
                let others = NSApp.windows.filter { $0 !== closing && $0.isVisible && $0.canBecomeMain }
                if others.isEmpty { NSApp.setActivationPolicy(.accessory) }
            }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// 点 Dock 图标 / 再次打开时把窗口叫回来。
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { NSApp.setActivationPolicy(.regular) }
        return true
    }
}
