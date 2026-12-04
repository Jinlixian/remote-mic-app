# 按键方案没有删除入口

## 现象

- 「聚焦与翻页」里方案越攒越多（本机 12 套），只能新建和选择，没有任何删除入口。
- 被 APP 使用的方案看不到删除入口可以理解，但连「没有被任何 APP 使用、归属也已丢失」的孤儿方案也无处可删。

## 证据

- 本机 `defaults export com.hd838a.RemoteMic`：12 套 `hostApplicationSchemes`，其中一条「Safari浏览器 方案」`applicationProfilesSharingMappingProfile == 0` 且 `applicationSchemeOwners` 无记录，是完全无人引用的孤儿。
- 代码位置：`SettingsView.applicationSchemeSection` 只有下拉选择与「复制为新方案」；整个 `SettingsView` 没有 `deleteMappingProfile` 调用。
- `MacroFeatureIntegration.deleteMappingProfile` 只用于「新建方案写入失败时回滚」，且在公开构建（`#if canImport(SayAllButtonProfiles)` 不成立）里为空实现。
- `AppSettings` 只有 `createHostApplicationScheme`、`writeHostApplicationSchemeBinding`、`replaceHostApplicationSchemeBindings`，没有删除；`removeCustomApplicationProfile` 只清归属、不删方案，导致删除 APP 后方案成为孤儿。

## 根因

1. 方案生命周期只实现了「创建 / 写入 / 选择」，删除路径从未实现。
2. 删除 APP 时只清归属和按键引用（2026-12-04 的既有修复），方案本体刻意保留，于是孤儿方案无法从任何 APP 详情进入，也就没有任何入口。

## 修复

- `AppSettings.clearMappingProfileReferences(mappingProfileID:)`：把指定这个方案的 APP 档案回落为「默认方案」、撤销引用它的临时切换覆盖、清归属记录、移除宿主方案本体，并记录一条只含计数的 `APP SCHEME DELETE` 日志。
- `MacroFeatureIntegration.deleteMappingProfile` 改为 `@discardableResult -> Bool`，公开构建返回 false；私有构建删除方案本体。
- 「聚焦与翻页」页底部新增「全部按键方案」面板：逐条列出名称、使用它的 APP 数量、当前归属；每行都有「删除」，点击后展开确认条。被共用的方案提示「删除后，这 N 个 APP 回到『默认方案』」，孤儿方案提示可以直接删除。
- 删除执行顺序：先删私有方案本体，再清宿主与引用；删除后不再保留任何指向该方案的悬空 ID。

## 验证

- `SAYALL_PRIVATE_PLATFORM_MODE=public swift build --disable-keychain` 通过。
- `swift test --disable-keychain --filter "ApplicationSchemeFallbackTests|CustomApplicationProfileLifecycleTests"`：15 个用例通过，含新增 `deletingSchemeRevertsApplicationsAndClearsOverrides`（断言 2 个 APP 回落默认方案、1 条临时覆盖被撤销、归属清空、宿主方案被移除，且重启后保持）。
- 离屏截图（生产视图，1067×760）：中文浅色确认态、英文深色列表，覆盖「被共用」「没人使用」「归属已丢」三种行。

## 未覆盖

- 真实遥控器在方案删除后重新按键、真实 APP 前台切换的实机复验未执行。
- 私有按键方案组件路径（`SayAllButtonProfiles`）的删除只验证了编译门控，未在私有构建上实跑。
