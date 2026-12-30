import SwiftUI

struct ReserveIPTarget: Identifiable {
    let id: String
    let macAddress: String
    let currentIP: String
    let displayName: String

    init(device: RouterDevice, displayName: String) {
        self.id = device.macAddress
        self.macAddress = device.macAddress
        self.currentIP = device.ipAddress == "—" ? "192.168.1." : device.ipAddress
        self.displayName = displayName
    }
}

struct ReserveIPSheet: View {
    @EnvironmentObject private var dashboardViewModel: RouterDashboardViewModel
    @Environment(\.dismiss) private var dismiss

    let target: ReserveIPTarget

    @State private var ipInput: String = ""
    @State private var validationMessage: String?

    private var existingLease: DHCPStaticLease? {
        dashboardViewModel.staticLease(forMAC: target.macAddress)
    }

    private var isValidLocalIP: Bool {
        guard let normalized = IPv4Validator.normalize(ipInput) else { return false }
        return normalized.hasPrefix("192.168.") || normalized.hasPrefix("10.") || normalized.hasPrefix("172.")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Device") {
                    LabeledContent("Name", value: target.displayName)
                    LabeledContent("MAC Address") {
                        Text(target.macAddress)
                            .font(.caption.monospaced())
                            .ltrTechnical()
                    }
                }

                Section {
                    TextField("192.168.1.50", text: $ipInput)
                        .keyboardType(.numbersAndPunctuation)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled(true)
                        .font(.body.monospaced())
                        .ltrTechnical()

                    if let msg = validationMessage {
                        Text(msg)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                } header: {
                    Text("Reserved Static IP (192.168.1.x)")
                } footer: {
                    Text("Binds this device's MAC address to a fixed DHCP IP on your Huawei HG630 V2 router.")
                }

                if let lease = existingLease {
                    Section("Current Reservation") {
                        LabeledContent("Pinned IP") {
                            Text(lease.ipAddress)
                                .font(.body.monospaced())
                                .ltrTechnical()
                        }
                        Button(role: .destructive) {
                            Task {
                                await dashboardViewModel.deleteStaticLease(lease)
                                dismiss()
                            }
                        } label: {
                            Label("Remove Static IP Reservation", systemImage: "trash")
                        }
                        .disabled(dashboardViewModel.isSavingLease)
                    }
                }
            }
            .navigationTitle("Pin / Reserve IP")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        saveReservation()
                    } label: {
                        if dashboardViewModel.isSavingLease {
                            ProgressView()
                        } else {
                            Text("Reserve IP")
                                .fontWeight(.semibold)
                        }
                    }
                    .disabled(!isValidLocalIP || dashboardViewModel.isSavingLease)
                }
            }
            .onAppear {
                ipInput = existingLease?.ipAddress ?? target.currentIP
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func saveReservation() {
        guard let normalized = IPv4Validator.normalize(ipInput) else {
            validationMessage = "Enter a valid local IPv4 address (e.g. 192.168.1.50)."
            return
        }
        validationMessage = nil
        Task {
            let ok = await dashboardViewModel.reserveStaticIP(
                mac: target.macAddress,
                ip: normalized,
                hostName: target.displayName
            )
            if ok {
                dismiss()
            }
        }
    }
}
