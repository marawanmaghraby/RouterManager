import SwiftUI
import UIKit

struct AccessControlView: View {
    @EnvironmentObject private var dashboardViewModel: RouterDashboardViewModel
    @EnvironmentObject private var nicknameStore: NicknameStore

    @State private var showingAddMACSheet: Bool = false
    @State private var editingTarget: DeviceNicknameTarget?

    // Safety Guard alert states
    @State private var showingWhitelistGuardAlert: Bool = false
    @State private var pendingWhitelistSlot: SSIDSlot?

    @State private var showingLastWhitelistDeleteAlert: Bool = false
    @State private var pendingDeleteMAC: String?

    private var selectedSlot: SSIDSlot {
        dashboardViewModel.selectedSSID
    }

    private var currentConfig: WLANFilterConfig {
        dashboardViewModel.currentFilterConfig
    }

    private var modeBinding: Binding<AccessControlMode> {
        Binding(
            get: { currentConfig.mode },
            set: { newMode in
                guard newMode != currentConfig.mode else { return }

                // Safety Guard before enabling Whitelist mode
                if newMode == .whitelist {
                    pendingWhitelistSlot = selectedSlot
                    showingWhitelistGuardAlert = true
                } else {
                    Task {
                        await dashboardViewModel.setAccessControlMode(newMode, for: selectedSlot)
                    }
                }
            }
        )
    }

    var body: some View {
        NavigationStack {
            List {
                // SSID Picker Section
                Section {
                    Picker("Wi-Fi SSID", selection: $dashboardViewModel.selectedSSID) {
                        ForEach(SSIDSlot.allCases) { slot in
                            Text(slot.displayName).tag(slot)
                        }
                    }
                    .pickerStyle(.segmented)
                    .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
                    .listRowBackground(Color.clear)
                } header: {
                    Text("Wi-Fi Network")
                } footer: {
                    Text("Target interface: \(selectedSlot.wlanConfigurationID)")
                        .font(.caption2.monospaced())
                }

                // Filter Mode Section
                Section {
                    Picker("Filter Mode", selection: modeBinding) {
                        ForEach(AccessControlMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .disabled(dashboardViewModel.isUpdatingFilter)
                    .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
                    .listRowBackground(Color.clear)

                    modeInfoRow
                } header: {
                    HStack {
                        Text("MAC Filter Policy")
                        Spacer()
                        if dashboardViewModel.isUpdatingFilter {
                            ProgressView()
                                .controlSize(.small)
                        }
                    }
                }

                // Filtered MAC Addresses Section
                Section {
                    if currentConfig.macFilters.isEmpty {
                        EmptyStateView(
                            systemImage: "shield.slash",
                            title: "No Filtered MAC Addresses",
                            message: emptyListMessage,
                            actionTitle: "Add MAC Manually"
                        ) {
                            showingAddMACSheet = true
                        }
                        .listRowBackground(Color.clear)
                    } else {
                        ForEach(currentConfig.macFilters) { entry in
                            let matchedDevice = dashboardViewModel.deviceMatching(mac: entry.macAddress)
                            FilterEntryRowView(
                                entry: entry,
                                matchedDevice: matchedDevice,
                                displayName: nicknameStore.displayName(
                                    forMAC: entry.macAddress,
                                    fallbackHostName: matchedDevice?.hostName
                                ),
                                hasCustomNickname: nicknameStore.hasNickname(for: entry.macAddress),
                                mode: currentConfig.mode
                            )
                            .contentShape(Rectangle())
                            .onTapGesture {
                                editingTarget = DeviceNicknameTarget(
                                    macAddress: entry.macAddress,
                                    matchedDevice: matchedDevice
                                )
                            }
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                Button(role: .destructive) {
                                    requestDelete(mac: entry.macAddress)
                                } label: {
                                    Label("Delete", systemImage: "trash")
                                }
                            }
                        }

                        Button {
                            showingAddMACSheet = true
                        } label: {
                            Label("Add MAC Manually", systemImage: "plus.circle.fill")
                                .font(.body.weight(.medium))
                        }
                    }
                } header: {
                    HStack {
                        Text(listSectionTitle)
                        Spacer()
                        Text("\(currentConfig.macFilters.count) \(currentConfig.macFilters.count == 1 ? "entry" : "entries")")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .textCase(nil)
                    }
                } footer: {
                    Text("Swipe left on any entry to remove it, or tap an entry to assign a custom nickname. Updates always preserve all other MAC entries.")
                }
            }
            .listStyle(.insetGrouped)
            .refreshable {
                await dashboardViewModel.refreshAll()
            }
            .navigationTitle("Access Control")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    HStack(spacing: 14) {
                        Button {
                            Task { await dashboardViewModel.refreshFiltersOnly() }
                        } label: {
                            Image(systemName: "arrow.clockwise")
                        }
                        .disabled(dashboardViewModel.isUpdatingFilter)
                        .accessibilityLabel("Refresh Filters")

                        Button {
                            showingAddMACSheet = true
                        } label: {
                            Label("Add MAC Manually", systemImage: "plus")
                        }
                        .disabled(dashboardViewModel.isUpdatingFilter)
                        .accessibilityLabel("Add MAC Manually")
                    }
                }
            }
            .sheet(isPresented: $showingAddMACSheet) {
                AddMACSheet(slot: selectedSlot)
            }
            .sheet(item: $editingTarget) { target in
                NicknameEditorSheet(target: target)
            }
            // CRITICAL Safety Guard Alert before enabling Whitelist mode
            .alert("Enable Whitelist Mode?", isPresented: $showingWhitelistGuardAlert) {
                Button("Cancel", role: .cancel) {
                    pendingWhitelistSlot = nil
                }
                Button("Enable Whitelist", role: .destructive) {
                    if let slot = pendingWhitelistSlot {
                        pendingWhitelistSlot = nil
                        Task {
                            await dashboardViewModel.setAccessControlMode(.whitelist, for: slot)
                        }
                    }
                }
            } message: {
                let slot = pendingWhitelistSlot ?? selectedSlot
                let count = dashboardViewModel.filterConfig(for: slot).macFilters.count
                Text(
                    "Whitelist mode blocks ALL devices on \(slot.displayName) except the \(count) MAC address\(count == 1 ? "" : "es") in this list.\n\nMake sure your own iPhone/iPad's Wi-Fi MAC address (including its Private Wi-Fi Address for this network) is already listed so you do not lock yourself out of the router."
                )
            }
            // Secondary Safety Guard if removing the last MAC while Whitelist is active
            .alert("Remove Last Allowed Device?", isPresented: $showingLastWhitelistDeleteAlert) {
                Button("Cancel", role: .cancel) {
                    pendingDeleteMAC = nil
                }
                Button("Remove Anyway", role: .destructive) {
                    if let mac = pendingDeleteMAC {
                        pendingDeleteMAC = nil
                        Task {
                            await dashboardViewModel.removeMACAddress(mac, from: selectedSlot)
                        }
                    }
                }
            } message: {
                Text("Whitelist mode is currently active on \(selectedSlot.displayName). Removing the last MAC address will prevent all Wi-Fi devices from connecting to this SSID.")
            }
        }
    }

    private var modeInfoRow: some View {
        let mode = currentConfig.mode
        let tint: Color = {
            switch mode {
            case .allowAll: return .blue
            case .blacklist: return .orange
            case .whitelist: return .green
            }
        }()
        let icon: String = {
            switch mode {
            case .allowAll: return "lock.open.fill"
            case .blacklist: return "hand.raised.fill"
            case .whitelist: return "checkmark.shield.fill"
            }
        }()

        return HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(tint)
                .frame(width: 28)

            VStack(alignment: .leading, spacing: 4) {
                Text("\(selectedSlot.displayName): \(mode.title)")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)

                Text(mode.description)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 4)
    }

    private var listSectionTitle: String {
        switch currentConfig.mode {
        case .allowAll:
            return "Saved MAC List (Inactive)"
        case .blacklist:
            return "Blocked MAC Addresses"
        case .whitelist:
            return "Allowed MAC Addresses"
        }
    }

    private var emptyListMessage: String {
        switch currentConfig.mode {
        case .allowAll:
            return "Add MAC addresses manually or tap Block on any device in the Devices tab."
        case .blacklist:
            return "No devices are currently blacklisted on \(selectedSlot.displayName)."
        case .whitelist:
            return "Warning: Whitelist is active with no allowed devices. Add your device's MAC address immediately."
        }
    }

    private func requestDelete(mac: String) {
        if currentConfig.mode == .whitelist && currentConfig.macFilters.count <= 1 {
            pendingDeleteMAC = mac
            showingLastWhitelistDeleteAlert = true
        } else {
            Task {
                await dashboardViewModel.removeMACAddress(mac, from: selectedSlot)
            }
        }
    }
}

// MARK: - Filter Entry Row

private struct FilterEntryRowView: View {
    let entry: MACFilterEntry
    let matchedDevice: RouterDevice?
    let displayName: String
    let hasCustomNickname: Bool
    let mode: AccessControlMode

    private var isPrivateMAC: Bool {
        MACAddressAnalyzer.isLocallyAdministered(entry.macAddress)
    }

    private var vendorName: String? {
        isPrivateMAC ? nil : MACAddressAnalyzer.vendorName(for: entry.macAddress)
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: modeIcon)
                .font(.body.weight(.semibold))
                .foregroundStyle(modeTint)
                .frame(width: 32, height: 32)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(modeTint.opacity(0.14))
                )

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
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

                Text(entry.macAddress)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)

                HStack(spacing: 6) {
                    if let device = matchedDevice, device.isActive {
                        BadgePill(text: "Online", systemImage: "circle.fill", tint: .green)
                    }

                    if isPrivateMAC {
                        BadgePill(text: "Private MAC", systemImage: "eye.slash.fill", tint: .purple)
                    } else if let vendor = vendorName {
                        BadgePill(text: vendor, tint: .secondary)
                    }
                }
            }

            Spacer()

            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(.vertical, 3)
        .contextMenu {
            Button {
                UIPasteboard.general.string = entry.macAddress
            } label: {
                Label("Copy MAC Address", systemImage: "doc.on.doc")
            }
        }
    }

    private var modeIcon: String {
        switch mode {
        case .allowAll: return "list.bullet"
        case .blacklist: return "hand.raised.fill"
        case .whitelist: return "checkmark.shield.fill"
        }
    }

    private var modeTint: Color {
        switch mode {
        case .allowAll: return .secondary
        case .blacklist: return .red
        case .whitelist: return .green
        }
    }
}
