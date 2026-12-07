import Foundation
import ServiceManagement
import MacSnapCore

/// Manages the app's login item registration using SMAppService (macOS 13+)
///
/// `config.advanced.launchAtLogin` stores what the user asked for. The system
/// registration can drift from it (a reinstall, a rebuild, a reset of login items),
/// so on launch the manager restores the registration when the user wants it.
final class LoginItemManager: ObservableObject {
    static let shared = LoginItemManager()

    /// The app is registered and macOS will launch it at login
    @Published private(set) var isEnabled = false

    /// The app is registered but disabled in System Settings > Login Items
    @Published private(set) var requiresApproval = false

    private init() {
        refreshState()
    }

    /// Register or unregister the app as a login item
    func setEnabled(_ enabled: Bool) {
        ConfigManager.shared.update(\.advanced.launchAtLogin, to: enabled)
        apply(enabled)
        refreshState()
    }

    /// Restore the registration if the user wants it but the system lost it.
    /// A `.requiresApproval` status means the user turned it off in System Settings,
    /// so leave that alone.
    func reconcile() {
        let wanted = ConfigManager.shared.config.advanced.launchAtLogin
        let status = SMAppService.mainApp.status
        if wanted && (status == .notRegistered || status == .notFound) {
            Logger.info("Login item missing, registering again")
            apply(true)
        }
        refreshState()
    }

    /// Sync published state with the actual system state
    func refreshState() {
        let status = SMAppService.mainApp.status
        isEnabled = status == .enabled
        requiresApproval = status == .requiresApproval
    }

    func openSystemSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }

    private func apply(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            Logger.error("Failed to \(enabled ? "enable" : "disable") login item: \(error.localizedDescription)")
        }
    }
}
