# Setapp 打包

- 把 Setapp 开发者后台（developer.setapp.com → 应用 → New version → Release info 右侧）下载的 `setappPublicKey.pem` 放在这个目录。
- `make setapp`：构建 + 签名，用来本地验证。
- `make setapp-release`：再公证 + staple，输出 `build/setapp/DiskKeeper-setapp-<版本>-<build>.zip`（里面是 `DiskKeeper/DiskKeeper.app` + 1024 的 `AppIcon.png`），直接上传到 Setapp 后台。
- 每次提交前在 `packaging/Info.plist` 里加 `CFBundleVersion`（Setapp 按它区分版本）。
