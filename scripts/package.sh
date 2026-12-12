#!/bin/bash
# 打包 DiskKeeper.app：通用二进制（arm64 + x86_64）、Developer ID 签名，可选公证。本机和 GitHub Actions 都用它。
#
#   scripts/package.sh direct    # build/direct/DiskKeeper.app + DiskKeeper-<版本>-macos-universal.dmg（GitHub Releases 用）
#   scripts/package.sh setapp    # build/setapp/DiskKeeper.app（链接 Setapp Framework，bundle ID 带 -setapp，ADR 0004）
#
# 签名：钥匙串里有 "Developer ID Application" 证书就用它（或用 SIGN_ID 指定），没有就 ad-hoc 签名。
# 公证：设置了 NOTARY_KEY（App Store Connect API 私钥 .p8 路径）、NOTARY_KEY_ID、NOTARY_ISSUER 就公证并 staple；NOTARIZE=0 跳过。
#       本机可以把这几个变量写进 scripts/local.env（不进 git）。
# 版本：VERSION 环境变量（Release 工作流用标签），默认取最近的 v 标签，没有标签才用 packaging/Info.plist。
set -euo pipefail
cd "$(dirname "$0")/.."
[[ -f scripts/local.env ]] && source scripts/local.env

VARIANT=${1:-direct}
LANGS="en zh-Hans zh-Hant ja ko de fr es pt-BR it"
PB=/usr/libexec/PlistBuddy
SIGN_ID=${SIGN_ID:-$(security find-identity -v -p codesigning | sed -n 's/.*"\(Developer ID Application: [^"]*\)".*/\1/p' | head -1)}
NOTARIZE=${NOTARIZE:-1}
VERSION=${VERSION:-$(git describe --tags --abbrev=0 --match 'v[0-9]*' 2>/dev/null | sed 's/^v//' || true)}
[[ -n "${NOTARY_KEY:-}" && -n "$SIGN_ID" ]] || NOTARIZE=0

case "$VARIANT" in
  direct) SCRATCH=.build; BUNDLE_ID=dev.d60lab.diskkeeper; unset DISKKEEPER_SETAPP || true ;;
  setapp) SCRATCH=.build-setapp; BUNDLE_ID=dev.d60lab.diskkeeper-setapp; export DISKKEEPER_SETAPP=1 ;;
  *) echo "usage: $0 direct|setapp" >&2; exit 2 ;;
esac

OUT=build/$VARIANT
APP=$OUT/DiskKeeper.app

if [[ "$VARIANT" == setapp && ! -f packaging/setapp/setappPublicKey.pem ]]; then
  if [[ "$NOTARIZE" == 1 ]]; then
    echo "缺 packaging/setapp/setappPublicKey.pem（从 Setapp 开发者后台下载），不能打提交包。" >&2
    exit 1
  fi
  echo "警告：缺 packaging/setapp/setappPublicKey.pem，这个包只能用来验证构建。" >&2
fi

echo "==> build ($VARIANT, universal)"
FLAGS=(-c release --arch arm64 --arch x86_64 --scratch-path "$SCRATCH" --product DiskKeeper)
swift build "${FLAGS[@]}"
BIN_DIR=$(swift build "${FLAGS[@]}" --show-bin-path)

echo "==> assemble $APP"
rm -rf "$OUT"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/DiskKeeper" "$APP/Contents/MacOS/DiskKeeper"
cp packaging/Info.plist "$APP/Contents/Info.plist"
cp packaging/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
# 每种语言一个空的 .lproj，系统菜单 / 对话框才会跟着切语言
for lang in $LANGS; do mkdir -p "$APP/Contents/Resources/$lang.lproj"; done
$PB -c "Set :CFBundleIdentifier $BUNDLE_ID" "$APP/Contents/Info.plist"
if [[ -n "${VERSION:-}" ]]; then
  $PB -c "Set :CFBundleShortVersionString $VERSION" -c "Set :CFBundleVersion $VERSION" "$APP/Contents/Info.plist"
fi
VERSION=$($PB -c "Print :CFBundleShortVersionString" "$APP/Contents/Info.plist")

if [[ "$VARIANT" == setapp ]]; then
  # Setapp Framework 在主 bundle 的 Resources 里找自己的资源包和公钥
  RES=$(find "$SCRATCH/checkouts" -type d -name SetappFramework-Resources.bundle -path "*SetappResources*" | head -1)
  [[ -n "$RES" ]] || { echo "找不到 SetappFramework-Resources.bundle" >&2; exit 1; }
  cp -R "$RES" "$APP/Contents/Resources/"
  [[ -f packaging/setapp/setappPublicKey.pem ]] && cp packaging/setapp/setappPublicKey.pem "$APP/Contents/Resources/"
  # 允许 Setapp 客户端更新本 App（macOS 13+）
  $PB -c "Add :NSUpdateSecurityPolicy dict" \
      -c "Add :NSUpdateSecurityPolicy:AllowProcesses dict" \
      -c "Add :NSUpdateSecurityPolicy:AllowProcesses:MEHY5QF425 array" \
      -c "Add :NSUpdateSecurityPolicy:AllowProcesses:MEHY5QF425:0 string com.setapp.DesktopClient.SetappAgent" \
      -c "Add :MPSupportedArchitectures array" \
      -c "Add :MPSupportedArchitectures:0 string arm64" \
      -c "Add :MPSupportedArchitectures:1 string x86_64" \
      "$APP/Contents/Info.plist"
fi

echo "==> sign"
if [[ -n "$SIGN_ID" ]]; then
  echo "签名：$SIGN_ID"
  codesign --force --options runtime --timestamp --sign "$SIGN_ID" "$APP"
  codesign --verify --strict --deep "$APP"
else
  echo "没有 Developer ID 证书：只做 ad-hoc 签名（别人下载后要右键“打开”）"
  codesign --force --sign - "$APP"
fi
lipo -archs "$APP/Contents/MacOS/DiskKeeper"

# 运行一个命令，超过 $1 秒还没结束就结束它（macOS 没有自带 timeout）
with_timeout() {
  local secs=$1; shift
  "$@" &
  local pid=$!
  ( sleep "$secs" && kill "$pid" 2>/dev/null ) &
  local watcher=$!
  local rc=0
  wait "$pid" || rc=$?
  kill "$watcher" 2>/dev/null || true
  return "$rc"
}

# 提交公证并等结果；上传偶尔卡住，20 分钟没完就重来，最多 3 次
notarize() {
  local file=$1
  for attempt in 1 2 3; do
    echo "提交苹果公证：$(basename "$file")（第 $attempt 次）…"
    with_timeout 1200 xcrun notarytool submit "$file" --key "$NOTARY_KEY" --key-id "$NOTARY_KEY_ID" \
      --issuer "$NOTARY_ISSUER" --no-s3-acceleration --wait --timeout 15m > "$OUT/notary.log" 2>&1 || true
    cat "$OUT/notary.log"
    grep -q "status: Accepted" "$OUT/notary.log" && return 0
    grep -q "status: Invalid" "$OUT/notary.log" && break
  done
  echo "公证没通过，详情见 $OUT/notary.log" >&2
  return 1
}

if [[ "$NOTARIZE" == 1 ]]; then
  echo "==> notarize app"
  ditto -c -k --keepParent "$APP" "$OUT/notarize.zip"
  notarize "$OUT/notarize.zip"
  rm "$OUT/notarize.zip"
  xcrun stapler staple "$APP"
  spctl --assess --type execute --verbose "$APP"
else
  echo "（没有公证）"
fi

if [[ "$VARIANT" == direct ]]; then
  echo "==> dmg"
  DMG=$OUT/DiskKeeper-$VERSION-macos-universal.dmg
  STAGE=$(mktemp -d)
  ditto "$APP" "$STAGE/DiskKeeper.app"
  ln -s /Applications "$STAGE/Applications"
  hdiutil create -volname DiskKeeper -srcfolder "$STAGE" -ov -format UDZO "$DMG" >/dev/null
  rm -rf "$STAGE"
  if [[ -n "$SIGN_ID" ]]; then codesign --force --timestamp --sign "$SIGN_ID" "$DMG"; fi
  if [[ "$NOTARIZE" == 1 ]]; then
    notarize "$DMG"
    xcrun stapler staple "$DMG"
    spctl --assess --type open --context context:primary-signature -v "$DMG"
  fi
  echo "dmg: $DMG"
elif [[ "$NOTARIZE" == 1 ]]; then
  echo "==> Setapp archive"
  # zip 里一个目录，放 .app 和 1024×1024 的 AppIcon.png；用 ditto 打，不带 __MACOSX
  BUILD=$($PB -c "Print :CFBundleVersion" "$APP/Contents/Info.plist")
  STAGE=$OUT/DiskKeeper
  mkdir -p "$STAGE"
  ditto "$APP" "$STAGE/DiskKeeper.app"
  cp packaging/icon/icon-1024.png "$STAGE/AppIcon.png"
  ZIP=$OUT/DiskKeeper-setapp-$VERSION-$BUILD.zip
  rm -f "$ZIP"
  ditto -c -k --keepParent "$STAGE" "$ZIP"
  rm -rf "$STAGE"
  echo "archive: $ZIP"
fi
echo "built: ${APP}"
