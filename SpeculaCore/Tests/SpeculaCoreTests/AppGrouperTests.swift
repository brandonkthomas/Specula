import Foundation
import Testing
@testable import SpeculaCore

struct AppGrouperTests {
    private func groups(_ processes: [ProcessSample]) -> [Int32: AppGroup] {
        var result: [Int32: AppGroup] = [:]
        for group in AppGrouper().group(processes) { group.pids.forEach { result[$0] = group } }
        return result
    }

    @Test func helpersCountTowardTheResponsibleApp() {
        let result = groups([
            ProcessSample(pid: 10, name: "Example", path: "/Applications/Example.app/Contents/MacOS/Example", cpuPercent: 5),
            ProcessSample(pid: 11, responsiblePID: 10, name: "com.apple.WebKit.WebContent",
                          path: "/System/Library/Frameworks/WebKit.framework/XPCServices/com.apple.WebKit.WebContent", cpuPercent: 20),
            ProcessSample(pid: 12, ppid: 10, name: "helper", path: "/Applications/Example.app/Contents/Frameworks/Helper.app/Contents/MacOS/helper"),
        ])
        #expect(result[11]?.id == result[10]?.id)
        #expect(result[12]?.id == result[10]?.id)
        #expect(result[10]?.cpuPercent == 25)
        #expect(result[10]?.bundlePath == "/Applications/Example.app")
    }

    @Test func aCommandCountsTowardTheTerminalItRunsIn() {
        let result = groups([
            ProcessSample(pid: 10, name: "Term", path: "/Applications/Term.app/Contents/MacOS/Term"),
            ProcessSample(pid: 11, ppid: 10, name: "zsh", path: "/bin/zsh"),
            ProcessSample(pid: 12, ppid: 11, name: "node", path: "/opt/homebrew/bin/node"),
        ])
        #expect(result[12]?.id == result[10]?.id)
    }

    @Test func systemProcessesAndLooseToolsKeepApart() {
        let result = groups([
            ProcessSample(pid: 0, name: "kernel_task"),
            ProcessSample(pid: 20, name: "WindowServer", path: "/System/Library/PrivateFrameworks/SkyLight.framework/Resources/WindowServer", uid: 88),
            ProcessSample(pid: 21, name: "tool", path: "/opt/tool/bin/tool", uid: 501),
            ProcessSample(pid: 22, name: "tailscaled", path: "/usr/local/bin/tailscaled", uid: 0),
        ])
        #expect(result[0]?.id == AppGrouper.systemGroupID)
        #expect(result[20]?.id == AppGrouper.systemGroupID)
        #expect(result[21]?.id == "exec:tool")
        #expect(result[22]?.id == "exec:tailscaled")
    }

    @Test func aBackgroundAppCountsTowardTheAppThatStartedIt() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        func app(_ name: String, agent: Bool) throws -> String {
            let contents = root.appendingPathComponent("\(name).app/Contents")
            try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
            let info: [String: Any] = ["CFBundleIdentifier": "test.\(name)", "CFBundlePackageType": "APPL", "LSUIElement": agent]
            try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: contents.appendingPathComponent("Info.plist"))
            return contents.path + "/MacOS/\(name)"
        }
        let result = groups([
            ProcessSample(pid: 10, name: "Host", path: try app("Host", agent: false)),
            ProcessSample(pid: 11, ppid: 10, name: "Agent", path: try app("Agent", agent: true)),
            ProcessSample(pid: 12, ppid: 1, name: "Agent", path: try app("Agent", agent: true)),
        ])
        #expect(result[11]?.id == "test.Host")
        #expect(result[12]?.id == "test.Agent")
    }
}
