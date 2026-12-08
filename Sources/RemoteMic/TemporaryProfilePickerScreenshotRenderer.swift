import AppKit
import SwiftUI

/// 「临时切换方案」选择框的离屏截图入口。
///
/// 只围绕固定夹具渲染生产视图，用于证明列表高度、全部方案与高亮行可见；
/// 不读取真实按键配置，也不启动任何硬件会话。
enum TemporaryProfilePickerScreenshotRenderer {
    private enum RenderingError: Error, LocalizedError {
        case bitmapCreationFailed
        case pngCreationFailed

        var errorDescription: String? {
            switch self {
            case .bitmapCreationFailed: return "The picker screenshot bitmap could not be created."
            case .pngCreationFailed: return "The picker screenshot bitmap could not be encoded as PNG."
            }
        }
    }

    @MainActor
    static func renderAll(
        to outputDirectory: URL,
        appearanceName: String?,
        languageName: String?
    ) throws {
        let suiteName = "RemoteMic.PickerScreenshot.\(UUID().uuidString)"
        guard let defaults = InMemoryUserDefaults(suiteName: suiteName) else {
            throw RenderingError.bitmapCreationFailed
        }
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            TemporaryUserDefaults.removeSuite(suiteName)
        }

        let settings = AppSettings(defaults: defaults)
        switch languageName {
        case "en", "english": settings.applicationLanguage = .english
        default: settings.applicationLanguage = .simplifiedChinese
        }
        let localization = LocalizationStore(
            settings: settings,
            resourceBundle: RemoteMicResourceBundle.mainOrDevelopment
        )

        var items: [TemporaryProfilePickerItem] = [
            .defaultProfile(title: localization.text("application_profile.default"))
        ]
        let schemeNames = [
            "庆祝 方案", "Safari浏览器 方案", "DeepSeek Harness 方案", "音乐 方案",
            "访达 方案", "抖音 方案", "Ghostty 方案", "TV 方案", "豆包工作 方案",
            "WatchCode 方案", "Windows App 方案", "演示用的长名称键位方案与按住设置",
        ]
        items.append(contentsOf: schemeNames.map {
            TemporaryProfilePickerItem(profileID: UUID(), title: $0)
        })

        let view = TemporaryProfilePickerView(
            title: localization.text("temporary_profile.title"),
            applicationName: "WatchCode",
            items: items,
            highlightedIndex: min(9, items.count - 1),
            hint: localization.text("temporary_profile.hint")
        )
        .padding(24)
        .background(Color(nsColor: .windowBackgroundColor))

        try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)

        _ = NSApplication.shared
        let previousAppearance = NSApp.appearance
        switch appearanceName {
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        default: NSApp.appearance = nil
        }
        defer { NSApp.appearance = previousAppearance }

        let hostingController = NSHostingController(rootView: view)
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: hostingController.view.fittingSize),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.contentViewController = hostingController
        window.setContentSize(hostingController.view.fittingSize)
        window.orderFront(nil)
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        window.contentView?.layoutSubtreeIfNeeded()
        window.contentView?.displayIfNeeded()

        guard let contentView = window.contentView,
              contentView.bounds.width > 0,
              contentView.bounds.height > 0,
              let representation = contentView.bitmapImageRepForCachingDisplay(
                  in: contentView.bounds
              )
        else {
            throw RenderingError.bitmapCreationFailed
        }
        contentView.cacheDisplay(in: contentView.bounds, to: representation)
        guard let png = representation.representation(using: .png, properties: [:]) else {
            throw RenderingError.pngCreationFailed
        }
        let filename = String(
            format: "temporary-profile-picker-%dx%d.png",
            Int(contentView.bounds.width),
            Int(contentView.bounds.height)
        )
        try png.write(to: outputDirectory.appendingPathComponent(filename))
        window.orderOut(nil)
        window.contentViewController = nil
    }
}
