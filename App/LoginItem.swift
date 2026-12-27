import AppKit
import Observation
import ServiceManagement
import SwiftUI

/// Whether macOS opens Curvebar at login. macOS keeps the setting, so it is read back and never stored here.
/// It also leaves the editor closed when it opens the app that way.
@MainActor @Observable
final class LoginItem {
    private(set) var isOn = SMAppService.mainApp.status == .enabled

    init() {
        // It can also be changed in System Settings.
        NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    func set(_ wanted: Bool) {
        do {
            if wanted {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch where SMAppService.mainApp.status != .requiresApproval {
            NSAlert(error: error).runModal()
        } catch {}
        refresh()
        // Once switched off in System Settings, it can only be allowed again there.
        if wanted, SMAppService.mainApp.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
    }

    private func refresh() { isOn = SMAppService.mainApp.status == .enabled }
}

struct LoginItemToggle: View {
    let loginItem: LoginItem

    var body: some View {
        Toggle("Launch at Login", isOn: Binding(get: { loginItem.isOn }, set: { loginItem.set($0) }))
    }
}
