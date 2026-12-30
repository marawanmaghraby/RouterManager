import SwiftUI
import UIKit

struct WakeOnLANView: View {
    @EnvironmentObject private var wolStore: WakeOnLANStore
    @EnvironmentObject private var dashboardViewModel: RouterDashboardViewModel
    @EnvironmentObject private var nicknameStore: NicknameStore

    let allowRouterImport: Bool
    var isPresentedAsSheet: Bool = false
    @Environment(\.dismiss) private var dismiss

    @State private var showAddPCSheet: Bool = false
    @State private var showImportSheet: Bool = false
    @State private var toastMessage: String?
    @State private var toastIsError: Bool = false
    @State private var wakingDeviceIDs: Set<UUID> = []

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
                            Text("Sends a 102-byte UDP Magic Packet directly to 192.168.1.255 (ports 9 & 7) via BSD sockets.")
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
                                wolStore.remove(id: wolStore.devices[index].id)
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

            if let toast = toastMessage {
                HStack(spacing: 8) {
                    Image(systemName: toastIsError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .foregroundStyle(toastIsError ? .red : .green)
                    Text(toast)
                        .font(.subheadline.weight(.medium))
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
            ToolbarItem(placement: .navigationBarTrailing) {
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
            }
        }
        .sheet(isPresented: $showImportSheet) {
            ImportWoLDevicesSheet(
                devices: dashboardViewModel.devices,
                nicknameStore: nicknameStore,
                wolStore: wolStore
            ) { importedName in
                showToast("Imported \(importedName) to Wake-on-LAN.", isError: false)
            }
        }
        .task {
            for pc in wolStore.devices where !pc.ipAddress.isEmpty {
                await wolStore.checkOnlineStatus(for: pc)
            }
        }
    }

    private func wolDeviceRow(_ pc: WoLDevice) -> some View {
        let isOnline = wolStore.onlineDeviceIDs.contains(pc.id)
        let isChecking = wolStore.checkingDeviceIDs.contains(pc.id)
        let isWaking = wakingDeviceIDs.contains(pc.id)

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill((isOnline ? Color.green : Color.orange).opacity(0.14))
                        .frame(width: 40, height: 40)
                    Image(systemName: "desktopcomputer")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(isOnline ? .green : .orange)
                }

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(pc.name)
                            .font(.headline)
                            .lineLimit(1)

                        if isChecking {
                            ProgressView()
                                .controlSize(.mini)
                        } else if !pc.ipAddress.isEmpty {
                            BadgePill(
                                text: isOnline ? "Online" : "Asleep",
                                systemImage: isOnline ? "circle.fill" : "moon.zzz.fill",
                                tint: isOnline ? .green : .secondary
                            )
                        }
                    }

                    Text(pc.macAddress)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)

                    if !pc.ipAddress.isEmpty {
                        Text("IP: \(pc.ipAddress) • Broadcast: \(pc.broadcastAddress)")
                            .font(.caption2.monospaced())
                            .foregroundStyle(.tertiary)
                    }
                }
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
                        Text("Sending Magic Packet...")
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
            .tint(.orange)
            .disabled(isWaking)
        }
        .padding(.vertical, 4)
    }

    private func triggerWake(_ pc: WoLDevice) {
        let impact = UIImpactFeedbackGenerator(style: .medium)
        impact.impactOccurred()

        wakingDeviceIDs.insert(pc.id)
        Task {
            defer { wakingDeviceIDs.remove(pc.id) }
            do {
                let becameOnline = try await wolStore.wake(pc)
                let notifier = UINotificationFeedbackGenerator()
                notifier.notificationOccurred(.success)
                if becameOnline {
                    showToast("\(pc.name) is now Online ✓", isError: false)
                } else {
                    showToast("Magic Packet sent to \(pc.name) (ports 9 & 7) ✓", isError: false)
                }
            } catch {
                let notifier = UINotificationFeedbackGenerator()
                notifier.notificationOccurred(.error)
                showToast(error.localizedDescription, isError: true)
            }
        }
    }

    private func showToast(_ text: String, isError: Bool) {
        toastIsError = isError
        toastMessage = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) {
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
                    TextField("Local IP (optional, e.g. 192.168.1.50)", text: $ipInput)
                        .keyboardType(.numbersAndPunctuation)
                        .font(.body.monospaced())
                }

                Section {
                    TextField("192.168.1.255", text: $broadcastInput)
                        .keyboardType(.numbersAndPunctuation)
                        .font(.body.monospaced())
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
