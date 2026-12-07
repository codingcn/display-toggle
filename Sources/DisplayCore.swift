import Foundation
import CoreGraphics
import AppKit
import Darwin

// MARK: - Dynamic SPI Loader (CoreGraphics / CoreDisplay)

private enum DisplaySPI {
    typealias ConfigureDisplayEnabledFn = @convention(c) (
        CGDisplayConfigRef?, CGDirectDisplayID, Bool
    ) -> CGError

    typealias DisplayCreateInfoDictFn = @convention(c) (
        CGDirectDisplayID
    ) -> Unmanaged<CFDictionary>?

    static let configureDisplayEnabled: ConfigureDisplayEnabledFn? = {
        let paths = [
            "/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics",
            "/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight",
        ]
        for path in paths {
            if let handle = dlopen(path, RTLD_LAZY),
               let sym = dlsym(handle, "CGSConfigureDisplayEnabled") {
                return unsafeBitCast(sym, to: ConfigureDisplayEnabledFn.self)
            }
        }
        return nil
    }()

    static let displayCreateInfoDictionary: DisplayCreateInfoDictFn? = {
        let paths = [
            "/System/Library/Frameworks/CoreDisplay.framework/CoreDisplay",
            "/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics",
        ]
        for path in paths {
            if let handle = dlopen(path, RTLD_LAZY),
               let sym = dlsym(handle, "CoreDisplay_DisplayCreateInfoDictionary") {
                return unsafeBitCast(sym, to: DisplayCreateInfoDictFn.self)
            }
        }
        return nil
    }()
}

// MARK: - Models

struct DisplayRecord: Codable, Equatable {
    let id: UInt32
    var name: String
    var vendor: UInt32
    var model: UInt32
    var serial: UInt32
    var isBuiltin: Bool
    var isOnline: Bool
    var isSoftDisabled: Bool
    var resolution: String
    var lastUpdated: Date
}

struct PersistedState: Codable {
    var displays: [UInt32: DisplayRecord] = [:]
}

enum DisplayToggleError: LocalizedError {
    case noExternalDisplay
    case cannotDisableBuiltin
    case wouldLeaveNoActiveDisplay
    case displayNotFound(String)
    case coreGraphicsFailed(String, CGError)

    var errorDescription: String? {
        switch self {
        case .noExternalDisplay:
            return "未检测到外接显示器（也没有已记录的软关闭外接屏）"
        case .cannotDisableBuiltin:
            return "安全保护：不支持关闭内置显示器"
        case .wouldLeaveNoActiveDisplay:
            return "安全保护：至少需要保留一个可用显示器，已阻止关闭"
        case .displayNotFound(let query):
            return "未找到匹配的显示器：\(query)"
        case .coreGraphicsFailed(let op, let err):
            return "\(op) 失败（CGError = \(err.rawValue)）"
        }
    }
}

// MARK: - DisplayManager

final class DisplayManager {
    static let shared = DisplayManager()

    private let stateFileURL: URL

    init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = appSupport.appendingPathComponent("DisplayToggle", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.stateFileURL = dir.appendingPathComponent("state.json")
    }

    // MARK: Persistence

    private func loadState() -> PersistedState {
        guard let data = try? Data(contentsOf: stateFileURL),
              let state = try? JSONDecoder().decode(PersistedState.self, from: data) else {
            return PersistedState()
        }
        return state
    }

    private func saveState(_ state: PersistedState) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(state) {
            try? data.write(to: stateFileURL, options: .atomic)
        }
    }

    func clearOfflineRecords() {
        var state = loadState()
        let onlineSet = Set(getOnlineDisplayIDs())
        state.displays = state.displays.filter { onlineSet.contains($0.key) }
        saveState(state)
    }

    // MARK: Querying Displays

    func getOnlineDisplayIDs() -> [CGDirectDisplayID] {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(UInt32(ids.count), &ids, &count) == .success else {
            return []
        }
        return Array(ids.prefix(Int(count)))
    }

    func getActiveDisplayIDs() -> [CGDirectDisplayID] {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(UInt32(ids.count), &ids, &count) == .success else {
            return []
        }
        return Array(ids.prefix(Int(count)))
    }

    private func screenNameMap() -> [CGDirectDisplayID: String] {
        var map: [CGDirectDisplayID: String] = [:]
        for screen in NSScreen.screens {
            if let num = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber {
                map[num.uint32Value] = screen.localizedName
            }
        }
        return map
    }

    private func resolveName(for id: CGDirectDisplayID, fallback: String?, screenNames: [CGDirectDisplayID: String]) -> String {
        if let fn = DisplaySPI.displayCreateInfoDictionary,
           let dict = fn(id)?.takeRetainedValue() as? [String: Any],
           let names = dict["DisplayProductName"] as? [String: String],
           let name = names["zh_CN"] ?? names["en_US"] ?? names.values.first,
           !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return name
        }
        if let nsName = screenNames[id], !nsName.isEmpty {
            return nsName
        }
        if let fallback = fallback, !fallback.isEmpty {
            return fallback
        }
        return CGDisplayIsBuiltin(id) != 0 ? "Built-in Display" : "External Display #\(id)"
    }

    private func resolveResolution(for id: CGDirectDisplayID) -> String {
        guard let mode = CGDisplayCopyDisplayMode(id) else {
            let w = CGDisplayPixelsWide(id)
            let h = CGDisplayPixelsHigh(id)
            return w > 0 && h > 0 ? "\(w)×\(h)" : ""
        }
        let w = mode.width
        let h = mode.height
        let hz = Int(mode.refreshRate.rounded())
        if hz > 0 {
            return "\(w)×\(h) @ \(hz)Hz"
        }
        return "\(w)×\(h)"
    }

    /// Synchronizes live online displays with persisted soft-disabled records.
    func listDisplays() -> [DisplayRecord] {
        var state = loadState()
        let onlineIDs = getOnlineDisplayIDs()
        let onlineSet = Set(onlineIDs)
        let screenNames = screenNameMap()
        let now = Date()

        // Update all currently online displays
        for id in onlineIDs {
            let builtin = CGDisplayIsBuiltin(id) != 0
            let existing = state.displays[id]
            let name = resolveName(for: id, fallback: existing?.name, screenNames: screenNames)
            let record = DisplayRecord(
                id: id,
                name: name,
                vendor: CGDisplayVendorNumber(id),
                model: CGDisplayModelNumber(id),
                serial: CGDisplaySerialNumber(id),
                isBuiltin: builtin,
                isOnline: true,
                isSoftDisabled: false,
                resolution: resolveResolution(for: id),
                lastUpdated: now
            )
            state.displays[id] = record
        }

        // Keep only non-online displays that were explicitly soft-disabled
        for (id, var rec) in state.displays where !onlineSet.contains(id) {
            if rec.isSoftDisabled && !rec.isBuiltin {
                rec.isOnline = false
                state.displays[id] = rec
            } else {
                state.displays.removeValue(forKey: id)
            }
        }

        saveState(state)

        return state.displays.values.sorted { lhs, rhs in
            if lhs.isBuiltin != rhs.isBuiltin {
                return !lhs.isBuiltin // external displays first
            }
            return lhs.id < rhs.id
        }
    }

    func externalDisplays() -> [DisplayRecord] {
        listDisplays().filter { !$0.isBuiltin }
    }

    // MARK: Enable / Disable

    private func configureDisplayEnabled(_ id: CGDirectDisplayID, enabled: Bool) throws {
        var config: CGDisplayConfigRef?
        let beginErr = CGBeginDisplayConfiguration(&config)
        guard beginErr == .success, let cfg = config else {
            throw DisplayToggleError.coreGraphicsFailed("CGBeginDisplayConfiguration", beginErr)
        }

        guard let configureFn = DisplaySPI.configureDisplayEnabled else {
            throw DisplayToggleError.coreGraphicsFailed("加载 CGSConfigureDisplayEnabled", .notImplemented)
        }
        let setErr = configureFn(cfg, id, enabled)
        if setErr != .success {
            CGCancelDisplayConfiguration(cfg)
            throw DisplayToggleError.coreGraphicsFailed("CGSConfigureDisplayEnabled", setErr)
        }

        // Use .forSession so a reboot/relogin always safely restores display output
        let completeErr = CGCompleteDisplayConfiguration(cfg, .forSession)
        if completeErr != .success {
            throw DisplayToggleError.coreGraphicsFailed("CGCompleteDisplayConfiguration", completeErr)
        }
    }

    func setDisplayEnabled(id: UInt32, enabled: Bool) throws {
        let all = listDisplays()
        guard let target = all.first(where: { $0.id == id }) else {
            throw DisplayToggleError.displayNotFound("\(id)")
        }

        if target.isBuiltin {
            throw DisplayToggleError.cannotDisableBuiltin
        }

        if !enabled {
            let activeOthers = getActiveDisplayIDs().filter { $0 != id }
            if activeOthers.isEmpty {
                throw DisplayToggleError.wouldLeaveNoActiveDisplay
            }
            if !target.isOnline && target.isSoftDisabled {
                return // already disabled
            }
            try configureDisplayEnabled(id, enabled: false)

            var state = loadState()
            var updated = target
            updated.isOnline = false
            updated.isSoftDisabled = true
            updated.lastUpdated = Date()
            state.displays[id] = updated
            saveState(state)
        } else {
            if target.isOnline {
                return // already enabled
            }
            try configureDisplayEnabled(id, enabled: true)

            var state = loadState()
            var updated = target
            updated.isOnline = true
            updated.isSoftDisabled = false
            updated.lastUpdated = Date()
            state.displays[id] = updated
            saveState(state)
        }
    }

    func matchExternalDisplays(query: String?) throws -> [DisplayRecord] {
        let externals = externalDisplays()
        if externals.isEmpty {
            throw DisplayToggleError.noExternalDisplay
        }
        guard let q = query?.trimmingCharacters(in: .whitespacesAndNewlines), !q.isEmpty else {
            return externals
        }
        if let numID = UInt32(q) {
            let matched = externals.filter { $0.id == numID }
            if !matched.isEmpty { return matched }
        }
        let lower = q.lowercased()
        let matched = externals.filter { $0.name.lowercased().contains(lower) }
        if matched.isEmpty {
            throw DisplayToggleError.displayNotFound(q)
        }
        return matched
    }

    /// Disables matched external displays. Returns affected displays.
    @discardableResult
    func disableExternal(query: String? = nil) throws -> [DisplayRecord] {
        let targets = try matchExternalDisplays(query: query)
        var changed: [DisplayRecord] = []
        for d in targets where d.isOnline {
            try setDisplayEnabled(id: d.id, enabled: false)
            changed.append(d)
        }
        return changed
    }

    /// Re-enables matched soft-disabled external displays. Returns affected displays.
    @discardableResult
    func enableExternal(query: String? = nil) throws -> [DisplayRecord] {
        let targets = try matchExternalDisplays(query: query)
        var changed: [DisplayRecord] = []
        for d in targets where !d.isOnline {
            try setDisplayEnabled(id: d.id, enabled: true)
            changed.append(d)
        }
        return changed
    }

    /// If any matched external display is online, disables online ones; otherwise enables soft-disabled ones.
    /// Returns (turnedOn: Bool, affected: [DisplayRecord]).
    @discardableResult
    func toggleExternal(query: String? = nil) throws -> (turnedOn: Bool, affected: [DisplayRecord]) {
        let targets = try matchExternalDisplays(query: query)
        let onlineTargets = targets.filter { $0.isOnline }
        if !onlineTargets.isEmpty {
            var changed: [DisplayRecord] = []
            for d in onlineTargets {
                try setDisplayEnabled(id: d.id, enabled: false)
                changed.append(d)
            }
            return (false, changed)
        } else {
            var changed: [DisplayRecord] = []
            for d in targets {
                try setDisplayEnabled(id: d.id, enabled: true)
                changed.append(d)
            }
            return (true, changed)
        }
    }
}
