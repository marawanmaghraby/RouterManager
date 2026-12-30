import SwiftUI

@main
struct RouterManagerApp: App {
    @StateObject private var authViewModel: AuthViewModel
    @StateObject private var dashboardViewModel: RouterDashboardViewModel
    @StateObject private var nicknameStore: NicknameStore
    @StateObject private var customDNSStore: CustomDNSStore
    @StateObject private var wolStore: WakeOnLANStore
    @StateObject private var dataTracker: MonthlyDataTrackerStore
    @StateObject private var dismissedStore: DismissedDevicesStore
    @StateObject private var appSettings: AppSettingsStore

    init() {
        let sharedAPI = HuaweiRouterAPI()
        let authVM = AuthViewModel(api: sharedAPI)
        let dashboardVM = RouterDashboardViewModel(api: sharedAPI)
        let store = NicknameStore()
        let dnsStore = CustomDNSStore()
        let wol = WakeOnLANStore()
        let tracker = MonthlyDataTrackerStore()
        let dismissed = DismissedDevicesStore()
        let settings = AppSettingsStore()

        dashboardVM.dismissedDevicesStore = dismissed
        dashboardVM.onSessionExpired = { [weak authVM, weak dashboardVM] in
            Task { @MainActor in
                dashboardVM?.resetState()
                authVM?.handleSessionExpired()
            }
        }

        _authViewModel = StateObject(wrappedValue: authVM)
        _dashboardViewModel = StateObject(wrappedValue: dashboardVM)
        _nicknameStore = StateObject(wrappedValue: store)
        _customDNSStore = StateObject(wrappedValue: dnsStore)
        _wolStore = StateObject(wrappedValue: wol)
        _dataTracker = StateObject(wrappedValue: tracker)
        _dismissedStore = StateObject(wrappedValue: dismissed)
        _appSettings = StateObject(wrappedValue: settings)
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(authViewModel)
                .environmentObject(dashboardViewModel)
                .environmentObject(nicknameStore)
                .environmentObject(customDNSStore)
                .environmentObject(wolStore)
                .environmentObject(dataTracker)
                .environmentObject(dismissedStore)
                .environmentObject(appSettings)
                .environment(\.locale, appSettings.resolvedLocale)
                .environment(\.layoutDirection, appSettings.layoutDirection)
                .preferredColorScheme(appSettings.preferredColorScheme)
        }
    }
}

struct RootView: View {
    @EnvironmentObject private var authViewModel: AuthViewModel
    @EnvironmentObject private var dashboardViewModel: RouterDashboardViewModel
    @EnvironmentObject private var customDNSStore: CustomDNSStore
    @Environment(\.scenePhase) private var scenePhase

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
        .task {
            await customDNSStore.autoLinkNextDNSIfNeeded(
                knownRouterProfile: dashboardViewModel.dnsLoaded ? dashboardViewModel.dnsConfig.activeProfile : nil
            )
        }
        .onChange(of: scenePhase) { newPhase in
            if newPhase == .active {
                Task {
                    await customDNSStore.autoLinkNextDNSIfNeeded(
                        knownRouterProfile: dashboardViewModel.dnsLoaded ? dashboardViewModel.dnsConfig.activeProfile : nil
                    )
                }
            }
        }
        .onChange(of: dashboardViewModel.dnsConfig) { newConfig in
            guard dashboardViewModel.dnsLoaded else { return }
            let isCustom = (newConfig.activeProfile == .custom)
            customDNSStore.setCustomDNSSelected(isCustom)
            if isCustom {
                Task {
                    await customDNSStore.autoLinkNextDNSIfNeeded(knownRouterProfile: .custom)
                }
            }
        }
    }
}
