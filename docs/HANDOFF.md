# HANDOFF

开发状态和接手须知。按时间倒序；"没验证的"要照实写。

## 现状（v0.1.0，2026-12-07 开源）

- **方向**：作者自用为主，开源（MIT）在 GitHub 发布，Releases 里放签名 + 公证的通用版 dmg。上架 Setapp 暂停（Setapp 只接受申请制入驻，见 ADR 0004；Setapp 构建保留，`make setapp`）。
- **功能**：概览（磁盘构成环形图、增长预测、智能清理）、系统数据说明、聊天文件（微信 4.x / QQ NT / 飞书 / Telegram）、大文件与安装包、重复文件、iPhone 备份、缓存；开发者模块（项目构建产物、Xcode、模拟器、Docker、包管理缓存）只在检测到时出现。菜单栏常驻（面板里附带只读的 CPU / 负载 / 内存 / 交换空间，ADR 0008、0010）、低空间提醒、开机启动、自动清理（ADR 0005）、检查更新（ADR 0009）。10 种界面语言（`l10n/`）。
- 测试：`make test`（136 个）。CI：`.github/workflows/ci.yml`；发布：推 `v*` 标签，`.github/workflows/release.yml` 签名 + 公证 + 建 Release。

## 没验证的

- 只在作者一台 Mac（Apple 芯片、macOS 26）上用过；Intel、macOS 15、深色模式、德语以外的语言都没实际看过。
- 真机执行过的清理：开发者缓存 / 项目产物 / Docker 构建缓存 / 模拟器（`dk clean --safe`）、智能清理、移到废纸篓。**没在真实数据上跑过**：聊天文件、大文件、重复文件、iPhone 备份的删除；自动清理（只用 `dk auto` 看过会清什么）；通知点击跳转；菜单栏面板。
- 授予完全磁盘访问权限后要重开 App 才生效，这个流程没走过。
- 钉钉、企业微信、WhatsApp 的路径没核对，没做；微信 3.x 旧目录结构不支持。
- 翻译是 AI 生成的，没请母语者看过。
- 增长预测改成"扣除有记录的清理 + 最小二乘斜率"（2026-12-10）：用作者 3 天的真实记录回算是 46 GB/天，和手算净消耗一致（旧算法"只看下降段"算出 111 GB/天，swap 波动的回升段被丢掉）。没记录的清理（Finder 手动删、清空废纸篓）会让速度偏低。
- Cargo 过期构建单元（ADR 0007，2026-12-11）：在一个真实 Rust 项目的副本里模拟版本号升级，判定过期的 5 个单元删掉后 `cargo build` 0 个重编；真实 target（刚编过）判定 0 个过期。**还没通过 App / `dk clean` 在真实项目上删过**；只认 cargo 1.100 新布局。
- 菜单栏面板的 CPU / 内存（ADR 0008，2026-12-12）：`dk load` 的读数和 `top`、`vm_stat` 手算对得上（CPU 17% vs 18%，内存差 0.1 GB 内属实时波动）。**面板 UI 只编译过，没在 App 里打开看过**；关面板后 `.task` 是否真的停止采样也没确认。
- 菜单栏面板的负载和交换空间（ADR 0010，2026-12-18）：`dk load` 的读数和 `sysctl vm.loadavg`、`sysctl vm.swapusage`、`uptime` 同一时刻对得上（交换已用按 1024 换算一致）。**面板 UI 只编译过，没在 App 里打开看过**（折线、颜色、小字一行在面板宽度里是否挤）。**"偏高 / 很高"的分档（负载每核 1× / 2×，交换占物理内存 15% / 30%）是经验值**，只在一台 14 核 / 36 GB 的机器上对过，换机型、内存大小后是否合适没验证；8 GB 的机器会不会常年黄 / 红也没看过。
- 检查更新（ADR 0009，2026-12-12）：`dk update` 对真实 GitHub 接口跑过（`--current 0.1.3` 报有新版 0.1.4，`--current 0.1.4` 报已是最新）；release 工作流生成更新说明的脚本在本地对 v0.1.4 演练过。**App 里的菜单项、设置、弹窗、通知、菜单栏面板那一行都只编译过，没打开看过**；Homebrew 安装的提示分支没在装了 cask 的机器上走过；新的 release 正文格式要等下一次推标签才生效（v0.1.4 及以前的 Release 没有变更列表，弹窗里就不显示）。
- Setapp 构建（`DISKKEEPER_SETAPP=1 swift build --scratch-path .build-setapp`，debug）在改动前就编不过：`SetappSupport.swift` 找不到 `SetappManager`。`make setapp`（release 通用构建）没试，检查更新在 Setapp 版里用 `#if SETAPP` 整个关掉。
- 概览横幅新加的"另有 X 需要你确认 · 最大：…"提示只编译过，没在 App 里看过实际效果。

## 接手须知（踩过的坑）

- **签名要稳定**：ad-hoc 签名每次构建都变，macOS 会把它当新 App 反复问权限。`make app` 默认用钥匙串里的 Developer ID 证书。
- **不要碰受保护目录**：没完全磁盘访问权限时，扫描逐个读受保护位置会每处弹一次框，而且框没点之前读操作卡住。`ProtectedPaths` + `ScanContext.fullDiskAccess` 让这些位置在没权限时一律不读。
- **阻塞 IO 不能放在 Swift 协作线程池**：fts / 哈希走 `offload`（GCD），否则扫描会拖住整个 App。
- **清理后必须真的重扫**：扫描可被取消重启（代号丢弃过期结果），已清项先从界面移除；"已经不存在"算成功 + 警告。
- Docker 构建缓存要排除 `Shared` 条目，否则重复计算；svn 工作副本里的 build/ 也要查是否被跟踪。
- 移到废纸篓的不会立刻释放空间；庆祝页单独显示（`CleanReport.trashedBytes`）。
- cargo 不会删旧的 hash 目录：版本号、依赖、feature、编译器一变，`target/<profile>/build/<crate>/` 下就多一份（改源码不会），天天发版的项目一天能攒几十 GB。ADR 0007 把其中没人用的单独列成安全项。调试：`dk cargo-stale <target> [--min-age 秒]` 只列不删。
- **版本号来自 git 标签**：`make app` / `scripts/package.sh` 默认取最近的 `v*` 标签写进 Info.plist（Release 工作流用推的标签），`packaging/Info.plist` 里的版本号只是没有标签时的后备。检查更新靠它和 GitHub 最新版比较。
- **Release 正文格式和 App 绑定**：工作流把上个标签以来的提交标题写在最前面，单独一行 `---` 之后是 `.github/release-notes.md`；App 只显示 `---` 之前的部分（`UpdateCheck.changes`）。手动编辑 Release 正文时保留这个分隔线。
- 要截图别反复启动 App 抢焦点：`open -g` 打开，用 CGWindowList 取窗口号，`screencapture -l<窗口号>`。

## 下一步

1. 作者日常使用，攒增长数据；实测一次自动清理和通知点击。
2. 在另一台 Mac（最好 Intel / macOS 15）上装 Release 的 dmg 走一遍。
3. 用户反馈来的新规则（钉钉、企业微信、WhatsApp 等），按 CLAUDE.md 的规则加测试。
