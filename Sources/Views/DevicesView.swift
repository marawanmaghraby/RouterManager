import SwiftUI
import UIKit

struct DevicesView: View {
    @EnvironmentObject private var authViewModel: AuthViewModel
    @EnvironmentObject private var dashboardViewModel: RouterDashboardViewModel
    @EnvironmentObject private var nicknameStore: NicknameStore
    @EnvironmentObject private var wolStore: WakeOnLANStore
    @EnvironmentObject private var dataTracker: MonthlyDataTrackerStore
    @EnvironmentObject private var dismissedStore: DismissedDevicesStore

    @State private var editingTarget: DeviceNicknameTarget?
    @State private var reserveTarget: ReserveIPTarget?
    @State private var showingSignOutConfirmation: Bool = false
    @State private var showingClearOfflineDialog: Bool = false
    @State private var showingSettingsSheet: Bool = false
    @State private var showHostDiagnostics: Bool = false
    @State private var copiedDiagnostics: Bool = false
    @State private var radarExpanded: Bool = true

    private var displayedDevices: [RouterDevice] {
        dashboardViewModel.filteredDevices(using: nicknameStore, excluding: dismissedStore)
    }

    private var visibleOfflineCount: Int {
        dashboardViewModel.visibleOfflineCount(excluding: dismissedStore)
    }

    private var unknownDevices: [RouterDevice] {
        dashboardViewModel.unknownConnectedDevices(using: nicknameStore)
    }

    var body: some View {
        NavigationStack {
            List {
                // 4. Unknown Devices Radar Warning Banner
                if !unknownDevices.isEmpty {
                    Section {
                        unknownDevicesRadarCard
                            .listRowInsets(EdgeInsets(top: 10, leading: 14, bottom: 10, trailing: 14))
                    } header: {
                        Label("Unknown Devices Radar", systemImage: "exclamationmark.shield.fill")
                            .foregroundStyle(.orange)
                    }
                }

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
                            value: visibleOfflineCount,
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
                            Text(LocalizedStringKey(filter.rawValue)).tag(filter)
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
                                Task { await dashboardViewModel.refreshAll(dataTracker: dataTracker) }
                            } else {
                                dashboardViewModel.searchText = ""
                            }
                        }
                        .listRowBackground(Color.clear)
                    } else {
                        ForEach(displayedDevices) { device in
                            let displayName = nicknameStore.displayName(for: device)
                            DeviceRowView(
                                device: device,
                                displayName: displayName,
                                hasCustomNickname: nicknameStore.hasNickname(for: device.macAddress),
                                isBlocked: dashboardViewModel.isDeviceBlocked(device),
                                isPinnedIP: dashboardViewModel.staticLease(forMAC: device.macAddress) != nil,
                                isBusy: dashboardViewModel.busyDeviceMACs.contains(device.macAddress),
                                targetSSID: dashboardViewModel.targetSSID(for: device),
                                onTapEdit: {
                                    editingTarget = DeviceNicknameTarget(device: device)
                                },
                                onPinIP: {
                                    reserveTarget = ReserveIPTarget(device: device, displayName: displayName)
                                },
                                onSaveToWoL: {
                                    _ = wolStore.addOrUpdate(
                                        name: displayName,
                                        macAddress: device.macAddress,
                                        ipAddress: device.ipAddress
                                    )
                                    dashboardViewModel.showBanner("Saved \(displayName) to Wake-on-LAN.", style: .success)
                                },
                                onToggleBlock: {
                                    Task {
                                        await dashboardViewModel.toggleBlock(for: device)
                                    }
                                },
                                onRemoveOffline: {
                                    withAnimation {
                                        dashboardViewModel.removeOfflineDevice(device, dismissedStore: dismissedStore)
                                    }
                                }
                            )
                            .swipeActions(edge: .trailing, allowsFullSwipe: !device.isActive) {
                                if !device.isActive {
                                    Button(role: .destructive) {
                                        withAnimation {
                                            dashboardViewModel.removeOfflineDevice(device, dismissedStore: dismissedStore)
                                        }
                                    } label: {
                                        Label("Remove", systemImage: "trash")
                                    }
                                }
                            }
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
                                    .environment(\.layoutDirection, .leftToRight)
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
                                    .environment(\.layoutDirection, .leftToRight)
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
                await dashboardViewModel.refreshAll(dataTracker: dataTracker)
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

                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    Menu {
                        Button(role: .destructive) {
                            showingClearOfflineDialog = true
                        } label: {
                            Label("Clear Offline Devices", systemImage: "trash")
                        }
                        .disabled(visibleOfflineCount == 0)

                        if !dismissedStore.dismissedMACs.isEmpty {
                            Button {
                                dismissedStore.clearAll()
                                Task { await dashboardViewModel.refreshAll(dataTracker: dataTracker) }
                            } label: {
                                Label("Restore Removed Offline (\(dismissedStore.dismissedMACs.count))", systemImage: "arrow.uturn.backward")
                            }
                        }

                        Divider()

                        Button {
                            showingSettingsSheet = true
                        } label: {
                            Label("Settings", systemImage: "gearshape.fill")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .accessibilityLabel("Device Actions")

                    Button {
                        Task { await dashboardViewModel.refreshAll(dataTracker: dataTracker) }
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
            .sheet(item: $reserveTarget) { target in
                ReserveIPSheet(target: target)
            }
            .sheet(isPresented: $showingSettingsSheet) {
                AppSettingsSheet()
            }
            .confirmationDialog(
                "Clear Offline Devices",
                isPresented: $showingClearOfflineDialog,
                titleVisibility: .visible
            ) {
                Button("Clear Offline (Keep Saved / Pinned)") {
                    withAnimation {
                        _ = dashboardViewModel.clearOfflineDevices(
                            keepSavedAndPinned: true,
                            nicknameStore: nicknameStore,
                            dismissedStore: dismissedStore
                        )
                    }
                }
                Button("Clear All Offline (\(visibleOfflineCount))", role: .destructive) {
                    withAnimation {
                        _ = dashboardViewModel.clearOfflineDevices(
                            keepSavedAndPinned: false,
                            nicknameStore: nicknameStore,
                            dismissedStore: dismissedStore
                        )
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Removed offline devices will be hidden from both Offline and All lists until they reconnect online.")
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

    private var unknownDevicesRadarCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    radarExpanded.toggle()
                }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.title3)
                        .foregroundStyle(.orange)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(unknownDevices.count) Unknown Device\(unknownDevices.count == 1 ? "" : "s") Connected")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.primary)
                        Text("Not yet named in your family / known devices list.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: radarExpanded ? "chevron.up" : "chevron.down")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
            }
            .buttonStyle(.plain)

            if radarExpanded {
                Divider()
                ForEach(unknownDevices.prefix(4)) { device in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(device.rawDisplayName)
                                    .font(.subheadline.weight(.semibold))
                                    .lineLimit(1)
                                Text("\(device.ipAddress) • \(device.macAddress)")
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.secondary)
                                    .environment(\.layoutDirection, .leftToRight)
                            }
                            Spacer()
                        }

                        HStack(spacing: 8) {
                            Button {
                                editingTarget = DeviceNicknameTarget(device: device)
                            } label: {
                                Label("Name & Save", systemImage: "tag.fill")
                                    .font(.caption.weight(.semibold))
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                            .tint(.blue)
                            .controlSize(.small)

                            Button(role: .destructive) {
                                Task {
                                    await dashboardViewModel.toggleBlock(for: device)
                                }
                            } label: {
                                Label("Instant Block", systemImage: "hand.raised.fill")
                                    .font(.caption.weight(.semibold))
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(.red)
                            .controlSize(.small)
                            .disabled(dashboardViewModel.busyDeviceMACs.contains(device.macAddress))
                        }
                    }
                    .padding(.vertical, 4)
                }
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
    let isPinnedIP: Bool
    let isBusy: Bool
    let targetSSID: SSIDSlot
    let onTapEdit: () -> Void
    let onPinIP: () -> Void
    let onSaveToWoL: () -> Void
    let onToggleBlock: () -> Void
    let onRemoveOffline: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Top Row: Icon + Device Name + Pin IP / Remove Offline / Block Buttons
            HStack(alignment: .center, spacing: 8) {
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
                                .environment(\.layoutDirection, .leftToRight)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if !device.isActive {
                    Button(action: onRemoveOffline) {
                        Image(systemName: "trash")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Color.red)
                            .padding(8)
                            .background(
                                Circle()
                                    .fill(Color.red.opacity(0.14))
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Remove offline device \(displayName)")
                }

                if !device.macAddress.isEmpty {
                    Button(action: onPinIP) {
                        Image(systemName: isPinnedIP ? "pin.fill" : "pin")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(isPinnedIP ? Color.orange : Color.secondary)
                            .padding(8)
                            .background(
                                Circle()
                                    .fill((isPinnedIP ? Color.orange : Color.secondary).opacity(0.14))
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Pin / Reserve IP for \(displayName)")

                    Button(action: onToggleBlock) {
                        Group {
                            if isBusy {
                                ProgressView()
                                    .controlSize(.small)
                                    .frame(minWidth: 64)
                            } else {
                                Text(LocalizedStringKey(isBlocked ? "Unblock" : "Block"))
                                    .font(.caption.weight(.semibold))
                                    .frame(minWidth: 64)
                            }
                        }
                        .padding(.horizontal, 11)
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
                        .environment(\.layoutDirection, .leftToRight)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            if isBlocked {
                                BadgePill(
                                    text: "Blocked",
                                    systemImage: "hand.raised.fill",
                                    tint: .red
                                )
                            }

                            if isPinnedIP {
                                BadgePill(
                                    text: "Pinned IP",
                                    systemImage: "pin.fill",
                                    tint: .orange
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

            if !device.isActive {
                Button(role: .destructive) {
                    onRemoveOffline()
                } label: {
                    Label("Remove Offline Device", systemImage: "trash")
                }
            }

            if !device.macAddress.isEmpty {
                Button {
                    onPinIP()
                } label: {
                    Label(isPinnedIP ? "Manage Reserved IP" : "Pin / Reserve Static IP", systemImage: "pin.fill")
                }

                Button {
                    onSaveToWoL()
                } label: {
                    Label("Save to Wake-on-LAN", systemImage: "bolt.horizontal.circle")
                }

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
