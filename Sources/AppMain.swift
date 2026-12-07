import AppKit
import Carbon
import CoreGraphics
import ServiceManagement

// MARK: - Global Hotkey (Carbon, no Accessibility permission required)

final class GlobalHotKeyManager {
    static let shared = GlobalHotKeyManager()

    private var hotKeyRef: EventHotKeyRef?
    private var eventHandlerRef: EventHandlerRef?
    private var callback: (() -> Void)?

    // Control + Option + D
    private let keyCode: UInt32 = UInt32(kVK_ANSI_D)
    private let modifiers: UInt32 = UInt32(controlKey | optionKey)
    private let signature: OSType = 0x4454474C // 'DTGL'

    func register(handler: @escaping () -> Void) {
        unregister()
        callback = handler

        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, _, userData in
                guard let userData else { return noErr }
                let mgr = Unmanaged<GlobalHotKeyManager>.fromOpaque(userData).takeUnretainedValue()
                DispatchQueue.main.async {
                    mgr.callback?()
                }
                return noErr
            },
            1,
            &eventType,
            selfPtr,
            &eventHandlerRef
        )

        let hotKeyID = EventHotKeyID(signature: signature, id: 1)
        RegisterEventHotKey(keyCode, modifiers, hotKeyID, GetApplicationEventTarget(), 0, &hotKeyRef)
    }

    func unregister() {
        if let ref = hotKeyRef {
            UnregisterEventHotKey(ref)
            hotKeyRef = nil
        }
        if let handler = eventHandlerRef {
            RemoveEventHandler(handler)
            eventHandlerRef = nil
        }
    }
}

// MARK: - Display Reconfiguration Callback

private func displayReconfigCallback(
    _ display: CGDirectDisplayID,
    _ flags: CGDisplayChangeSummaryFlags,
    _ userInfo: UnsafeMutableRawPointer?
) {
    guard let userInfo else { return }
    let appDelegate = Unmanaged<AppDelegate>.fromOpaque(userInfo).takeUnretainedValue()
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
        appDelegate.refreshUI()
    }
}

// MARK: - AppDelegate

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private let menu = NSMenu()
    private let manager = DisplayManager.shared

    private let hotKeyDefaultsKey = "EnableGlobalHotKey"
    private var lastErrorMessage: String?

    private var isHotKeyEnabled: Bool {
        get {
            if UserDefaults.standard.object(forKey: hotKeyDefaultsKey) == nil {
                return true
            }
            return UserDefaults.standard.bool(forKey: hotKeyDefaultsKey)
        }
        set {
            UserDefaults.standard.set(newValue, forKey: hotKeyDefaultsKey)
            applyHotKeySetting()
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        menu.delegate = self

        if let button = statusItem.button {
            button.target = self
            button.action = #selector(statusBarButtonClicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.toolTip = "DisplayToggle：左键打开菜单，Option+点击一键开关外接屏"
        }

        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        CGDisplayRegisterReconfigurationCallback(displayReconfigCallback, selfPtr)

        applyHotKeySetting()
        refreshUI()
    }

    func applicationWillTerminate(_ notification: Notification) {
        GlobalHotKeyManager.shared.unregister()
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        CGDisplayRemoveReconfigurationCallback(displayReconfigCallback, selfPtr)
    }

    private func applyHotKeySetting() {
        if isHotKeyEnabled {
            GlobalHotKeyManager.shared.register { [weak self] in
                self?.toggleAllExternal()
            }
        } else {
            GlobalHotKeyManager.shared.unregister()
        }
    }

    @objc private func statusBarButtonClicked(_ sender: NSStatusBarButton) {
        let flags = NSApp.currentEvent?.modifierFlags ?? []
        if flags.contains(.option) {
            toggleAllExternal()
            return
        }
        rebuildMenu()
        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    func menuWillOpen(_ menu: NSMenu) {
        rebuildMenu()
    }

    func refreshUI() {
        let externals = manager.externalDisplays()
        let hasActiveExternal = externals.contains { $0.isOnline }
        let hasSoftDisabled = externals.contains { !$0.isOnline && $0.isSoftDisabled }

        guard let button = statusItem.button else { return }

        let symbolName: String
        let accessibilityDesc: String
        if hasActiveExternal {
            symbolName = "display.2"
            accessibilityDesc = "外接显示器已开启"
        } else if hasSoftDisabled {
            symbolName = "laptopcomputer"
            accessibilityDesc = "外接显示器已软关闭"
        } else {
            symbolName = "display"
            accessibilityDesc = "未连接外接显示器"
        }

        if let img = NSImage(systemSymbolName: symbolName, accessibilityDescription: accessibilityDesc) {
            img.isTemplate = true
            button.image = img
        } else {
            button.title = hasActiveExternal ? "屏:开" : "屏:关"
        }
    }

    private func rebuildMenu() {
        menu.removeAllItems()
        let displays = manager.listDisplays()
        let externals = displays.filter { !$0.isBuiltin }
        let builtins = displays.filter { $0.isBuiltin }

        let hasActiveExternal = externals.contains { $0.isOnline }
        let hasDisabledExternal = externals.contains { !$0.isOnline }

        // Status Header
        let statusTitle: String
        if externals.isEmpty {
            statusTitle = "未检测到外接显示器"
        } else if hasActiveExternal && hasDisabledExternal {
            statusTitle = "外接显示器：部分已开启"
        } else if hasActiveExternal {
            statusTitle = "外接显示器：已开启"
        } else {
            statusTitle = "外接显示器：已软关闭"
        }
        let headerItem = NSMenuItem(title: statusTitle, action: nil, keyEquivalent: "")
        headerItem.isEnabled = false
        menu.addItem(headerItem)

        if let err = lastErrorMessage {
            let errItem = NSMenuItem(title: "提示：\(err)", action: nil, keyEquivalent: "")
            errItem.isEnabled = false
            menu.addItem(errItem)
        }

        menu.addItem(NSMenuItem.separator())

        // Primary One-Click Toggle
        if !externals.isEmpty {
            let toggleTitle = hasActiveExternal ? "一键软关闭外接屏" : "一键软开启外接屏"
            let toggleItem = NSMenuItem(
                title: toggleTitle,
                action: #selector(toggleAllExternal),
                keyEquivalent: ""
            )
            toggleItem.target = self
            if isHotKeyEnabled {
                toggleItem.keyEquivalent = "d"
                toggleItem.keyEquivalentModifierMask = [.control, .option]
            }
            menu.addItem(toggleItem)
            menu.addItem(NSMenuItem.separator())
        }

        // Individual External Displays
        if !externals.isEmpty {
            let sectionItem = NSMenuItem(title: "外接显示器（点击单独切换）", action: nil, keyEquivalent: "")
            sectionItem.isEnabled = false
            menu.addItem(sectionItem)

            for d in externals {
                let res = d.isOnline && !d.resolution.isEmpty ? " (\(d.resolution))" : " (已软关闭)"
                let item = NSMenuItem(
                    title: "\(d.name)\(res)",
                    action: #selector(toggleSingleDisplay(_:)),
                    keyEquivalent: ""
                )
                item.target = self
                item.tag = Int(d.id)
                item.state = d.isOnline ? .on : .off
                menu.addItem(item)
            }
        }

        // Built-in Display (read-only info)
        if !builtins.isEmpty {
            menu.addItem(NSMenuItem.separator())
            for d in builtins {
                let res = d.resolution.isEmpty ? "" : " (\(d.resolution))"
                let item = NSMenuItem(title: "内置：\(d.name)\(res)", action: nil, keyEquivalent: "")
                item.isEnabled = false
                menu.addItem(item)
            }
        }

        menu.addItem(NSMenuItem.separator())

        // Settings
        let hotKeyItem = NSMenuItem(
            title: "全局快捷键 (⌃⌥D)",
            action: #selector(toggleHotKeySetting),
            keyEquivalent: ""
        )
        hotKeyItem.target = self
        hotKeyItem.state = isHotKeyEnabled ? .on : .off
        menu.addItem(hotKeyItem)

        if #available(macOS 13.0, *) {
            let loginItem = NSMenuItem(
                title: "开机自动启动",
                action: #selector(toggleLaunchAtLogin),
                keyEquivalent: ""
            )
            loginItem.target = self
            loginItem.state = (SMAppService.mainApp.status == .enabled) ? .on : .off
            menu.addItem(loginItem)
        }

        let refreshItem = NSMenuItem(
            title: "刷新显示器列表",
            action: #selector(refreshAction),
            keyEquivalent: "r"
        )
        refreshItem.target = self
        menu.addItem(refreshItem)

        if hasDisabledExternal {
            let clearItem = NSMenuItem(
                title: "清除离线记录（已拔线时使用）",
                action: #selector(clearOfflineAction),
                keyEquivalent: ""
            )
            clearItem.target = self
            menu.addItem(clearItem)
        }

        menu.addItem(NSMenuItem.separator())

        let quitItem = NSMenuItem(
            title: "退出 DisplayToggle",
            action: #selector(quitAction),
            keyEquivalent: "q"
        )
        quitItem.target = self
        menu.addItem(quitItem)
    }

    // MARK: Actions

    @objc private func toggleAllExternal() {
        do {
            _ = try manager.toggleExternal()
            lastErrorMessage = nil
        } catch {
            lastErrorMessage = error.localizedDescription
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            self.refreshUI()
        }
    }

    @objc private func toggleSingleDisplay(_ sender: NSMenuItem) {
        let id = UInt32(sender.tag)
        let shouldEnable = (sender.state == .off)
        do {
            try manager.setDisplayEnabled(id: id, enabled: shouldEnable)
            lastErrorMessage = nil
        } catch {
            lastErrorMessage = error.localizedDescription
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            self.refreshUI()
        }
    }

    @objc private func toggleHotKeySetting() {
        isHotKeyEnabled.toggle()
        refreshUI()
    }

    @available(macOS 13.0, *)
    @objc private func toggleLaunchAtLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
            lastErrorMessage = nil
        } catch {
            lastErrorMessage = "开机自启设置失败（请将应用放到 /Applications 后重试）"
        }
    }

    @objc private func refreshAction() {
        lastErrorMessage = nil
        refreshUI()
    }

    @objc private func clearOfflineAction() {
        manager.clearOfflineRecords()
        lastErrorMessage = nil
        refreshUI()
    }

    @objc private func quitAction() {
        NSApp.terminate(nil)
    }
}

// MARK: - Entry Point

@main
struct DisplayToggleApp {
    static let delegate = AppDelegate()

    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.delegate = delegate
        app.run()
    }
}
