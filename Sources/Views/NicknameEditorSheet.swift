import SwiftUI
import UIKit

struct DeviceNicknameTarget: Identifiable, Hashable {
    let macAddress: String
    let hostName: String?
    let ipAddress: String?
    let connectionType: ConnectionType?
    let isActive: Bool?
    let vendorName: String?
    let isPrivateMAC: Bool

    var id: String { macAddress }

    init(device: RouterDevice) {
        self.macAddress = device.macAddress
        self.hostName = device.hostName
        self.ipAddress = device.ipAddress
        self.connectionType = device.connectionType
        self.isActive = device.isActive
        self.vendorName = device.vendorName
        self.isPrivateMAC = device.isPrivateMAC
    }

    init(macAddress: String, matchedDevice: RouterDevice?) {
        let normalized = MACAddressAnalyzer.normalize(macAddress) ?? macAddress.uppercased()
        self.macAddress = normalized
        self.hostName = matchedDevice?.hostName
        self.ipAddress = matchedDevice?.ipAddress
        self.connectionType = matchedDevice?.connectionType
        self.isActive = matchedDevice?.isActive
        let isPrivate = matchedDevice?.isPrivateMAC ?? MACAddressAnalyzer.isLocallyAdministered(normalized)
        self.isPrivateMAC = isPrivate
        self.vendorName = isPrivate ? nil : (matchedDevice?.vendorName ?? MACAddressAnalyzer.vendorName(for: normalized))
    }
}

struct NicknameEditorSheet: View {
    let target: DeviceNicknameTarget

    @EnvironmentObject private var nicknameStore: NicknameStore
    @Environment(\.dismiss) private var dismiss

    @State private var nicknameInput: String = ""
    @State private var copiedMAC: Bool = false
    @FocusState private var isTextFieldFocused: Bool

    private let quickSuggestions = [
        "My iPhone",
        "My iPad",
        "Work Laptop",
        "Living Room TV",
        "Smart Speaker",
        "Guest Device"
    ]

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        TextField("Enter custom nickname", text: $nicknameInput)
                            .autocorrectionDisabled(true)
                            .focused($isTextFieldFocused)
                            .submitLabel(.done)
                            .onSubmit { saveAndDismiss() }

                        if !nicknameInput.isEmpty {
                            Button {
                                nicknameInput = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(quickSuggestions, id: \.self) { suggestion in
                                Button {
                                    nicknameInput = suggestion
                                } label: {
                                    Text(suggestion)
                                        .font(.caption.weight(.medium))
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 6)
                                        .background(
                                            Capsule()
                                                .fill(Color.accentColor.opacity(0.12))
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                } header: {
                    Text("Custom Nickname")
                } footer: {
                    Text("Saved locally on this device by MAC address so you can always recognize this device across Devices and Access Control.")
                }

                Section("Device Details") {
                    if let host = target.hostName, !host.isEmpty {
                        LabeledContent("Router Hostname", value: host)
                    }

                    if let ip = target.ipAddress, !ip.isEmpty {
                        LabeledContent("IP Address") {
                            Text(ip)
                                .font(.body.monospacedDigit())
                        }
                    }

                    LabeledContent("MAC Address") {
                        HStack(spacing: 8) {
                            Text(target.macAddress)
                                .font(.footnote.monospaced())
                                .foregroundStyle(.primary)

                            Button {
                                UIPasteboard.general.string = target.macAddress
                                copiedMAC = true
                                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                                    copiedMAC = false
                                }
                            } label: {
                                Image(systemName: copiedMAC ? "checkmark" : "doc.on.doc")
                                    .font(.caption)
                                    .foregroundStyle(copiedMAC ? .green : .accentColor)
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    if let connection = target.connectionType {
                        LabeledContent("Connection") {
                            Label(connection.displayName, systemImage: connection.systemImage)
                                .font(.subheadline)
                        }
                    }

                    if let active = target.isActive {
                        LabeledContent("Status") {
                            HStack(spacing: 6) {
                                Circle()
                                    .fill(active ? Color.green : Color.secondary.opacity(0.5))
                                    .frame(width: 8, height: 8)
                                Text(active ? "Online" : "Offline")
                            }
                        }
                    }

                    if target.isPrivateMAC {
                        LabeledContent("MAC Type") {
                            BadgePill(text: "Private MAC", systemImage: "eye.slash.fill", tint: .purple)
                        }
                    } else if let vendor = target.vendorName {
                        LabeledContent("Hardware Vendor", value: vendor)
                    }
                }

                if target.isPrivateMAC {
                    Section {
                        Label {
                            Text("This MAC address is locally administered (randomized). Modern iOS and Android devices generate a Private Wi-Fi Address per network, which may change if the network is forgotten.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } icon: {
                            Image(systemName: "info.circle.fill")
                                .foregroundStyle(.purple)
                        }
                    }
                }

                if nicknameStore.hasNickname(for: target.macAddress) {
                    Section {
                        Button(role: .destructive) {
                            nicknameStore.removeNickname(for: target.macAddress)
                            dismiss()
                        } label: {
                            Label("Remove Custom Nickname", systemImage: "trash")
                        }
                    }
                }
            }
            .navigationTitle("Edit Device Name")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        saveAndDismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
            .onAppear {
                nicknameInput = nicknameStore.nickname(for: target.macAddress) ?? ""
                isTextFieldFocused = true
            }
        }
    }

    private func saveAndDismiss() {
        nicknameStore.setNickname(nicknameInput, for: target.macAddress)
        dismiss()
    }
}
