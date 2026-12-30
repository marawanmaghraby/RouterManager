import SwiftUI
import UIKit

struct WiFiSettingsView: View {
    @EnvironmentObject private var dashboardViewModel: RouterDashboardViewModel

    @State private var selectedSlot: SSIDSlot = .ssid1
    @State private var isEnabledInput: Bool = true
    @State private var isHiddenInput: Bool = false
    @State private var isolateControlInput: Bool = false
    @State private var ssidInput: String = ""
    @State private var passwordInput: String = ""
    @State private var maxDevicesInput: Int = 32
    @State private var channelInput: Int = 0
    @State private var transmitPowerInput: Int = 100
    @State private var showPassword: Bool = false
    @State private var showSaveConfirmation: Bool = false
    @State private var showQRCodeSheet: Bool = false
    @State private var showRawDebugSheet: Bool = false
    @State private var copiedError: Bool = false
    @State private var copiedDiagnostics: Bool = false
    @State private var showDiagnostics: Bool = false
    @State private var hasAttemptedSave: Bool = false
    @State private var hasEditedSSID: Bool = false
    @State private var hasEditedPassword: Bool = false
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

    private var isOpenNetwork: Bool {
        let lower = (currentConfig.beaconType ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return lower == "none" || lower == "basic"
    }

    private var willUpdatePassword: Bool {
        if isOpenNetwork {
            return false
        }
        if currentConfig.isPasswordMasked {
            return !passwordInput.isEmpty
        }
        return passwordInput != currentConfig.password
    }

    /// Only show SSID validation errors after a save attempt or explicit user edit on a loaded config,
    /// NEVER while loading or when SSID 2 was not returned by the router.
    private var shouldShowSSIDValidationError: Bool {
        if dashboardViewModel.isLoadingWiFiSettings || !dashboardViewModel.wifiSettingsLoaded {
            return false
        }
        if hasAttemptedSave {
            return true
        }
        return currentConfig.isLoadedFromRouter && hasEditedSSID
    }

    private var shouldShowPasswordValidationError: Bool {
        if dashboardViewModel.isLoadingWiFiSettings || !dashboardViewModel.wifiSettingsLoaded {
            return false
        }
        if hasAttemptedSave {
            return true
        }
        return hasEditedPassword && !passwordInput.isEmpty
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
        if isOpenNetwork {
            return nil
        }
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
        if isEnabledInput != currentConfig.isEnabled { return true }
        if isHiddenInput != currentConfig.isHidden { return true }
        if selectedSlot == .ssid2 && isolateControlInput != currentConfig.isolateControl { return true }
        if trimmedSSID != currentConfig.ssid { return true }
        if maxDevicesInput != currentConfig.maxConnectedDevices { return true }
        if selectedSlot == .ssid1 {
            if channelInput != currentConfig.channel { return true }
            if transmitPowerInput != currentConfig.transmitPower { return true }
        }
        if !isOpenNetwork {
            if currentConfig.isPasswordMasked {
                if !passwordInput.isEmpty { return true }
            } else {
                if passwordInput != currentConfig.password { return true }
            }
        }
        return false
    }

    private var canSubmitSave: Bool {
        dashboardViewModel.wifiSettingsLoaded
            && !dashboardViewModel.isLoadingWiFiSettings
            && !dashboardViewModel.isSavingWiFiSettings
            && hasUnsavedChanges
    }

    private var formattedSecurityMode: String {
        guard let raw = currentConfig.beaconType?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else {
            return "WPA/WPA2-PSK"
        }
        switch raw.lowercased() {
        case "wpaand11i": return "WPA / WPA2-PSK (Mixed)"
        case "11i": return "WPA2-PSK (AES)"
        case "wpa": return "WPA-PSK"
        case "basic", "none": return "Open / None"
        default: return raw
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                // SSID Picker Section (Main Wi-Fi vs Guest Wi-Fi SSID 2)
                Section {
                    Picker("Wi-Fi SSID", selection: $selectedSlot) {
                        Text("Main (SSID 1)").tag(SSIDSlot.ssid1)
                        Text("Guest (SSID 2)").tag(SSIDSlot.ssid2)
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
                        .ltrTechnical()
                }

                // SSID 2 Not Returned by Router Warning + Raw Debug Button
                if selectedSlot == .ssid2 && dashboardViewModel.wifiSettingsLoaded && !dashboardViewModel.isLoadingWiFiSettings && !currentConfig.isLoadedFromRouter {
                    Section {
                        VStack(alignment: .leading, spacing: 10) {
                            Label("Guest Wi-Fi (SSID 2) Not Returned by Router", systemImage: "info.circle.fill")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.orange)

                            Text("Could not load SSID 2 from /api/ntwk/wlan_ssids. Tap Retry or inspect the redacted debug log below.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)

                            HStack(spacing: 10) {
                                Button {
                                    showRawDebugSheet = true
                                } label: {
                                    Label("View Raw Response / Debug Info", systemImage: "doc.text.magnifyingglass")
                                        .font(.caption.weight(.semibold))
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)

                                Button {
                                    Task {
                                        await dashboardViewModel.refreshWiFiSettings()
                                        syncDraftFromRouter()
                                    }
                                } label: {
                                    Label("Retry", systemImage: "arrow.clockwise")
                                        .font(.caption.weight(.semibold))
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }

                // Exact API Error Debug Banner
                if let errorText = dashboardViewModel.wifiSettingsError {
                    Section {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Label("Router API Error", systemImage: "exclamationmark.triangle.fill")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.red)
                                Spacer()
                                Button {
                                    showRawDebugSheet = true
                                } label: {
                                    Label("Debug Info", systemImage: "doc.text.magnifyingglass")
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
                                .ltrTechnical()
                        }
                        .padding(.vertical, 4)
                    }
                }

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
                    // Network Status, Broadcast, AP Isolation & QR Code Section
                    Section {
                        Toggle(isOn: $isEnabledInput) {
                            Label(
                                selectedSlot == .ssid2 ? "Enable Guest Wi-Fi (SSID 2)" : "Enable Main Wi-Fi (SSID 1)",
                                systemImage: isEnabledInput ? "wifi" : "wifi.slash"
                            )
                        }
                        .tint(.green)

                        Toggle(isOn: $isHiddenInput) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Hide SSID (Disable Broadcast)")
                                Text(isHiddenInput ? "Network name is hidden from Wi-Fi scans" : "Network name is publicly visible")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .tint(.orange)

                        if selectedSlot == .ssid2 {
                            Toggle(isOn: $isolateControlInput) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("AP Isolation (Isolate Guests)")
                                    Text(isolateControlInput ? "Guest devices cannot access each other" : "Guest devices can communicate locally")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .tint(.blue)
                        }

                        Button {
                            focusedField = nil
                            showQRCodeSheet = true
                        } label: {
                            HStack {
                                Label("Generate Scannable Wi-Fi QR Code", systemImage: "qrcode")
                                    .font(.subheadline.weight(.semibold))
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .disabled(trimmedSSID.isEmpty)
                    } header: {
                        Text(selectedSlot == .ssid2 ? "Guest Wi-Fi Controls (SSID 2)" : "Main Wi-Fi Controls (SSID 1)")
                    }

                    // Network Name & Security Section
                    Section {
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
                                .ltrTechnical()
                                .focused($focusedField, equals: .ssid)
                                .submitLabel(.next)
                                .onChange(of: ssidInput) { _ in
                                    if focusedField == .ssid {
                                        hasEditedSSID = true
                                    }
                                }
                                .onSubmit { focusedField = .password }

                            if shouldShowSSIDValidationError, let ssidErr = ssidValidationError {
                                Text(LocalizedStringKey(ssidErr))
                                    .font(.caption)
                                    .foregroundStyle(.red)
                            }
                        }
                        .padding(.vertical, 2)

                        LabeledContent("Security Mode") {
                            Text(formattedSecurityMode)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                                .ltrTechnical()
                        }

                        if !isOpenNetwork {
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
                                    .ltrTechnical()
                                    .focused($focusedField, equals: .password)
                                    .submitLabel(.done)
                                    .onChange(of: passwordInput) { _ in
                                        if focusedField == .password {
                                            hasEditedPassword = true
                                        }
                                    }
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

                                if shouldShowPasswordValidationError, let passErr = passwordValidationError {
                                    Text(LocalizedStringKey(passErr))
                                        .font(.caption)
                                        .foregroundStyle(.red)
                                } else if dashboardViewModel.wifiSettingsLoaded && currentConfig.isPasswordMasked && passwordInput.isEmpty {
                                    Text("Router hides the current password. Enter a new password (min 8 chars) to change it, or leave empty to keep the current one.")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .padding(.vertical, 2)
                        }
                    } header: {
                        Text("Network Name & Security")
                    }

                    // Radio Channel & Transmit Power (2.4GHz Radio Settings owned by SSID 1 / WlanBasic)
                    if selectedSlot == .ssid1 {
                        Section {
                            VStack(alignment: .leading, spacing: 10) {
                                HStack {
                                    Label("2.4GHz Channel", systemImage: "dot.radiowaves.left.and.right")
                                        .font(.subheadline.weight(.semibold))
                                    Spacer()
                                    Text(channelInput == 0 ? "Auto" : "Channel \(channelInput)")
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(Color.accentColor)
                                }

                                HStack(spacing: 8) {
                                    ForEach(WiFiChannelOption.allCases) { option in
                                        let selected = channelInput == option.rawValue
                                        Button {
                                            channelInput = option.rawValue
                                            Task {
                                                if await dashboardViewModel.setWiFiChannel(option.rawValue) {
                                                    syncDraftFromRouter()
                                                }
                                            }
                                        } label: {
                                            Text(LocalizedStringKey(option.title))
                                                .font(.subheadline.weight(.semibold))
                                                .frame(maxWidth: .infinity)
                                                .padding(.vertical, 8)
                                                .foregroundStyle(selected ? Color.white : Color.primary)
                                                .background(
                                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                                        .fill(selected ? Color.accentColor : Color(.tertiarySystemGroupedBackground))
                                                )
                                        }
                                        .buttonStyle(.plain)
                                        .disabled(dashboardViewModel.isSavingWiFiSettings)
                                    }
                                }
                            }
                            .padding(.vertical, 4)

                            VStack(alignment: .leading, spacing: 10) {
                                HStack {
                                    Label("Transmit Power", systemImage: "antenna.radiowaves.left.and.right")
                                        .font(.subheadline.weight(.semibold))
                                    Spacer()
                                    Text("\(transmitPowerInput)%")
                                        .font(.caption.weight(.bold).monospacedDigit())
                                        .foregroundStyle(Color.accentColor)
                                }

                                Picker("Transmit Power", selection: $transmitPowerInput) {
                                    ForEach(WiFiTransmitPowerOption.allCases) { option in
                                        Text(option.title).tag(option.rawValue)
                                    }
                                }
                                .pickerStyle(.segmented)
                            }
                            .padding(.vertical, 4)
                        } header: {
                            Text("Radio Channel & Signal Strength")
                        } footer: {
                            Text("Switching 2.4GHz channels (Auto, 1, 6, 11) briefly reconnects Wi-Fi for a few seconds.")
                        }
                    }

                    // Max Connected Devices Section
                    Section {
                        let maxUpperBound = max(32, currentConfig.maxConnectedDevices)
                        VStack(alignment: .leading, spacing: 12) {
                            Stepper(value: $maxDevicesInput, in: 1...maxUpperBound) {
                                HStack {
                                    Label("Max Allowed Devices", systemImage: "person.3.fill")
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
                            Text("Using key `\(currentConfig.maxDevicesFieldKey)`. Open Diagnostics below to inspect the raw router JSON.")
                        }
                    }

                    // Save Button Section
                    Section {
                        Button {
                            focusedField = nil
                            hasAttemptedSave = true
                            guard ssidValidationError == nil && passwordValidationError == nil else {
                                return
                            }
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
                                    Text("Save / Apply Changes")
                                        .font(.headline)
                                }
                                Spacer()
                            }
                            .padding(.vertical, 6)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(!canSubmitSave)
                        .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
                        .listRowBackground(Color.clear)
                    }

                    // Router Diagnostics
                    Section {
                        DisclosureGroup("Router API Field Diagnostics", isExpanded: $showDiagnostics) {
                            LabeledContent("Discovered Path") {
                                Text(currentConfig.endpointPath)
                                    .font(.caption.monospaced())
                                    .ltrTechnical()
                            }
                            LabeledContent("Loaded from Router", value: currentConfig.isLoadedFromRouter ? "Yes" : "Fallback Template")
                            LabeledContent("Status", value: currentConfig.isEnabled ? "Enabled" : "Disabled")
                            LabeledContent("Broadcast", value: currentConfig.isHidden ? "Hidden" : "Visible")
                            if selectedSlot == .ssid2 {
                                LabeledContent("AP Isolation", value: currentConfig.isolateControl ? "Enabled" : "Disabled")
                            }
                            LabeledContent("Security", value: formattedSecurityMode)
                            if selectedSlot == .ssid1 {
                                LabeledContent("Channel", value: currentConfig.channel == 0 ? "Auto" : "\(currentConfig.channel)")
                                LabeledContent("Transmit Power", value: "\(currentConfig.transmitPower)%")
                            }
                            LabeledContent("Max Devices Key") {
                                Text("\(currentConfig.maxDevicesFieldKey) = \(currentConfig.maxConnectedDevices)")
                                    .font(.caption.monospaced())
                                    .ltrTechnical()
                            }

                            Button {
                                showRawDebugSheet = true
                            } label: {
                                Label("View Raw Response / Debug Info", systemImage: "doc.text.magnifyingglass")
                                    .font(.subheadline)
                            }

                            Button {
                                UIPasteboard.general.string = combinedDebugText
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
            .sheet(isPresented: $showQRCodeSheet) {
                let effectivePassword = passwordInput.isEmpty ? currentConfig.password : passwordInput
                let effectiveMasked = currentConfig.isPasswordMasked && passwordInput.isEmpty
                WiFiQRCodeSheet(
                    slot: selectedSlot,
                    ssid: trimmedSSID,
                    initialPassword: effectivePassword,
                    isHidden: isHiddenInput,
                    isPasswordMasked: effectiveMasked,
                    isOpenNetwork: isOpenNetwork
                )
            }
            .sheet(isPresented: $showRawDebugSheet) {
                WiFiRawDebugSheet(debugText: combinedDebugText)
            }
            .task {
                if !dashboardViewModel.wifiSettingsLoaded {
                    await dashboardViewModel.refreshWiFiSettings()
                }
                syncDraftFromRouter()
            }
            .onChange(of: selectedSlot) { _ in
                dashboardViewModel.wifiSettingsError = nil
                hasAttemptedSave = false
                hasEditedSSID = false
                hasEditedPassword = false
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
            .alert("Apply Wi-Fi Settings?", isPresented: $showSaveConfirmation) {
                Button("Cancel", role: .cancel) {}
                Button("Save & Apply", role: .destructive) {
                    Task {
                        let success = await dashboardViewModel.saveWiFiSettings(
                            for: selectedSlot,
                            ssid: trimmedSSID,
                            password: passwordInput,
                            maxConnectedDevices: maxDevicesInput,
                            updatePassword: willUpdatePassword,
                            isEnabled: isEnabledInput,
                            isHidden: isHiddenInput,
                            isolateControl: selectedSlot == .ssid2 ? isolateControlInput : nil,
                            channel: selectedSlot == .ssid1 ? channelInput : nil,
                            transmitPower: selectedSlot == .ssid1 ? transmitPowerInput : nil
                        )
                        if success {
                            hasAttemptedSave = false
                            hasEditedSSID = false
                            hasEditedPassword = false
                            syncDraftFromRouter()
                        }
                    }
                }
            } message: {
                Text(
                    "Saving changes to \(selectedSlot.displayName) (\"\(trimmedSSID)\", \(isEnabledInput ? "Enabled" : "Disabled"), \(isHiddenInput ? "Hidden" : "Visible"), max \(maxDevicesInput) devices) will briefly restart Wi-Fi for a few seconds."
                )
            }
        }
    }

    private var combinedDebugText: String {
        let d = dashboardViewModel.diagnostics
        return [
            "Selected Slot: \(selectedSlot.displayName) (\(currentConfig.id))",
            "Loaded From Router: \(currentConfig.isLoadedFromRouter)",
            "SSID 1 Endpoint: \(d.wlanBasicEndpoint)",
            "SSID 2 Endpoint: /api/ntwk/wlan_ssids",
            "Active Slot Endpoint: \(currentConfig.endpointPath)",
            "SSID 2 Log (Passwords & CSRF Redacted):\n\(d.wlanSSID2DebugRaw.isEmpty ? "N/A" : d.wlanSSID2DebugRaw)",
            "Probe Log:\n\(d.probeLog.isEmpty ? "N/A" : d.probeLog)",
            "GET (Passwords Redacted):\n\(d.wlanBasicGetRaw.isEmpty ? "N/A" : d.wlanBasicGetRaw)",
            "Last POST (Passwords & CSRF Redacted):\n\(d.wlanBasicPostRaw.isEmpty ? "N/A" : d.wlanBasicPostRaw)",
            "Last DSL Response (\(d.vdslEndpoint)):\n\(d.vdslGetRaw.isEmpty ? "N/A" : d.vdslGetRaw)"
        ].joined(separator: "\n\n")
    }

    private var passwordPlaceholder: String {
        currentConfig.isPasswordMasked
            ? "New password (min 8 chars, optional)"
            : "Minimum 8 characters"
    }

    private func syncDraftFromRouter() {
        let config = dashboardViewModel.basicConfig(for: selectedSlot)
        isEnabledInput = config.isEnabled
        isHiddenInput = config.isHidden
        isolateControlInput = config.isolateControl
        ssidInput = config.ssid
        passwordInput = config.isPasswordMasked ? "" : config.password
        maxDevicesInput = max(1, config.maxConnectedDevices)
        channelInput = config.channel
        transmitPowerInput = config.transmitPower
    }
}

private struct WiFiRawDebugSheet: View {
    let debugText: String

    @Environment(\.dismiss) private var dismiss
    @State private var copied = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("All Wi-Fi passwords, keys, and CSRF tokens are automatically redacted as [REDACTED].")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Text(debugText)
                        .font(.caption2.monospaced())
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(Color(.secondarySystemGroupedBackground))
                        )
                        .ltrTechnical()
                }
                .padding()
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Raw Response / Debug Info")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        UIPasteboard.general.string = debugText
                        copied = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                            copied = false
                        }
                    } label: {
                        Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
                    }
                }
            }
        }
    }
}
