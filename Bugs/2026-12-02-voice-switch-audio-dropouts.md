# 语音成段丢失：切换默认输入把虚拟输出引擎改绑走

- 时间：2026-12-02
- 状态：已定位并实现修复；公开构建与定向自动化通过，真实遥控器与第三方输入工具验收待完成
- 影响范围：macOS 2.0.15 (342) 及上游 2.0.x 同一路径；本机现场，非用户报障
- 功能点：语音键默认输入接管、虚拟音频输出写点、音频引擎配置恢复
- 简单描述：按下语音键后 App 会把系统默认输入切到 `MiRemoteV 2ch`，会话结束再切回原设备。每一次切换都会触发系统级设备变更，我们的输出引擎随之被改绑到当时的默认输出（蓝牙耳机），引擎停掉，写点在 `playback_not_ready` 上连续拒绝，这段语音被整段丢弃。表现是按住说得清楚，识别结果却成段缺字。

## 现场证据（本机 runtime.log，2026-12-02）

| 指标 | 结果 |
| --- | --- |
| `VOICE_KEY DEFAULT_INPUT` 切换/恢复 | 88 次 |
| `AUDIO ENGINE configuration_changed` | 139 次 |
| `AUDIO WRITE rejected`（限频日志行） | 66 行，累计 1,947 次入队失败 |
| 拒绝 → 最近一次配置变化 | 59/66 在 1 秒内，中位 0.13 秒 |
| 配置变化 → 最近一次输入切换 | 63/139 在 1 秒内 |
| 拒绝时的状态 | `engine_running=false`、`bound_to_selected=false`、`actual_output={蓝牙耳机}` |
| 语音会话 | 45 次里 43 次 `local_delivery_failed` |
| 丢失音频 | 中断 163,680 样本（约 10.2 秒）；另有 467,280 样本（约 29 秒）未落到输出 |
| 单次最长写点等待 | 555 ms；单次会话 coverage 最低 52.6% |
| 用户音量 / 削波 | `output_level_percent=100`、`output_write_gain=1.00`、`output_clipped_samples=0` |

逐日趋势（丢失样本 / 已路由样本）：11-10～11-25 基本为 0；11-26～11-28 失败会话 14 / 11 / 16 次；12-01 为 13%（29/211）；12-02 为 95%（43/45）。同一台机器、同一套音量设置，说明恶化来自链路时序而不是增益。

## 代码事实

1. 接管确实执行：`BridgeAppModel.swift` 的 `startVoiceSession` 调 `voiceKeyDefaultInputCoordinator.borrowInputDeviceIfNeeded`，结束调 `restoreInputDeviceIfNeeded(after: 0.35)`；只在 `voiceKeyAutoSwitchInputDevice` 打开时生效。
2. 接管作用在系统默认输入（`kAudioHardwarePropertyDefaultInputDevice`），因此每次切换都是一次全局 HAL 变更。
3. 写点入口 `AudioOutput.enqueue` 先判 `isPlaybackReady`，不就绪直接 `logRejectedWrite(reason: "playback_not_ready")` 并丢弃该批样本，不保留在途数据。
4. 恢复依赖 `AVAudioEngineConfigurationChange` → `scheduleAudioRecovery(reason: "engine_configuration_change")`，而默认系统输出变化在快照“健康”时被 `VirtualAudioRecoveryPolicy.shouldIgnoreDefaultSystemOutputChange` 直接忽略：快照取于系统真正改绑之前，等引擎被切走时已经晚了。

## 根因

切换默认输入是我们的动作，切换本身触发了要恢复的故障；故障窗口内写点选择丢弃而不是保留。两侧叠加才出现成段缺字：

1. 切换/恢复各触发一次配置变化，引擎在 0.07–1.9 秒内不绑定虚拟设备；
2. 未就绪窗口的样本被直接丢弃，短按说话时窗口占比高，词中间出现空洞；
3. 配置变化被“健康快照”忽略，恢复被推迟到下一次变化。

## 最小修复

- 新增 `VoiceSampleHoldBuffer`：未就绪窗口按到达顺序暂存、1.5 秒上限、超限只丢最旧并计数；恢复后的第一次写入前补写。
- `AudioOutput.enqueue` 未就绪时先暂存再返回失败（仍如实计为未写出）；`schedule` 抽成唯一写点，补写与正常写入共用计数。`endSession` 与输出释放清空暂存，避免跨会话串音。
- `BridgeAppModel` 不再凭通知时刻的健康快照忽略默认输出变化，改为 0.25 秒后复核真实 `engineRunning / playerPlaying / boundToSelectedDevice`，仍不健康立即恢复。

## 验证

- `swift build --build-tests --disable-keychain`（`SAYALL_PRIVATE_PLATFORM_MODE=public`）：通过（315 步完成）。
- 定向 `--filter 'VoiceSwitchAudioContinuityTests'`：10 条通过（0.053 s）。
- 定向 `--filter 'AudioConfigurationChangeRecoveryTests'`：11 条通过（0.198 s），含现场日志周期回放用例。
- 回归 `--filter 'Audio'`：22 个套件、151 条全部通过（3.047 s）。
- 新增用例覆盖：顺序与代际保留、上限内零丢弃、超限只丢最旧、`discard` 清空、复核判定与延迟上界、写点先暂存后报失败、旧“健康即忽略”分支已移除。

## 未覆盖

- 未在真实遥控器上复现验收：本机日志是既有现场数据，修复后尚未产生新会话。
- 目标输入工具是否提交文字仍在诊断边界之外（`transcript_commit=unknown`）。
- 遥控器固件、蓝牙链路与耳机侧行为不可观测；本记录只覆盖宿主侧的切换与写点。
- 串行短按连发时仍有“两次切换”，本次未改恢复时机（会改变其他 App 的默认输入），需单独产品决策。

## 关联记录

| 记录 | 关系 |
| --- | --- |
| [2026-12-01 豆包有波形不出字](./2026-12-01-doubao-no-transcript-with-delivered-audio.md) | 上游同一症状签名；那条停在传输与外部工具不可观测，本条补上宿主侧的写点丢弃证据与修复 |
| Issue #1268 / #1200 / #792 | 同症状跟踪，本条不重复其传输侧排查 |
| [miremotev-audio-stale](./miremotev-audio-stale/DEBUG.md) | 该条怀疑 player 停止但健康谓词仍通过；本条的 `actual_output` 证据补上了“设备被改绑”这一层 |
