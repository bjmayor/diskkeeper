# 0002 官网直销，不上 Mac App Store

日期：2026-12-07 · 状态：已采纳（用户决定）

## 背景
用户希望做成付费下载 App。Mac App Store 强制 App Sandbox。

## 决定
官网直销：Developer ID 签名 + 公证、Sparkle 更新、Paddle 或 Lemon Squeezy 卖 license（上线前选定）。

## 理由
- 沙盒里不能调 `docker`（连不上 docker.sock）和 `xcrun simctl`，不能自由读 `~/Library`，只能扫用户逐个授权的文件夹。作者本机最大的两块（Docker 113G、模拟器 60G）都清不了，核心卖点没了。
- 竞品（DevCleanup、DevSweeper、CleanMyDev、PixelDisk、Mole App）基本都官网直销。

## 代价
- 要新开支付商户、自己做 license 校验和更新分发，没有 App Store 的流量。
- 用户要信任一个非商店 App 拿完全磁盘访问权限：靠公证、清晰的风险说明、默认保守。

## 何时重新考虑
如果想要 App Store 流量，可另做只含"用户授权文件夹"功能（空间地图 / 重复文件 / 大文件）的沙盒引流版。
