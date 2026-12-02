import CoreAudio
import Foundation
import Testing
@testable import RemoteMic

/// 切换默认输入引发的写点丢弃。
///
/// 现场日志（2026-12-02，2.0.15 build 342）：
/// ```
/// VOICE_KEY DEFAULT_INPUT switched_to_remote from=7C-9A-1D-9A-6B-D2:input to=MiRemoteV2ch_UID
/// AUDIO WRITE rejected count=1 reason=playback_not_ready
///   state={engine_running=false player_playing=true selected={MiRemoteV 2ch}
///          actual_output={OPPO Enco Air5} bound_to_selected=false}
/// ```
/// 66 次写点拒绝中有 59 次落在一次 `AUDIO ENGINE configuration_changed` 后 1 秒内（中位 0.13 秒）。
/// 恢复窗口 0.07–1.9 秒内的样本被直接丢弃，表现为词中间成段缺字。
///
/// 修复分两半：未就绪窗口的样本先按顺序暂存、恢复后补写；默认输出变化不再只凭通知时刻的
/// 健康快照忽略，而是延迟复核真实绑定状态。
@Suite("Voice switch audio continuity")
struct VoiceSwitchAudioContinuityTests {
    // MARK: - 暂存缓冲

    /// 旧行为下这批样本全部丢失；现在必须一个不少地按原顺序还回来。
    @Test func heldSamplesAreReplayedInArrivalOrder() {
        var buffer = VoiceSampleHoldBuffer()
        buffer.hold(samples: [1, 2, 3], deliveryGeneration: 7)
        buffer.hold(samples: [4, 5], deliveryGeneration: 7)
        buffer.hold(samples: [6], deliveryGeneration: 8)

        #expect(buffer.totalSamples == 6)
        #expect(buffer.droppedSamples == 0)

        let drained = buffer.drain()
        #expect(drained.count == 2)
        #expect(drained[0].deliveryGeneration == 7)
        #expect(drained[0].samples == [1, 2, 3, 4, 5])
        #expect(drained[1].deliveryGeneration == 8)
        #expect(drained[1].samples == [6])
        #expect(buffer.isEmpty)
        #expect(buffer.totalSamples == 0)
    }

    /// 上限以内不丢样本：1.5 秒的窗口必须完整保留。
    @Test func heldSamplesWithinLimitDropNothing() {
        var buffer = VoiceSampleHoldBuffer(sampleLimit: 240)
        for _ in 0 ..< 10 {
            buffer.hold(samples: Array(repeating: 0, count: 24), deliveryGeneration: 1)
        }
        #expect(buffer.totalSamples == 240)
        #expect(buffer.droppedSamples == 0)
    }

    /// 超过上限只丢最旧的样本，并单独计数；不能像旧行为那样整段清空。
    @Test func heldSamplesOverflowDropsOldestOnly() {
        var buffer = VoiceSampleHoldBuffer(sampleLimit: 10)
        buffer.hold(samples: [1, 2, 3, 4], deliveryGeneration: 1)
        buffer.hold(samples: [5, 6, 7, 8, 9, 10, 11, 12], deliveryGeneration: 1)
        #expect(buffer.totalSamples == 10)
        #expect(buffer.droppedSamples == 2)
        #expect(buffer.drain()[0].samples == [3, 4, 5, 6, 7, 8, 9, 10, 11, 12])
    }

    /// 跨会话必须清空：否则上一次按下的尾音会串进下一次会话。
    @Test func discardClearsBufferAndReportsSamples() {
        var buffer = VoiceSampleHoldBuffer()
        buffer.hold(samples: [1, 2, 3], deliveryGeneration: 1)
        #expect(buffer.discard() == 3)
        #expect(buffer.isEmpty)
        #expect(buffer.discard() == 0)
    }

    @Test func emptyBufferNeverHoldsAnything() {
        var buffer = VoiceSampleHoldBuffer()
        buffer.hold(samples: [], deliveryGeneration: 1)
        #expect(buffer.isEmpty)
        #expect(buffer.drain().isEmpty)
    }

    // MARK: - 默认输出变化复核

    /// 通知时刻“健康”并不代表引擎仍绑在虚拟设备上：复核时已经切走就必须恢复。
    @Test func verifiedDefaultOutputChangeRecoversWhenEngineMovedAway() {
        #expect(VirtualAudioRecoveryPolicy.defaultOutputChangeNeedsRecoveryAfterVerification(
            engineRunning: false,
            playerPlaying: true,
            boundToSelectedDevice: false
        ))
        #expect(VirtualAudioRecoveryPolicy.defaultOutputChangeNeedsRecoveryAfterVerification(
            engineRunning: true,
            playerPlaying: false,
            boundToSelectedDevice: true
        ))
        #expect(VirtualAudioRecoveryPolicy.defaultOutputChangeNeedsRecoveryAfterVerification(
            engineRunning: true,
            playerPlaying: true,
            boundToSelectedDevice: nil
        ))
    }

    /// 复核后仍然绑定、走带正常才允许忽略，避免把自伤式重建重新引成循环。
    @Test func verifiedDefaultOutputChangeStaysIgnoredWhenStillBound() {
        #expect(!VirtualAudioRecoveryPolicy.defaultOutputChangeNeedsRecoveryAfterVerification(
            engineRunning: true,
            playerPlaying: true,
            boundToSelectedDevice: true
        ))
    }

    /// 复核必须有界，不能等成下一个用户事件。
    @Test func defaultOutputVerificationIsBounded() {
        #expect(VirtualAudioRecoveryPolicy.defaultOutputVerificationDelay > 0)
        #expect(VirtualAudioRecoveryPolicy.defaultOutputVerificationDelay <= 0.5)
    }

    // MARK: - 接线回归

    /// 写点未就绪时必须先暂存再返回失败，不能只记一条拒绝就把样本丢掉。
    @Test func enqueueHoldsSamplesBeforeReportingFailure() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/AudioOutput.swift"),
            encoding: .utf8
        )
        let guardStart = try #require(source.range(of: "guard isPlaybackReady else {"))
        let guardEnd = try #require(source.range(of: "logRejectedWrite(reason: \"playback_not_ready\")", range: guardStart.upperBound..<source.endIndex))
        let failurePath = source[guardStart.upperBound..<guardEnd.lowerBound]
        #expect(failurePath.contains("holdUnreadyVoiceSamples"))

        // 会话结束与输出释放都必须清空暂存，避免跨会话串音。
        #expect(source.contains("discardHeldVoiceSamples(reason: \"session_end\")"))
        #expect(source.contains("discardHeldVoiceSamples(reason: \"output_released\")"))
    }

    /// 默认输出变化不能再走“快照健康就忽略”的旧分支。
    @Test func defaultOutputChangeIsVerifiedInsteadOfIgnoredFromStaleSnapshot() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/BridgeAppModel.swift"),
            encoding: .utf8
        )
        #expect(source.contains("scheduleDefaultOutputVerification(reason: reason, details: details)"))
        #expect(!source.contains("explicit_output_healthy=true"))
    }
}
