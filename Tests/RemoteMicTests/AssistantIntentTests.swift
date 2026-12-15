import Foundation
import Testing
@testable import RemoteMic

@Suite("Assistant intents")
struct AssistantIntentTests {
    @Test func wakesTheScreenFromAPlainSentence() {
        #expect(AssistantIntentResolver.resolve("帮我打开电脑屏幕") == .wakeScreen)
        #expect(AssistantIntentResolver.resolve("把屏幕点亮") == .wakeScreen)
        #expect(AssistantIntentResolver.resolve("关掉屏幕") == .sleepDisplay)
    }

    @Test func resolvesSystemCommands() {
        #expect(AssistantIntentResolver.resolve("锁屏") == .lockScreen)
        #expect(AssistantIntentResolver.resolve("静音") == .setMute(true))
        #expect(AssistantIntentResolver.resolve("取消静音") == .setMute(false))
        #expect(AssistantIntentResolver.resolve("音量调大一点") == .adjustVolume(.up))
        #expect(AssistantIntentResolver.resolve("音量小一点") == .adjustVolume(.down))
        #expect(AssistantIntentResolver.resolve("截个屏") == .screenshot)
    }

    @Test func resolvesMaintenanceWithoutTouchingUserFiles() {
        #expect(AssistantIntentResolver.resolve("帮我清理一下电脑") == .cleanJunk)
        #expect(AssistantIntentResolver.resolve("清理垃圾") == .cleanJunk)
        #expect(AssistantIntentResolver.resolve("清空废纸篓") == .emptyTrash)
    }

    @Test func resolvesQueries() {
        #expect(AssistantIntentResolver.resolve("现在几点") == .answer(.time))
        #expect(AssistantIntentResolver.resolve("还剩多少电量") == .answer(.battery))
        #expect(AssistantIntentResolver.resolve("磁盘还剩多少空间") == .answer(.diskSpace))
    }

    @Test func opensApplicationsAndTypesText() {
        #expect(AssistantIntentResolver.resolve("打开微信") == .openApplication("微信"))
        #expect(AssistantIntentResolver.resolve("输入今天下午三点开会") == .typeText("今天下午三点开会"))
    }

    @Test func delegatesOnlyWhenTheToolIsNamed() {
        #expect(
            AssistantIntentResolver.resolve("用 Claude 看一下这个报错")
                == .delegate(tool: "claude", prompt: "用 Claude 看一下这个报错")
        )
        #expect(AssistantIntentResolver.resolve("让豆包解释一下这段代码").containsDelegate)
    }

    @Test func refusesToGuess() {
        #expect(AssistantIntentResolver.resolve("今天天气怎么样") == .unrecognized("今天天气怎么样"))
        #expect(AssistantIntentResolver.resolve("算了") == .cancel)
        #expect(AssistantIntentResolver.resolve("   ") == .unrecognized("   "))
    }
}

private extension AssistantIntent {
    var containsDelegate: Bool {
        if case .delegate = self { return true }
        return false
    }
}