import Foundation
import Combine

@MainActor
final class AuthViewModel: ObservableObject {
    @Published var routerIP: String
    @Published var username: String
    @Published var password: String
    @Published var rememberMe: Bool

    @Published var isLoggingIn: Bool = false
    @Published var isAuthenticated: Bool = false
    @Published var errorMessage: String?
    @Published var infoMessage: String?
    @Published private(set) var activeRouterIP: String = "192.168.1.1"

    let api: HuaweiRouterAPI

    init(api: HuaweiRouterAPI) {
        self.api = api
        let saved = CredentialsStore.load()
        self.routerIP = saved.routerIP
        self.username = saved.username
        self.password = saved.password
        self.rememberMe = saved.rememberMe
    }

    var canSubmit: Bool {
        !routerIP.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !password.isEmpty &&
        !isLoggingIn
    }

    func signIn() async {
        let trimmedIP = routerIP.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedUsername = username.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !trimmedIP.isEmpty else {
            errorMessage = RouterError.invalidRouterAddress.localizedDescription
            return
        }
        guard !trimmedUsername.isEmpty else {
            errorMessage = "Please enter your router username."
            return
        }
        guard !password.isEmpty else {
            errorMessage = "Please enter your router password."
            return
        }

        isLoggingIn = true
        errorMessage = nil
        infoMessage = nil

        do {
            try await api.login(
                routerIP: trimmedIP,
                username: trimmedUsername,
                password: password
            )

            CredentialsStore.save(
                routerIP: trimmedIP,
                username: trimmedUsername,
                password: password,
                rememberMe: rememberMe
            )

            activeRouterIP = await api.currentHost()
            isAuthenticated = true
        } catch let routerError as RouterError {
            errorMessage = routerError.localizedDescription
            isAuthenticated = false
        } catch {
            errorMessage = error.localizedDescription
            isAuthenticated = false
        }

        isLoggingIn = false
    }

    func signOut() async {
        await api.logout()
        isAuthenticated = false
        errorMessage = nil
        infoMessage = "Signed out of router."
        if !rememberMe {
            password = ""
        }
    }

    func handleSessionExpired() {
        isAuthenticated = false
        errorMessage = RouterError.sessionExpired.localizedDescription
    }

    func handleRememberMeChanged(_ enabled: Bool) {
        if !enabled {
            CredentialsStore.clearSavedPassword()
        }
    }
}
