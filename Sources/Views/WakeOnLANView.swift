import SwiftUI
import UIKit

struct WakeOnLANView: View {
    @EnvironmentObject private var wolStore: WakeOnLANStore
    @EnvironmentObject private var dashboardViewModel: RouterDashboardViewModel
    @EnvironmentObject private var nicknameStore: NicknameStore
    @EnvironmentObject private var authViewModel: AuthViewModel

    let allowRouterImport: Bool
    var isPresentedAsSheet: Bool = false
    @Environment(\.dismiss) private var dismiss

    @State private var showAddPCSheet: Bool = false
    @State private var showImportSheet: Bool = false
    @State private var toastMessage: String?
    @State private var toastIsError: Bool = false
    @State private var wakingDeviceIDs: Set<UUID> = []
    @State private var isRefreshingStates: Bool = false
    @State private var pollingTasks: [UUID: Task<Void, Never>] = [:]

    var body: some View {
        Group {
            if isPresentedAsSheet {
                NavigationStack {
                    mainContent
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("Done") { dismiss() }
                            }
                        }
                }
            } else {
                mainContent
            }
        }
        .onDisappear {
            for (_, task) in pollingTasks {
                task.cancel()
            }
            pollingTasks.removeAll()
        }
    }

    private var mainContent: some View {
        ZStack(alignment: .bottom) {
            List {
                Section {
                    HStack(spacing: 12) {
                        Image(systemName: "bolt.horizontal.circle.fill")
                            .font(.title2)
                            .foregroundStyle(.orange)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Works Without Router Login")
                                .font(.subheadline.weight(.semibold))
                            Text("Sends a UDP Magic Packet over LAN (ports 9 & 7). Detects Online status via Router HostInfo first, with concurrent LAN TCP probe fallback.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                }

                Section {
                    if wolStore.devices.isEmpty {
                        EmptyStateView(
                            systemImage: "desktopcomputer",
                            title: "No Saved PCs Yet",
                            message: allowRouterImport
                                ? "Add your PC's MAC address manually or import directly from your connected router devices."
                                : "Add your PC's MAC address to wake it instantly over Wi-Fi without signing into the router.",
                            actionTitle: "Add PC"
                        ) {
                            showAddPCSheet = true
                        }
                        .listRowBackground(Color.clear)
                    } else {
                        ForEach(wolStore.devices) { pc in
                            wolDeviceRow(pc)
                        }
                        .onDelete { offsets in
                            for index in offsets {
                                let device = wolStore.devices[index]
                                pollingTasks[device.id]?.cancel()
                                pollingTasks.removeValue(forKey: device.id)
                                wolStore.remove(id: device.id)
                            }
                        }
                    }
                } header: {
                    HStack {
                        Text("Saved PCs (\(wolStore.devices.count))")
                        Spacer()
                        if allowRouterImport && !dashboardViewModel.devices.isEmpty {
                            Button {
                                showImportSheet = true
                            } label: {
                                Label("Import", systemImage: "square.and.arrow.down")
                                    .font(.caption.weight(.semibold))
                            }
                            .textCase(nil)
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .refreshable {
                await refreshAllDeviceStates(fetchFreshRouterHosts: true)
            }

            if let toast = toastMessage {
                HStack(spacing: 8) {
                    Image(systemName: toastIsError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .foregroundStyle(toastIsError ? .red : .green)
                    Text(toast)
                        .font(.subheadline.weight(.medium))
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(.regularMaterial)
                        .shadow(color: Color.black.opacity(0.14), radius: 8, x: 0, y: 4)
                )
                .padding(.horizontal, 16)
                .padding(.bottom, 16)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.3, dampingFraction: 0.85), value: toastMessage)
        .navigationTitle("Wake-on-LAN")
        .toolbar {
            ToolbarItemGroup(placement: .navigationBarTrailing) {
                Button {
                    Task {
                        await refreshAllDeviceStates(fetchFreshRouterHosts: true)
                    }
                } label: {
                    if isRefreshingStates {
                        ProgressView()
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                }
                .disabled(isRefreshingStates)
                .accessibilityLabel("Refresh PC Status")

                Button {
                    showAddPCSheet = true
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("Add PC")
            }
        }
        .sheet(isPresented: $showAddPCSheet) {
            AddWoLPCSheet { name, mac, ip, broadcast in
                _ = wolStore.addOrUpdate(name: name, macAddress: mac, ipAddress: ip, broadcastAddress: broadcast)
                showToast("Saved \(name) for Wake-on-LAN.", isError: false)
                Task { await refreshAllDeviceStates(fetchFreshRouterHosts: false) }
            }
        }
        .sheet(isPresented: $showImportSheet) {
            ImportWoLDevicesSheet(
                devices: dashboardViewModel.devices,
                nicknameStore: nicknameStore,
                wolStore: wolStore
            ) { importedName in
                showToast("Imported \(importedName) to Wake-on-LAN.", isError: false)
                Task { await refreshAllDeviceStates(fetchFreshRouterHosts: false) }
            }
        }
        .task {
            await refreshAllDeviceStates(fetchFreshRouterHosts: true)
        }
    }

    // MARK: - PC Card Row

    private func wolDeviceRow(_ pc: WoLDevice) -> some View {
        let state = wolStore.onlineState(for: pc.id)
        let isOnline = state.isOnline
        let isChecking = wolStore.checkingDeviceIDs.contains(pc.id)
        let isWaking = wakingDeviceIDs.contains(pc.id)

        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill((isOnline ? Color.green : Color.orange).opacity(0.14))
                        .frame(width: 40, height: 40)
                    Image(systemName: "desktopcomputer")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(isOnline ? .green : .orange)
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(pc.name)
                            .font(.headline)
                            .lineLimit(1)

                        if isChecking {
                            ProgressView()
                                .controlSize(.mini)
                        } else {
                            statusBadge(for: state)
                        }
                    }

                    Text(pc.macAddress)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .ltrTechnical()

                    if !pc.ipAddress.isEmpty {
                        Text("IP: \(pc.ipAddress) • Broadcast: \(pc.broadcastAddress)")
                            .font(.caption2.monospaced())
                            .foregroundStyle(.tertiary)
                            .ltrTechnical()
                    }
                }

                Spacer(minLength: 4)
            }

            Button {
                triggerWake(pc)
            } label: {
                HStack(spacing: 8) {
                    Spacer()
                    if isWaking {
                        ProgressView()
                            .tint(.white)
                            .controlSize(.small)
                        Text("Waking & Checking Status...")
                            .font(.subheadline.weight(.semibold))
                    } else {
                        Image(systemName: "power")
                        Text("Wake PC")
                            .font(.subheadline.weight(.semibold))
                    }
                    Spacer()
                }
                .padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .tint(isOnline ? .green : .orange)
            .disabled(isWaking)
        }
        .padding(.vertical, 4)
    }

    private func statusBadge(for state: WoLOnlineState) -> some View {
        switch state {
        case .onlineRouter:
            return BadgePill(text: "Online • Router", systemImage: "circle.fill", tint: .green)
        case .onlineLAN:
            return BadgePill(text: "Online • LAN", systemImage: "circle.fill", tint: .green)
        case .offline:
            return BadgePill(text: "Offline", systemImage: "moon.zzz.fill", tint: .secondary)
        }
    }

    // MARK: - Multi-Layer Online Detection (Router HostInfo Primary + Concurrent LAN TCP Fallback)

    private func refreshAllDeviceStates(fetchFreshRouterHosts: Bool) async {
        guard !wolStore.devices.isEmpty else { return }
        isRefreshingStates = true
        defer { isRefreshingStates = false }

        let routerHosts = await loadRouterActiveHostsIfAvailable(forceFetch: fetchFreshRouterHosts)

        for pc in wolStore.devices {
            await evaluateStatus(for: pc, routerHosts: routerHosts)
        }
    }

    private func loadRouterActiveHostsIfAvailable(forceFetch: Bool) async -> [RouterDevice] {
        // Layer 1A: If already authenticated in app, query Huawei HG630 V2 live HostInfo
        if authViewModel.isAuthenticated {
            if forceFetch, let fresh = try? await dashboardViewModel.api.fetchConnectedDevices() {
                dashboardViewModel.devices = fresh
                return fresh
            }
            if !dashboardViewModel.devices.isEmpty {
                return dashboardViewModel.devices
            }
            if let fresh = try? await dashboardViewModel.api.fetchConnectedDevices() {
                dashboardViewModel.devices = fresh
                return fresh
            }
        }

        // Layer 1B: Even from LoginView (without manual login), if user saved credentials with Remember Me,
        // quietly check live router hosts so Windows Firewall doesn't cause false Offline status!
        let creds = CredentialsStore.load()
        if creds.rememberMe, !creds.password.isEmpty {
            let tempAPI = HuaweiRouterAPI()
            if (try? await tempAPI.login(routerIP: creds.routerIP, username: creds.username, password: creds.password)) != nil,
               let hosts = try? await tempAPI.fetchConnectedDevices() {
                return hosts
            }
        }
        return []
    }

    private func evaluateStatus(for pc: WoLDevice, routerHosts: [RouterDevice]) async {
        wolStore.setChecking(true, for: pc.id)
        defer { wolStore.setChecking(false, for: pc.id) }

        // 1. Primary: Router Active Host Check (MAC stripped case-insensitive first, then IP)
        let targetStrippedMAC = WakeOnLANService.strippedMAC(pc.macAddress)
        let targetIP = pc.ipAddress.trimmingCharacters(in: .whitespacesAndNewlines)

        if !routerHosts.isEmpty {
            let matchedByMAC = routerHosts.first { host in
                !targetStrippedMAC.isEmpty && WakeOnLANService.strippedMAC(host.macAddress) == targetStrippedMAC
            }
            let matchedByIP = matchedByMAC == nil && !targetIP.isEmpty
                ? routerHosts.first { $0.ipAddress.trimmingCharacters(in: .whitespacesAndNewlines) == targetIP }
                : nil

            if let match = matchedByMAC ?? matchedByIP, match.isActive {
                wolStore.setOnlineState(.onlineRouter, for: pc.id)
                return
            }
        }

        // 2. Fallback: Fast Concurrent Non-Blocking LAN TCP Probe on standard Windows ports (445, 135, 3389, 139, 80)
        if !targetIP.isEmpty {
            let reachable = await WakeOnLANService.checkHostOnline(
                ipAddress: targetIP,
                timeoutSeconds: 1.3
            )
            wolStore.setOnlineState(reachable ? .onlineLAN : .offline, for: pc.id)
        } else {
            wolStore.setOnlineState(.offline, for: pc.id)
        }
    }

    // MARK: - Wake PC (With 2s Polling up to 30s Until Online)

    private func triggerWake(_ pc: WoLDevice) {
        let impact = UIImpactFeedbackGenerator(style: .medium)
        impact.impactOccurred()

        do {
            try wolStore.sendMagicPacketOnly(for: pc)
            let notifier = UINotificationFeedbackGenerator()
            notifier.notificationOccurred(.success)
            showToast("Magic Packet sent to \(pc.name) ✓ Polling status...", isError: false)
        } catch {
            let notifier = UINotificationFeedbackGenerator()
            notifier.notificationOccurred(.error)
            showToast(error.localizedDescription, isError: true)
            return
        }

        pollingTasks[pc.id]?.cancel()
        wakingDeviceIDs.insert(pc.id)

        pollingTasks[pc.id] = Task {
            defer {
                wakingDeviceIDs.remove(pc.id)
                pollingTasks.removeValue(forKey: pc.id)
            }

            // Poll every 2 seconds for up to 30 seconds (15 attempts) until PC comes Online
            for attempt in 1...15 {
                if Task.isCancelled { return }
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                if Task.isCancelled { return }

                let hosts = await loadRouterActiveHostsIfAvailable(forceFetch: attempt % 2 == 0)
                await evaluateStatus(for: pc, routerHosts: hosts)

                if wolStore.onlineState(for: pc.id).isOnline {
                    let notifier = UINotificationFeedbackGenerator()
                    notifier.notificationOccurred(.success)
                    showToast("\(pc.name) is now Online ✓", isError: false)
                    return
                }
            }
        }
    }

    private func showToast(_ text: String, isError: Bool) {
        toastIsError = isError
        toastMessage = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.5) {
            if toastMessage == text {
                toastMessage = nil
            }
        }
    }
}

// MARK: - Add PC Sheet

private struct AddWoLPCSheet: View {
    @Environment(\.dismiss) private var dismiss
    let onSave: (String, String, String, String) -> Void

    @State private var nameInput: String = ""
    @State private var macInput: String = ""
    @State private var ipInput: String = ""
    @State private var broadcastInput: String = "192.168.1.255"

    private var isMACValid: Bool {
        WakeOnLANService.normalizeMAC(macInput) != nil
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("PC Details") {
                    TextField("PC Name (e.g. Gaming PC)", text: $nameInput)
                    TextField("MAC Address (AA:BB:CC:DD:EE:FF)", text: $macInput)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled(true)
                        .font(.body.monospaced())
                        .ltrTechnical()
                    TextField("Local IP (e.g. 192.168.1.50)", text: $ipInput)
                        .keyboardType(.numbersAndPunctuation)
                        .font(.body.monospaced())
                        .ltrTechnical()
                }

                Section {
                    TextField("192.168.1.255", text: $broadcastInput)
                        .keyboardType(.numbersAndPunctuation)
                        .font(.body.monospaced())
                        .ltrTechnical()
                } header: {
                    Text("Broadcast Address")
                } footer: {
                    Text("Default 192.168.1.255 works for Huawei HG630 V2 subnets.")
                }
            }
            .navigationTitle("Add Wake-on-LAN PC")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        onSave(nameInput, macInput, ipInput, broadcastInput)
                        dismiss()
                    }
                    .disabled(!isMACValid)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

// MARK: - One-Tap Import From Connected Router Devices

private struct ImportWoLDevicesSheet: View {
    @Environment(\.dismiss) private var dismiss
    let devices: [RouterDevice]
    let nicknameStore: NicknameStore
    let wolStore: WakeOnLANStore
    let onImported: (String) -> Void

    var body: some View {
        NavigationStack {
            List {
                ForEach(devices.filter { !$0.macAddress.isEmpty }) { device in
                    let name = nicknameStore.displayName(for: device)
                    let alreadySaved = wolStore.contains(macAddress: device.macAddress)
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(name)
                                .font(.body.weight(.semibold))
                            Text("\(device.ipAddress) • \(device.macAddress)")
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                                .ltrTechnical()
                        }
                        Spacer()
                        if alreadySaved {
                            BadgePill(text: "Saved", tint: .green)
                        } else {
                            Button("Import") {
                                _ = wolStore.addOrUpdate(
                                    name: name,
                                    macAddress: device.macAddress,
                                    ipAddress: device.ipAddress
                                )
                                onImported(name)
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
            .navigationTitle("Import from Router")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
