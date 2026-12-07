import Foundation
import CoreGraphics

struct CLIOutputDisplay: Codable {
    let id: UInt32
    let name: String
    let type: String
    let status: String
    let resolution: String
}

func printHelp() {
    let text = """
    dt (display-toggle) - macOS 外接显示器软开关命令行工具

    用法:
      dt [s|status] [--json]      查看所有显示器状态（默认）
      dt off|0 [ID|名称]          软关闭所有（或指定）外接显示器
      dt on|1  [ID|名称]          软开启所有（或指定）已关闭的外接显示器
      dt t|toggle [ID|名称]       一键切换外接显示器开关状态
      dt test [秒数]              安全测试：软关闭后自动恢复（默认 3 秒）
      dt reset                    清除已断开的离线记录
      dt help                     显示此帮助信息

    示例:
      dt                          查看状态
      dt t                        一键开关外接屏
      dt off                      软关闭外接屏
      dt on                       软开启外接屏
      dt off "Mi monitor"         按名称关闭指定外接屏
      dt s --json                 JSON 格式输出
    """
    print(text)
}

func printStatus(asJSON: Bool) {
    let displays = DisplayManager.shared.listDisplays()
    if asJSON {
        let items = displays.map { d in
            CLIOutputDisplay(
                id: d.id,
                name: d.name,
                type: d.isBuiltin ? "builtin" : "external",
                status: d.isOnline ? "on" : "off",
                resolution: d.resolution
            )
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(items), let str = String(data: data, encoding: .utf8) {
            print(str)
        }
        return
    }

    if displays.isEmpty {
        print("未检测到显示器")
        return
    }

    for d in displays {
        let role = d.isBuiltin ? "内置" : "外接"
        let state = d.isOnline ? "已开启" : "已软关闭"
        let res = d.resolution.isEmpty ? "" : " (\(d.resolution))"
        print("[\(d.id)] [\(role)] \(d.name)\(res) -> \(state)")
    }
}

func runCLI() -> Int32 {
    let args = Array(CommandLine.arguments.dropFirst())
    let cmd = args.first?.lowercased() ?? "status"
    let manager = DisplayManager.shared

    do {
        switch cmd {
        case "help", "-h", "--help":
            printHelp()
            return 0

        case "s", "status", "list", "ls":
            let asJSON = args.contains("--json")
            printStatus(asJSON: asJSON)
            return 0

        case "off", "0", "disable":
            let query = args.dropFirst().first
            let affected = try manager.disableExternal(query: query)
            if affected.isEmpty {
                print("外接显示器已经是关闭状态")
            } else {
                for d in affected {
                    print("已软关闭外接屏：[\(d.id)] \(d.name)")
                }
            }
            return 0

        case "on", "1", "enable":
            let query = args.dropFirst().first
            let affected = try manager.enableExternal(query: query)
            if affected.isEmpty {
                print("外接显示器已经是开启状态")
            } else {
                for d in affected {
                    print("已软开启外接屏：[\(d.id)] \(d.name)")
                }
            }
            return 0

        case "t", "toggle":
            let query = args.dropFirst().first
            let (turnedOn, affected) = try manager.toggleExternal(query: query)
            let action = turnedOn ? "已软开启" : "已软关闭"
            for d in affected {
                print("\(action)外接屏：[\(d.id)] \(d.name)")
            }
            return 0

        case "test":
            let seconds = Double(args.dropFirst().first ?? "3") ?? 3.0
            let clamped = max(1.0, min(seconds, 15.0))
            let affected = try manager.disableExternal()
            if affected.isEmpty {
                print("当前没有处于开启状态的外接显示器可测试")
                return 1
            }
            for d in affected {
                print("测试：已软关闭 [\(d.id)] \(d.name)，\(Int(clamped)) 秒后自动恢复...")
            }
            Thread.sleep(forTimeInterval: clamped)
            for d in affected {
                try manager.setDisplayEnabled(id: d.id, enabled: true)
                print("测试完成：已恢复 [\(d.id)] \(d.name)")
            }
            return 0

        case "reset":
            manager.clearOfflineRecords()
            print("已清除离线显示器记录")
            return 0

        default:
            fputs("未知命令：\(cmd)\n\n", stderr)
            printHelp()
            return 1
        }
    } catch {
        fputs("错误：\(error.localizedDescription)\n", stderr)
        return 1
    }
}

@main
struct DisplayToggleCLI {
    static func main() {
        exit(runCLI())
    }
}
