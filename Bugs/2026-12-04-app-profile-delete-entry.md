# APP 删除入口被绑定数量挡住

## 现象

- 「聚焦与翻页」里已添加的 APP 有的能看到「删除这个 App 的设置」，有的看不到；用户没法删掉已经不存在的旧 App。
- 临时切换方案的选择框只显示「默认方案 + 当前遥控器可用方案」，本机 12 套方案里第 10 条以后的项目被固定 280pt 高度截掉，并且临时切成「默认方案」后高亮会回落到全局当前生效方案。

## 证据

- 代码位置：`SettingsView.applicationBindingSection` 当时只在 `bindings.isEmpty` 时渲染删除按钮，否则显示 `custom_application.remove_blocked`（"还有 %d 处绑定在使用它，先解绑才能删除设置。"）。
- 同一处的确认框文案 `custom_application.remove_confirm_message` 写的是「已绑定的按键会保留，但会变成『尚未选择 App』」，与「有绑定就不许删」互相矛盾，说明门禁是后加的。
- `AppSettings.removeCustomApplicationProfile` 只删档案，不清理任何 `openCustomApplication` 引用；运行期目标缺失时 `actionFeedbackFailure` 直接返回 `.failure(.targetUnavailable)`，即用户会看到失败提示而不是文案承诺的状态。
- 选择框：`TemporaryProfilePickerView` 的列表固定 `frame(maxHeight: 280)`，13 行内容约 400pt；高亮取 `activeAssignedMappingProfileID ?? macroFeature.activeMappingProfileID(device:)`，临时切换成默认方案（override 的 `mappingProfileID` 为 nil）时会回落成全局当前生效方案。

## 根因

1. 删除入口把「被引用」当成禁止删除条件，但删除本身没有做引用清理，因此只能选择「藏按钮」。
2. 列表高度写死，并且没有滚动跟随高亮。
3. 高亮没有先看当前 APP 的临时方案覆盖。

## 修复

- 删除入口始终可见；被引用时只提示「N 处绑定向它打开 App，删除后这些按键会改成『不执行』」。
- 删除前把基础映射（所有遥控器）、APP 逐项覆盖、宿主方案、私有键位方案里指向该档案的 `openCustomApplication` 统一降级为「不执行」，不再留下运行时必然失败的目标。
- 选择框列表按行数展开（上限 480pt），并用 `ScrollViewReader` 在高亮变化时滚动到可见位置；高亮优先读当前 APP 的临时方案覆盖。
- 被谁引用的统计补上宿主方案，公开构建下不再漏算。

## 验证

- `SAYALL_PRIVATE_PLATFORM_MODE=public swift build --disable-keychain` 通过。
- `swift test --disable-keychain --filter "CustomApplicationProfileLifecycleTests|TemporaryProfileSwitchTests"`：16 个用例通过，含新增 `deletingReferencedProfileClearsOpenApplicationBindings`。
- 离屏截图：`applications-1067x760.png`（详情底部同时出现引用计数与删除入口）、`temporary-profile-picker-388x566.png`（13 项全部可见、第 10 项高亮）。

## 未覆盖

- 真实遥控器按键打开「临时切换方案」、真实 APP 前台切换和删除后的按键实机复验未执行。
- 删除时私有键位方案引用的清理只在私有构建分支生效（`#if canImport(SayAllButtonProfiles)`），公开构建走宿主方案同一路径。
