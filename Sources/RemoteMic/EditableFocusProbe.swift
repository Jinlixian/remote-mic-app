import AppKit
import ApplicationServices
import Foundation

/// 判断当前是不是「有一个能写字的地方」。
///
/// 只看系统级焦点元素：有可编辑焦点的就是输入法，没有就是助手。
/// 不做二次语义猜测，也不读取输入内容。
enum EditableFocusProbe {
    private static let editableRoles: Set<String> = [
        kAXTextFieldRole as String,
        kAXTextAreaRole as String,
        kAXComboBoxRole as String,
    ]

    static func hasEditableFocus() -> Bool {
        guard AXIsProcessTrusted() else { return false }
        if let frontmost = NSWorkspace.shared.frontmostApplication,
           frontmost.bundleIdentifier == Bundle.main.bundleIdentifier {
            // 自己的窗口（设置页、助手输入条）不算用户要写字的地方。
            return false
        }
        let system = AXUIElementCreateSystemWide()
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(
            system,
            kAXFocusedUIElementAttribute as CFString,
            &value
        ) == .success,
            let focused = value,
            CFGetTypeID(focused) == AXUIElementGetTypeID()
        else { return false }

        let element = focused as! AXUIElement
        var roleValue: CFTypeRef?
        AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &roleValue)
        let role = roleValue as? String ?? ""
        if editableRoles.contains(role) { return true }

        // 网页、编辑器里的可编辑区域常常不是标准文本框，用「值可写 / 选区可写」兜住。
        var settable = DarwinBoolean(false)
        if AXUIElementIsAttributeSettable(element, kAXValueAttribute as CFString, &settable) == .success,
           settable.boolValue {
            return true
        }
        if AXUIElementIsAttributeSettable(element, kAXSelectedTextRangeAttribute as CFString, &settable) == .success,
           settable.boolValue {
            return true
        }
        return false
    }
}