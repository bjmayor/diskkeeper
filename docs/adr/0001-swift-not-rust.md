# 0001 用 Swift/SwiftUI，不用 Rust

日期：2026-12-07 · 状态：已采纳

## 背景
用户问过用 Rust 有没有优势（作者另一个项目 novel-reader 用 Rust/egui）。

## 决定
SwiftUI 原生 App，SwiftPM 构建，不开沙盒。

## 理由
- 扫描瓶颈是文件系统 I/O 和 syscall，不是语言；Swift 用 TaskGroup 并发遍历可接近 dua/pdu。
- 菜单栏（MenuBarExtra）、通知、移废纸篓（FileManager.trashItem）、Finder 显示、APFS 实占空间都是系统原生能力；Rust GUI 要靠桥接，且 egui 在 macOS 上不原生。
- Rust 核心 + SwiftUI 壳的 FFI 双语言成本大于收益。

## 何时重新考虑
需要能拷到 Linux 服务器用的跨平台 CLI 时。
