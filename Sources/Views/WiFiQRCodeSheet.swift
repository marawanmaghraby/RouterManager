import SwiftUI
import UIKit

struct WiFiQRCodeSheet: View {
    @Environment(\.dismiss) private var dismiss

    let slot: SSIDSlot
    let ssid: String
    let initialPassword: String
    let isHidden: Bool
    var isPasswordMasked: Bool = false
    var isOpenNetwork: Bool = false

    @State private var qrPasswordInput: String = ""
    @State private var showPassword: Bool = false

    private var isPlaceholderOrMaskedPassword: Bool {
        let trimmed = qrPasswordInput.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return isPasswordMasked && !isOpenNetwork
        }
        return trimmed == "********" || trimmed.allSatisfy { $0 == "*" }
    }

    private var qrImage: UIImage? {
        guard !ssid.isEmpty else { return nil }
        guard !isPlaceholderOrMaskedPassword else { return nil }
        return WiFiQRCodeGenerator.generateImage(
            ssid: ssid,
            password: qrPasswordInput,
            isHidden: isHidden,
            scale: 12.0
        )
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    VStack(spacing: 6) {
                        Text(ssid.isEmpty ? slot.displayName : ssid)
                            .font(.title2.weight(.bold))
                            .ltrTechnical()
                        HStack(spacing: 8) {
                            BadgePill(text: slot.displayName, systemImage: "wifi", tint: .blue)
                            BadgePill(text: isHidden ? "Hidden SSID" : "Visible", systemImage: isHidden ? "eye.slash" : "eye", tint: isHidden ? .orange : .green)
                        }
                    }
                    .padding(.top, 8)

                    if let uiImage = qrImage {
                        Image(uiImage: uiImage)
                            .interpolation(.none)
                            .resizable()
                            .scaledToFit()
                            .frame(width: 240, height: 240)
                            .padding(18)
                            .background(
                                RoundedRectangle(cornerRadius: 20, style: .continuous)
                                    .fill(Color.white)
                                    .shadow(color: Color.black.opacity(0.12), radius: 12, x: 0, y: 6)
                            )
                    } else if isPlaceholderOrMaskedPassword {
                        EmptyStateView(
                            systemImage: "lock.shield",
                            title: "Password Hidden by Router",
                            message: "The router returned a masked password (********). Enter the Wi-Fi password below to generate a valid scannable QR code."
                        )
                    } else {
                        EmptyStateView(
                            systemImage: "qrcode",
                            title: "Enter Wi-Fi Name First",
                            message: "Set a valid SSID name to generate a scannable Wi-Fi QR code."
                        )
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        Text("QR Code Password")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)

                        HStack(spacing: 8) {
                            Group {
                                if showPassword {
                                    TextField("Enter Wi-Fi password for QR", text: $qrPasswordInput)
                                        .textInputAutocapitalization(.never)
                                        .autocorrectionDisabled(true)
                                } else {
                                    SecureField("Enter Wi-Fi password for QR", text: $qrPasswordInput)
                                }
                            }
                            .ltrTechnical()
                            .padding(10)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(Color(.secondarySystemGroupedBackground))
                            )

                            Button {
                                showPassword.toggle()
                            } label: {
                                Image(systemName: showPassword ? "eye.slash.fill" : "eye.fill")
                                    .foregroundStyle(.secondary)
                                    .padding(8)
                            }
                            .buttonStyle(.plain)
                        }

                        Text("Scan with any iPhone or Android camera to join \"\(ssid)\" automatically. If the router masks the saved password, type it above to include it in the QR code.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 20)
                }
                .padding(.bottom, 24)
            }
            .background(Color(.systemGroupedBackground).ignoresSafeArea())
            .navigationTitle("Wi-Fi QR Code")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .onAppear {
                if !isPasswordMasked && !initialPassword.allSatisfy({ $0 == "*" }) {
                    qrPasswordInput = initialPassword
                } else {
                    qrPasswordInput = ""
                }
            }
        }
    }
}
