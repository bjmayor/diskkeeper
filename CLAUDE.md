# CLAUDE.md — DiskKeeper 磁盘管家

macOS 磁盘清理工具，只做磁盘清理（菜单栏面板附带只读的 CPU / 负载 / 内存 / 交换空间读数，ADR 0008、0010；唯一的联网是检查更新，ADR 0009）。作者自用为主，**开源（MIT），GitHub Releases 发签名 + 公证版**（ADR 0006；不上 Mac App Store、不开沙盒见 ADR 0002；Setapp 构建保留但暂停，ADR 0004），**面向所有 Mac 用户，开发者是一个模块**（ADR 0003）。
**先读 `docs/HANDOFF.md`（现状、没验证的、下一步）**，设计在 `docs/plans/2026-12-07-diskkeeper-design.md`（含竞品与差异化），阶段 1 计划在 `docs/plans/2026-12-07-stage1-core.md`。

## 约定

- 中文交流、写文档和注释；代码标识符、提交信息用英文。界面中英双语：文字一律 `LText("中文", "English")`，跟系统语言走。
- 每个架构决策写一篇 ADR（`docs/adr/`），下一个编号 **0011**。
- **不夸大验证状态**：没在真机上跑过的清理动作照实写进 HANDOFF。
- **仓库是公开的**：文档、测试、提交信息里不要写作者机器上的真实路径、项目名、账号目录、磁盘数据。

## 硬规则（安全）

- 所有删除 / 移废纸篓必须经过 `Cleaner`，`Cleaner` 每项执行前再校验 `SafetyPolicy`（home 内、深度 ≥2、不是受保护目录、父路径符号链接不逃出 home、不是 git 仓库根）和规则的 `Guard`。**不要绕过，也不要放宽 `SafetyPolicy` 而不加测试。**
- 外部命令一律走 `CommandRunner`；测试用 `FakeRunner`，**测试里绝不真跑 docker / simctl / brew 的清理命令**。
- 风险等级：可重建缓存 = 安全（默认勾）；要重新下载很久 / 最近在用 / 归档 = 谨慎；可能有用户数据（Docker 具名卷等）= 危险。**自动清理只碰安全项**（`AutoClean.eligible`，ADR 0005），改它必须加测试。
- 正在被容器使用的 Docker 卷、正在运行的模拟器只展示（`action == nil`），不提供清理。
- 项目产物只认"目录名 + 旁边的标记文件"组合，且被 git / svn 跟踪的跳过；新加产物类型必须带标记文件和测试。
- 在作者本机真删东西前，先 `dk scan` 给用户看清单并得到确认。

## 常用命令

```bash
make test            # swift test（Core 全部测试）
make dk              # 编 release 版 dk 调试 CLI
make app / install   # 打包 build/DiskKeeper.app（本机架构，Developer ID 签名）/ 装到 /Applications
make setapp          # Setapp 版（通用二进制、-setapp bundle ID、Setapp Framework）→ build/setapp/
make setapp-release  # 再公证 + staple + 打 zip（需要 packaging/setapp/setappPublicKey.pem）
make release         # 通用版 dmg → build/direct/（有 scripts/local.env 公证凭据就公证）；正式发布推 v 标签
make icon            # 重新生成图标
.build/release/dk scan [--limit N] [--json] [--roots a,b]
.build/release/dk clean (--safe | --rule ID ... | --item ID ...) [--yes]   # 不带 --yes 会要求输入 yes
.build/release/dk auto   # 只列出自动清理此刻会清 / 跳过哪些（不执行）
.build/release/dk cargo-stale <target> [--min-age 秒]   # 只列出过期的 Cargo 构建单元（ADR 0007，不删）
.build/release/dk load   # 读一次 CPU / 负载 / 内存 / 交换空间（菜单栏面板同口径，ADR 0008、0010）
.build/release/dk update [--current 版本]   # 查一次 GitHub 最新版本（检查更新同口径，ADR 0009）
```

## 结构

- `Sources/DiskKeeperCore`：`Model`（LText、CleanItem、CleanAction、Guard…）、`DiskUsage`（fts 实占计量）、`SafetyPolicy`、`CommandRunner`、`Rules/*`、`Catalog`（默认规则表）、`Scanner`、`Cleaner`、`History`、`SystemLoad`（CPU / 负载 / 内存 / 交换空间读数）、`UpdateCheck`（检查更新：解析 GitHub Releases、比较版本，ADR 0009）。
- `Sources/dk`：调试 CLI，不对外发布。
- `Tests/DiskKeeperCoreTests`：Swift Testing；`Fixtures/` 是手写的 docker / simctl JSON（按真实格式）。
