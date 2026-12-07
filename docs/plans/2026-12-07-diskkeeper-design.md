# DiskKeeper 磁盘管家 — 设计（2026-12-07，v3）

macOS 磁盘清理工具，只做磁盘清理。作者自用起步，目标是**官网直销的付费 App**（2026-12-07 用户决定）。
代号 DiskKeeper，正式名上架前再定（要查重名）。

## 0. 产品定位

> **v3（2026-12-07 用户决定，ADR 0003）：面向所有 Mac 用户，开发者是一个模块。** 用户看了阶段 2 的界面后指出"只对开发者有价值"，且"界面不够精致、吸引人付费"。
> - 新增大众模块：系统数据讲清楚（Time Machine 本地快照、交换文件、系统缓存）、微信 / QQ / 飞书 / 钉钉聊天文件（按类型、时间清理，先预览）、iPhone 备份与旧更新包、安装包（dmg/pkg）、浏览器缓存、卸载残留。原有的空间地图、大文件 & 旧文件、重复文件、增长预测、自动策略、菜单栏对所有人有用。
> - 开发者模块（§2 里的项目产物 / Xcode / 模拟器 / Docker / 包缓存）只在检测到开发工具时出现在侧边栏。
> - 视觉：概览以**彩色环形图**为主视觉（磁盘构成按大类着色，扫描时动画生长，中心是可用空间和"约 N 天后满"），macOS 26 原生材质，下方"一键清理"。要有正式 macOS 风格图标（立体、有高光，不是 iOS 那套扁平图标）。

### 背景：空间去哪了（2026-12-07 作者本机实测）

数据卷 926G，已用 832G，剩 51G（95%）：

| 项 | 大小 |
|---|---|
| Docker（`~/Library/Containers/com.docker.docker`）：镜像 43G（可回收 15.5G）、**卷 74G**、build cache 3.9G | 113G |
| Xcode 模拟器（CoreSimulator/Devices，单个设备最大 8.7G） | 60G |
| 项目构建产物（target / .build / build / node_modules） | ~55G |
| iOS DeviceSupport | 11G |
| `~/Library/Caches` + `~/.cache` | 18G |
| go/pkg/mod、.ollama、.rustup、.gvm、.nvm、pnpm、.npm、.gradle、Android | ~60G |
| 应用数据（数据库、浏览器、编辑器、聊天应用等） | ~120G |

### 竞品（2026-12 调研）

开发者清理赛道很挤：DevCleanup（$29）、DevSweeper（€14.99）、CleanMyDev（$9.99）、PixelDisk（$19）、Mole（CLI 免费 / App $19，中文开发者里很火）、SpaceWise（$7.99），以及一堆免费开源（ClearDisk、MegaCleaner、MAC-LIMPO、DevCleaner）。
共同点：免费扫描、付费清理，$10–30 买断；规则分类、风险等级、菜单栏、空间地图都已是标配。**只做这些没有竞争力。**

### 差异化（用户 2026-12-07 选定，四项都要）

竞品解决"这一次清理"，作者真实痛点是"**经常满**"。卖点：

1. **增长追踪 + 预测**：每天快照，告诉你"本周谁涨了多少"、"按当前速度 N 天后满"。找到病根。
2. **自动策略**：后台按规则自动清（"30 天没动的项目删产物"、"DerivedData 超 10G 删最旧"、"剩余 < 30G 自动清安全项"），清完通知。从"满了再开"变成"不会满"。
3. **Docker / 模拟器归属到项目**：Docker 卷 → compose 项目 + 最后使用时间；镜像 → 被哪些容器用；模拟器 → 装了哪些 App、最后启动时间。竞品多数只说"Docker 113G"。
4. **中文生态**：中英双语；微信 / 小程序开发者工具 / 飞书 / 钉钉 / QQ / WPS 等的**缓存**规则（聊天文件属于用户数据，只列不自动清）。

### 分发与收费

- **官网直销**（ADR 0002）：Developer ID 签名 + 公证，Sparkle 自动更新，支付用 Paddle 或 Lemon Squeezy（上线前定），页面放 apps.dailygearpicks.com/diskkeeper/。不上 Mac App Store：沙盒调不了 docker / simctl、不能自由扫 `~/Library`，最大的两块做不了。
- 建议收费模型（上线阶段再拍板）：**免费**：扫描、空间地图、增长追踪与预测（"9 天后满"本身就是购买理由）；**付费买断约 $14.99**：一键清理、自动策略、重复文件删除。
- 代码里 `Entitlement` 抽象一层，前 6 个阶段全部功能直接可用（作者自用），第 7 阶段接 license。

## 1. 技术选型

- 原生 SwiftUI（macOS 15+），SwiftPM 构建，`make app` 打包 `.app`。**不开沙盒**（ADR 0001、0002）。
- 结构：
  - `DiskKeeperCore`（纯逻辑库，只 import Foundation / CryptoKit）：扫描、计量、规则、执行、去重、快照、策略、历史。所有测试在这。
  - `DiskKeeper`（App）：侧边栏窗口 + `MenuBarExtra`，登录时启动（`SMAppService.mainApp`）。
  - `dk`（调试用 CLI）：`dk scan` / `dk clean`，开发期在真机验证 Core，不对外发布。
- 界面文字中英双语，跟系统语言走。

## 2. 开发清理（规则）

每条规则：名称、分类、匹配方式、大小、清理方式、风险等级（安全 / 谨慎 / 危险）、"清了会怎样"说明（中英）。

| 分类 | 规则 | 清理方式 |
|---|---|---|
| 项目构建产物 | 在设定的项目根目录下找：`target/`（旁有 Cargo.toml）、`.build/`（Package.swift 或 project.yml / *.xcodeproj）、`node_modules`（package.json）、Flutter `build/` `.dart_tool`（pubspec.yaml）、Gradle `build/` `.gradle`（build.gradle[.kts]）、`.next`（next.config.*）。显示最后修改时间；14 天内动过的标"谨慎" | 直接删 |
| Xcode | DerivedData（按项目列）、旧 iOS DeviceSupport（每种设备保留最新）、Archives（谨慎：重新导出/符号化要用）、不可用模拟器、旧模拟器 runtime、单个模拟器设备（见 §5） | 直接删 / `xcrun simctl delete unavailable`、`xcrun simctl runtime delete`、`xcrun simctl delete <udid>` |
| Docker | build cache、未使用镜像、停止的容器；**卷标危险，默认不勾**（见 §5） | `docker builder prune -af`、`docker image prune -af`、`docker container prune -f`、`docker volume rm` |
| 包管理缓存 | npm、pnpm store、bun、yarn、Homebrew、go build cache / mod cache、cargo registry、gradle caches、pip / uv、pre-commit、ms-playwright、CocoaPods | 有官方命令走命令（`go clean -modcache`：mod cache 文件只读，直接删会失败；`pnpm store prune`；`brew cleanup -s`），否则直接删 |
| 系统 / 应用缓存 | `~/Library/Caches/*`（按 App 列，<10MB 不显示）、`~/Library/Logs`、清空废纸篓 | 直接删 |
| 中文应用缓存 | 微信 / 小程序开发者工具 / 飞书 / 钉钉 / QQ / WPS 的缓存目录（逐个确认路径后加） | 直接删；聊天文件只列不勾 |
| 大文件 & 旧文件 | >500MB 文件、下载目录超过 N 天 | **移废纸篓** |

删除方式按类别：可重建的直接删；Docker / 模拟器走官方命令；用户文件移废纸篓。

安全：
- 首次扫描只显示不删；安全项默认勾，谨慎 / 危险项默认不勾。
- 删除路径必须同时满足：在 home 下、匹配规则，且不在黑名单（home 本身、`~/Documents` 等用户目录本身、`~/Library` 本身、`.ssh`、含 `.git` 的仓库根目录）。
- 执行前确认"将释放约 xxG"。

## 3. 增长追踪与预测

- **快照**：App 常驻（菜单栏），每天一次（空闲时、低优先级）对所有规则项 + 固定观察点（home 一、二级目录、`~/Library` 二级目录、Docker 各类、模拟器）记大小，连同卷剩余空间写入 `~/Library/Application Support/DiskKeeper/snapshots.jsonl`。每 10 分钟另记一次剩余空间（便宜）。
- **谁在涨**：当前 vs 7 天 / 30 天前，按观察点排序增长量，概览页显示前 5，例如"Docker 卷 +12G、CoreSimulator +5G"。
- **预测**：对最近 14 天剩余空间做线性回归，给"按当前速度约 N 天后低于阈值"。数据不足 3 天不预测；斜率 ≤ 0 显示"稳定"。
- 不上传任何数据。

## 4. 自动策略

- 策略 = 触发（每天定时 / 剩余低于 X G）+ 范围（规则 ID + 条件：超过 N 天没动 / 超过 X G 删最旧到 X G 以下）+ 动作（清理 / 只通知）。
- 只有"安全"级规则能默认进自动策略；"谨慎"要在策略里逐条显式打开；"危险"**永远不能自动**（Core 层强制）。
- 自动执行同样走删除前再校验，结果发通知、写历史。
- 预置三条（默认关闭，首次运行引导开启）：项目 30 天没动删产物；DerivedData > 10G 删最旧；剩余 < 30G 清全部安全项。

## 5. Docker / 模拟器归属

- Docker 卷：`docker system df -v` 取每卷大小；`docker volume inspect` 取 compose 项目标签（`com.docker.compose.project`）；`docker ps -a` + `inspect` 找使用它的容器及最后运行时间。没有容器引用的卷标"孤立"。
- Docker 镜像：tag、大小、创建时间、被哪些容器用；悬空镜像单列。
- 告诉用户 Docker 虚拟磁盘总大小 vs 里面实际数据大小。
- 模拟器设备：`xcrun simctl list devices -j` 取名字、runtime、状态、`lastBootedAt`；数据目录大小直接计量；装了哪些 App 读数据目录下 `.app` 的 Info.plist。很久没启动的设备列为可删（谨慎）。

## 6. 空间地图 / 大文件 / 重复文件

- 空间地图：DaisyDisk 式环形图 + 目录列表，逐层下钻；可"在 Finder 中显示"/ 移废纸篓。计量用 APFS 实际分配大小，硬链接按 inode 只计一次。无权限目录标"无权限"，不当 0。
- 大文件 & 旧文件：>500MB（可调）、下载目录超过 N 天；移废纸篓。
- 重复文件：
  - 范围：默认 `~/Downloads`、`~/Documents`、`~/Desktop`、`~/Movies`、`~/Pictures` + 自定义。排除 `~/Library`、`.git`、构建产物、`.app` 包、`.photoslibrary` 等库包内部。默认忽略 <1MB。
  - 算法：按大小分组 → 头尾各 64KB 哈希 → SHA-256 全量确认。硬链接合并不算重复。
  - APFS 克隆：用 `ATTR_CMNEXT_PRIVATESIZE` 算"删了实际能省多少"，克隆副本标"删了不省空间"。
  - 每组自动保留一个（偏好目录 → 最早 → 路径最短），其余勾选。**Core 层强制每组至少留一份。** 删 → 废纸篓。
  - 不做：相似图片、用克隆替代重复。

## 7. 界面

侧边栏：概览 / 开发清理 / Docker / 模拟器 / 空间地图 / 大文件 & 旧文件 / 重复文件 / 自动策略 / 历史 / 设置。

- 概览：磁盘条、剩余、"约 N 天后满"、本周增长前 5、可清理总量、"智能清理"（只勾安全项）。
- 菜单栏：剩余 GB；下拉看剩余、预测、可清理前三、打开主窗口。
- 低空间提醒：低于阈值（默认 30G）发通知，每天最多一次。
- 扫描后台流式出结果；清理是一组动作逐个执行、显示进度，结束写历史（`history.jsonl`）。

## 8. 权限与错误处理

- 启动检测完全磁盘访问权限；没有就提示一行 + 跳转系统设置，受影响目录标"无权限"。
- `docker` 未装 / 未运行、`xcrun` 不可用：对应分类显示原因、置灰。从 Finder 启动的 App PATH 很短，命令按 `/opt/homebrew/bin`、`/usr/local/bin`、`~/.orbstack/bin`、Docker.app 内置路径等逐个找。
- 单项失败不中断，结束汇总"成功 N / 失败 M（原因）"，失败也进历史。
- 删除前逐项再校验：仍存在、仍匹配规则（如旁边的 Cargo.toml 还在）、仍在白名单、父路径解析符号链接后不出 home。
- 实际释放量 = 清理前后剩余空间差；Docker 标"可能延迟回收"。
- 外部命令有超时，输出写日志。

## 9. 测试

- Core 用 Swift Testing，在临时目录造假目录树：假 Rust/Node/Swift 项目、假缓存、重复文件、硬链接、`clonefile` 克隆。测：规则匹配、白/黑名单、每组至少留一份、符号链接不越界、大小计算、预测回归、策略不能自动跑危险规则。
- 外部命令走 `CommandRunner` 协议，测试用假的（喂录好的 docker / simctl JSON），不真跑 `docker prune`。
- 性能：真实跑一次 home 全量扫描并记录耗时，目标 645G < 60s。
- UI 不写自动化测试，启动 App 截图验证。

## 10. 阶段（v3 调整）

已完成：1（Core + dk）、2（基础窗口，`make app`）。接下来：

3. **视觉与图标**：macOS 图标；"磁盘构成"分析（应用 / 聊天 / 照片视频 / 开发 / 系统数据 / 其他，系统数据 = 已用 − 已统计）；环形图概览 + 一键清理；侧边栏按大众分组，开发者模块按需出现。
4. **大众模块**：系统数据、聊天文件、大文件 & 安装包 & 旧下载、iPhone 备份 / 更新包、浏览器缓存、重复文件、卸载残留、空间地图。
5. 快照 + 增长 / 预测 + 菜单栏 + 低空间提醒 + 登录启动。
6. 自动策略。
7. 产品化：定名、license、Developer ID 签名公证、Sparkle、官网页、支付。

以下为 v2 时的原阶段（保留作对照）：

1. Core：计量、安全策略、命令执行、开发清理规则、Docker / 模拟器归属、执行器、历史 + `dk` CLI。（作者马上能用来清盘）
2. App 窗口：概览 / 开发清理 / Docker / 模拟器页，中英双语，`make app`。
3. 快照 + 增长 / 预测 + 菜单栏 + 低空间提醒 + 登录启动。
4. 自动策略。
5. 空间地图 + 大文件 & 旧文件 + 重复文件。
6. 中文应用缓存规则。
7. 产品化：定名、license（免费扫描 / 付费清理）、Developer ID 签名公证、Sparkle、官网页、支付。
