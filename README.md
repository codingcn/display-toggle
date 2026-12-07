# DisplayToggle

纯 Swift 零依赖的 macOS 外接显示器软开关工具，包含**菜单栏小工具 (`DisplayToggle.app`)** 与 **命令行工具 (`display-toggle`)**。

## 工作原理

通过 macOS 系统级显示配置接口（`CGSConfigureDisplayEnabled`，使用 `.forSession` 会话级配置）逻辑断开/重连外接显示器：
- **软关闭后**：系统停止向该屏幕输出画面，所有窗口自动回到内置屏，鼠标不会滑入黑屏，外接显示器因无信号自动进入休眠。
- **软开启后**：恢复信号输出，外接显示器自动唤醒并恢复布局。
- **安全保护**：禁止关闭内置显示器，且至少保留一个可用屏幕；重启/重新登录会自动恢复，不会出现永久黑屏。

## 功能特性

- **菜单栏图标**：实时显示外接屏状态（`display.2` 开启 / `laptopcomputer` 已软关闭）。
- **快捷操作**：
  - 左键点击菜单栏图标：打开控制菜单，支持一键总控或逐台切换。
  - **Option + 点击**菜单栏图标：直接一键切换外接屏开关。
  - **全局快捷键 `⌃⌥D`**（Control + Option + D）：无需辅助功能权限，随时一键开关（可在菜单中关闭）。
- **开机自启**：菜单内直接勾选「开机自动启动」。
- **与 CLI 实时同步**：命令行和菜单栏共享 `~/Library/Application Support/DisplayToggle/state.json`，任意一边操作另一边都会自动刷新。

## 编译与安装

```bash
chmod +x build.sh
./build.sh --install
```

安装完成后：
- 菜单栏应用位于 `/Applications/DisplayToggle.app`
- 命令行工具位于 `/opt/homebrew/bin/display-toggle`（或 `/usr/local/bin`、`~/.local/bin`）

## 命令行用法

```bash
display-toggle status           # 查看所有显示器状态
display-toggle status --json    # JSON 格式输出（方便接入脚本 / Raycast）
display-toggle off              # 软关闭所有外接显示器
display-toggle on               # 软开启所有已关闭的外接显示器
display-toggle toggle           # 一键切换外接显示器开关
display-toggle off "Mi monitor" # 按名称（或 ID）关闭指定外接屏
display-toggle test 3           # 安全测试：软关闭 3 秒后自动恢复
display-toggle reset            # 清除已拔线显示器的离线记录
```
