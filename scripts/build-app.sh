#!/usr/bin/env bash
# 只依赖 Command Line Tools 构建 PersonPhotos.app（不需要安装完整 Xcode）。
#
# 用法：scripts/build-app.sh [Debug|Release]
# 产物：.build/swiftpm/<配置>/PersonPhotos.app
set -euo pipefail

CONFIG="${1:-Debug}"
cd "$(dirname "$0")/.."
ROOT="$(pwd)"
OUT="$ROOT/.build/swiftpm/$CONFIG"
APP="$OUT/PersonPhotos.app"
WORK="$(mktemp -d)/src"

if [[ "$CONFIG" == "Release" ]]; then
  OPT_FLAGS=(-O)
else
  OPT_FLAGS=(-Onone -g)
fi

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$WORK"
cp -R "$ROOT/PersonPhotos" "$WORK/"

# #Preview 依赖 Xcode 内置的 PreviewsMacros 插件，命令行工具链里没有，构建前剥掉。
python3 - "$WORK" <<'PY'
import pathlib, re, sys

root = pathlib.Path(sys.argv[1])
count = 0
for path in root.rglob("*.swift"):
    src = path.read_text()
    out, i = [], 0
    while True:
        m = re.search(r'(?m)^[ \t]*#Preview[^\n]*\{', src[i:])
        if not m:
            out.append(src[i:])
            break
        out.append(src[i:i + m.start()])
        j = i + m.end()
        depth = 1
        while j < len(src) and depth:
            if src[j] == '{':
                depth += 1
            elif src[j] == '}':
                depth -= 1
            j += 1
        i = j
        count += 1
    path.write_text("".join(out))
print(f"已移除 {count} 处 #Preview")
PY

( cd "$WORK" && find PersonPhotos -name "*.swift" -print0 | xargs -0 \
    swiftc -target arm64-apple-macos14.0 "${OPT_FLAGS[@]}" \
           -o "$APP/Contents/MacOS/PersonPhotos" )

cp -R "$ROOT/PersonPhotos/Resources/." "$APP/Contents/Resources/"

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key><string>PersonPhotos</string>
  <key>CFBundleIdentifier</key><string>com.dbh.PersonPhotos</string>
  <key>CFBundleName</key><string>PersonPhotos</string>
  <key>CFBundleDisplayName</key><string>个人相簿</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>CFBundleDevelopmentRegion</key><string>zh_CN</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.photography</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
</dict>
</plist>
PLIST

codesign --force --sign - "$APP" >/dev/null 2>&1

echo "构建完成：$APP"
