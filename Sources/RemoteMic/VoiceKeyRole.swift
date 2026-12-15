import Foundation

/// 语音键的角色：这段语音是用来「让电脑做事」还是「把话打出来」。
///
/// 与 `VoiceKeyMode` 无关：那个决定语音会话按住时注入哪个修饰键，
/// 这个只决定识别出来的文字去哪里。
enum VoiceKeyRole: String, Codable, CaseIterable, Identifiable {
    /// 默认。文字进助手输入条，说完就执行。
    case assistant
    /// 文字进用户当前的输入框，和以前完全一样。
    case dictation

    var id: String { rawValue }

    var localizationKey: String { "voice_key.role.\(rawValue)" }

    var toggled: VoiceKeyRole {
        self == .assistant ? .dictation : .assistant
    }
}