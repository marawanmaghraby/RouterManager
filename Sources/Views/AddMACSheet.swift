import SwiftUI

struct AddMACSheet: View {
    let slot: SSIDSlot
    var ensureBlacklistActive: Bool = false

    @EnvironmentObject private var dashboardViewModel: RouterDashboardViewModel
    @EnvironmentObject private var nicknameStore: NicknameStore
    @Environment(\.dismiss) private var dismiss

    @State private var macInput: String = ""
    @State private var nicknameInput: String = ""
    @State private var isSubmitting: Bool = false
    @State private var errorMessage: String?
    @FocusState private var focusedField: Field?

    private enum Field {
        case mac
        case nickname
    }

    private var normalizedMAC: String? {
        MACAddressAnalyzer.normalize(macInput)
    }

    private var existingConfig: WLANFilterConfig {
        dashboardViewModel.filterConfig(for: slot)
    }

    private var availableKnownDevices: [RouterDevice] {
        dashboardViewModel.devices.filter { device in
            guard !device.macAddress.isEmpty else { return false }
            if ensureBlacklistActive {
                return !existingConfig.isActivelyBlocked(mac: device.macAddress)
            }
            return !existingConfig.contains(mac: device.macAddress)
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("AA:BB:CC:DD:EE:FF", text: $macInput)
                        .font(.body.monospaced())
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled(true)
                        .ltrTechnical()
                        .focused($focusedField, equals: .mac)
                        .submitLabel(.next)
                        .onSubmit { focusedField = .nickname }

                    if let formatted = normalizedMAC {
                        HStack(spacing: 8) {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(.green)
                            Text(formatted)
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                                .ltrTechnical()

                            Spacer()

                            if MACAddressAnalyzer.isLocallyAdministered(formatted) {
                                BadgePill(text: "Private MAC", systemImage: "eye.slash.fill", tint: .purple)
                            } else if let vendor = MACAddressAnalyzer.vendorName(for: formatted) {
                                BadgePill(text: vendor, tint: .secondary)
                            }
                        }
                    } else if !macInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Label("Enter 12 hexadecimal characters (colons or dashes optional).", systemImage: "info.circle")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                } header: {
                    Text("MAC Address for \(slot.displayName)")
                } footer: {
                    Text("Accepts formats like AA:BB:CC:DD:EE:FF, AA-BB-CC-DD-EE-FF, or AABBCCDDEEFF.")
                }

                Section {
                    TextField("Optional nickname (e.g. Living Room TV)", text: $nicknameInput)
                        .autocorrectionDisabled(true)
                        .focused($focusedField, equals: .nickname)
                        .submitLabel(.done)
                        .onSubmit { submit() }
                } header: {
                    Text("Custom Nickname (Optional)")
                }

                if let error = errorMessage {
                    Section {
                        Label(error, systemImage: "exclamationmark.triangle.fill")
                            .font(.subheadline)
                            .foregroundStyle(.red)
                    }
                }

                if !availableKnownDevices.isEmpty {
                    Section("Quick Pick from Known Devices") {
                        ForEach(availableKnownDevices) { device in
                            Button {
                                macInput = device.macAddress
                                if nicknameInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                    nicknameInput = nicknameStore.nickname(for: device.macAddress) ?? ""
                                }
                                errorMessage = nil
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(nicknameStore.displayName(for: device))
                                            .font(.subheadline.weight(.medium))
                                            .foregroundStyle(.primary)
                                        Text("\(device.ipAddress) • \(device.macAddress)")
                                            .font(.caption.monospaced())
                                            .foregroundStyle(.secondary)
                                            .ltrTechnical()
                                    }
                                    Spacer()
                                    if normalizedMAC == device.macAddress {
                                        Image(systemName: "checkmark.circle.fill")
                                            .foregroundStyle(Color.accentColor)
                                    } else {
                                        Image(systemName: "plus.circle")
                                            .foregroundStyle(Color.accentColor)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .navigationTitle("Add MAC Address")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        dismiss()
                    }
                    .disabled(isSubmitting)
                }

                ToolbarItem(placement: .confirmationAction) {
                    if isSubmitting {
                        ProgressView()
                    } else {
                        Button("Add") {
                            submit()
                        }
                        .fontWeight(.semibold)
                        .disabled(normalizedMAC == nil)
                    }
                }
            }
            .onAppear {
                focusedField = .mac
            }
        }
    }

    private func submit() {
        guard let formatted = normalizedMAC else {
            errorMessage = RouterError.invalidMACAddress.localizedDescription
            return
        }

        focusedField = nil
        isSubmitting = true
        errorMessage = nil

        Task {
            do {
                try await dashboardViewModel.addMACAddress(
                    formatted,
                    to: slot,
                    ensureBlacklistActive: ensureBlacklistActive
                )
                let trimmedNick = nicknameInput.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmedNick.isEmpty {
                    nicknameStore.setNickname(trimmedNick, for: formatted)
                }
                dismiss()
            } catch let routerError as RouterError {
                errorMessage = routerError.localizedDescription
            } catch {
                errorMessage = error.localizedDescription
            }
            isSubmitting = false
        }
    }
}
