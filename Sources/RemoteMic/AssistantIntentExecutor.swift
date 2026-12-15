import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

/// 执行解析出来的意图，并把结果整理成一句可以直接显示、也可以念出来的话。
///
/// 只做「已经确认能做的事」：认不出的意图在上一段就被挡住了，这里不做兜底猜测。
final class AssistantIntentExecutor {
    struct Outcome: Equatable {
        let message: String
        let succeeded: Bool

        static func ok(_ message: String) -> Outcome {
            Outcome(message: message, succeeded: true)
        }

        static func failure(_ message: String) -> Outcome {
            Outcome(message: message, succeeded: false)
        }
    }

    typealias Completion = (Outcome) -> Void

    private let localization: LocalizationStore

    init(localization: LocalizationStore) {
        self.localization = localization
    }

    func execute(_ intent: AssistantIntent, completion: @escaping Completion) {
        switch intent {
        case .cancel:
            completion(.ok(text("assistant.result.cancelled")))
        case .unrecognized:
            completion(.failure(text("assistant.result.unrecognized")))
        case .wakeScreen:
            runShell("/usr/bin/caffeinate", ["-u", "-t", "1"]) { succeeded, _ in
                completion(succeeded
                    ? .ok(self.text("assistant.result.wake_screen"))
                    : .failure(self.text("assistant.result.failed")))
            }
        case .sleepDisplay:
            runShell("/usr/bin/pmset", ["displaysleepnow"]) { succeeded, _ in
                completion(succeeded
                    ? .ok(self.text("assistant.result.sleep_display"))
                    : .failure(self.text("assistant.result.failed")))
            }
        case .lockScreen:
            lockScreen(completion: completion)
        case .sleepMac:
            runShell("/usr/bin/pmset", ["sleepnow"]) { succeeded, _ in
                completion(succeeded
                    ? .ok(self.text("assistant.result.sleep_mac"))
                    : .failure(self.text("assistant.result.failed")))
            }
        case let .setMute(muted):
            setMute(muted, completion: completion)
        case let .adjustVolume(direction):
            adjustVolume(direction, completion: completion)
        case .toggleDarkMode:
            toggleDarkMode(completion: completion)
        case .screenshot:
            inject(.screenshot, successKey: "assistant.result.screenshot", completion: completion)
        case .showDesktop:
            inject(.showDesktop, successKey: "assistant.result.show_desktop", completion: completion)
        case .missionControl:
            inject(.missionControl, successKey: "assistant.result.mission_control", completion: completion)
        case .appSwitcher:
            inject(.appSwitcher, successKey: "assistant.result.app_switcher", completion: completion)
        case .closeWindow:
            inject(.commandClose, successKey: "assistant.result.close_window", completion: completion)
        case .minimizeWindow:
            inject(.commandMinimize, successKey: "assistant.result.minimize_window", completion: completion)
        case .quitFrontApp:
            inject(.commandQuit, successKey: "assistant.result.quit_front_app", completion: completion)
        case .emptyTrash:
            emptyTrash(completion: completion)
        case .cleanJunk:
            cleanJunk(completion: completion)
        case let .openApplication(name):
            openApplication(named: name, completion: completion)
        case let .search(term):
            openURL("https://www.bing.com/search?q=\(queryEncoded(term))", term: term, completion: completion)
        case let .openWebsite(address):
            let normalized = address.contains("://") ? address : "https://\(address)"
            openURL(normalized, term: address, completion: completion)
        case let .typeText(value):
            typeText(value, completion: completion)
        case let .answer(query):
            completion(.ok(answer(query)))
        case let .delegate(tool, prompt):
            delegate(tool: tool, prompt: prompt, completion: completion)
        }
    }

    // MARK: - 系统动作

    private func inject(
        _ action: ButtonAction,
        successKey: String,
        completion: @escaping Completion
    ) {
        let submitted = KeyboardInjector.send(action)
        completion(submitted ? .ok(text(successKey)) : .failure(text("assistant.result.permission_denied")))
    }

    private func lockScreen(completion: @escaping Completion) {
        let path = "/System/Library/CoreServices/Menu Extras/User.menu/Contents/Resources/CGSession"
        guard FileManager.default.isExecutableFile(atPath: path) else {
            inject(.lockScreen, successKey: "assistant.result.lock_screen", completion: completion)
            return
        }
        runShell(path, ["-suspend"]) { succeeded, _ in
            if succeeded {
                completion(.ok(self.text("assistant.result.lock_screen")))
            } else {
                self.inject(.lockScreen, successKey: "assistant.result.lock_screen", completion: completion)
            }
        }
    }

    private func setMute(_ muted: Bool, completion: @escaping Completion) {
        let script = "set volume output muted \(muted ? "true" : "false")"
        runShell("/usr/bin/osascript", ["-e", script]) { succeeded, _ in
            completion(succeeded
                ? .ok(self.text(muted ? "assistant.result.mute" : "assistant.result.unmute"))
                : .failure(self.text("assistant.result.failed")))
        }
    }

    private func adjustVolume(_ direction: AssistantVolumeDirection, completion: @escaping Completion) {
        let delta = direction == .up ? 6 : -6
        let script = """
        set currentVolume to output volume of (get volume settings)
        set nextVolume to currentVolume + \(delta)
        if nextVolume > 100 then set nextVolume to 100
        if nextVolume < 0 then set nextVolume to 0
        set volume output volume nextVolume
        set volume output muted false
        return nextVolume
        """
        runShell("/usr/bin/osascript", ["-e", script]) { _, output in
            let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let value = Int(trimmed) else {
                completion(.failure(self.text("assistant.result.failed")))
                return
            }
            completion(.ok(String(
                format: self.text("assistant.result.volume"),
                locale: self.localization.locale,
                arguments: [value]
            )))
        }
    }

    private func toggleDarkMode(completion: @escaping Completion) {
        let script = "tell application \"System Events\" to tell appearance preferences to set dark mode to not dark mode"
        runShell("/usr/bin/osascript", ["-e", script]) { _, output in
            let enabled = output.contains("true")
            completion(.ok(self.text(enabled
                ? "assistant.result.dark_mode_on"
                : "assistant.result.dark_mode_off")))
        }
    }

    private func emptyTrash(completion: @escaping Completion) {
        let script = "tell application \"Finder\" to empty trash"
        runShell("/usr/bin/osascript", ["-e", script]) { succeeded, _ in
            completion(succeeded
                ? .ok(self.text("assistant.result.empty_trash"))
                : .failure(self.text("assistant.result.failed")))
        }
    }

    // MARK: - 打开与代笔

    private func openApplication(named name: String, completion: @escaping Completion) {
        runShell("/usr/bin/open", ["-a", name]) { succeeded, _ in
            completion(succeeded
                ? .ok(String(
                    format: self.text("assistant.result.open_application"),
                    locale: self.localization.locale,
                    arguments: [name]
                ))
                : .failure(String(
                    format: self.text("assistant.result.application_missing"),
                    locale: self.localization.locale,
                    arguments: [name]
                )))
        }
    }

    private func openURL(_ address: String, term: String, completion: @escaping Completion) {
        guard let url = URL(string: address) else {
            completion(.failure(self.text("assistant.result.failed")))
            return
        }
        NSWorkspace.shared.open(url)
        completion(.ok(String(
            format: self.text("assistant.result.open_url"),
            locale: self.localization.locale,
            arguments: [term]
        )))
    }

    private func queryEncoded(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? value
    }

    private func typeText(_ value: String, completion: @escaping Completion) {
        guard AXIsProcessTrusted() else {
            completion(.failure(text("assistant.result.permission_denied")))
            return
        }
        let source = CGEventSource(stateID: .hidSystemState)
        var buffer = Array(value.utf16)
        while !buffer.isEmpty {
            let chunk = Array(buffer.prefix(16))
            buffer.removeFirst(chunk.count)
            guard let down = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: true) else { continue }
            down.keyboardSetUnicodeString(stringLength: chunk.count, unicodeString: chunk)
            down.post(tap: .cghidEventTap)
            guard let up = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: false) else { continue }
            up.keyboardSetUnicodeString(stringLength: chunk.count, unicodeString: chunk)
            up.post(tap: .cghidEventTap)
            usleep(2_000)
        }
        completion(.ok(text("assistant.result.typed")))
    }

    // MARK: - 外部工具

    private func delegate(tool: String, prompt: String, completion: @escaping Completion) {
        let name = AssistantAgentProfile.profile(id: tool)?.displayName ?? tool
        AssistantAgentRunner.shared.run(tool: tool, prompt: prompt) { result in
            switch result.summary {
            case "not_installed":
                completion(.failure(String(
                    format: self.text("assistant.result.agent_missing"),
                    locale: self.localization.locale,
                    arguments: [name]
                )))
            case "no_output", "launch_failed", "unknown_tool":
                completion(.failure(String(
                    format: self.text("assistant.result.agent_failed"),
                    locale: self.localization.locale,
                    arguments: [name]
                )))
            default:
                completion(Outcome(
                    message: String(
                        format: self.text(result.succeeded
                            ? "assistant.result.agent_reply"
                            : "assistant.result.agent_error"),
                        locale: self.localization.locale,
                        arguments: [name, result.summary]
                    ),
                    succeeded: result.succeeded
                ))
            }
        }
    }

    // MARK: - 查询

    private func answer(_ query: AssistantQuery) -> String {
        switch query {
        case .time:
            let formatter = DateFormatter()
            formatter.locale = localization.locale
            formatter.dateFormat = "HH:mm"
            return formatter.string(from: Date())
        case .date:
            let formatter = DateFormatter()
            formatter.locale = localization.locale
            formatter.dateStyle = .full
            return formatter.string(from: Date())
        case .battery:
            guard let output = runShellSync("/usr/bin/pmset", ["-g", "batt"]),
                  let match = output.range(of: #"(\d+)%"#, options: .regularExpression) else {
                return text("assistant.result.unknown_value")
            }
            return String(
                format: text("assistant.result.battery"),
                locale: localization.locale,
                arguments: [String(output[match])]
            )
        case .diskSpace:
            guard let values = try? URL(fileURLWithPath: NSHomeDirectory())
                .resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]),
                let capacity = values.volumeAvailableCapacityForImportantUsage else {
                return text("assistant.result.unknown_value")
            }
            let formatter = ByteCountFormatter()
            formatter.countStyle = .file
            return String(
                format: text("assistant.result.disk_space"),
                locale: localization.locale,
                arguments: [formatter.string(fromByteCount: capacity)]
            )
        case .frontmostApp:
            guard let name = NSWorkspace.shared.frontmostApplication?.localizedName else {
                return text("assistant.result.unknown_value")
            }
            return String(
                format: text("assistant.result.frontmost_app"),
                locale: localization.locale,
                arguments: [name]
            )
        }
    }

    // MARK: - 清理

    /// 只清可以重新生成的东西：Xcode 派生数据、30 天没动过的用户缓存、废纸篓。
    /// 不碰文档、桌面、下载和任何用户内容。
    private func cleanJunk(completion: @escaping Completion) {
        DispatchQueue.global(qos: .userInitiated).async {
            let fileManager = FileManager.default
            let home = fileManager.homeDirectoryForCurrentUser
            let cutoff = Date().addingTimeInterval(-30 * 24 * 60 * 60)
            var freed: Int64 = 0
            var removed = 0

            let targets: [(url: URL, requiresAge: Bool)] = [
                (home.appendingPathComponent("Library/Developer/Xcode/DerivedData"), false),
                (home.appendingPathComponent("Library/Caches"), true),
                (home.appendingPathComponent(".Trash"), false),
            ]

            for target in targets {
                guard let items = try? fileManager.contentsOfDirectory(
                    at: target.url,
                    includingPropertiesForKeys: [.contentModificationDateKey, .isDirectoryKey],
                    options: [.skipsHiddenFiles]
                ) else { continue }
                for item in items {
                    if target.requiresAge {
                        let modified = (try? item.resourceValues(forKeys: [.contentModificationDateKey]))?
                            .contentModificationDate
                        if let modified, modified > cutoff { continue }
                    }
                    let size = Self.directorySize(item)
                    guard (try? fileManager.removeItem(at: item)) != nil else { continue }
                    freed += size
                    removed += 1
                }
            }

            let formatter = ByteCountFormatter()
            formatter.countStyle = .file
            let sizeText = formatter.string(fromByteCount: freed)
            DispatchQueue.main.async {
                if freed == 0 {
                    completion(.ok(self.text("assistant.result.nothing_to_clean")))
                } else {
                    completion(.ok(String(
                        format: self.text("assistant.result.cleaned"),
                        locale: self.localization.locale,
                        arguments: [sizeText, removed]
                    )))
                }
            }
        }
    }

    private static func directorySize(_ url: URL) -> Int64 {
        let keys: Set<URLResourceKey> = [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .isRegularFileKey]
        guard let enumerator = FileManager.default.enumerator(
            at: url,
            includingPropertiesForKeys: Array(keys),
            options: [.skipsHiddenFiles],
            errorHandler: { _, _ in true }
        ) else { return 0 }
        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            guard let values = try? fileURL.resourceValues(forKeys: keys),
                  values.isRegularFile == true else { continue }
            total += Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? 0)
        }
        return total
    }

    // MARK: - 进程

    private func runShell(
        _ path: String,
        _ arguments: [String],
        completion: @escaping (Bool, String) -> Void
    ) {
        DispatchQueue.global(qos: .userInitiated).async {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: path)
            process.arguments = arguments
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = Pipe()
            process.standardInput = FileHandle.nullDevice
            do {
                try process.run()
            } catch {
                DispatchQueue.main.async { completion(false, "") }
                return
            }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            let output = String(data: data, encoding: .utf8) ?? ""
            let succeeded = process.terminationStatus == 0
            DispatchQueue.main.async { completion(succeeded, output) }
        }
    }

    private func runShellSync(_ path: String, _ arguments: [String]) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = Pipe()
        process.standardInput = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return nil
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private func text(_ key: String) -> String {
        localization.text(key)
    }
}