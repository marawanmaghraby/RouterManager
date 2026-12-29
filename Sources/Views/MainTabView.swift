import SwiftUI

struct MainTabView: View {
    @EnvironmentObject private var dashboardViewModel: RouterDashboardViewModel
    @State private var selectedTab: Int = 0

    var body: some View {
        ZStack(alignment: .bottom) {
            TabView(selection: $selectedTab) {
                DevicesView()
                    .tabItem {
                        Label("Devices", systemImage: "laptopcomputer.and.iphone")
                    }
                    .tag(0)

                BlockedView()
                    .tabItem {
                        Label("Blocked", systemImage: "hand.raised.fill")
                    }
                    .badge(dashboardViewModel.blockedTabBadgeCount)
                    .tag(1)

                AccessControlView()
                    .tabItem {
                        Label("Access", systemImage: "shield.lefthalf.filled")
                    }
                    .tag(2)

                WiFiSettingsView()
                    .tabItem {
                        Label("Wi-Fi", systemImage: "wifi")
                    }
                    .tag(3)

                DNSProtectionView()
                    .tabItem {
                        Label("DNS", systemImage: "lock.shield.fill")
                    }
                    .tag(4)
            }

            if let banner = dashboardViewModel.banner {
                StatusBannerView(banner: banner) {
                    withAnimation {
                        dashboardViewModel.banner = nil
                    }
                }
                .padding(.bottom, 58)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.3, dampingFraction: 0.85), value: dashboardViewModel.banner)
        .task {
            await dashboardViewModel.loadInitialDataIfNeeded()
        }
    }
}
