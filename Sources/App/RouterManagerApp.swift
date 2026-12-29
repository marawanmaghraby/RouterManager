import SwiftUI

@main
struct RouterManagerApp: App {
    @StateObject private var authViewModel: AuthViewModel
    @StateObject private var dashboardViewModel: RouterDashboardViewModel
    @StateObject private var nicknameStore: NicknameStore

    init() {
        let sharedAPI = HuaweiRouterAPI()
        let authVM = AuthViewModel(api: sharedAPI)
        let dashboardVM = RouterDashboardViewModel(api: sharedAPI)
        let store = NicknameStore()

        dashboardVM.onSessionExpired = { [weak authVM, weak dashboardVM] in
            Task { @MainActor in
                dashboardVM?.resetState()
                authVM?.handleSessionExpired()
            }
        }

        _authViewModel = StateObject(wrappedValue: authVM)
        _dashboardViewModel = StateObject(wrappedValue: dashboardVM)
        _nicknameStore = StateObject(wrappedValue: store)
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(authViewModel)
                .environmentObject(dashboardViewModel)
                .environmentObject(nicknameStore)
        }
    }
}

struct RootView: View {
    @EnvironmentObject private var authViewModel: AuthViewModel
    @EnvironmentObject private var dashboardViewModel: RouterDashboardViewModel

    var body: some View {
        Group {
            if authViewModel.isAuthenticated {
                MainTabView()
                    .transition(.opacity)
            } else {
                LoginView()
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.25), value: authViewModel.isAuthenticated)
    }
}
