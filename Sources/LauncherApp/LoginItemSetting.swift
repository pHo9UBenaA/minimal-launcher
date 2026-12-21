import ServiceManagement

protocol LoginItemService {
    var status: SMAppService.Status { get }
    func register() throws
    func unregister() throws
}

extension SMAppService: LoginItemService {}

struct LoginItemSetting {
    private let service: any LoginItemService
    private var status: SMAppService.Status
    private(set) var error: String?

    init(service: any LoginItemService) {
        self.service = service
        status = service.status
    }

    var enabled: Bool { status == .enabled }
    var needsApproval: Bool { status == .requiresApproval }

    mutating func refresh() {
        status = service.status
        error = nil
    }

    mutating func setEnabled(_ requested: Bool) {
        refresh()
        // A pending item is already registered. Only System Settings can grant approval.
        guard requested != enabled, !needsApproval else { return }
        do {
            if requested {
                try service.register()
            } else {
                try service.unregister()
            }
        } catch {
            self.error = error.localizedDescription
        }
        status = service.status
    }
}
