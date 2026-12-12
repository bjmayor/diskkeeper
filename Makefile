.PHONY: test dk scan app install run icon l10n check-l10n setapp setapp-release release

APP := build/DiskKeeper.app
# 用固定的证书签名：macOS 按签名认 App，ad-hoc 签名每次都变，授权会被反复重新询问。
# 默认用钥匙串里第一个 Developer ID Application 证书；没有就 ad-hoc（"-"）。
SIGN_ID ?= $(or $(shell security find-identity -v -p codesigning | sed -n 's/.*"\(Developer ID Application: [^"]*\)".*/\1/p' | head -1),-)
# 版本号取最近的 v 标签（检查更新靠它和 GitHub 上的最新版比较，ADR 0009）；没有标签就用 Info.plist 里的
VERSION ?= $(shell git describe --tags --abbrev=0 --match 'v[0-9]*' 2>/dev/null | sed 's/^v//')

test:
	swift test

dk:
	swift build -c release --product dk
	@echo "built: .build/release/dk"

scan: dk
	.build/release/dk scan

# 打包 .app（Developer ID 签名；正式发布还要公证，见 ADR 0002）
app:
	swift build -c release --product DiskKeeper
	rm -rf $(APP)
	mkdir -p $(APP)/Contents/MacOS $(APP)/Contents/Resources
	cp .build/release/DiskKeeper $(APP)/Contents/MacOS/DiskKeeper
	cp packaging/Info.plist $(APP)/Contents/Info.plist
	if [ -n "$(VERSION)" ]; then /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $(VERSION)" -c "Set :CFBundleVersion $(VERSION)" $(APP)/Contents/Info.plist; fi
	cp packaging/AppIcon.icns $(APP)/Contents/Resources/AppIcon.icns
	# 每种语言一个空的 .lproj，系统菜单 / 对话框才会跟着切语言
	for lang in en zh-Hans zh-Hant ja ko de fr es pt-BR it; do mkdir -p $(APP)/Contents/Resources/$$lang.lproj; done
	codesign --force --options runtime --sign "$(SIGN_ID)" $(APP)
	@echo "built: $(APP)"

install: app
	rm -rf /Applications/DiskKeeper.app
	cp -R $(APP) /Applications/DiskKeeper.app
	@echo "installed: /Applications/DiskKeeper.app"

run: app
	open $(APP)

# Setapp 版（ADR 0004）：通用二进制、bundle ID 带 -setapp、链接 Setapp Framework → build/setapp/
setapp:
	NOTARIZE=0 scripts/package.sh setapp

# 提交 Setapp 的包：再公证 + staple，打 zip（需要 packaging/setapp/setappPublicKey.pem 和公证凭据）
setapp-release:
	scripts/package.sh setapp

# GitHub Releases 用的通用版 dmg（有公证凭据就公证）；正式发布推 v 标签让 Actions 做
release:
	scripts/package.sh direct

# 重新生成图标（改 packaging/icon/make-icon.py 后跑）
icon:
	python3 packaging/icon/make-icon.py

# 多语言：抽取界面文字 → 检查各语言 → 生成 Translations.swift
l10n:
	python3 scripts/l10n.py extract
	python3 scripts/l10n.py check
	python3 scripts/l10n.py generate

check-l10n:
	python3 scripts/l10n.py extract
	python3 scripts/l10n.py check --strict
