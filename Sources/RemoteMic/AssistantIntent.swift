import Foundation

enum AssistantVolumeDirection: Equatable {
    case up
    case down
}

/// 助手能听懂的一句话。
///
/// 只描述「用户要什么」，不包含任何执行细节；执行由 `AssistantIntentExecutor` 负责。
enum AssistantIntent: Equatable {
    case wakeScreen
    case sleepDisplay
    case lockScreen
    case sleepMac
    case setMute(Bool)
    case adjustVolume(AssistantVolumeDirection)
    case toggleDarkMode
    case screenshot
    case showDesktop
    case missionControl
    case appSwitcher
    case closeWindow
    case minimizeWindow
    case quitFrontApp
    case emptyTrash
    case cleanJunk
    case openApplication(String)
    case search(String)
    case openWebsite(String)
    case typeText(String)
    case answer(AssistantQuery)
    /// 交给外部命令行工具，只读跑一次，只回一行结论。
    case delegate(tool: String, prompt: String)
    case cancel
    case unrecognized(String)
}

enum AssistantQuery: Equatable {
    case time
    case date
    case battery
    case diskSpace
    case frontmostApp
}

/// 本地意图解析。不做任何网络请求，也不猜：认不出就返回 `.unrecognized`，
/// 由界面原样回显并让用户重说。
enum AssistantIntentResolver {
    /// 这些词只表示「算了」，不参与后续匹配。
    private static let cancelWords: Set<String> = [
        "取消", "算了", "不用了", "没事", "没事了", "退出", "停止",
        "cancel", "never mind", "stop",
    ]

    /// 开头可以被抹掉的客套与助动词。按长度倒序匹配，避免「帮我」被「帮」截断。
    private static let leadingFillers = [
        "请你帮我", "麻烦你帮我", "能不能帮我", "可以帮我", "帮我", "帮忙",
        "麻烦", "请", "给我", "我想要", "我要", "我想", "你", "能不能", "可以",
        "please", "could you", "can you",
    ]

    private static let trailingFillers = ["一下", "一遍", "吧", "好吗", "可以吗", "please"]

    static func resolve(_ raw: String) -> AssistantIntent {
        let trimmed = normalize(raw)
        guard !trimmed.isEmpty else { return .unrecognized(raw) }
        if cancelWords.contains(trimmed) { return .cancel }

        let text = stripFillers(trimmed)

        if let intent = resolveScreen(text) { return intent }
        if let intent = resolveSystem(text) { return intent }
        if let intent = resolveWindow(text) { return intent }
        if let intent = resolveMaintenance(text) { return intent }
        if let intent = resolveAnswer(text) { return intent }
        if let intent = resolveDelegate(text) { return intent }
        if let intent = resolveTypeText(text) { return intent }
        if let intent = resolveOpen(text) { return intent }

        return .unrecognized(trimmed)
    }

    // MARK: - 归一化

    private static func normalize(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let dropped = CharacterSet(charactersIn: "。．.，,！!？?、；;：: 　\n\t\"“”'‘’")
        text = text.trimmingCharacters(in: dropped)
        return text
    }

    private static func stripFillers(_ text: String) -> String {
        var current = text
        var changed = true
        while changed {
            changed = false
            let lower = current.lowercased()
            for filler in leadingFillers where lower.hasPrefix(filler) {
                current = String(current.dropFirst(filler.count))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                changed = true
                break
            }
        }
        for filler in trailingFillers where current.hasSuffix(filler) && current.count > filler.count {
            current = String(current.dropLast(filler.count))
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let dropped = CharacterSet(charactersIn: "。．.，,！!？?、")
        return current.trimmingCharacters(in: dropped)
    }

    private static func containsAny(_ text: String, _ needles: [String]) -> Bool {
        let lower = text.lowercased()
        return needles.contains { lower.contains($0) }
    }

    // MARK: - 屏幕与电源

    private static func resolveScreen(_ text: String) -> AssistantIntent? {
        if containsAny(text, ["熄屏", "息屏", "关闭屏幕", "关掉屏幕", "关屏幕", "黑屏", "turn off the screen"]) {
            return .sleepDisplay
        }
        if containsAny(text, ["亮屏", "点亮屏幕", "唤醒屏幕", "打开屏幕", "屏幕亮", "亮一下屏幕", "wake the screen", "wake screen"]) {
            return .wakeScreen
        }
        // 「打开电脑屏幕」「把屏幕打开」不是固定短语，按词组合判断。
        if text.contains("屏幕") && containsAny(text, ["打开", "点亮", "唤醒", "亮", "开"]) {
            return .wakeScreen
        }
        if containsAny(text, ["锁屏", "锁定屏幕", "锁定电脑", "lock screen", "lock the screen"]) {
            return .lockScreen
        }
        if containsAny(text, ["睡眠", "休眠", "sleep", "睡觉"]) && !containsAny(text, ["睡眠模式"]) {
            return .sleepMac
        }
        if containsAny(text, ["深色模式", "暗色模式", "夜间模式", "dark mode", "浅色模式", "light mode"]) {
            return .toggleDarkMode
        }
        return nil
    }

    // MARK: - 系统

    private static func resolveSystem(_ text: String) -> AssistantIntent? {
        if containsAny(text, ["取消静音", "解除静音", "打开声音", "恢复声音", "unmute"]) {
            return .setMute(false)
        }
        if containsAny(text, ["静音", "mute"]) {
            return .setMute(true)
        }
        if containsAny(text, ["音量"]) {
            if containsAny(text, ["大", "加", "上", "调高", "up", "louder"]) {
                return .adjustVolume(.up)
            }
            if containsAny(text, ["小", "减", "下", "调低", "down", "quieter"]) {
                return .adjustVolume(.down)
            }
        }
        if containsAny(text, ["截屏", "截图", "截个屏", "截个图", "screenshot", "screen shot", "抓屏"])
            || (text.contains("截") && text.contains("屏")) {
            return .screenshot
        }
        if containsAny(text, ["显示桌面", "回到桌面", "show desktop", "show the desktop"]) {
            return .showDesktop
        }
        if containsAny(text, ["调度中心", "mission control"]) {
            return .missionControl
        }
        if containsAny(text, ["切换窗口", "切换应用", "app switcher"]) {
            return .appSwitcher
        }
        return nil
    }

    // MARK: - 窗口

    private static func resolveWindow(_ text: String) -> AssistantIntent? {
        if containsAny(text, ["最小化", "minimize"]) {
            return .minimizeWindow
        }
        if containsAny(text, ["窗口"]) && containsAny(text, ["关闭", "关掉", "关", "close"]) {
            return .closeWindow
        }
        if containsAny(text, ["退出应用", "退出程序", "退出当前", "关掉应用", "关掉这个应用", "quit app", "quit the app"]) {
            return .quitFrontApp
        }
        return nil
    }

    // MARK: - 清理与维护

    private static func resolveMaintenance(_ text: String) -> AssistantIntent? {
        if containsAny(text, ["清空废纸篓", "清空垃圾桶", "清理废纸篓", "empty trash"]) {
            return .emptyTrash
        }
        let isCleaning = containsAny(text, ["清理", "打扫", "清扫", "释放空间", "腾出空间", "clean up", "clean"])
        let mentionsTarget = containsAny(text, ["电脑", "磁盘", "硬盘", "垃圾", "空间", "缓存", "系统", "mac"])
        if isCleaning && (mentionsTarget || text.count <= 6) {
            return .cleanJunk
        }
        return nil
    }

    // MARK: - 查询

    private static func resolveAnswer(_ text: String) -> AssistantIntent? {
        if containsAny(text, ["几点", "现在时间", "当前时间", "what time"]) {
            return .answer(.time)
        }
        if containsAny(text, ["几号", "日期", "星期几", "周几", "what day", "today's date"]) {
            return .answer(.date)
        }
        if containsAny(text, ["电量", "电池", "battery"]) {
            return .answer(.battery)
        }
        if containsAny(text, ["磁盘空间", "硬盘空间", "还剩多少空间", "剩余空间", "剩下多少空间", "disk space", "free space"]) {
            return .answer(.diskSpace)
        }
        if containsAny(text, ["当前应用", "前台应用", "什么应用", "哪个应用", "正在用什么", "frontmost app"]) {
            return .answer(.frontmostApp)
        }
        return nil
    }

    // MARK: - 交给外部工具

    /// 只在明确点名了工具、又用了委托动词时才走外部执行，避免把普通句子误发出去。
    private static func resolveDelegate(_ text: String) -> AssistantIntent? {
        let aliases: [(id: String, names: [String])] = [
            ("claude", ["claude", "克劳德"]),
            ("codex", ["codex"]),
            ("doubao", ["豆包", "doubao"]),
            ("opencode", ["opencode"]),
        ]
        let lower = text.lowercased()
        guard containsAny(text, ["用", "让", "问", "叫", "找", "交给", "发给"]) else { return nil }
        for alias in aliases where alias.names.contains(where: { lower.contains($0) }) {
            return .delegate(tool: alias.id, prompt: text)
        }
        return nil
    }

    // MARK: - 代笔与打开

    private static func resolveTypeText(_ text: String) -> AssistantIntent? {
        let prefixes = ["输入", "打出来", "打字", "type "]
        for prefix in prefixes where text.hasPrefix(prefix) {
            var body = String(text.dropFirst(prefix.count))
            body = body.trimmingCharacters(in: CharacterSet(charactersIn: "：: ").union(.whitespacesAndNewlines))
            if !body.isEmpty { return .typeText(body) }
        }
        return nil
    }

    private static func resolveOpen(_ text: String) -> AssistantIntent? {
        let openPrefixes = ["打开", "启动", "运行", "open "]
        let searchPrefixes = ["搜索", "搜一下", "搜", "查一下", "百度", "谷歌", "search ", "google "]
        let websitePrefixes = ["访问", "浏览"]

        for prefix in websitePrefixes where text.hasPrefix(prefix) {
            let body = String(text.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
            if body.contains(".") { return .openWebsite(body) }
        }
        for prefix in searchPrefixes where text.hasPrefix(prefix) {
            let body = String(text.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
            if !body.isEmpty { return .search(body) }
        }
        for prefix in openPrefixes where text.hasPrefix(prefix) {
            let body = String(text.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
            guard !body.isEmpty else { continue }
            if body.contains("http://") || body.contains("https://") || body.contains(".com") || body.contains(".cn") {
                return .openWebsite(body)
            }
            return .openApplication(body)
        }
        return nil
    }
}