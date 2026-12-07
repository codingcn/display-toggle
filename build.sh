#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")" && pwd)"
BUILD_DIR="$ROOT_DIR/build"
APP_BUNDLE="$BUILD_DIR/DisplayToggle.app"
APP_MACOS_DIR="$APP_BUNDLE/Contents/MacOS"
APP_RES_DIR="$APP_BUNDLE/Contents/Resources"
CLI_BIN="$BUILD_DIR/dt"

rm -rf "$BUILD_DIR"
mkdir -p "$APP_MACOS_DIR" "$APP_RES_DIR"

echo "==> 编译 CLI: dt (兼容别名 display-toggle)"
swiftc -O \
  "$ROOT_DIR/Sources/DisplayCore.swift" \
  "$ROOT_DIR/Sources/CLIMain.swift" \
  -framework AppKit \
  -framework CoreGraphics \
  -o "$CLI_BIN"

echo "==> 编译菜单栏应用: DisplayToggle.app"
swiftc -O \
  "$ROOT_DIR/Sources/DisplayCore.swift" \
  "$ROOT_DIR/Sources/AppMain.swift" \
  -framework AppKit \
  -framework Carbon \
  -framework CoreGraphics \
  -framework ServiceManagement \
  -o "$APP_MACOS_DIR/DisplayToggle"

cp "$ROOT_DIR/Resources/Info.plist" "$APP_BUNDLE/Contents/Info.plist"
if [[ -f "$ROOT_DIR/Resources/AppIcon.icns" ]]; then
  cp "$ROOT_DIR/Resources/AppIcon.icns" "$APP_RES_DIR/AppIcon.icns"
fi
codesign --force --deep --sign - "$APP_BUNDLE" >/dev/null 2>&1 || true
codesign --force --sign - "$CLI_BIN" >/dev/null 2>&1 || true
ln -sf "dt" "$BUILD_DIR/display-toggle"

echo "==> 编译完成:"
echo "    App: $APP_BUNDLE"
echo "    CLI: $CLI_BIN (+ display-toggle 软链接)"

if [[ "${1:-}" == "--install" ]]; then
  echo "==> 安装到 /Applications 和 PATH"
  # 如果正在运行旧版本，先退出
  pkill -x DisplayToggle 2>/dev/null || true
  rm -rf "/Applications/DisplayToggle.app"
  cp -R "$APP_BUNDLE" "/Applications/DisplayToggle.app"
  touch "/Applications/DisplayToggle.app"

  if [[ -w "/opt/homebrew/bin" ]]; then
    BIN_DIR="/opt/homebrew/bin"
  elif [[ -w "/usr/local/bin" ]]; then
    BIN_DIR="/usr/local/bin"
  else
    BIN_DIR="$HOME/.local/bin"
    mkdir -p "$BIN_DIR"
  fi

  rm -f "$BIN_DIR/dt" "$BIN_DIR/display-toggle"
  cp "$CLI_BIN" "$BIN_DIR/dt"
  chmod +x "$BIN_DIR/dt"
  ln -sf "$BIN_DIR/dt" "$BIN_DIR/display-toggle"

  echo "    已安装 CLI 到 $BIN_DIR/dt (及软链接 display-toggle)"
  echo "    已安装 App 到 /Applications/DisplayToggle.app"
fi
