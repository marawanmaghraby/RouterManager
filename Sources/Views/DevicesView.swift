import SwiftUI
import UIKit

struct DevicesView: View {
    @EnvironmentObject private var authViewModel: AuthViewModel
    @EnvironmentObject private var dashboardViewModel: RouterDashboardViewModel
    @EnvironmentObject private var nicknameStore: NicknameStore

    @State private var editingTarget: DeviceNicknameTarget?
    @State private var showingSignOutConfirmation: Bool = false
    @State private var showHostDiagnostics: Bool = false
    @State private var copiedDiagnostics: Bool = false

    private var displayedDevices: [RouterDevice] {
        dashboardViewModel.filteredDevices(using: nicknameStore)
    }

    var body: some View {
        NavigationStack {
            List {
                // Summary Stats & Filter Header
                Section {
                    HStack(spacing: 10) {
                        MetricChip(
                            title: "Online",
                            value: dashboardViewModel.onlineCount,
                            systemImage: "circle.fill",
                            tint: .green
                        )
                        MetricChip(
                            title: "Offline",
                            value: dashboardViewModel.offlineCount,
                            systemImage: "circle.dashed",
                            tint: .secondary
                        )
                        MetricChip(
                            title: "Blocked",
                            value: dashboardViewModel.blockedDevicesCount,
                            systemImage: "hand.raised.fill",
                            tint: .red
                        )
                    }
                    .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
                    .listRowBackground(Color.clear)

                    Picker("Device Status", selection: $dashboardViewModel.statusFilter) {
                        ForEach(DeviceStatusFilter.allCases) { filter in
                            Text(filter.rawValue).tag(filter)
                        }
                    }
                    .pickerStyle(.segmented)
                    .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                    .listRowBackground(Color.clear)
                }

                // Device List Section
                Section {
                    if dashboardViewModel.isLoading && dashboardViewModel.devices.isEmpty {
                        HStack(spacing: 12) {
                            ProgressView()
                            Text("Loading devices from \(authViewModel.activeRouterIP)...")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.vertical, 24)
                    } else if displayedDevices.isEmpty {
                        EmptyStateView(
                            systemImage: dashboardViewModel.searchText.isEmpty ? "wifi.slash" : "magnifyingglass",
                            title: dashboardViewModel.searchText.isEmpty ? "No Devices Found" : "No Matching Devices",
                            message: dashboardViewModel.searchText.isEmpty
                                ? "Pull down to refresh the connected client list from your Huawei HG630 V2 router."
                                : "Try searching by a different nickname, IP address, MAC address, or hardware vendor.",
                            actionTitle: dashboardViewModel.searchText.isEmpty ? "Refresh" : "Clear Search"
                        ) {
                            if dashboardViewModel.searchText.isEmpty {
                                Task { await dashboardViewModel.refreshAll() }
                            } else {
                                dashboardViewModel.searchText = ""
                            }
                        }
                        .listRowBackground(Color.clear)
                    } else {
                        ForEach(displayedDevices) { device in
                            DeviceRowView(
                                device: device,
                                displayName: nicknameStore.displayName(for: device),
                                hasCustomNickname: nicknameStore.hasNickname(for: device.macAddress),
                                isBlocked: dashboardViewModel.isDeviceBlocked(device),
                                isBusy: dashboardViewModel.busyDeviceMACs.contains(device.macAddress),
                                targetSSID: dashboardViewModel.targetSSID(for: device),
                                onTapEdit: {
                                    editingTarget = DeviceNicknameTarget(device: device)
                                },
                                onToggleBlock: {
                                    Task {
                                        await dashboardViewModel.toggleBlock(for: device)
                                    }
                                }
                            )
                        }
                    }
                } header: {
                    HStack {
                        Text("Clients (\(displayedDevices.count))")
                        Spacer()
                        if let updated = dashboardViewModel.lastUpdated {
                            Text("Updated \(updated, style: .time)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .textCase(nil)
                        }
                    }
                }

                // Collapsible HostInfo Diagnostics
                Section {
                    DisclosureGroup("HostInfo Diagnostics", isExpanded: $showHostDiagnostics) {
                        if !dashboardViewModel.diagnostics.hostInfoSummary.isEmpty {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("HostInfo Status:")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                Text(dashboardViewModel.diagnostics.hostInfoSummary)
                                    .font(.caption2.monospaced())
                                    .textSelection(.enabled)
                            }
                            .padding(.vertical, 2)
                        }

                        if !dashboardViewModel.diagnostics.recentlyUnblockedMAC.isEmpty {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Recently Unblocked MAC (\(dashboardViewModel.diagnostics.recentlyUnblockedMAC)):")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                Text(dashboardViewModel.diagnostics.recentlyUnblockedHostRaw.isEmpty
                                     ? "Waiting for HostInfo refresh..."
                                     : dashboardViewModel.diagnostics.recentlyUnblockedHostRaw)
                                    .font(.caption2.monospaced())
                                    .textSelection(.enabled)
                            }
                            .padding(.vertical, 2)
                        }

                        Button {
                            let d = dashboardViewModel.diagnostics
                            let combined = [
                                "HostInfo Summary:\n\(d.hostInfoSummary)",
                                "Recently Unblocked MAC: \(d.recentlyUnblockedMAC.isEmpty ? "None" : d.recentlyUnblockedMAC)",
                                "Unblocked HostInfo Raw:\n\(d.recentlyUnblockedHostRaw.isEmpty ? "N/A" : d.recentlyUnblockedHostRaw)"
                            ].joined(separator: "\n\n")
                            UIPasteboard.general.string = combined
                            copiedDiagnostics = true
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                                copiedDiagnostics = false
                            }
                        } label: {
                            Label(copiedDiagnostics ? "Copied HostInfo Diagnostics" : "Copy HostInfo Diagnostics", systemImage: copiedDiagnostics ? "checkmark" : "doc.on.doc")
                                .font(.subheadline)
                        }
                    }
                    .font(.subheadline)
                }
            }
            .listStyle(.insetGrouped)
            .refreshable {
                await dashboardViewModel.refreshAll()
            }
            .searchable(
                text: $dashboardViewModel.searchText,
                placement: .navigationBarDrawer(displayMode: .always),
                prompt: "Search name, IP, MAC, or vendor"
            )
            .navigationTitle("Devices")
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button {
                        showingSignOutConfirmation = true
                    } label: {
                        Label("Sign Out", systemImage: "rectangle.portrait.and.arrow.right")
                    }
                    .accessibilityLabel("Sign Out")
                }

                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        Task { await dashboardViewModel.refreshAll() }
                    } label: {
                        if dashboardViewModel.isLoading {
                            ProgressView()
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }
                    }
                    .disabled(dashboardViewModel.isLoading)
                    .accessibilityLabel("Refresh Devices")
                }
            }
            .sheet(item: $editingTarget) { target in
                NicknameEditorSheet(target: target)
            }
            .confirmationDialog(
                "Sign out of \(authViewModel.activeRouterIP)?",
                isPresented: $showingSignOutConfirmation,
                titleVisibility: .visible
            ) {
                Button("Sign Out", role: .destructive) {
                    Task {
                        dashboardViewModel.resetState()
                        await authViewModel.signOut()
                    }
                }
                Button("Cancel", role: .cancel) {}
            }
        }
    }
}

// MARK: - Device Row View

private struct DeviceRowView: View {
    let device: RouterDevice
    let displayName: String
    let hasCustomNickname: Bool
    let isBlocked: Bool
    let isBusy: Bool
    let targetSSID: SSIDSlot
    let onTapEdit: () -> Void
    let onToggleBlock: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Top Row: Icon + Device Name + Block/Unblock Button
            HStack(alignment: .center, spacing: 10) {
                Button(action: onTapEdit) {
                    HStack(alignment: .center, spacing: 10) {
                        statusIcon

                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 5) {
                                Text(displayName)
                                    .font(.body.weight(.semibold))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)

                                if hasCustomNickname {
                                    Image(systemName: "tag.fill")
                                        .font(.caption2)
                                        .foregroundStyle(Color.accentColor)
                                }
                            }

                            Text(device.ipAddress)
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if !device.macAddress.isEmpty {
                    Button(action: onToggleBlock) {
                        Group {
                            if isBusy {
                                ProgressView()
                                    .controlSize(.small)
                                    .frame(minWidth: 68)
                            } else {
                                Text(isBlocked ? "Unblock" : "Block")
                                    .font(.caption.weight(.semibold))
                                    .frame(minWidth: 68)
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .foregroundStyle(isBlocked ? Color.green : Color.red)
                        .background(
                            Capsule()
                                .fill((isBlocked ? Color.green : Color.red).opacity(0.16))
                        )
                    }
                    .buttonStyle(.plain)
                    .fixedSize()
                    .disabled(isBusy)
                    .accessibilityLabel(isBlocked ? "Unblock \(displayName) on \(targetSSID.displayName)" : "Block \(displayName) on \(targetSSID.displayName)")
                }
            }

            // Bottom Row: Full MAC address + non-truncating Badges
            Button(action: onTapEdit) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(device.macAddress.isEmpty ? "No MAC Address" : device.macAddress)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            if isBlocked {
                                BadgePill(
                                    text: "Blocked",
                                    systemImage: "hand.raised.fill",
                                    tint: .red
                                )
                            }

                            if device.connectionType != .unknown {
                                BadgePill(
                                    text: device.connectionType.shortBadge,
                                    systemImage: device.connectionType.systemImage,
                                    tint: device.connectionType.isWiFi ? .blue : .teal
                                )
                            }

                            if device.isPrivateMAC {
                                BadgePill(
                                    text: "Private MAC",
                                    systemImage: "eye.slash.fill",
                                    tint: .purple
                                )
                            } else if let vendor = device.vendorName {
                                BadgePill(
                                    text: vendor,
                                    tint: .secondary
                                )
                            }
                        }
                    }
                }
                .padding(.leading, 46)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.vertical, 4)
        .contextMenu {
            Button {
                onTapEdit()
            } label: {
                Label("Edit Custom Nickname", systemImage: "pencil")
            }

            if !device.macAddress.isEmpty {
                Button {
                    UIPasteboard.general.string = device.macAddress
                } label: {
                    Label("Copy MAC Address", systemImage: "doc.on.doc")
                }

                Button(role: isBlocked ? nil : .destructive) {
                    onToggleBlock()
                } label: {
                    Label(
                        isBlocked ? "Unblock on \(targetSSID.displayName)" : "Block on \(targetSSID.displayName)",
                        systemImage: isBlocked ? "checkmark.shield" : "hand.raised.fill"
                    )
                }
            }
        }
    }

    private var statusIcon: some View {
        ZStack(alignment: .bottomTrailing) {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(device.isActive ? Color.accentColor.opacity(0.14) : Color.secondary.opacity(0.12))
                .frame(width: 36, height: 36)
                .overlay(
                    Image(systemName: device.connectionType.systemImage)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(device.isActive ? Color.accentColor : .secondary)
                )

            Circle()
                .fill(device.isActive ? Color.green : Color.gray.opacity(0.6))
                .frame(width: 10, height: 10)
                .overlay(
                    Circle()
                        .stroke(Color(.secondarySystemGroupedBackground), lineWidth: 2)
                )
                .offset(x: 2, y: 2)
        }
    }
}
