import SwiftUI
import UIKit

struct BlockedView: View {
    @EnvironmentObject private var dashboardViewModel: RouterDashboardViewModel
    @EnvironmentObject private var nicknameStore: NicknameStore

    @State private var editingTarget: DeviceNicknameTarget?
    @State private var showingAddBlockSheet: Bool = false
    @State private var showingAccessControlSheet: Bool = false
    @State private var showDebugLog: Bool = false
    @State private var copiedDebug: Bool = false

    private var selectedSlot: SSIDSlot {
        dashboardViewModel.selectedSSID
    }

    private var currentConfig: WLANFilterConfig {
        dashboardViewModel.currentFilterConfig
    }

    private var activeBlockedEntries: [MACFilterEntry] {
        currentConfig.activeBlockedFilters
    }

    var body: some View {
        NavigationStack {
            List {
                // SSID Picker
                Section {
                    Picker("Wi-Fi SSID", selection: $dashboardViewModel.selectedSSID) {
                        ForEach(SSIDSlot.allCases) { slot in
                            Text(slot.displayName).tag(slot)
                        }
                    }
                    .pickerStyle(.segmented)
                    .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
                    .listRowBackground(Color.clear)

                    statusSummaryRow

                    Button {
                        showingAccessControlSheet = true
                    } label: {
                        HStack {
                            Label("Access Control (Allow All / Whitelist)", systemImage: "shield.lefthalf.filled")
                                .font(.subheadline.weight(.medium))
                            Spacer()
                            Text(currentConfig.mode.title)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Image(systemName: "chevron.right")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                } header: {
                    Text("Wi-Fi Network")
                }

                // Blocked MAC Addresses Section
                Section {
                    if dashboardViewModel.isLoading && activeBlockedEntries.isEmpty {
                        HStack(spacing: 12) {
                            ProgressView()
                            Text("Loading blocked devices...")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.vertical, 24)
                    } else if activeBlockedEntries.isEmpty {
                        EmptyStateView(
                            systemImage: "checkmark.shield",
                            title: "No Blocked Devices",
                            message: emptyStateMessage,
                            actionTitle: "Block MAC Manually"
                        ) {
                            showingAddBlockSheet = true
                        }
                        .listRowBackground(Color.clear)
                    } else {
                        ForEach(activeBlockedEntries) { entry in
                            let matchedDevice = dashboardViewModel.deviceMatching(mac: entry.macAddress)
                            BlockedDeviceRowView(
                                entry: entry,
                                matchedDevice: matchedDevice,
                                displayName: nicknameStore.displayName(
                                    forMAC: entry.macAddress,
                                    fallbackHostName: matchedDevice?.hostName
                                ),
                                hasCustomNickname: nicknameStore.hasNickname(for: entry.macAddress),
                                isBusy: dashboardViewModel.busyDeviceMACs.contains(entry.macAddress),
                                onTapEdit: {
                                    editingTarget = DeviceNicknameTarget(
                                        macAddress: entry.macAddress,
                                        matchedDevice: matchedDevice
                                    )
                                },
                                onUnblock: {
                                    Task {
                                        await dashboardViewModel.unblockMAC(entry.macAddress, on: selectedSlot)
                                    }
                                }
                            )
                        }
                    }
                } header: {
                    HStack {
                        Text("Blocked Devices (\(activeBlockedEntries.count))")
                        Spacer()
                        if let updated = dashboardViewModel.lastUpdated {
                            Text("Updated \(updated, style: .time)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .textCase(nil)
                        }
                    }
                } footer: {
                    Text("Tapping Unblock removes only that MAC address and keeps Blacklist active while other devices remain blocked. Unblocking the last device automatically disables MAC filtering as required by the router.")
                }

                // Collapsible Router Filter Debug Log
                Section {
                    DisclosureGroup("Router Filter Diagnostics", isExpanded: $showDebugLog) {
                        LabeledContent("Container Key") {
                            Text(currentConfig.macFiltersFieldKey)
                                .font(.caption.monospaced())
                        }
                        LabeledContent("Entry MAC Key") {
                            Text(currentConfig.macEntryFieldKey)
                                .font(.caption.monospaced())
                        }

                        if !dashboardViewModel.diagnostics.wlanFilterGetRaw.isEmpty {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("GET /api/ntwk/wlanfilterone:")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                Text(dashboardViewModel.diagnostics.wlanFilterGetRaw)
                                    .font(.caption2.monospaced())
                                    .textSelection(.enabled)
                            }
                            .padding(.vertical, 2)
                        }

                        if !dashboardViewModel.diagnostics.wlanFilterPostRaw.isEmpty {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Last POST /api/ntwk/wlanfilterone:")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                Text(dashboardViewModel.diagnostics.wlanFilterPostRaw)
                                    .font(.caption2.monospaced())
                                    .textSelection(.enabled)
                            }
                            .padding(.vertical, 2)
                        }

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
                                Text("Unblocked MAC in HostInfo (\(dashboardViewModel.diagnostics.recentlyUnblockedMAC)):")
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
                                "GET /api/ntwk/wlanfilterone:\n\(d.wlanFilterGetRaw)",
                                "POST /api/ntwk/wlanfilterone:\n\(d.wlanFilterPostRaw)",
                                "HostInfo Summary:\n\(d.hostInfoSummary)",
                                "Unblocked MAC (\(d.recentlyUnblockedMAC)) in HostInfo:\n\(d.recentlyUnblockedHostRaw)"
                            ].joined(separator: "\n\n")
                            UIPasteboard.general.string = combined
                            copiedDebug = true
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                                copiedDebug = false
                            }
                        } label: {
                            Label(copiedDebug ? "Copied Debug Info" : "Copy Filter & HostInfo Debug", systemImage: copiedDebug ? "checkmark" : "doc.on.doc")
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
            .navigationTitle("Blocked")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    HStack(spacing: 14) {
                        Button {
                            Task { await dashboardViewModel.refreshFiltersOnly() }
                        } label: {
                            if dashboardViewModel.isUpdatingFilter {
                                ProgressView()
                            } else {
                                Image(systemName: "arrow.clockwise")
                            }
                        }
                        .disabled(dashboardViewModel.isUpdatingFilter)
                        .accessibilityLabel("Refresh Blocked List")

                        Button {
                            showingAddBlockSheet = true
                        } label: {
                            Image(systemName: "plus")
                        }
                        .disabled(dashboardViewModel.isUpdatingFilter)
                        .accessibilityLabel("Block MAC Manually")
                    }
                }
            }
            .sheet(item: $editingTarget) { target in
                NicknameEditorSheet(target: target)
            }
            .sheet(isPresented: $showingAddBlockSheet) {
                AddMACSheet(slot: selectedSlot, ensureBlacklistActive: true)
            }
            .sheet(isPresented: $showingAccessControlSheet) {
                AccessControlView()
            }
        }
    }

    private var emptyStateMessage: String {
        switch currentConfig.mode {
        case .allowAll:
            return "MAC filtering is currently off for \(selectedSlot.displayName), so no devices are blocked. Block any device from the Devices tab or tap below to add a MAC."
        case .whitelist:
            return "\(selectedSlot.displayName) is currently in Whitelist mode. Manage allowed devices in the Access Control tab."
        case .blacklist:
            return "There are currently no blocked MAC addresses for \(selectedSlot.displayName). You can block devices from the Devices tab or add a MAC manually."
        }
    }

    private var statusSummaryRow: some View {
        let mode = currentConfig.mode
        let slotLabel: String = {
            if let name = currentConfig.ssidName, !name.isEmpty {
                return "\(selectedSlot.displayName) (\(name))"
            }
            return selectedSlot.displayName
        }()
        let icon: String
        let tint: Color
        let title: String
        let detail: String

        switch mode {
        case .blacklist:
            icon = "hand.raised.fill"
            tint = .red
            title = "\(slotLabel): Blacklist Active"
            detail = "\(activeBlockedEntries.count) device\(activeBlockedEntries.count == 1 ? "" : "s") currently blocked on this SSID."
        case .allowAll:
            icon = "checkmark.shield.fill"
            tint = .green
            title = "\(slotLabel): Filter Off (Allow All)"
            detail = "No devices are actively blocked on this SSID. Block any device from Devices or tap + to add a MAC."
        case .whitelist:
            icon = "exclamationmark.shield.fill"
            tint = .purple
            title = "\(slotLabel): Whitelist Mode Active"
            detail = "Whitelist mode is active (Allow Only). Manage allowed devices in the Access Control tab."
        }

        return HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(tint)
                .frame(width: 26)

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 4)
    }
}

// MARK: - Blocked Device Row

private struct BlockedDeviceRowView: View {
    let entry: MACFilterEntry
    let matchedDevice: RouterDevice?
    let displayName: String
    let hasCustomNickname: Bool
    let isBusy: Bool
    let onTapEdit: () -> Void
    let onUnblock: () -> Void

    private var isPrivateMAC: Bool {
        MACAddressAnalyzer.isLocallyAdministered(entry.macAddress)
    }

    private var vendorName: String? {
        isPrivateMAC ? nil : MACAddressAnalyzer.vendorName(for: entry.macAddress)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 10) {
                Button(action: onTapEdit) {
                    HStack(alignment: .center, spacing: 10) {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.red.opacity(0.14))
                            .frame(width: 36, height: 36)
                            .overlay(
                                Image(systemName: "hand.raised.fill")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.red)
                            )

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

                            Text(entry.macAddress)
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                                .ltrTechnical()
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                // Direct Unblock Button
                Button(action: onUnblock) {
                    Group {
                        if isBusy {
                            ProgressView()
                                .controlSize(.small)
                                .frame(minWidth: 68)
                        } else {
                            Text("Unblock")
                                .font(.caption.weight(.semibold))
                                .frame(minWidth: 68)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .foregroundStyle(.green)
                    .background(
                        Capsule()
                            .fill(Color.green.opacity(0.16))
                    )
                }
                .buttonStyle(.plain)
                .fixedSize()
                .disabled(isBusy)
                .accessibilityLabel("Unblock \(displayName)")
            }

            // Badges Row
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    if let host = matchedDevice?.hostName,
                       !host.isEmpty,
                       host != displayName {
                        BadgePill(text: host, tint: .secondary)
                    }

                    if isPrivateMAC {
                        BadgePill(
                            text: "Private MAC",
                            systemImage: "eye.slash.fill",
                            tint: .purple
                        )
                    } else if let vendor = vendorName {
                        BadgePill(
                            text: vendor,
                            tint: .blue
                        )
                    }
                }
            }
            .padding(.leading, 46)
        }
        .padding(.vertical, 4)
        .contextMenu {
            Button(action: onTapEdit) {
                Label("Edit Custom Nickname", systemImage: "pencil")
            }

            Button {
                UIPasteboard.general.string = entry.macAddress
            } label: {
                Label("Copy MAC Address", systemImage: "doc.on.doc")
            }

            Button(action: onUnblock) {
                Label("Unblock Device", systemImage: "checkmark.shield")
            }
        }
    }
}
