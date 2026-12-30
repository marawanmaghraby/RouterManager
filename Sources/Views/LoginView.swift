import SwiftUI
import UIKit

struct LoginView: View {
    @EnvironmentObject private var authViewModel: AuthViewModel
    @State private var showPassword: Bool = false
    @State private var showingWoLSheet: Bool = false
    @State private var showingSettingsSheet: Bool = false
    @FocusState private var focusedField: Field?

    private enum Field {
        case routerIP
        case username
        case password
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 24) {
                    HStack {
                        Spacer()
                        Button {
                            showingSettingsSheet = true
                        } label: {
                            Label("Settings", systemImage: "gearshape.fill")
                                .font(.subheadline.weight(.medium))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(
                                    Capsule()
                                        .fill(Color(.secondarySystemGroupedBackground))
                                )
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.primary)
                    }
                    .padding(.top, 8)

                    headerSection

                    if let error = authViewModel.errorMessage {
                        messageCard(text: error, systemImage: "exclamationmark.triangle.fill", tint: .red)
                    } else if let info = authViewModel.infoMessage {
                        messageCard(text: info, systemImage: "info.circle.fill", tint: .accentColor)
                    }

                    formCard

                    signInButton

                    Button {
                        showingWoLSheet = true
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "bolt.horizontal.circle.fill")
                                .foregroundStyle(.orange)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Wake-on-LAN (No Login Required)")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.primary)
                                Text("Wake saved PCs directly over LAN via Magic Packet")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                        .padding(14)
                        .background(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(Color(.secondarySystemGroupedBackground))
                        )
                    }
                    .buttonStyle(.plain)

                    securityFootnote
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 32)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Color(.systemGroupedBackground).ignoresSafeArea())
            .navigationBarHidden(true)
            .sheet(isPresented: $showingWoLSheet) {
                WakeOnLANView(allowRouterImport: false, isPresentedAsSheet: true)
            }
            .sheet(isPresented: $showingSettingsSheet) {
                AppSettingsSheet()
            }
        }
    }

    private var headerSection: some View {
        VStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color.accentColor, Color.accentColor.opacity(0.7)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 76, height: 76)
                    .shadow(color: Color.accentColor.opacity(0.3), radius: 12, x: 0, y: 6)

                Image(systemName: "wifi.router.fill")
                    .font(.system(size: 34, weight: .semibold))
                    .foregroundStyle(.white)
            }

            VStack(spacing: 4) {
                Text("Router Manager")
                    .font(.title.weight(.bold))
                    .foregroundStyle(.primary)

                Text("Huawei HG630 V2 Local Administration")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var formCard: some View {
        VStack(spacing: 0) {
            // Router IP
            HStack(spacing: 12) {
                Image(systemName: "network")
                    .foregroundStyle(.secondary)
                    .frame(width: 22)

                VStack(alignment: .leading, spacing: 2) {
                    Text("Router IP")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    TextField("192.168.1.1", text: $authViewModel.routerIP)
                        .keyboardType(.numbersAndPunctuation)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled(true)
                        .ltrTechnical()
                        .focused($focusedField, equals: .routerIP)
                        .submitLabel(.next)
                        .onSubmit { focusedField = .username }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)

            Divider().padding(.leading, 50)

            // Username
            HStack(spacing: 12) {
                Image(systemName: "person.fill")
                    .foregroundStyle(.secondary)
                    .frame(width: 22)

                VStack(alignment: .leading, spacing: 2) {
                    Text("Username")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    TextField("admin", text: $authViewModel.username)
                        .textContentType(.username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled(true)
                        .ltrTechnical()
                        .focused($focusedField, equals: .username)
                        .submitLabel(.next)
                        .onSubmit { focusedField = .password }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)

            Divider().padding(.leading, 50)

            // Password
            HStack(spacing: 12) {
                Image(systemName: "lock.fill")
                    .foregroundStyle(.secondary)
                    .frame(width: 22)

                VStack(alignment: .leading, spacing: 2) {
                    Text("Password")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Group {
                        if showPassword {
                            TextField("Router password", text: $authViewModel.password)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled(true)
                        } else {
                            SecureField("Router password", text: $authViewModel.password)
                        }
                    }
                    .ltrTechnical()
                    .textContentType(.password)
                    .focused($focusedField, equals: .password)
                    .submitLabel(.go)
                    .onSubmit { triggerSignIn() }
                }

                Button {
                    showPassword.toggle()
                } label: {
                    Image(systemName: showPassword ? "eye.slash.fill" : "eye.fill")
                        .foregroundStyle(.secondary)
                        .padding(4)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(showPassword ? "Hide password" : "Show password")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)

            Divider().padding(.leading, 50)

            // Remember Me
            Toggle(
                isOn: Binding(
                    get: { authViewModel.rememberMe },
                    set: { newValue in
                        authViewModel.rememberMe = newValue
                        authViewModel.handleRememberMeChanged(newValue)
                    }
                )
            ) {
                HStack(spacing: 12) {
                    Image(systemName: "key.fill")
                        .foregroundStyle(.secondary)
                        .frame(width: 22)

                    VStack(alignment: .leading, spacing: 1) {
                        Text("Remember Me")
                            .font(.body)
                        Text("Save password securely in iOS Keychain")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .tint(.accentColor)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }

    private var signInButton: some View {
        Button {
            triggerSignIn()
        } label: {
            HStack(spacing: 10) {
                if authViewModel.isLoggingIn {
                    ProgressView()
                        .tint(.white)
                } else {
                    Image(systemName: "arrow.right.circle.fill")
                }
                Text(authViewModel.isLoggingIn ? "Connecting..." : "Sign In to Router")
                    .font(.headline)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .disabled(!authViewModel.canSubmit)
    }

    private func messageCard(text: String, systemImage: String, tint: Color) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: systemImage)
                .foregroundStyle(tint)
                .font(.body.weight(.semibold))
                .padding(.top, 1)

            Text(text)
                .font(.subheadline)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 0)
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(tint.opacity(0.12))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(tint.opacity(0.3), lineWidth: 1)
        )
    }

    private var securityFootnote: some View {
        VStack(spacing: 6) {
            Label("Connects locally via HTTPS (self-signed certificate trusted for your router IP).", systemImage: "lock.shield")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            Text("Ensure your iPhone/iPad is connected to your Huawei HG630 V2 Wi-Fi network.")
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
        }
        .padding(.top, 4)
    }

    private func triggerSignIn() {
        focusedField = nil
        guard authViewModel.canSubmit else { return }
        Task {
            await authViewModel.signIn()
        }
    }
}
