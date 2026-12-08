import Foundation
import Testing
@testable import RemoteMic

@Suite("Temporary profile switch")
struct TemporaryProfileSwitchTests {
    private func defaults(_ name: String = UUID().uuidString) -> UserDefaults {
        let suite = "TemporaryProfileSwitchTests.\(name)"
        let defaults = TestUserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    private let profileA = UUID()
    private let profileB = UUID()

    private func makeSettings(
        defaults: UserDefaults,
        bundleIdentifier: String = "test.temporary.app"
    ) -> AppSettings {
        let settings = AppSettings(defaults: defaults)
        settings.customMappingEnabled = true
        settings.frontmostApplicationBundleIdentifier = { bundleIdentifier }
        settings.addCustomApplicationProfile(
            CustomApplicationProfile(
                displayName: "测试 APP",
                bundleIdentifier: bundleIdentifier,
                applicationPath: "/Applications/Test.app",
                mappingProfileID: profileA
            )
        )
        settings.assignedMappingProfileApplicable = { [profileA, profileB] id in
            id == profileA || id == profileB
        }
        settings.assignedMappingProfileAction = { [profileA, profileB] id, button, trigger in
            guard button == .ok, trigger == .singleClick else { return nil }
            switch id {
            case profileA:
                return ConfiguredButtonAction(action: .commandCopy, shortcut: nil)
            case profileB:
                return ConfiguredButtonAction(action: .commandPaste, shortcut: nil)
            default:
                return nil
            }
        }
        settings.setBaseBinding(
            ConfiguredButtonAction(action: .returnKey, shortcut: nil),
            for: .ok,
            trigger: .singleClick,
            profileID: nil
        )
        return settings
    }

    @Test func pickerSelectionWrapsAtBothEnds() {
        var selection = TemporaryProfilePickerSelection()
        selection.replace(
            items: [
                .defaultProfile(title: "默认方案"),
                TemporaryProfilePickerItem(profileID: profileA, title: "A"),
                TemporaryProfilePickerItem(profileID: profileB, title: "B"),
            ],
            highlightedProfileID: nil
        )
        #expect(selection.highlightedIndex == 0)

        let movedForwardOnce = selection.move(by: 1)
        #expect(movedForwardOnce)
        #expect(selection.highlightedIndex == 1)
        let movedForwardTwice = selection.move(by: 1)
        #expect(movedForwardTwice)
        #expect(selection.highlightedIndex == 2)
        let wrappedForward = selection.move(by: 1)
        #expect(wrappedForward)
        #expect(selection.highlightedIndex == 0)

        let wrappedBackward = selection.move(by: -1)
        #expect(wrappedBackward)
        #expect(selection.highlightedIndex == 2)
        #expect(selection.highlightedItem?.profileID == profileB)
    }

    @Test func pickerSelectionRestoresCurrentProfile() {
        var selection = TemporaryProfilePickerSelection()
        selection.replace(
            items: [
                .defaultProfile(title: "默认方案"),
                TemporaryProfilePickerItem(profileID: profileA, title: "A"),
                TemporaryProfilePickerItem(profileID: profileB, title: "B"),
            ],
            highlightedProfileID: profileB
        )
        #expect(selection.highlightedIndex == 2)
        let stayed = selection.move(by: 0)
        #expect(!stayed)
    }

    @Test func temporaryOverrideBeatsAppAssignedProfileAndGlobalScheme() {
        let settings = makeSettings(defaults: defaults())
        #expect(settings.configuredAction(for: .ok, trigger: .singleClick, profileID: nil).action
            == .commandCopy)

        settings.setTemporaryProfileOverride(
            TemporaryProfileOverride(
                bundleIdentifier: "test.temporary.app",
                applicationName: "测试 APP",
                mappingProfileID: profileB
            )
        )
        #expect(settings.activeAssignedMappingProfileID(bundleIdentifier: "test.temporary.app")
            == profileB)
        #expect(settings.configuredAction(for: .ok, trigger: .singleClick, profileID: nil).action
            == .commandPaste)
    }

    @Test func temporaryDefaultFallsBackToBaseMappingInsteadOfGlobalScheme() {
        let defaults = defaults()
        let settings = makeSettings(defaults: defaults)
        settings.configuredActionOverride = { _, _, _ in
            ConfiguredButtonAction(action: .commandQuit, shortcut: nil)
        }

        settings.setTemporaryProfileOverride(
            TemporaryProfileOverride(
                bundleIdentifier: "test.temporary.app",
                applicationName: "测试 APP",
                mappingProfileID: nil
            )
        )
        #expect(settings.activeAssignedMappingProfileID(bundleIdentifier: "test.temporary.app") == nil)
        #expect(settings.configuredAction(for: .ok, trigger: .singleClick, profileID: nil).action
            == .returnKey)
    }

    @Test func temporaryOverrideDoesNotSurviveRelaunch() {
        let defaults = defaults()
        let settings = makeSettings(defaults: defaults)
        settings.setTemporaryProfileOverride(
            TemporaryProfileOverride(
                bundleIdentifier: "test.temporary.app",
                applicationName: "测试 APP",
                mappingProfileID: profileB
            )
        )
        #expect(settings.configuredAction(for: .ok, trigger: .singleClick, profileID: nil).action
            == .commandPaste)

        let relaunched = makeSettings(defaults: defaults)
        #expect(relaunched.temporaryProfileOverrides.isEmpty)
        #expect(relaunched.configuredAction(for: .ok, trigger: .singleClick, profileID: nil).action
            == .commandCopy)
    }

    @Test func overrideOnlyAppliesToItsOwnApplication() {
        let settings = makeSettings(defaults: defaults())
        settings.setTemporaryProfileOverride(
            TemporaryProfileOverride(
                bundleIdentifier: "test.temporary.app",
                applicationName: "测试 APP",
                mappingProfileID: profileB
            )
        )
        #expect(settings.temporaryProfileOverride(bundleIdentifier: "another.app") == nil)
        #expect(settings.configuredAction(
            for: .ok,
            trigger: .singleClick,
            profileID: nil,
            applicationBundleIdentifier: "another.app"
        ).action == .returnKey)
        #expect(settings.configuredAction(
            for: .ok,
            trigger: .singleClick,
            profileID: nil,
            applicationBundleIdentifier: "test.temporary.app"
        ).action == .commandPaste)
    }


    private func makeEscapeSettings() -> AppSettings {
        let settings = AppSettings(defaults: defaults())
        settings.customMappingEnabled = true
        settings.frontmostApplicationBundleIdentifier = { "test.temporary.app" }
        settings.addCustomApplicationProfile(
            CustomApplicationProfile(
                displayName: "测试 APP",
                bundleIdentifier: "test.temporary.app",
                applicationPath: "/Applications/Test.app",
                mappingProfileID: profileA
            )
        )
        settings.assignedMappingProfileApplicable = { [profileA, profileB] id in
            id == profileA || id == profileB
        }
        settings.assignedMappingProfileAction = { [profileA] id, button, trigger in
            guard id == profileA, button == .ok, trigger == .singleClick else { return nil }
            return ConfiguredButtonAction(action: .temporaryProfileSwitch, shortcut: nil)
        }
        settings.setTemporaryProfileOverride(
            TemporaryProfileOverride(
                bundleIdentifier: "test.temporary.app",
                applicationName: "测试 APP",
                mappingProfileID: profileB
            )
        )
        return settings
    }

    @Test func temporarySchemeKeepsTemporarySwitchActionReachableFromAppScheme() {
        let settings = makeEscapeSettings()
        // 临时方案与基础映射都没覆盖 OK 单击；原来 APP 方案里绑的是「临时切换方案」，
        // 必须继续放行，否则用户换过去后再也打不开选择框。
        #expect(settings.configuredAction(for: .ok, trigger: .singleClick, profileID: nil).action
            == .temporaryProfileSwitch)
    }

    @Test func temporarySchemeKeepsTemporarySwitchActionReachableFromGlobalScheme() {
        let settings = makeEscapeSettings()
        settings.configuredActionOverrideIgnoringTemporaryOverride = { _, button, trigger in
            guard button == .ok, trigger == .singleClick else { return nil }
            return ConfiguredButtonAction(action: .temporaryProfileSwitch, shortcut: nil)
        }
        #expect(settings.configuredAction(for: .ok, trigger: .singleClick, profileID: nil).action
            == .temporaryProfileSwitch)
    }

    @Test func temporarySchemeStillWinsOverEscapeAction() {
        let settings = makeEscapeSettings()
        settings.assignedMappingProfileAction = { [profileB] id, button, trigger in
            guard id == profileB, button == .ok, trigger == .singleClick else { return nil }
            return ConfiguredButtonAction(action: .commandPaste, shortcut: nil)
        }
        #expect(settings.configuredAction(for: .ok, trigger: .singleClick, profileID: nil).action
            == .commandPaste)
    }

    @Test func pruningDropsDeletedProfileButKeepsValidDefault() {
        let settings = makeSettings(defaults: defaults())
        settings.setTemporaryProfileOverride(
            TemporaryProfileOverride(
                bundleIdentifier: "test.temporary.app",
                applicationName: "测试 APP",
                mappingProfileID: profileB
            )
        )
        settings.setTemporaryProfileOverride(
            TemporaryProfileOverride(
                bundleIdentifier: "default.app",
                applicationName: "默认",
                mappingProfileID: nil
            )
        )
        settings.pruneTemporaryProfileOverrides(valid: { $0 == profileA })
        #expect(settings.temporaryProfileOverride(bundleIdentifier: "test.temporary.app") == nil)
        #expect(settings.temporaryProfileOverride(bundleIdentifier: "default.app") != nil)
    }
}
