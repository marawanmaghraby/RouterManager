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

                AccessControlView()
                    .tabItem {
                        Label("Access Control", systemImage: "shield.lefthalf.filled")
                    }
                    .tag(1)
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
