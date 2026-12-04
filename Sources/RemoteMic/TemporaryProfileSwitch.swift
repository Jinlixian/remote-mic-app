import AppKit
import SwiftUI

/// 运行期临时方案覆盖。只保存在内存，退出 App 即消失，不写入 UserDefaults。
///
/// 绑定的是确认那一刻的前台 APP：临时选择只改这个 APP 的方案解析，
/// 其它 APP 和下次启动仍按用户原来的 APP 指定方案 / 全局当前生效方案执行。
struct TemporaryProfileOverride: Equatable {
    let bundleIdentifier: String
    let applicationName: String
    /// nil 表示临时使用「默认方案」（基础映射）。
    let mappingProfileID: UUID?
    let createdAt: Date

    init(
        bundleIdentifier: String,
        applicationName: String,
        mappingProfileID: UUID?,
        createdAt: Date = Date()
    ) {
        self.bundleIdentifier = bundleIdentifier
        self.applicationName = applicationName
        self.mappingProfileID = mappingProfileID
        self.createdAt = createdAt
    }
}

/// 选择框里的一行。`profileID == nil` 固定表示默认方案。
struct TemporaryProfilePickerItem: Identifiable, Equatable {
    static let defaultIdentifier = "default"

    let id: String
    let profileID: UUID?
    let title: String
    let isDefault: Bool

    init(profileID: UUID?, title: String, isDefault: Bool = false) {
        self.profileID = profileID
        self.title = title
        self.isDefault = isDefault
        self.id = profileID?.uuidString ?? Self.defaultIdentifier
    }

    static func defaultProfile(title: String) -> TemporaryProfilePickerItem {
        TemporaryProfilePickerItem(profileID: nil, title: title, isDefault: true)
    }
}

/// 高亮位置与上下移动。抽成纯值类型，界面和遥控器输入都只改这一份状态，
/// 便于在没有窗口的情况下验证首尾循环和空列表。
struct TemporaryProfilePickerSelection: Equatable {
    private(set) var items: [TemporaryProfilePickerItem] = []
    private(set) var highlightedIndex: Int = 0

    var isEmpty: Bool { items.isEmpty }

    var highlightedItem: TemporaryProfilePickerItem? {
        items.indices.contains(highlightedIndex) ? items[highlightedIndex] : nil
    }

    mutating func replace(
        items: [TemporaryProfilePickerItem],
        highlightedProfileID: UUID?
    ) {
        self.items = items
        guard !items.isEmpty else {
            highlightedIndex = 0
            return
        }
        if let highlightedProfileID,
           let index = items.firstIndex(where: { $0.profileID == highlightedProfileID }) {
            highlightedIndex = index
        } else {
            highlightedIndex = 0
        }
    }

    /// 首尾循环。返回是否真的改变了高亮，用来决定是否需要刷新浮层。
    @discardableResult
    mutating func move(by delta: Int) -> Bool {
        guard !items.isEmpty, delta != 0 else { return false }
        let count = items.count
        let target = ((highlightedIndex + delta) % count + count) % count
        guard target != highlightedIndex else { return false }
        highlightedIndex = target
        return true
    }
}

/// 选择框的完整会话状态：锁定目标 APP、方案列表、当前高亮。
struct TemporaryProfilePickerSession: Equatable {
    let bundleIdentifier: String
    let applicationName: String
    var selection: TemporaryProfilePickerSelection
}

struct TemporaryProfilePickerView: View {
    let title: String
    let applicationName: String
    let items: [TemporaryProfilePickerItem]
    let highlightedIndex: Int
    let hint: String

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(size: 15, weight: .semibold))
                Text(applicationName)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 10)

            Divider()

            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                            row(item, highlighted: index == highlightedIndex)
                                .id(item.id)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                }
                // 高度按行数展开：方案不多时一次看全，超过上限才滚动。
                .frame(height: listHeight)
                .onAppear { scrollToHighlighted(proxy) }
                .onChange(of: highlightedIndex) { _ in scrollToHighlighted(proxy) }
            }

            Divider()

            Text(hint)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
        }
        .frame(width: 340)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color(nsColor: .separatorColor), lineWidth: 1)
        )
    }

    /// 一行的实际高度约 31pt（13pt 文字 + 上下内边距 + 行距）。
    private var listHeight: CGFloat {
        min(CGFloat(items.count) * 31 + 16, 480)
    }

    /// 高亮行始终滚进可视区域，保证列表比窗口长时也能走到每一项。
    private func scrollToHighlighted(_ proxy: ScrollViewProxy) {
        guard items.indices.contains(highlightedIndex) else { return }
        proxy.scrollTo(items[highlightedIndex].id, anchor: .center)
    }

    private func row(_ item: TemporaryProfilePickerItem, highlighted: Bool) -> some View {
        HStack(spacing: 8) {
            Image(systemName: highlighted ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(highlighted ? Color.accentColor : Color.secondary)
            Text(item.title)
                .font(.system(size: 13, weight: highlighted ? .semibold : .regular))
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(highlighted ? Color.accentColor.opacity(0.14) : Color.clear)
        )
    }
}

/// 临时方案选择浮层。
///
/// 与常用语、语音提示一致：独立无边框浮窗、不抢焦点、不挡鼠标、所有 Space 可见。
/// 会话期间由调用方把遥控器按键全部认领，方向键只移动高亮，OK 确认，返回取消。
@MainActor
final class TemporaryProfilePickerController {
    static let cancelDelay: TimeInterval = 30

    private var window: NSPanel?
    private var hostingView: NSHostingView<TemporaryProfilePickerView>?
    private var timeoutWorkItem: DispatchWorkItem?
    private var confirmHandler: ((TemporaryProfilePickerItem) -> Void)?
    private var cancelHandler: ((String) -> Void)?
    private var titleText = ""
    private var hintText = ""
    /// 选择期间被吞掉的按下，其配对释放也要吞掉，避免释放落到目标 APP 的稳定手势。
    private var swallowedReleases = Set<RemoteButton>()
    private let logger: (String) -> Void

    private(set) var session: TemporaryProfilePickerSession?

    init(logger: @escaping (String) -> Void = AppLogger.shared.write) {
        self.logger = logger
    }

    var isActive: Bool { session != nil }

    func present(
        applicationName: String,
        bundleIdentifier: String,
        items: [TemporaryProfilePickerItem],
        highlightedProfileID: UUID?,
        title: String,
        hint: String,
        onConfirm: @escaping (TemporaryProfilePickerItem) -> Void,
        onCancel: @escaping (String) -> Void
    ) {
        guard !items.isEmpty else {
            logger("TEMP PROFILE phase=shown result=failed reason=no_profiles")
            onCancel("no_profiles")
            return
        }
        dismiss(reason: "replaced", notify: false)
        swallowedReleases.removeAll()
        var selection = TemporaryProfilePickerSelection()
        selection.replace(items: items, highlightedProfileID: highlightedProfileID)
        session = TemporaryProfilePickerSession(
            bundleIdentifier: bundleIdentifier,
            applicationName: applicationName,
            selection: selection
        )
        confirmHandler = onConfirm
        cancelHandler = onCancel
        titleText = title
        hintText = hint

        guard showPanel() else { return }
        logger(
            "TEMP PROFILE phase=shown items=\(items.count) " +
                "highlight=\(selection.highlightedIndex)"
        )

        let work = DispatchWorkItem { [weak self] in
            self?.cancel(reason: "timeout")
        }
        timeoutWorkItem = work
        DispatchQueue.main.asyncAfter(
            deadline: .now() + Self.cancelDelay,
            execute: work
        )
    }

    /// 会话期间所有按键都由这里消费：方向键移动、OK 确认、返回取消，
    /// 其余按键忽略，避免选择期间触发目标 App 的原有动作。
    func handle(button: RemoteButton, phase: RemoteButtonPhase) -> Bool {
        guard isActive else {
            if phase == .release {
                return swallowedReleases.remove(button) != nil
            }
            // 确认/取消后还按着同一个键时，重复按下同样不能落到目标 APP。
            if phase == .press, swallowedReleases.contains(button) {
                return true
            }
            return false
        }
        guard phase == .press else {
            swallowedReleases.remove(button)
            return true
        }
        swallowedReleases.insert(button)
        switch button {
        case .up:
            move(by: -1)
        case .down:
            move(by: 1)
        case .ok:
            confirm()
        case .back:
            cancel(reason: "back")
        default:
            logger("TEMP PROFILE phase=ignored button=\(button.rawValue)")
        }
        return true
    }

    func move(by delta: Int) {
        guard var session else { return }
        guard session.selection.move(by: delta) else { return }
        self.session = session
        render()
        logger("TEMP PROFILE phase=moved highlight=\(session.selection.highlightedIndex)")
    }

    func confirm() {
        guard let session, let item = session.selection.highlightedItem else {
            cancel(reason: "empty_selection")
            return
        }
        let confirmedHandler = confirmHandler
        dismiss(reason: "confirmed", notify: false)
        logger(
            "TEMP PROFILE phase=confirmed profile=\(item.isDefault ? "default" : "custom")"
        )
        confirmedHandler?(item)
    }

    func cancel(reason: String) {
        guard isActive else { return }
        dismiss(reason: reason, notify: true)
    }

    private func dismiss(reason: String, notify: Bool) {
        let hadSession = session != nil
        timeoutWorkItem?.cancel()
        timeoutWorkItem = nil
        window?.orderOut(nil)
        window?.contentView = nil
        window = nil
        hostingView = nil
        session = nil
        let cancelHandler = notify ? cancelHandler : nil
        confirmHandler = nil
        self.cancelHandler = nil
        if hadSession {
            logger("TEMP PROFILE phase=hidden reason=\(reason)")
        }
        cancelHandler?(reason)
    }

    @discardableResult
    private func showPanel() -> Bool {
        let hosting = NSHostingView(rootView: makeView())
        hosting.layoutSubtreeIfNeeded()
        let size = hosting.fittingSize
        guard size.width > 0, size.height > 0 else {
            logger("TEMP PROFILE phase=shown result=failed reason=empty_measurement")
            cancel(reason: "empty_measurement")
            return false
        }
        let panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        hosting.frame = NSRect(origin: .zero, size: size)
        panel.contentView = hosting
        panel.setContentSize(size)

        let screen = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: size.width, height: size.height)
        panel.setFrameOrigin(
            NSPoint(
                x: screen.midX - size.width / 2,
                y: screen.maxY - size.height - 96
            )
        )
        window = panel
        hostingView = hosting
        panel.orderFrontRegardless()
        return true
    }

    private func render() {
        guard session != nil, let hostingView else { return }
        hostingView.rootView = makeView()
    }

    private func makeView() -> TemporaryProfilePickerView {
        let session = session
        return TemporaryProfilePickerView(
            title: titleText,
            applicationName: session?.applicationName ?? "",
            items: session?.selection.items ?? [],
            highlightedIndex: session?.selection.highlightedIndex ?? 0,
            hint: hintText
        )
    }
}
