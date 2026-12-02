# 默认麦克风无法保持为用户设备（闲置回退被即恢复覆盖）

- 日期：2026-12-03
- 构建：`2.0.15` build 343（来源 `79d25994`），同症状自 build 342 起
- 现象：用户把系统默认麦克风切到 MacBook 麦克风/AirPods 后，约 10 分钟一次被改回虚拟麦克风；语音键松开后也回不到“按下前那一个”设备
- 状态：已修复；自动化通过，真机切换流程由用户验收通过

## 现场证据

数据来自本机 `~/Library/Logs/RemoteMic/runtime.log`（只读、脱敏表述）。

- build 342 起才出现 `AUDIO DEFAULT_INPUT fallback_applied` 与 `restore_applied`；build 341 及更早完全没有这两类事件
- build 343 内：`fallback_applied` 7 次、`restore_applied` 7 次，两两相隔 1.2–1.6 秒
- 典型序列（2026-12-02T16:39Z，本地 00:39）：

```
16:39:24.229 AUDIO DEFAULT_INPUT fallback_applied reason=idle_timeout target={MacBook Air麦克风 id=97}
16:39:24.611 AUDIO RECOVERY ignored reason=hardware_change detail=properties=default_input explicit_output_unchanged
16:39:25.801 AUDIO DEFAULT_INPUT restore_applied reason=recovery_hardware_change target={MiRemoteV 2ch id=73}
16:39:26.968 AUDIO REBIND begin ... 之后 default_input 又是 MiRemoteV 2ch
```

- 同一天 7 段语音会话中 6 段正常 `restored_to_original`，说明语音键自身的借用/归还有效；被覆盖的是“闲置回退”这一条额外路径

## 根因

`scheduleIdleVirtualAudioRelease`（600 秒）在释放虚拟音频输出时调用 `switchDefaultInputToFallbackIfNeeded`，把默认输入改成真实麦克风并记住 `ManagedDefaultInputTransition`；这次切换本身触发 `hardware_change`，合并恢复后执行 `configureVirtualAudioOutput`，成功回调里调用 `restoreManagedDefaultInputIfAppropriate`，按 `shouldRestoreVirtualInput`（当前默认 == 记录的 fallback）把默认输入改回虚拟设备。

第二处：`observationDecision` 在 `currentUID == managedFallbackUID` 时返回 `.ignore`，所以用户手动选的设备若正好是记录的 fallback（最常见就是内置麦克风），不会被识别为用户选择，transition 不清除，下一次 configure 继续覆盖。

结果：默认麦克风每次都被拉回虚拟设备，用户表现为“再也切不回系统默认麦克风”。

## 修复

需求收敛为一条：按下语音键 → 默认输入切到软件选定的虚拟麦克风；松开 → 立刻切回按下前的那一个默认输入（耳机或内置均可），不猜测、不挑选“合理候选”。

- 删除整条空闲回退/恢复链路：`ManagedDefaultInputTransition`、`switchDefaultInputToFallbackIfNeeded`、`preferredFallbackInput`、`rememberCurrentUserInputDeviceIfNeeded`、`restoreManagedDefaultInputIfAppropriate`，以及 `configureVirtualAudioOutput`、硬件监听、释放路径中的调用
- 删除 `DefaultInputFallbackPolicy`（`preferredFallback` / `shouldRestoreVirtualInput` / `observationDecision`）与 `CoreAudioDeviceCatalog.preferredFallbackInput`
- 删除随之失去用途的 `lastUserSelectedInputDeviceUID` 设置项
- 默认输入只由 `VoiceKeyDefaultInputCoordinator` 写入：`borrowInputDeviceIfNeeded` 记录按下前的 UID，`restoreInputDeviceIfNeeded` 在会话结束后回切到该 UID；用户会话中自行改动时 `clearWithoutRestore`，不覆盖用户选择

回切仍保留 0.35 秒尾音宽限（`defaultTailGracePeriod`），只为让已到达的尾音排空，不是延迟到下一个事件。

## 验证

- `swift build --build-tests --disable-keychain`（`SAYALL_PRIVATE_PLATFORM_MODE=public`）通过。
- 定向 `--filter 'VoiceKeyDefaultInputPolicyTests|VirtualAudioConnectionLifecycleTests'`：63 条通过。
- 全量 1853 条中仅 1 条失败，为既有 release fixture 缺陷（`test-macos-release-flow.sh` 的临时仓库缺少 `resolve-release-product-proof.py`），与本改动无关。
- 新增用例：松开后回到按下前的蓝牙耳机 UID；源码接线断言确认回退/恢复链路已不存在。
- 删除用例：`DefaultInputFallbackPolicy` 的 5 条（对象已移除）。

## 未覆盖

- 真机已按用户流程复验：系统麦克风 → 遥控器 → 系统麦克风 → 耳机 → 遥控器，五次切换后默认输入均按预期回切，用户确认通过；600 秒闲置长窗口仍未单独计时验证
- 未验证其他 App（会议、录音）在语音会话期间的默认输入跟随行为
- 语音会话期间引擎被默认输入切换打断导致写点丢弃的问题仍独立存在（见 `Bugs/2026-12-02-voice-switch-audio-dropouts.md`），本记录不处理

## 关联记录

| 记录 | 关系 |
| --- | --- |
| [2026-12-02 语音切换时音频丢弃](./2026-12-02-voice-switch-audio-dropouts.md) | 同一套默认输入切换的另一面：那条是引擎被改绑后丢样本，本条是回切被覆盖 |
| PR #996 `feat/voice-key-auto-switch-input` | 引入闲置回退与托管恢复的变更 |
