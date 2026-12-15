import AppKit
import ApplicationServices
import Foundation

/// 一条外部命令行工具的定义。只描述「怎么用一句话调用它」，不描述会话。
struct AssistantAgentProfile {
    let id: String
    let displayName: String
    /// 按顺序找第一个存在的可执行文件名。
    let executableNames: [String]
    /// 只读参数：不会写文件、不会执行用户代码。
    let arguments: (String) -> [String]

    static let all: [AssistantAgentProfile] = [
        AssistantAgentProfile(
            id: "claude",
            displayName: "Claude Code",
            executableNames: ["claude"],
            arguments: { ["-p", $0, "--permission-mode", "plan"] }
        ),
        AssistantAgentProfile(
            id: "codex",
            displayName: "Codex",
            executableNames: ["codex"],
            arguments: { ["exec", "--skip-git-repo-check", "-s", "read-only", $0] }
        ),
        AssistantAgentProfile(
            id: "doubao",
            displayName: "豆包",
            executableNames: ["doubao"],
            arguments: { ["-p", $0, "--permission-mode", "plan"] }
        ),
        AssistantAgentProfile(
            id: "opencode",
            displayName: "OpenCode",
            executableNames: ["opencode"],
            arguments: { ["run", $0] }
        ),
    ]

    static func profile(id: String) -> AssistantAgentProfile? {
        all.first { $0.id == id }
    }
}

/// 把一句话交给外部命令行工具，等一条结论回来。
///
/// 只跑只读模式：语音可能听错，这个入口不承担写文件和执行代码的风险。
final class AssistantAgentRunner {
    struct Result {
        let succeeded: Bool
        let summary: String
    }

    static let shared = AssistantAgentRunner()

    /// GUI 进程的 PATH 很短，按常见安装位置自己找。
    private static let searchDirectories = [
        "/opt/homebrew/bin",
        "/usr/local/bin",
        "/usr/bin",
        NSString(string: "~/.local/bin").expandingTildeInPath,
        NSString(string: "~/.bun/bin").expandingTildeInPath,
        NSString(string: "~/.cargo/bin").expandingTildeInPath,
        NSString(string: "~/.npm-global/bin").expandingTildeInPath,
    ]

    private let timeout: TimeInterval = 120

    func isInstalled(_ profile: AssistantAgentProfile) -> Bool {
        Self.resolveExecutable(profile) != nil
    }

    func run(tool: String, prompt: String, completion: @escaping (Result) -> Void) {
        guard let profile = AssistantAgentProfile.profile(id: tool) else {
            completion(Result(succeeded: false, summary: "unknown_tool"))
            return
        }
        guard let executable = Self.resolveExecutable(profile) else {
            completion(Result(succeeded: false, summary: "not_installed"))
            return
        }

        let process = Process()
        process.executableURL = executable
        process.arguments = profile.arguments(prompt)
        process.currentDirectoryURL = Self.workingDirectory()
        var environment = ProcessInfo.processInfo.environment
        environment["TERM"] = "dumb"
        let path = Self.searchDirectories.joined(separator: ":") +
            ":" + (environment["PATH"] ?? "")
        environment["PATH"] = path
        process.environment = environment
        process.standardInput = FileHandle.nullDevice

        let output = Pipe()
        process.standardOutput = output
        process.standardError = output

        do {
            try process.run()
        } catch {
            completion(Result(succeeded: false, summary: "launch_failed"))
            return
        }

        let deadline = DispatchWorkItem { [weak process] in
            guard let process, process.isRunning else { return }
            process.terminate()
            AppLogger.shared.write("ASSISTANT agent result=timeout tool=\(profile.id)")
        }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout, execute: deadline)

        DispatchQueue.global(qos: .userInitiated).async {
            let data = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            deadline.cancel()
            let raw = String(data: data, encoding: .utf8) ?? ""
            let succeeded = process.terminationStatus == 0
            let summary = Self.summarize(raw, succeeded: succeeded)
            AppLogger.shared.write(
                "ASSISTANT agent result=\(succeeded ? "success" : "failure") tool=\(profile.id) " +
                    "status=\(process.terminationStatus) output_present=\(!raw.isEmpty)"
            )
            DispatchQueue.main.async {
                completion(Result(succeeded: succeeded, summary: summary))
            }
        }
    }

    // MARK: - 私有

    private static func resolveExecutable(_ profile: AssistantAgentProfile) -> URL? {
        let fileManager = FileManager.default
        for name in profile.executableNames {
            if name.contains("/"), fileManager.isExecutableFile(atPath: name) {
                return URL(fileURLWithPath: name)
            }
            for directory in searchDirectories {
                let candidate = (directory as NSString).appendingPathComponent(name)
                if fileManager.isExecutableFile(atPath: candidate) {
                    return URL(fileURLWithPath: candidate)
                }
            }
        }
        return nil
    }

    /// 有前台文档就用文档所在目录，否则用个人目录。
    private static func workingDirectory() -> URL {
        let home = FileManager.default.homeDirectoryForCurrentUser
        guard AXIsProcessTrusted() else { return home }
        let system = AXUIElementCreateSystemWide()
        var app: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedApplicationAttribute as CFString, &app) == .success,
              let app, CFGetTypeID(app) == AXUIElementGetTypeID() else { return home }
        var window: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app as! AXUIElement, kAXFocusedWindowAttribute as CFString, &window) == .success,
              let window, CFGetTypeID(window) == AXUIElementGetTypeID() else { return home }
        var document: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window as! AXUIElement, kAXDocumentAttribute as CFString, &document) == .success,
              let path = document as? String, !path.isEmpty else { return home }
        let url = path.hasPrefix("/") ? URL(fileURLWithPath: path) : URL(string: path)
        guard let url else { return home }
        return url.deletingLastPathComponent()
    }

    /// 只留一行结论：最后一段有内容的话，去掉 ANSI 与多余空白。
    private static func summarize(_ raw: String, succeeded: Bool) -> String {
        let cleaned = raw
            .replacingOccurrences(of: "\u{1B}\\[[0-9;]*[A-Za-z]", with: "", options: .regularExpression)
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard let last = succeeded ? cleaned.last : cleaned.first else {
            return succeeded ? "" : "no_output"
        }
        return String(last.prefix(160))
    }
}