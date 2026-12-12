# 0009 检查更新：只查 GitHub Releases 并提醒，不自动安装

日期：2026-12-12 · 状态：已采纳（用户选了轻量方案）。

## 背景
App 通过 GitHub Releases（dmg）和 Homebrew cask 发布，已经发到 v0.1.4，但装了的人不知道有新版。备选：

- **Sparkle**：下载、校验、替换、重启全自动。代价是 EdDSA 密钥进 Secrets、发布时生成并托管 appcast、打包时嵌入并签名 Sparkle.framework（现在是纯 SwiftPM + 手工拼 .app）、改 package.sh 和 release.yml，而且只有在 CI 上才能完整验证。Homebrew 装的 App 被 Sparkle 替换后 brew 的记录会对不上。
- **轻量检查**：查 GitHub API 的最新正式版，有新版提示用户去下载。零依赖。

## 决定
- 采用轻量检查。Core 的 `UpdateCheck` 只做纯逻辑（解析 `/repos/bjmayor/diskkeeper/releases/latest`、比较版本号、判断何时检查 / 是否提醒、提取更新说明），网络请求由调用方注入，测试用手写的 fixture（按真实格式）。
- 入口：应用菜单「检查更新…」（结果一律弹窗）；设置里的「自动检查更新（每天一次）」默认开，后台每 10 分钟的 tick 里到点才真的发请求；失败不打扰，一小时后再试。
- 自动检查发现新版：发一条通知（每个版本只发一次），菜单栏面板底部显示「新版本 X 可用」；用户选了「跳过这个版本」的不再显示，手动检查不受影响。
- 弹窗：更新内容 + 「下载」（打开 Release 页）/「以后再说」/「跳过这个版本」。检测到 Homebrew cask（`/opt/homebrew/Caskroom/diskkeeper` 或 `/usr/local/…`）时改成提示并拷贝 `brew upgrade --cask diskkeeper`。
- 不自动下载、不替换 App。
- Setapp 版（ADR 0004）不允许自带更新器，`#if SETAPP` 整个关掉；没有 bundle 版本号（`swift run`）时也不检查。
- 更新说明：Release 工作流把上个标签以来的提交标题写在正文最前面，单独一行 `---` 后接固定的安装说明，App 只显示 `---` 之前的部分。
- 版本号：`make app` / `package.sh` 默认取最近的 `v*` 标签，避免本机构建一直是 Info.plist 里过时的版本号而被反复提示。

## 影响
- App 第一次有网络请求（只发 `User-Agent: DiskKeeper/<版本>`，不带任何磁盘数据）。README 的"安全"一节写明了，设置里可关。
- GitHub 匿名接口限额每 IP 每小时 60 次，每天一次绰绰有余；超限时解析失败，按失败处理。
- 以后要做自动安装再评估 Sparkle，另写 ADR。
- 调试：`dk update [--current 版本]` 查一次真实接口。
