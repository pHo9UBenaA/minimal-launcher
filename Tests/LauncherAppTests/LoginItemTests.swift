import ServiceManagement
import Testing
@testable import LauncherApp

private final class FakeLoginItem: LoginItemService {
    var status: SMAppService.Status = .notRegistered
    var needsApproval = false
    var fail = false
    var registrations = 0

    func register() throws {
        registrations += 1
        if fail { throw CocoaError(.fileWriteNoPermission) }
        status = needsApproval ? .requiresApproval : .enabled
    }

    func unregister() throws {
        if fail { throw CocoaError(.fileWriteNoPermission) }
        status = .notRegistered
    }
}

@Test func launchAtLoginChangesOnlyWhenRequested() {
    let service = FakeLoginItem()
    var setting = LoginItemSetting(service: service)
    #expect(!setting.enabled)
    #expect(service.registrations == 0)
    setting.setEnabled(true)
    #expect(setting.enabled)
    setting.setEnabled(false)
    #expect(service.status == .notRegistered)
    #expect(!setting.enabled)
}

@Test func pendingApprovalIsNotAnEnabledLoginItem() {
    let service = FakeLoginItem()
    service.needsApproval = true
    var setting = LoginItemSetting(service: service)
    setting.setEnabled(true)
    #expect(!setting.enabled)
    #expect(setting.needsApproval)
    setting.setEnabled(true)
    #expect(service.registrations == 1)
    service.status = .enabled
    setting.refresh()
    #expect(setting.enabled)
    #expect(!setting.needsApproval)
}

@Test(arguments: [false, true]) func failedLoginChangePreservesSystemStatus(initiallyEnabled: Bool) {
    let service = FakeLoginItem()
    service.status = initiallyEnabled ? .enabled : .notRegistered
    service.fail = true
    var setting = LoginItemSetting(service: service)
    setting.setEnabled(!initiallyEnabled)
    #expect(setting.enabled == initiallyEnabled)
    #expect(setting.error != nil)
    service.fail = false
    setting.setEnabled(!initiallyEnabled)
    #expect(setting.error == nil)
    #expect(setting.enabled != initiallyEnabled)
}
