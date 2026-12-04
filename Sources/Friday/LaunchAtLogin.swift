import Foundation
import ServiceManagement

enum LaunchAtLogin {
    struct Service {
        var isAppBundle: () -> Bool
        var status: () -> SMAppService.Status
        var register: () throws -> Void
        var unregister: () throws -> Void
        var preference: () -> Bool
        var setPreference: (Bool) -> Void

        static let live = Service(
            isAppBundle: { Bundle.main.bundleURL.pathExtension == "app" },
            status: { SMAppService.mainApp.status },
            register: { try SMAppService.mainApp.register() },
            unregister: { try SMAppService.mainApp.unregister() },
            preference: { Config.launchAtLogin },
            setPreference: { Config.launchAtLogin = $0 }
        )
    }

    static var status: SMAppService.Status { SMAppService.mainApp.status }
    static var isEnabled: Bool { status == .enabled }
    static var requiresApproval: Bool { status == .requiresApproval }

    static func syncOnLaunch(service: Service = .live) {
        guard service.isAppBundle(), service.preference() else { return }
        switch service.status() {
        case .notRegistered, .notFound:
            do {
                try service.register()
                Log.write("startup: launch at login registered")
            } catch {
                Log.write("startup: launch at login failed: \(error.localizedDescription)")
            }
        case .requiresApproval:
            Log.write("startup: launch at login requires approval in System Settings")
        case .enabled:
            break
        @unknown default:
            break
        }
    }

    static func setEnabled(_ enabled: Bool, service: Service = .live) throws {
        let current = service.status()
        if enabled {
            if current != .enabled, current != .requiresApproval { try service.register() }
        } else {
            if current == .enabled || current == .requiresApproval { try service.unregister() }
        }
        service.setPreference(enabled)
    }

    static func openSystemSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }

    static func selftest() -> Bool {
        var stored: Bool?
        var status: SMAppService.Status = .notFound
        var isBundle = true
        var registers = 0
        var unregisters = 0
        var shouldFailUnregister = false

        let service = Service(
            isAppBundle: { isBundle },
            status: { status },
            register: {
                registers += 1
                status = .enabled
            },
            unregister: {
                unregisters += 1
                if shouldFailUnregister { throw FridayError("unregister failed") }
                status = .notRegistered
            },
            preference: { stored ?? true },
            setPreference: { stored = $0 }
        )

        isBundle = false
        syncOnLaunch(service: service)
        guard registers == 0, status == .notFound else { return false }

        isBundle = true
        syncOnLaunch(service: service)
        guard registers == 1, status == .enabled else { return false }

        syncOnLaunch(service: service)
        guard registers == 1 else { return false }

        status = .notRegistered
        syncOnLaunch(service: service)
        guard registers == 2, status == .enabled else { return false }

        do { try setEnabled(false, service: service) } catch { return false }
        guard unregisters == 1, status == .notRegistered, stored == false else { return false }

        syncOnLaunch(service: service)
        guard registers == 2, status == .notRegistered else { return false }

        do { try setEnabled(false, service: service) } catch { return false }
        guard unregisters == 1, stored == false else { return false }

        do { try setEnabled(true, service: service) } catch { return false }
        guard registers == 3, status == .enabled, stored == true else { return false }

        shouldFailUnregister = true
        do {
            try setEnabled(false, service: service)
            return false
        } catch {
            guard stored == true, status == .enabled else { return false }
        }
        shouldFailUnregister = false

        status = .requiresApproval
        syncOnLaunch(service: service)
        guard registers == 3 else { return false }

        do { try setEnabled(true, service: service) } catch { return false }
        guard registers == 3, status == .requiresApproval, stored == true else { return false }

        do { try setEnabled(false, service: service) } catch { return false }
        guard status == .notRegistered, stored == false else { return false }

        return true
    }
}
