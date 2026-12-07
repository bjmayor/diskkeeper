# HANDOFF

开发状态和接手须知。按时间倒序；"没验证的"要照实写。

## 现状（v0.1.0，2026-12-07 开源）

- **方向**：作者自用为主，开源（MIT）在 GitHub 发布，Releases 里放签名 + 公证的通用版 dmg。上架 Setapp 暂停（Setapp 只接受申请制入驻，见 ADR 0004；Setapp 构建保留，`make setapp`）。
- **功能**：概览（磁盘构成环形图、增长预测、智能清理）、系统数据说明、聊天文件（微信 4.x / QQ NT / 飞书 / Telegram）、大文件与安装包、重复文件、iPhone 备份、缓存；开发者模块（项目构建产物、Xcode、模拟器、Docker、包管理缓存）只在检测到时出现。菜单栏常驻、低空间提醒、开机启动、自动清理（ADR 0005）。10 种界面语言（`l10n/`）。
- 测试：`make test`（94 个）。CI：`.github/workflows/ci.yml`；发布：推 `v*` 标签，`.github/workflows/release.yml` 签名 + 公证 + 建 Release。

## 没验证的

- 只在作者一台 Mac（Apple 芯片、macOS 26）上用过；Intel、macOS 15、深色模式、德语以外的语言都没实际看过。
- 真机执行过的清理：开发者缓存 / 项目产物 / Docker 构建缓存 / 模拟器（`dk clean --safe`）、智能清理、移到废纸篓。**没在真实数据上跑过**：聊天文件、大文件、重复文件、iPhone 备份的删除；自动清理（只用 `dk auto` 看过会清什么）；通知点击跳转；菜单栏面板。
- 授予完全磁盘访问权限后要重开 App 才生效，这个流程没走过。
- 钉钉、企业微信、WhatsApp 的路径没核对，没做；微信 3.x 旧目录结构不支持。
- 翻译是 AI 生成的，没请母语者看过。

## 接手须知（踩过的坑）

- **签名要稳定**：ad-hoc 签名每次构建都变，macOS 会把它当新 App 反复问权限。`make app` 默认用钥匙串里的 Developer ID 证书。
- **不要碰受保护目录**：没完全磁盘访问权限时，扫描逐个读受保护位置会每处弹一次框，而且框没点之前读操作卡住。`ProtectedPaths` + `ScanContext.fullDiskAccess` 让这些位置在没权限时一律不读。
- **阻塞 IO 不能放在 Swift 协作线程池**：fts / 哈希走 `offload`（GCD），否则扫描会拖住整个 App。
- **清理后必须真的重扫**：扫描可被取消重启（代号丢弃过期结果），已清项先从界面移除；"已经不存在"算成功 + 警告。
- Docker 构建缓存要排除 `Shared` 条目，否则重复计算；svn 工作副本里的 build/ 也要查是否被跟踪。
- 移到废纸篓的不会立刻释放空间；庆祝页单独显示（`CleanReport.trashedBytes`）。
- 要截图别反复启动 App 抢焦点：`open -g` 打开，用 CGWindowList 取窗口号，`screencapture -l<窗口号>`。

## 下一步

1. 作者日常使用，攒增长数据；实测一次自动清理和通知点击。
2. 在另一台 Mac（最好 Intel / macOS 15）上装 Release 的 dmg 走一遍。
3. 用户反馈来的新规则（钉钉、企业微信、WhatsApp 等），按 CLAUDE.md 的规则加测试。
