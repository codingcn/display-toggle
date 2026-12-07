#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")" && pwd)"
BUILD_DIR="$ROOT_DIR/build"
APP_BUNDLE="$BUILD_DIR/DisplayToggle.app"
APP_MACOS_DIR="$APP_BUNDLE/Contents/MacOS"
CLI_BIN="$BUILD_DIR/display-toggle"

rm -rf "$BUILD_DIR"
mkdir -p "$APP_MACOS_DIR"

echo "==> 编译 CLI: display-toggle"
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
codesign --force --deep --sign - "$APP_BUNDLE" >/dev/null 2>&1 || true
codesign --force --sign - "$CLI_BIN" >/dev/null 2>&1 || true

echo "==> 编译完成:"
echo "    App: $APP_BUNDLE"
echo "    CLI: $CLI_BIN"

if [[ "${1:-}" == "--install" ]]; then
  echo "==> 安装到 /Applications 和 PATH"
  # 如果正在运行旧版本，先退出
  pkill -x DisplayToggle 2>/dev/null || true
  rm -rf "/Applications/DisplayToggle.app"
  cp -R "$APP_BUNDLE" "/Applications/DisplayToggle.app"

  if [[ -w "/opt/homebrew/bin" ]]; then
    cp "$CLI_BIN" "/opt/homebrew/bin/display-toggle"
    chmod +x "/opt/homebrew/bin/display-toggle"
    echo "    已安装 CLI 到 /opt/homebrew/bin/display-toggle"
  elif [[ -w "/usr/local/bin" ]]; then
    cp "$CLI_BIN" "/usr/local/bin/display-toggle"
    chmod +x "/usr/local/bin/display-toggle"
    echo "    已安装 CLI 到 /usr/local/bin/display-toggle"
  else
    mkdir -p "$HOME/.local/bin"
    cp "$CLI_BIN" "$HOME/.local/bin/display-toggle"
    chmod +x "$HOME/.local/bin/display-toggle"
    echo "    已安装 CLI 到 $HOME/.local/bin/display-toggle"
  fi
  echo "    已安装 App 到 /Applications/DisplayToggle.app"
fi
