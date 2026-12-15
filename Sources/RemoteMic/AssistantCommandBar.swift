import AppKit
import Foundation

/// 助手模式下浮在屏幕上的那条输入框。
///
/// 它只做三件事：抢到键盘焦点、把语音工具打出来的字收住、把结果留在屏幕上几秒。
/// 文字永远不落到用户自己的文档里。
final class AssistantCommandBarController {
    /// 本地化取值；由宿主注入，避免这里再持有一份设置。
    var text: (String) -> String = { $0 }
    /// 稳定的最终文字。
    var onFinalText: ((String) -> Void)?
    /// 没有收到任何文字就结束了。
    var onEmptyResult: (() -> Void)?

    private var panel: AssistantCommandPanel?
    private var textField: NSTextField?
    private var statusLabel: NSTextField?
    private var dotLabel: NSTextField?
    private var toastPanel: NSPanel?
    private var previousApplication: NSRunningApplication?
    private var pollTimer: Timer?
    private var hideTimer: Timer?
    private var lastObservedText = ""
    private var stableTicks = 0
    private var startedAt = Date()
    /// 音频真正结束的时刻；只有它存在时才会取走文字，避免半句话被提前执行。
    private var audioEndedAt: Date?
    private var watchdog: Timer?
    private(set) var isListening = false

    // MARK: - 生命周期

    /// 语音键按下、音频即将开始时调用。重复调用无副作用。
    func beginListening() {
        guard !isListening else { return }
        isListening = true
        hideTimer?.invalidate()
        hideTimer = nil
        previousApplication = NSWorkspace.shared.frontmostApplication
        buildPanelIfNeeded()
        lastObservedText = ""
        stableTicks = 0
        startedAt = Date()
        audioEndedAt = nil
        textField?.stringValue = ""
        startWatchdog()
        setStatus(text("assistant.bar.listening"), tone: .active)
        show(text("assistant.bar.placeholder"))
    }

    /// 音频已经结束：从这里开始等文字稳定，稳定之前不取字、也不执行。
    func finishListening() {
        guard isListening, audioEndedAt == nil else { return }
        audioEndedAt = Date()
        setStatus(text("assistant.bar.running"), tone: .active)
    }

    private func complete(with current: String) {
        isListening = false
        audioEndedAt = nil
        stopPolling()
        resignAndRestore()
        watchdog?.invalidate()
        watchdog = nil
        let value = current.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else {
            setStatus(text("assistant.bar.empty"), tone: .failure)
            scheduleHide(after: 1.6)
            onEmptyResult?()
            return
        }
        // 先把焦点还给原来的 App，再执行；退出/关闭窗口这类动作打的是前台应用。
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { [weak self] in
            self?.onFinalText?(value)
        }
    }

    /// 结束事件丢失时不让输入条一直挂在屏幕上。
    private func startWatchdog() {
        watchdog?.invalidate()
        watchdog = Timer.scheduledTimer(withTimeInterval: 30, repeats: false) { [weak self] _ in
            guard let self, self.isListening else { return }
            AppLogger.shared.write("ASSISTANT bar phase=timeout")
            if self.audioEndedAt == nil { self.finishListening() }
        }
    }

    /// 直接收起，不执行任何东西。
    func cancel(reason: String) {
        guard isListening else { hideImmediately(); return }
        isListening = false
        audioEndedAt = nil
        watchdog?.invalidate()
        watchdog = nil
        stopPolling()
        resignAndRestore()
        hideImmediately()
    }

    /// 执行结果。成功与失败都显示在同一个位置。
    func showResult(message: String, succeeded: Bool) {
        guard isListening == false else { return }
        if panel?.isVisible != true { buildPanelIfNeeded() }
        if panel?.isKeyWindow == true { resignAndRestore() }
        textField?.stringValue = ""
        setStatus(message, tone: succeeded ? .success : .failure)
        show(nil)
        scheduleHide(after: succeeded ? 2.6 : 4.6)
    }

    /// 不抢焦点的一句话提示，用于「切换语音键状态」这类一次性回执。
    func flash(_ message: String) {
        let panel = toastPanel ?? makeToastPanel()
        toastPanel = panel
        guard let label = panel.contentView?.subviews.first as? NSTextField else { return }
        label.stringValue = message
        let size = label.intrinsicContentSize
        let width = min(max(size.width + 44, 220), 560)
        let height: CGFloat = 46
        let screen = NSScreen.main?.visibleFrame ?? .zero
        panel.setFrame(
            NSRect(
                x: screen.midX - width / 2,
                y: screen.minY + 96,
                width: width,
                height: height
            ),
            display: false
        )
        label.frame = NSRect(x: 22, y: (height - size.height) / 2, width: width - 44, height: size.height)
        panel.orderFrontRegardless()
        NSObject.cancelPreviousPerformRequests(withTarget: panel)
        panel.perform(#selector(NSPanel.orderOut(_:)), with: nil, afterDelay: 1.9)
    }

    var isShowingResult: Bool {
        panel?.isVisible == true
    }

    // MARK: - 私有

    private enum Tone {
        case active
        case success
        case failure
    }

    private func buildPanelIfNeeded() {
        if panel != nil { return }
        let width: CGFloat = 560
        let height: CGFloat = 96
        let panel = AssistantCommandPanel(
            contentRect: NSRect(x: 0, y: 0, width: width, height: height),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.isMovable = false
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.ignoresMouseEvents = false

        let visual = NSVisualEffectView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        visual.material = .hudWindow
        visual.blendingMode = .behindWindow
        visual.state = .active
        visual.wantsLayer = true
        visual.layer?.cornerRadius = 18
        visual.layer?.masksToBounds = true
        visual.autoresizingMask = [.width, .height]

        let field = NSTextField(frame: NSRect(x: 26, y: 46, width: width - 52, height: 30))
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 20, weight: .medium)
        field.textColor = .labelColor
        field.placeholderString = text("assistant.bar.placeholder")
        field.maximumNumberOfLines = 1
        field.usesSingleLineMode = true
        field.cell?.wraps = false
        field.cell?.isScrollable = true
        field.setAccessibilityLabel(text("assistant.bar.placeholder"))
        field.autoresizingMask = [.width]

        let dot = NSTextField(labelWithString: "●")
        dot.font = .systemFont(ofSize: 9, weight: .bold)
        dot.frame = NSRect(x: 26, y: 22, width: 10, height: 14)
        dot.textColor = .controlAccentColor

        let status = NSTextField(labelWithString: "")
        status.font = .systemFont(ofSize: 12)
        status.textColor = .secondaryLabelColor
        status.frame = NSRect(x: 42, y: 21, width: width - 68, height: 16)
        status.lineBreakMode = .byTruncatingTail
        status.autoresizingMask = [.width]

        visual.addSubview(field)
        visual.addSubview(dot)
        visual.addSubview(status)
        panel.contentView = visual

        self.panel = panel
        self.textField = field
        self.statusLabel = status
        self.dotLabel = dot
    }

    private func makeToastPanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 260, height: 46),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .statusBar
        panel.isMovable = false
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]

        let visual = NSVisualEffectView(frame: panel.contentView?.bounds ?? .zero)
        visual.material = .hudWindow
        visual.blendingMode = .behindWindow
        visual.state = .active
        visual.wantsLayer = true
        visual.layer?.cornerRadius = 14
        visual.layer?.masksToBounds = true
        visual.autoresizingMask = [.width, .height]

        let label = NSTextField(labelWithString: "")
        label.font = .systemFont(ofSize: 13, weight: .medium)
        label.textColor = .labelColor
        label.alignment = .center
        visual.addSubview(label)
        panel.contentView = visual
        return panel
    }

    private func show(_ placeholderOverride: String?) {
        guard let panel else { return }
        let screen = screenForPresentation()
        let size = panel.frame.size
        panel.setFrame(
            NSRect(
                x: screen.midX - size.width / 2,
                y: screen.maxY - size.height - 140,
                width: size.width,
                height: size.height
            ),
            display: false
        )
        if let placeholderOverride {
            textField?.placeholderString = placeholderOverride
        }
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        panel.makeKey()
        panel.makeFirstResponder(textField)
        NSApp.activate(ignoringOtherApps: true)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.12
            panel.animator().alphaValue = 1
        }
        startPolling()
    }

    private func screenForPresentation() -> NSRect {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) }
        return (screen ?? NSScreen.main)?.visibleFrame ?? .zero
    }

    private func resignAndRestore() {
        panel?.resignKey()
        if let previousApplication, previousApplication.isTerminated == false {
            previousApplication.activate(options: [])
        }
        previousApplication = nil
    }

    private func hideImmediately() {
        hideTimer?.invalidate()
        hideTimer = nil
        panel?.orderOut(nil)
    }

    private func scheduleHide(after seconds: TimeInterval) {
        hideTimer?.invalidate()
        hideTimer = Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { [weak self] _ in
            self?.panel?.orderOut(nil)
        }
    }

    private func setStatus(_ message: String, tone: Tone) {
        statusLabel?.stringValue = message
        switch tone {
        case .active:
            dotLabel?.textColor = .controlAccentColor
            statusLabel?.textColor = .secondaryLabelColor
        case .success:
            dotLabel?.textColor = .systemGreen
            statusLabel?.textColor = .labelColor
        case .failure:
            dotLabel?.textColor = .systemOrange
            statusLabel?.textColor = .labelColor
        }
    }

    // MARK: - 等文字稳定

    private func startPolling() {
        stopPolling()
        lastObservedText = ""
        stableTicks = 0
        startedAt = Date()
        pollTimer = Timer.scheduledTimer(withTimeInterval: 0.12, repeats: true) { [weak self] _ in
            self?.poll()
        }
    }

    private func stopPolling() {
        pollTimer?.invalidate()
        pollTimer = nil
    }

    private func poll() {
        guard isListening, let endedAt = audioEndedAt, let current = textField?.stringValue else { return }
        if current == lastObservedText {
            stableTicks += 1
        } else {
            lastObservedText = current
            stableTicks = 0
        }
        let elapsed = Date().timeIntervalSince(endedAt)
        let settled = !current.isEmpty && stableTicks >= 2
        let emptyTimeout = current.isEmpty && elapsed > 1.2
        let hardTimeout = elapsed > 3.0
        if settled || emptyTimeout || hardTimeout {
            complete(with: current)
        }
    }
}

/// 需要能成为 key window 才能收到语音工具打过来的字。
final class AssistantCommandPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}