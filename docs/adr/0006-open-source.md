# 0006 开源（MIT），GitHub Releases 发签名版

日期：2026-12-07 · 状态：已采纳（用户决定）。暂停 ADR 0004 的 Setapp 上架。

## 背景
Setapp 没有自助注册，要申请、由 Setapp 挑选"成熟、口碑好"的 App，全新 App 通过率不高。用户决定先自用，然后参照作者的另一个项目（novel-reader）开源。

## 决定
- 仓库公开，MIT 许可。公开仓库从一个干净的初始提交开始；之前的开发历史（含作者机器上的真实磁盘数据、项目名）只留在本地备份里。
- 发布：推 `v*` 标签 → GitHub Actions 构建通用二进制、用仓库 Secrets 里的 Developer ID 证书签名、App Store Connect API key 公证、staple，dmg 发到 Releases。
- 签名身份、公证凭据都不写进仓库：本机自动找钥匙串里的 Developer ID 证书，公证凭据放不进 git 的 `scripts/local.env`。
- Setapp 构建代码保留（默认不编进去），以后想上架还能用。

## 影响
- 免费、无授权 / 付费逻辑。以后要收费只能卖签名版或上 Setapp，开源会削弱说服力。
- 这是会删文件的工具：README 写清楚安全机制和"按现状提供、风险自负"。
