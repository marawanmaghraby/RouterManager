import Foundation
import AppIntents

// MARK: - Router Control AppIntents (Siri, Shortcuts & Control Center)

@available(iOS 16.0, *)
struct RebootRouterIntent: AppIntent {
    static var title: LocalizedStringResource = "Reboot Router"
    static var description = IntentDescription("Reboots your Huawei HG630 V2 router using locally saved Keychain credentials.")
    static var openAppWhenRun: Bool = false

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let creds = CredentialsStore.load()
        guard creds.rememberMe, !creds.password.isEmpty else {
            return .result(dialog: "Sign in to Router Manager with Remember Me enabled to reboot via Siri or Shortcuts.")
        }

        let api = HuaweiRouterAPI()
        do {
            try await api.login(routerIP: creds.routerIP, username: creds.username, password: creds.password)
            try await api.rebootRouter()
            return .result(dialog: "Huawei router reboot started. Wi-Fi will reconnect in about a minute.")
        } catch {
            return .result(dialog: IntentDialog(stringLiteral: "Could not reboot router: \(error.localizedDescription)"))
        }
    }
}

@available(iOS 16.0, *)
struct ToggleGuestWiFiIntent: AppIntent {
    static var title: LocalizedStringResource = "Toggle Guest Wi-Fi"
    static var description = IntentDescription("Enables or disables Guest Wi-Fi (SSID 2) on your Huawei HG630 V2 router.")
    static var openAppWhenRun: Bool = false

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let creds = CredentialsStore.load()
        guard creds.rememberMe, !creds.password.isEmpty else {
            return .result(dialog: "Sign in to Router Manager with Remember Me enabled to toggle Guest Wi-Fi via Siri or Shortcuts.")
        }

        let api = HuaweiRouterAPI()
        do {
            try await api.login(routerIP: creds.routerIP, username: creds.username, password: creds.password)
            let configs = try await api.fetchWLANBasicConfigs()
            guard var guest = configs[.ssid2] else {
                return .result(dialog: "Could not load Guest Wi-Fi (SSID 2) settings from router.")
            }

            guest.isEnabled.toggle()
            if guest.ssid.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                guest.ssid = "Guest_WiFi"
            }
            try await api.updateWLANBasic(guest, updatePassword: false)
            let stateText = guest.isEnabled ? "ON" : "OFF"
            return .result(dialog: IntentDialog(stringLiteral: "Guest Wi-Fi (SSID 2) is now \(stateText)."))
        } catch {
            return .result(dialog: IntentDialog(stringLiteral: "Could not toggle Guest Wi-Fi: \(error.localizedDescription)"))
        }
    }
}

// MARK: - App Shortcuts Provider (Siri & Control Center)

@available(iOS 16.0, *)
struct RouterManagerShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: WakePCIntent(),
            phrases: [
                "Wake my PC with \(.applicationName)",
                "Turn on my PC with \(.applicationName)"
            ]
        )
        AppShortcut(
            intent: LinkNextDNSIPIntent(),
            phrases: [
                "Link NextDNS IP with \(.applicationName)",
                "Update NextDNS IP in \(.applicationName)"
            ]
        )
        AppShortcut(
            intent: RebootRouterIntent(),
            phrases: [
                "Reboot my router with \(.applicationName)",
                "Restart router in \(.applicationName)"
            ]
        )
        AppShortcut(
            intent: ToggleGuestWiFiIntent(),
            phrases: [
                "Toggle Guest Wi-Fi in \(.applicationName)",
                "Switch Guest Wi-Fi with \(.applicationName)"
            ]
        )
    }
}
