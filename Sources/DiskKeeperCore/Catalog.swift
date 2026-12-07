import Foundation

/// 默认规则表。顺序 = 界面里的展示顺序。
public enum Catalog {
    public static func defaultRules(chatKeepDays: Int = 90) -> [any CleanRule] {
        [
            // 大众模块
            SystemDataRule(),
        ] + ChatAppRule.all(keepDays: chatKeepDays) + [
            InstallersRule(),
            LargeFilesRule(),
            DeviceBackupRule(),

            // 开发者模块
            ProjectArtifactsRule(),

            // Xcode
            PathRule(id: "xcode.derivedData", category: .xcode, title: LText("DerivedData", "DerivedData"),
                     paths: ["Library/Developer/Xcode/DerivedData"], mode: .eachChild,
                     note: LText("Xcode 编译中间产物；下次编译会重新生成，首次会慢一些",
                                 "Xcode build intermediates; regenerated on the next (slower) build")),
            PathRule(id: "xcode.archives", category: .xcode, title: LText("Archives 归档", "Archives"),
                     paths: ["Library/Developer/Xcode/Archives"], mode: .eachChild, risk: .caution,
                     note: LText("删了就不能再用这个归档导出 / 符号化崩溃日志",
                                 "You can no longer export from or symbolicate with these archives")),
            DeviceSupportRule(),
            PathRule(id: "xcode.previews", category: .xcode, title: LText("SwiftUI 预览", "SwiftUI Previews"),
                     paths: ["Library/Developer/Xcode/UserData/Previews"],
                     note: LText("预览用的模拟器数据，下次预览自动重建", "Preview simulator data; rebuilt on the next preview")),
            PathRule(id: "xcode.docCache", category: .xcode, title: LText("文档缓存", "Documentation cache"),
                     paths: ["Library/Developer/Xcode/DocumentationCache"],
                     note: LText("自动重建", "Rebuilt automatically")),

            // 模拟器
            SimulatorRule(),
            PathRule(id: "simulators.caches", category: .simulators, title: LText("模拟器缓存", "Simulator caches"),
                     paths: ["Library/Developer/CoreSimulator/Caches"],
                     note: LText("自动重建", "Rebuilt automatically")),

            DockerRule(),

            // 包管理缓存
            HomebrewRule(),
            PnpmRule(),
            PathRule(id: "caches.npm", category: .packageCaches, title: LText("npm 缓存", "npm cache"),
                     paths: [".npm/_cacache"], note: LText("下次安装时重新下载", "Re-downloaded on next install")),
            PathRule(id: "caches.yarn", category: .packageCaches, title: LText("Yarn 缓存", "Yarn cache"),
                     paths: ["Library/Caches/Yarn"], note: LText("下次安装时重新下载", "Re-downloaded on next install")),
            PathRule(id: "caches.bun", category: .packageCaches, title: LText("Bun 缓存", "Bun cache"),
                     paths: [".bun/install/cache"], note: LText("下次安装时重新下载", "Re-downloaded on next install")),
            PathRule(id: "caches.goBuild", category: .packageCaches, title: LText("Go 编译缓存", "Go build cache"),
                     paths: ["Library/Caches/go-build"], note: LText("下次编译会慢一些", "Next build is slower")),
            PathRule(id: "caches.goMod", category: .packageCaches, title: LText("Go 模块缓存", "Go module cache"),
                     paths: ["go/pkg/mod"], risk: .caution,
                     note: LText("所有 Go 项目的依赖要重新下载", "All Go dependencies must be re-downloaded")),
            PathRule(id: "caches.cargo", category: .packageCaches, title: LText("Cargo 缓存", "Cargo cache"),
                     paths: [".cargo/registry/cache", ".cargo/registry/src", ".cargo/git/checkouts"],
                     note: LText("下次编译时重新下载依赖", "Dependencies re-downloaded on next build")),
            PathRule(id: "caches.gradle", category: .packageCaches, title: LText("Gradle 缓存", "Gradle caches"),
                     paths: [".gradle/caches"], note: LText("下次构建时重新下载", "Re-downloaded on next build")),
            PathRule(id: "caches.gradleWrapper", category: .packageCaches,
                     title: LText("Gradle 发行包", "Gradle distributions"), paths: [".gradle/wrapper/dists"],
                     risk: .caution, note: LText("每个 Gradle 版本要重新下载（约 150MB）", "Each Gradle version is re-downloaded (~150MB)")),
            PathRule(id: "caches.pip", category: .packageCaches, title: LText("pip 缓存", "pip cache"),
                     paths: ["Library/Caches/pip"], note: LText("下次安装时重新下载", "Re-downloaded on next install")),
            PathRule(id: "caches.uv", category: .packageCaches, title: LText("uv 缓存", "uv cache"),
                     paths: [".cache/uv"], note: LText("下次安装时重新下载", "Re-downloaded on next install")),
            PathRule(id: "caches.preCommit", category: .packageCaches, title: LText("pre-commit 环境", "pre-commit environments"),
                     paths: [".cache/pre-commit"], note: LText("下次提交时重新安装钩子环境", "Hook environments reinstall on next commit")),
            PathRule(id: "caches.cocoapods", category: .packageCaches, title: LText("CocoaPods 缓存", "CocoaPods cache"),
                     paths: ["Library/Caches/CocoaPods"], note: LText("下次 pod install 重新下载", "Re-downloaded on next pod install")),
            PathRule(id: "caches.playwright", category: .packageCaches, title: LText("Playwright 浏览器", "Playwright browsers"),
                     paths: ["Library/Caches/ms-playwright", "Library/Caches/ms-playwright-mcp"], risk: .caution,
                     note: LText("要用时得重新 playwright install", "Run playwright install again when needed")),

            // 系统与应用缓存
            PathRule(id: "system.appCaches", category: .systemCaches, title: LText("应用缓存", "App caches"),
                     paths: ["Library/Caches"], mode: .eachChild,
                     note: LText("应用会按需重建；正在运行的应用最好先退出", "Apps rebuild them; quit running apps first for best results"), claims: false),
            PathRule(id: "system.dotCache", category: .systemCaches, title: LText("命令行工具缓存（~/.cache）", "CLI tool caches (~/.cache)"),
                     paths: [".cache"], mode: .eachChild, risk: .caution,
                     note: LText("各种命令行工具的缓存，可能包括下载的模型 / 运行时", "Caches of CLI tools; may include downloaded models / runtimes"), claims: false),
            PathRule(id: "system.logs", category: .systemCaches, title: LText("日志", "Logs"),
                     paths: ["Library/Logs"], mode: .contents,
                     note: LText("只影响排查历史问题", "Only matters when investigating past problems"), claims: false),
            PathRule(id: "system.trash", category: .systemCaches, title: LText("废纸篓", "Trash"),
                     paths: [".Trash"], mode: .contents, risk: .caution,
                     note: LText("清空后无法找回", "Cannot be recovered after emptying"), claims: false),
        ]
    }
}
