import SwiftUI
import UIKit

struct WiFiSettingsView: View {
    @EnvironmentObject private var dashboardViewModel: RouterDashboardViewModel

    @State private var selectedSlot: SSIDSlot = .ssid1
    @State private var ssidInput: String = ""
    @State private var passwordInput: String = ""
    @State private var maxDevicesInput: Int = 32
    @State private var showPassword: Bool = false
    @State private var showSaveConfirmation: Bool = false
    @State private var copiedError: Bool = false
    @State private var copiedDiagnostics: Bool = false
    @State private var showDiagnostics: Bool = false
    @FocusState private var focusedField: Field?

    private enum Field {
        case ssid
        case password
    }

    private var currentConfig: WLANBasicConfig {
        dashboardViewModel.basicConfig(for: selectedSlot)
    }

    private var trimmedSSID: String {
        ssidInput.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var willUpdatePassword: Bool {
        if currentConfig.isPasswordMasked {
            return !passwordInput.isEmpty
        }
        return true
    }

    private var shouldShowValidationErrors: Bool {
        dashboardViewModel.wifiSettingsLoaded || !ssidInput.isEmpty || !passwordInput.isEmpty
    }

    private var ssidValidationError: String? {
        if trimmedSSID.isEmpty {
            return "Wi-Fi name (SSID) cannot be empty."
        }
        if trimmedSSID.count > 32 {
            return "Wi-Fi name (SSID) must be 32 characters or fewer."
        }
        return nil
    }

    private var passwordValidationError: String? {
        if currentConfig.isPasswordMasked && passwordInput.isEmpty {
            return nil
        }
        if passwordInput.count < 8 {
            return "Password must be at least 8 characters (\(passwordInput.count)/8)."
        }
        if passwordInput.count > 63 {
            return "Password must be 63 characters or fewer."
        }
        return nil
    }

    private var hasUnsavedChanges: Bool {
        if trimmedSSID != currentConfig.ssid { return true }
        if maxDevicesInput != currentConfig.maxConnectedDevices { return true }
        if currentConfig.isPasswordMasked {
            if !passwordInput.isEmpty { return true }
        } else {
            if passwordInput != currentConfig.password { return true }
        }
        return false
    }

    private var canSave: Bool {
        dashboardViewModel.wifiSettingsLoaded
            && !dashboardViewModel.isLoadingWiFiSettings
            && !dashboardViewModel.isSavingWiFiSettings
            && ssidValidationError == nil
            && passwordValidationError == nil
            && hasUnsavedChanges
    }

    var body: some View {
        NavigationStack {
            Form {
                // SSID Picker Section
                Section {
                    Picker("Wi-Fi SSID", selection: $selectedSlot) {
                        ForEach(SSIDSlot.allCases) { slot in
                            Text(slot.displayName).tag(slot)
                        }
                    }
                    .pickerStyle(.segmented)
                    .disabled(dashboardViewModel.isSavingWiFiSettings)
                    .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
                    .listRowBackground(Color.clear)
                } header: {
                    Text("Wi-Fi Network")
                } footer: {
                    Text("Endpoint: \(currentConfig.endpointPath) • \(currentConfig.id)")
                        .font(.caption2.monospaced())
                }

                // Exact API Error Debug Banner (when router rejects payload or GET fails)
                if let errorText = dashboardViewModel.wifiSettingsError {
                    Section {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Label("Router API Error", systemImage: "exclamationmark.triangle.fill")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.red)
                                Spacer()
                                Button {
                                    Task {
                                        await dashboardViewModel.refreshWiFiSettings()
                                        syncDraftFromRouter()
                                    }
                                } label: {
                                    Label("Retry", systemImage: "arrow.clockwise")
                                        .font(.caption.weight(.medium))
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)

                                Button {
                                    UIPasteboard.general.string = errorText
                                    copiedError = true
                                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                                        copiedError = false
                                    }
                                } label: {
                                    Label(copiedError ? "Copied" : "Copy", systemImage: copiedError ? "checkmark" : "doc.on.doc")
                                        .font(.caption.weight(.medium))
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                            }

                            Text(errorText)
                                .font(.caption.monospaced())
                                .foregroundStyle(.primary)
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.vertical, 4)
                    }
                }

                // Main Wi-Fi Settings Form
                if dashboardViewModel.isLoadingWiFiSettings && !dashboardViewModel.wifiSettingsLoaded {
                    Section {
                        HStack(spacing: 12) {
                            ProgressView()
                            Text("Discovering & loading Wi-Fi settings from router...")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.vertical, 20)
                    }
                } else {
                    Section {
                        // Wi-Fi Name (SSID)
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("Wi-Fi Name (SSID)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Text("\(trimmedSSID.count)/32")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(trimmedSSID.count > 32 ? .red : .secondary)
                            }

                            TextField("Enter Wi-Fi network name", text: $ssidInput)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled(true)
                                .focused($focusedField, equals: .ssid)
                                .submitLabel(.next)
                                .onSubmit { focusedField = .password }

                            if shouldShowValidationErrors, let ssidErr = ssidValidationError {
                                Text(ssidErr)
                                    .font(.caption)
                                    .foregroundStyle(.red)
                            }
                        }
                        .padding(.vertical, 2)

                        // Wi-Fi Password
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("Wi-Fi Password")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Spacer()
                                if !passwordInput.isEmpty {
                                    Text("\(passwordInput.count) chars")
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(passwordInput.count < 8 || passwordInput.count > 63 ? .red : .green)
                                }
                            }

                            HStack(spacing: 10) {
                                Group {
                                    if showPassword {
                                        TextField(passwordPlaceholder, text: $passwordInput)
                                            .textInputAutocapitalization(.never)
                                            .autocorrectionDisabled(true)
                                    } else {
                                        SecureField(passwordPlaceholder, text: $passwordInput)
                                    }
                                }
                                .focused($focusedField, equals: .password)
                                .submitLabel(.done)
                                .onSubmit { focusedField = nil }

                                Button {
                                    showPassword.toggle()
                                } label: {
                                    Image(systemName: showPassword ? "eye.slash.fill" : "eye.fill")
                                        .foregroundStyle(.secondary)
                                        .padding(4)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(showPassword ? "Hide Wi-Fi password" : "Show Wi-Fi password")
                            }

                            if shouldShowValidationErrors, let passErr = passwordValidationError {
                                Text(passErr)
                                    .font(.caption)
                                    .foregroundStyle(.red)
                            } else if dashboardViewModel.wifiSettingsLoaded && currentConfig.isPasswordMasked && passwordInput.isEmpty {
                                Text("Router hides the current password. Enter a new password (min 8 chars) to change it, or leave empty to keep the current one.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 2)
                    } header: {
                        Text("Network Name & Security")
                    }

                    // Max Connected Devices Section
                    Section {
                        let maxUpperBound = max(32, currentConfig.maxConnectedDevices)
                        VStack(alignment: .leading, spacing: 12) {
                            Stepper(value: $maxDevicesInput, in: 1...maxUpperBound) {
                                HStack {
                                    Label("Max Connected Devices", systemImage: "person.3.fill")
                                        .font(.body)
                                    Spacer()
                                    Text("\(maxDevicesInput)")
                                        .font(.headline.monospacedDigit())
                                        .foregroundStyle(Color.accentColor)
                                }
                            }

                            HStack(spacing: 10) {
                                Text("1")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                Slider(
                                    value: Binding(
                                        get: { Double(maxDevicesInput) },
                                        set: { maxDevicesInput = Int($0.rounded()) }
                                    ),
                                    in: 1...Double(maxUpperBound),
                                    step: 1
                                )
                                Text("\(maxUpperBound)")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 4)
                    } header: {
                        Text("Client Limit")
                    } footer: {
                        if currentConfig.maxDevicesFieldFound {
                            Text("Fetched from router field `\(currentConfig.maxDevicesFieldKey)` = \(currentConfig.maxConnectedDevices) for \(selectedSlot.displayName).")
                        } else {
                            Text("Router did not return a recognized max-client key (using default \(currentConfig.maxDevicesFieldKey)). Open Diagnostics below to inspect the raw router JSON.")
                        }
                    }

                    // Save Button Section
                    Section {
                        Button {
                            focusedField = nil
                            showSaveConfirmation = true
                        } label: {
                            HStack(spacing: 10) {
                                Spacer()
                                if dashboardViewModel.isSavingWiFiSettings {
                                    ProgressView()
                                        .tint(.white)
                                    Text("Applying Changes...")
                                        .font(.headline)
                                } else {
                                    Image(systemName: "checkmark.circle.fill")
                                    Text("Save Wi-Fi Settings")
                                        .font(.headline)
                                }
                                Spacer()
                            }
                            .padding(.vertical, 6)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(!canSave)
                        .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
                        .listRowBackground(Color.clear)
                    }

                    // Router Diagnostics (Helpful for verifying firmware endpoint & field names)
                    Section {
                        DisclosureGroup("Router API Field Diagnostics", isExpanded: $showDiagnostics) {
                            LabeledContent("Discovered Path") {
                                Text(dashboardViewModel.diagnostics.wlanBasicEndpoint)
                                    .font(.caption.monospaced())
                            }
                            LabeledContent("Status", value: currentConfig.isEnabled ? "Enabled" : "Disabled")
                            LabeledContent("Band", value: currentConfig.frequencyBand)
                            if let beacon = currentConfig.beaconType {
                                LabeledContent("Security Mode", value: beacon)
                            }
                            LabeledContent("Password Key") {
                                Text(currentConfig.passwordFieldKey)
                                    .font(.caption.monospaced())
                            }
                            LabeledContent("Max Devices Key") {
                                Text(currentConfig.maxDevicesFieldFound
                                     ? "\(currentConfig.maxDevicesFieldKey) = \(currentConfig.maxConnectedDevices)"
                                     : "Not found (fallback: \(currentConfig.maxDevicesFieldKey))")
                                    .font(.caption.monospaced())
                            }
                            LabeledContent("Preserved Raw Keys", value: "\(currentConfig.rawFields.count)")

                            if !dashboardViewModel.diagnostics.probeLog.isEmpty {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("Endpoint Discovery Log:")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.secondary)
                                    Text(dashboardViewModel.diagnostics.probeLog)
                                        .font(.caption2.monospaced())
                                        .textSelection(.enabled)
                                }
                                .padding(.vertical, 2)
                            }

                            if !dashboardViewModel.diagnostics.wlanBasicGetRaw.isEmpty {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("Raw GET JSON (Password Redacted):")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.secondary)
                                    Text(dashboardViewModel.diagnostics.wlanBasicGetRaw)
                                        .font(.caption2.monospaced())
                                        .textSelection(.enabled)
                                }
                                .padding(.vertical, 2)
                            }

                            if !dashboardViewModel.diagnostics.wlanBasicPostRaw.isEmpty {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("Last POST Response:")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.secondary)
                                    Text(dashboardViewModel.diagnostics.wlanBasicPostRaw)
                                        .font(.caption2.monospaced())
                                        .textSelection(.enabled)
                                }
                                .padding(.vertical, 2)
                            }

                            Button {
                                let d = dashboardViewModel.diagnostics
                                let combined = [
                                    "Endpoint: \(d.wlanBasicEndpoint)",
                                    "Probe Log:\n\(d.probeLog)",
                                    "GET (Password Redacted):\n\(d.wlanBasicGetRaw)",
                                    "POST:\n\(d.wlanBasicPostRaw)"
                                ].joined(separator: "\n\n")
                                UIPasteboard.general.string = combined
                                copiedDiagnostics = true
                                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                                    copiedDiagnostics = false
                                }
                            } label: {
                                Label(copiedDiagnostics ? "Copied Diagnostics" : "Copy Wi-Fi Diagnostics", systemImage: copiedDiagnostics ? "checkmark" : "doc.on.doc")
                                    .font(.subheadline)
                            }
                        }
                        .font(.subheadline)
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .refreshable {
                await dashboardViewModel.refreshWiFiSettings()
                syncDraftFromRouter()
            }
            .navigationTitle("Wi-Fi Settings")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        Task {
                            await dashboardViewModel.refreshWiFiSettings()
                            syncDraftFromRouter()
                        }
                    } label: {
                        if dashboardViewModel.isLoadingWiFiSettings {
                            ProgressView()
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }
                    }
                    .disabled(dashboardViewModel.isLoadingWiFiSettings || dashboardViewModel.isSavingWiFiSettings)
                    .accessibilityLabel("Refresh Wi-Fi Settings")
                }
            }
            .task {
                if !dashboardViewModel.wifiSettingsLoaded {
                    await dashboardViewModel.refreshWiFiSettings()
                }
                syncDraftFromRouter()
            }
            .onChange(of: selectedSlot) { _ in
                dashboardViewModel.wifiSettingsError = nil
                syncDraftFromRouter()
            }
            .onChange(of: dashboardViewModel.wifiSettingsLoaded) { loaded in
                if loaded {
                    syncDraftFromRouter()
                }
            }
            .onChange(of: dashboardViewModel.wlanBasicConfigs) { _ in
                if !hasUnsavedChanges {
                    syncDraftFromRouter()
                }
            }
            // Confirmation Alert warning about brief Wi-Fi restart
            .alert("Apply Wi-Fi Settings?", isPresented: $showSaveConfirmation) {
                Button("Cancel", role: .cancel) {}
                Button("Save & Restart Wi-Fi", role: .destructive) {
                    Task {
                        let success = await dashboardViewModel.saveWiFiSettings(
                            for: selectedSlot,
                            ssid: trimmedSSID,
                            password: passwordInput,
                            maxConnectedDevices: maxDevicesInput,
                            updatePassword: willUpdatePassword
                        )
                        if success {
                            syncDraftFromRouter()
                        }
                    }
                }
            } message: {
                Text(
                    "Saving changes to \(selectedSlot.displayName) (\"\(trimmedSSID)\", max \(maxDevicesInput) devices) will briefly restart the router's Wi-Fi for a few seconds. Connected devices will temporarily disconnect."
                )
            }
        }
    }

    private var passwordPlaceholder: String {
        currentConfig.isPasswordMasked
            ? "New password (min 8 chars, optional)"
            : "Minimum 8 characters"
    }

    private func syncDraftFromRouter() {
        let config = dashboardViewModel.basicConfig(for: selectedSlot)
        ssidInput = config.ssid
        passwordInput = config.isPasswordMasked ? "" : config.password
        maxDevicesInput = max(1, config.maxConnectedDevices)
    }
}
