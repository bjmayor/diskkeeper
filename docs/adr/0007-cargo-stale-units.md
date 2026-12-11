# 0007 Cargo 过期构建单元：按依赖图判断，单独列成安全项

日期：2026-12-11 · 状态：已采纳。

## 背景
Cargo 1.100（2026-11）起构建目录改成新布局：`<target>/[<三元组>/]<profile>/build/<包>/<hash>/{fingerprint,out}`。
包的版本号、依赖、feature、编译器一变，同一个包就多一份新 hash 的单元，旧的 cargo 永远不删。
作者的一个天天发版的 GUI 项目（4 天 16 个版本）一天能攒 60+ GB；cargo-sweep 0.8 还不认新布局。

以前只能把整个 `target` 当一项：最近在用 → "谨慎"，智能清理 / 自动清理都不碰，空间照样被吃光。

实测（真实项目）：改源码重编不产生新单元；build / test / clippy 各一套，之后稳定；
版本号 +1 后重编，正好多出该包的 5 个新单元，旧的 5 个没人用。

## 决定
- 新增 `CargoBuildUnits`（Core）：读每个单元的 `fingerprint/` ——
  - 非 JSON 文件是单元自己的指纹（u64 小端字节的十六进制），`*.json` 的 `deps` 是依赖单元的指纹（十进制 u64）。
  - 没被任何单元依赖的是顶层；顶层按"角色"（包 + 产物名 + profile + features + 编译目标 + 所在 profile 目录）分组，
    每组只留最新的；从留下的顶层沿依赖走到的都在用，走不到的就是过期。
  - 一小时内动过的不算过期；解析不了的单元一律保留；只认带 cargo 锁文件的 profile 目录。
- `ProjectArtifactsRule`：只在整个 Rust `target` 是"最近在用（谨慎）"时，另列一项"过期构建副本"，**风险 = 安全**
  （可重建、当前构建都不用），所以智能清理和自动清理（ADR 0005）会处理它；整个 target 那项扣掉这部分，合计不重复。
  小于 100 MB 不列。target 本身已经是安全项时不另列。
- 新动作 `CleanAction.deleteCargoUnits(target:units:)`，`Cleaner` 执行时：
  - target 照常过 SafetyPolicy + Guard（旁边还有 Cargo.toml）；
  - 每个单元必须是 `[<三元组>/]<profile>/build/<包>/<hash>` 的形状且有 `fingerprint/`，再过 SafetyPolicy；
  - 先对涉及的 profile 目录拿 cargo 的锁（`.cargo-build-lock` / `.cargo-lock`，`flock` 非阻塞），拿不到 = 正在编译，整项跳过；
    删完才放锁，免得删到一半 cargo 开始编译。

## 没做的
- 旧布局（cargo < 1.100 的 `deps/`、`.fingerprint/`）：不认，整个 target 照旧。
- `incremental/` 里旧版本的增量缓存：和单元没有可靠的对应关系，暂不处理。
- 不再用的 feature 组合（如只跑过一次的 `--features x`）是独立角色，一直保留到整个 target 不再"最近在用"。
- 判断"最近用过"不靠 atime：macOS APFS 的 atime 懒更新（实测一次空构建 1148 个单元只有 4 个变了）。

## 影响
- 误判的代价只是下次构建重编那几个单元。真实项目验证：删掉判定过期的单元后 `cargo build` 0 个重编。
- 依赖 cargo 内部布局和指纹格式（cargo 声明"不是稳定接口"）。格式变了会解析失败 → 单元保留、不列出，不会误删。
