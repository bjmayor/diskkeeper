# DiskKeeper 磁盘管家

[English](#english) · 中文

Mac 磁盘清理工具，只做一件事：**让磁盘别再满**。看清空间去哪了、哪些能安全删、照现在的速度几天后会满，还能在空间不足时自动清理可重建的缓存。

SwiftUI 原生应用，macOS 15+，Apple 芯片和 Intel 通用。界面 10 种语言（跟随系统）。

![概览](docs/screenshots/overview.png)

## 下载

到 [Releases](https://github.com/bjmayor/diskkeeper/releases) 下载 `DiskKeeper-<版本>-macos-universal.dmg`，打开后把 DiskKeeper 拖进"应用程序"。已用 Developer ID 签名并经苹果公证，可以直接打开。

也可以用 Homebrew：

```bash
brew trust bjmayor/tap   # 新版 Homebrew 默认不加载第三方 tap，先信任一次
brew install --cask bjmayor/tap/diskkeeper
```

（发新版后记得更新 [bjmayor/homebrew-tap](https://github.com/bjmayor/homebrew-tap) 里 `Casks/diskkeeper.rb` 的版本号和 sha256。）

## 功能

- **磁盘构成环形图**：应用、应用数据、聊天、媒体、文稿、开发、缓存、其他、系统数据，一眼看出空间去哪了。
- **增长追踪与预测**：每小时记录可用空间、每天记录各目录大小。攒够 3 天数据后告诉你"按现在的速度约 N 天后低于 30 GB""本周涨得最多的是哪个目录"。
- **智能清理**：把所有"安全"项（能自动重建的缓存、日志等）列出来，按分类勾选，一键清理，完成后显示实际释放了多少。
- **系统数据讲清楚**：交换文件、macOS 自身、本地快照、应用临时文件分别多大，不再是一团说不清的"系统数据"。
- **聊天文件**：微信 4.x、QQ NT、飞书、Telegram。图片 / 视频 / 文件只删 N 个月以前的（1/3/6/12 个月可选），聊天记录数据库不碰。
- **大文件与安装包**：≥500 MB 的文件、dmg / pkg / ipsw、旧的 macOS 安装器，移到废纸篓。
- **重复文件**：按大小 → 头尾哈希 → 全文 SHA-256 找出完全相同的文件；每组至少保留一份；APFS 克隆会标出"删了也不省空间"。
- **iPhone 备份**、**应用缓存与日志**。
- **开发者模块**（只在检测到时出现）：项目构建产物（node_modules、target、.build、DerivedData 等，只认带标记文件且没被 git 跟踪的；正在开发的 Rust 项目会单独找出版本号 / 依赖变化后留下、已经没人用的旧构建副本）、Xcode、模拟器、Docker（卷 / 镜像归属到 compose 项目，正在用的只展示不清）、Homebrew / npm / pnpm / Cargo / Go / Gradle / pip / uv 等缓存。
- **菜单栏常驻**：显示剩余空间，面板里有预测、本周增长和一键清理，顺带看一眼 CPU、负载、内存和交换空间（机器卡但 CPU 不高时，看负载和交换）；空间不足时提醒（每天最多一次）。
- **自动清理**（默认关闭）：空间低于阈值时或每周一次，只清"安全"级的可重建缓存；正在运行的应用的缓存会跳过；可选"先通知我确认"。
- **检查更新**：菜单「DiskKeeper → 检查更新…」，另外每天自动查一次（设置里可关）。有新版只提醒并给出下载页（Homebrew 安装的提示 `brew upgrade --cask diskkeeper`），不会自动下载安装。

## 安全

这是会删文件的工具，所以规则很保守：

- 每一项清理前都重新检查：必须在你的用户目录里、不是受保护目录、符号链接不能逃出用户目录、不是 git 仓库根目录。
- 风险分三级：**安全**（可重建，默认勾选）、**谨慎**（要重新下载很久 / 最近在用 / 归档，默认不勾）、**危险**（可能有你的数据，如 Docker 具名卷）。危险项和正在使用的 Docker 卷、正在运行的模拟器只展示不清理。**自动清理只碰安全项**。
- 大文件、重复文件、安装包是移到废纸篓，不是直接删除。
- 每次清理都写历史（`~/Library/Application Support/DiskKeeper/`），记录预计和实际释放的空间。
- 没给"完全磁盘访问权限"时，受保护的位置一律不读，所以不会连续弹权限框。给了权限能看到更多（如废纸篓、部分系统数据）。
- 唯一的联网是检查更新：向 GitHub 查询最新的版本号（`api.github.com`），不发送任何磁盘数据或个人信息；设置里可以关掉自动检查。

尽管如此，本软件**按现状提供，不附带任何担保**（见 [LICENSE](LICENSE)）。清理前请看一眼列表。

## 从源码构建

需要 Xcode 26（Swift 6.2）。

```bash
make test        # 运行测试
make app         # 打包 build/DiskKeeper.app（钥匙串里有 Developer ID 证书就用它签名，否则 ad-hoc）
make install     # 装到 /Applications
make release     # 通用版 dmg（配了公证凭据就公证，见 scripts/package.sh）
make dk          # 调试用命令行工具：.build/release/dk scan | clean | composition | auto
```

改了界面文字后运行 `make l10n`，再到 `l10n/<语言>.json` 补译文。

## 文档

- [设计](docs/plans/2026-12-07-diskkeeper-design.md)、[架构决策](docs/adr/)、[开发状态](docs/HANDOFF.md)

## 许可

MIT

---

## English

DiskKeeper is a native macOS disk cleaner with one goal: **keep your disk from filling up**. It shows where your space went and what is safe to delete, and predicts how many days are left at your current pace. It can also clean rebuildable caches automatically when space runs low.

SwiftUI, macOS 15+, universal (Apple silicon + Intel). The UI is available in 10 languages and follows your system language.

### Download

Get `DiskKeeper-<version>-macos-universal.dmg` from [Releases](https://github.com/bjmayor/diskkeeper/releases) and drag DiskKeeper into Applications. It is signed with Developer ID and notarized by Apple.

Or with Homebrew:

```bash
brew trust bjmayor/tap   # recent Homebrew refuses untrusted third-party taps
brew install --cask bjmayor/tap/diskkeeper
```

### Features

- **Disk composition ring**: apps, app data, chat apps, media, documents, developer files, caches, other, and system data.
- **Growth tracking & forecast**: records free space every hour and folder sizes once a day. After 3 days it tells you "below 30 GB in about N days" and which folders grew the most this week.
- **Smart Clean**: every *safe* item (caches and logs that rebuild themselves), grouped by category, cleaned with one click. It then shows how much space was actually freed.
- **System Data explained**: swap, macOS itself, local snapshots and app temp files, each shown separately instead of one opaque number.
- **Chat apps**: WeChat 4.x, QQ NT, Lark/Feishu and Telegram. It only removes photos, videos and files older than N months, and never touches your message databases.
- **Large files & installers** (moved to the Trash), **duplicate files** (byte-identical; at least one copy is always kept; APFS clones are flagged), **iPhone backups**, **app caches & logs**.
- **Developer module** (shown only when detected):
  - project build artifacts, matched only next to their marker file and skipped if tracked by git;
  - for Rust projects still in use, stale build copies left behind by version or dependency changes (no current build uses them);
  - Xcode and simulators;
  - Docker, with volumes and images attributed to their compose projects; anything in use is shown but never cleaned;
  - Homebrew, npm, pnpm, Cargo, Go, Gradle, pip and uv caches.
- **Menu bar**: shows free space, the forecast, this week's growth and one-click cleaning, plus a glance at CPU, load, memory and swap (when the Mac feels slow but CPU looks fine, check load and swap). Low-space alerts come at most once a day.
- **Automatic cleanup** (off by default): runs when space drops below your threshold, or weekly. It only cleans *safe* rebuildable caches, skips caches of running apps, and can notify you first.
- **Update check**: *DiskKeeper → Check for Updates…*, plus an automatic daily check (can be turned off in Settings). New versions are announced with a link to the download page (or `brew upgrade --cask diskkeeper` for Homebrew installs); nothing is downloaded or installed automatically.

### Safety

- Every item is re-checked right before it is cleaned. It must be inside your home folder, must not be a protected folder, must not be reached through a symlink that leads outside home, and must not be a git repository root.
- Items have three risk levels: safe, caution and danger. Danger items, Docker volumes in use and running simulators are never cleaned. **Automatic cleanup only touches safe items.**
- Large files, duplicates and installers go to the Trash; nothing in those modules is permanently deleted.
- Every run is logged in `~/Library/Application Support/DiskKeeper/`.
- Without Full Disk Access, protected locations are skipped entirely, so you won't get a storm of permission prompts.
- The only network access is the update check: it asks GitHub (`api.github.com`) for the latest version number and sends no disk data or personal information. The automatic check can be turned off in Settings.

Provided **as is, without warranty** (see [LICENSE](LICENSE)). Please glance at the list before cleaning.

### Build from source

Requires Xcode 26 (Swift 6.2). Run `make test`, `make app`, `make install` or `make release`. Details are in the Chinese section above.

### License

MIT
