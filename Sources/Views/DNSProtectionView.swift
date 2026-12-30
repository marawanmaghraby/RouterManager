import SwiftUI
import UIKit

struct DNSProtectionView: View {
    @EnvironmentObject private var dashboardViewModel: RouterDashboardViewModel
    @EnvironmentObject private var customDNSStore: CustomDNSStore

    @State private var selectedProfile: DNSFilterProfile = .auto
    @State private var customPrimaryInput: String = ""
    @State private var customSecondaryInput: String = ""
    @State private var nextDNSURLInput: String = ""
    @State private var showNextDNSURL: Bool = false
    @State private var showDiagnostics: Bool = false
    @State private var copiedError: Bool = false
    @State private var copiedDiagnostics: Bool = false
    @State private var hasSyncedInitialSelection: Bool = false
    @FocusState private var focusedField: Field?

    private enum Field {
        case primaryDNS
        case secondaryDNS
        case nextDNSURL
    }

    private var activeConfig: RouterDNSConfig {
        dashboardViewModel.dnsConfig
    }

    private var activeProfile: DNSFilterProfile {
        activeConfig.activeProfile
    }

    private var primaryValidationError: String? {
        IPv4Validator.validationError(for: customPrimaryInput, fieldLabel: "Primary DNS", isRequired: true)
    }

    private var secondaryValidationError: String? {
        IPv4Validator.validationError(for: customSecondaryInput, fieldLabel: "Secondary DNS", isRequired: false)
    }

    private var nextDNSURLValidationError: String? {
        CustomDNSStore.nextDNSValidationError(for: nextDNSURLInput, isRequired: false)
    }

    private var isNextDNSURLValid: Bool {
        CustomDNSStore.validatedNextDNSURL(nextDNSURLInput) != nil
    }

    private var isCustomInputValid: Bool {
        primaryValidationError == nil && secondaryValidationError == nil
    }

    private var canApplySelectedProfile: Bool {
        guard !dashboardViewModel.isApplyingDNS && !dashboardViewModel.isLoadingDNS else {
            return false
        }
        if selectedProfile == .custom {
            return isCustomInputValid
        }
        return true
    }

    private var isSelectedAlreadyActiveOnRouter: Bool {
        guard dashboardViewModel.dnsLoaded else { return false }
        guard selectedProfile == activeProfile else { return false }
        if selectedProfile == .custom {
            let normPrimary = IPv4Validator.normalize(customPrimaryInput) ?? customPrimaryInput.trimmingCharacters(in: .whitespacesAndNewlines)
            let normSecondary = IPv4Validator.normalize(customSecondaryInput) ?? customSecondaryInput.trimmingCharacters(in: .whitespacesAndNewlines)
            return normPrimary == activeConfig.cleanedPrimaryDNS && normSecondary == activeConfig.cleanedSecondaryDNS
        }
        return true
    }

    var body: some View {
        NavigationStack {
            Form {
                // Active DNS Status Summary Card
                Section {
                    activeStatusCard
                        .listRowInsets(EdgeInsets(top: 10, leading: 14, bottom: 10, trailing: 14))
                } header: {
                    Text("Current Router DNS")
                } footer: {
                    Text("Endpoint: \(activeConfig.endpointPath) • Mode: \(activeConfig.isManualDNSEnabled ? "Manual / Static" : "Automatic (ISP)")")
                        .font(.caption2.monospaced())
                }

                // Exact API Error Debug Banner (when router rejects payload or GET fails)
                if let errorText = dashboardViewModel.dnsError {
                    Section {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Label("Router DNS API Error", systemImage: "exclamationmark.triangle.fill")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.red)
                                Spacer()
                                Button {
                                    Task {
                                        await dashboardViewModel.refreshDNSConfig()
                                        syncFromRouter(forceSelection: true)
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

                // 4-Preset DNS Protection Picker
                if dashboardViewModel.isLoadingDNS && !dashboardViewModel.dnsLoaded {
                    Section {
                        HStack(spacing: 12) {
                            ProgressView()
                            Text("Discovering & loading router DNS settings...")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.vertical, 20)
                    }
                } else {
                    Section {
                        ForEach(DNSFilterProfile.allCases) { profile in
                            presetRow(for: profile)
                        }
                    } header: {
                        Text("DNS Filter / Protection Presets")
                    } footer: {
                        Text("Select a protection profile to apply network-wide via the router's DHCP server.")
                    }

                    // Custom DNS Editor (shown when Custom DNS is selected)
                    if selectedProfile == .custom {
                        Section {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text("Primary DNS (IPv4)")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    Spacer()
                                    if IPv4Validator.isValidDNSServer(customPrimaryInput) {
                                        Image(systemName: "checkmark.circle.fill")
                                            .font(.caption)
                                            .foregroundStyle(.green)
                                    }
                                }

                                TextField("e.g. 45.90.28.0", text: $customPrimaryInput)
                                    .keyboardType(.numbersAndPunctuation)
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled(true)
                                    .font(.body.monospaced())
                                    .ltrTechnical()
                                    .focused($focusedField, equals: .primaryDNS)
                                    .submitLabel(.next)
                                    .onSubmit { focusedField = .secondaryDNS }

                                if !customPrimaryInput.isEmpty, let err = primaryValidationError {
                                    Text(err)
                                        .font(.caption)
                                        .foregroundStyle(.red)
                                }
                            }
                            .padding(.vertical, 2)

                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text("Secondary DNS (Optional IPv4)")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    Spacer()
                                    if !customSecondaryInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && secondaryValidationError == nil {
                                        Image(systemName: "checkmark.circle.fill")
                                            .font(.caption)
                                            .foregroundStyle(.green)
                                    }
                                }

                                TextField("e.g. 45.90.30.0 (optional)", text: $customSecondaryInput)
                                    .keyboardType(.numbersAndPunctuation)
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled(true)
                                    .font(.body.monospaced())
                                    .ltrTechnical()
                                    .focused($focusedField, equals: .secondaryDNS)
                                    .submitLabel(.done)
                                    .onSubmit { focusedField = nil }

                                if let err = secondaryValidationError {
                                    Text(err)
                                        .font(.caption)
                                        .foregroundStyle(.red)
                                }
                            }
                            .padding(.vertical, 2)

                            HStack {
                                Button {
                                    focusedField = nil
                                    saveCustomDNSLocally()
                                } label: {
                                    Label("Save Custom IPs Locally", systemImage: "externaldrive.fill")
                                        .font(.subheadline.weight(.medium))
                                }
                                .disabled(!isCustomInputValid)

                                Spacer()

                                if customDNSStore.hasSavedDNS {
                                    Text("Saved")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.green)
                                }
                            }
                        } header: {
                            Text("Custom DNS Configuration")
                        } footer: {
                            Text("Great for NextDNS, Gambling Block, or Cloudflare Family (1.1.1.3 / 1.0.0.3). Saved locally on your iPhone and applied in one tap.")
                        }

                        // NextDNS Linked IP (For Dynamic IP) Subsection
                        Section {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text("NextDNS Update URL")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    Spacer()
                                    if isNextDNSURLValid {
                                        Label("Valid", systemImage: "checkmark.circle.fill")
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(.green)
                                    }
                                }

                                HStack(spacing: 8) {
                                    Group {
                                        if showNextDNSURL {
                                            TextField("https://link-ip.nextdns.io/...", text: $nextDNSURLInput)
                                                .keyboardType(.URL)
                                                .textInputAutocapitalization(.never)
                                                .autocorrectionDisabled(true)
                                        } else {
                                            SecureField("https://link-ip.nextdns.io/...", text: $nextDNSURLInput)
                                                .textInputAutocapitalization(.never)
                                                .autocorrectionDisabled(true)
                                        }
                                    }
                                    .font(.footnote.monospaced())
                                    .ltrTechnical()
                                    .focused($focusedField, equals: .nextDNSURL)
                                    .submitLabel(.done)
                                    .onSubmit {
                                        focusedField = nil
                                        saveNextDNSURLIfValid()
                                    }

                                    Button {
                                        showNextDNSURL.toggle()
                                    } label: {
                                        Image(systemName: showNextDNSURL ? "eye.slash.fill" : "eye.fill")
                                            .foregroundStyle(.secondary)
                                            .padding(4)
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel(showNextDNSURL ? "Hide NextDNS Update URL" : "Show NextDNS Update URL")
                                }

                                if let err = nextDNSURLValidationError {
                                    Text(err)
                                        .font(.caption)
                                        .foregroundStyle(.red)
                                }
                            }
                            .padding(.vertical, 2)

                            HStack(spacing: 10) {
                                Button {
                                    focusedField = nil
                                    triggerManualNextDNSLink()
                                } label: {
                                    HStack(spacing: 6) {
                                        if customDNSStore.isLinkingNextDNS {
                                            ProgressView()
                                                .controlSize(.small)
                                            Text("Linking IP...")
                                                .font(.subheadline.weight(.semibold))
                                        } else {
                                            Image(systemName: "link")
                                            Text("Link IP Now")
                                                .font(.subheadline.weight(.semibold))
                                        }
                                    }
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 4)
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(.purple)
                                .disabled(!isNextDNSURLValid || customDNSStore.isLinkingNextDNS)
                            }
                            .padding(.vertical, 2)

                            Toggle(isOn: $customDNSStore.autoLinkOnAppOpen) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Auto-Link IP on App Open")
                                        .font(.subheadline.weight(.medium))
                                    Text("Silently refreshes your public IP on launch/foreground (max once every 5 min).")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .disabled(!isNextDNSURLValid && !customDNSStore.hasValidNextDNSUpdateURL)

                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 6) {
                                    Image(systemName: "clock")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    Text("Last Linked: \(customDNSStore.formattedLastLinkedDate)")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }

                                if !customDNSStore.lastLinkStatus.isEmpty {
                                    HStack(alignment: .top, spacing: 6) {
                                        Image(systemName: customDNSStore.lastLinkSucceeded ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                            .font(.caption)
                                            .foregroundStyle(customDNSStore.lastLinkSucceeded ? .green : .red)
                                        Text(customDNSStore.lastLinkStatus)
                                            .font(.caption.weight(.medium))
                                            .foregroundStyle(customDNSStore.lastLinkSucceeded ? .green : .red)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                }
                            }
                            .padding(.vertical, 2)
                        } header: {
                            Text("NextDNS Linked IP (For Dynamic IP)")
                        } footer: {
                            Text("Stored locally on your iPhone only. Find your Update URL in NextDNS → Setup → Linked IP → Show advanced options.")
                        }
                    }

                    // Primary Apply Button Section
                    Section {
                        Button {
                            focusedField = nil
                            applySelectedProfile()
                        } label: {
                            HStack(spacing: 10) {
                                Spacer()
                                if dashboardViewModel.isApplyingDNS {
                                    ProgressView()
                                        .tint(.white)
                                    Text("Applying DNS Profile...")
                                        .font(.headline)
                                } else {
                                    Image(systemName: selectedProfile.systemImage)
                                    Text(applyButtonTitle)
                                        .font(.headline)
                                }
                                Spacer()
                            }
                            .padding(.vertical, 6)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(buttonTint(for: selectedProfile))
                        .disabled(!canApplySelectedProfile)
                        .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
                        .listRowBackground(Color.clear)
                    } footer: {
                        Text("Safe update: reads the current DHCP config, modifies only DNS fields, and preserves your IP pool. Connected devices may need to reconnect to Wi-Fi to pick up new DNS servers immediately.")
                    }

                    // DNS Diagnostics Disclosure Group
                    Section {
                        DisclosureGroup("DNS Filter API Diagnostics", isExpanded: $showDiagnostics) {
                            LabeledContent("Discovered Path") {
                                Text(dashboardViewModel.diagnostics.dnsEndpoint)
                                    .font(.caption.monospaced())
                            }
                            LabeledContent("Detected Active Profile", value: activeProfile.shortTitle)
                            LabeledContent("Mode Field") {
                                Text(activeConfig.modeFieldKey ?? "Implicit (no mode key)")
                                    .font(.caption.monospaced())
                            }
                            if activeConfig.usesCombinedDNSListField {
                                LabeledContent("DNS Field") {
                                    Text(activeConfig.combinedDNSFieldKey)
                                        .font(.caption.monospaced())
                                }
                            } else {
                                LabeledContent("Primary Key") {
                                    Text(activeConfig.primaryFieldKey)
                                        .font(.caption.monospaced())
                                }
                                LabeledContent("Secondary Key") {
                                    Text(activeConfig.secondaryFieldKey)
                                        .font(.caption.monospaced())
                                }
                            }
                            LabeledContent("Preserved DHCP Keys", value: "\(activeConfig.rawFields.count)")

                            if !dashboardViewModel.diagnostics.dnsProbeLog.isEmpty {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("Endpoint Discovery Log:")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.secondary)
                                    Text(dashboardViewModel.diagnostics.dnsProbeLog)
                                        .font(.caption2.monospaced())
                                        .textSelection(.enabled)
                                }
                                .padding(.vertical, 2)
                            }

                            if !dashboardViewModel.diagnostics.dnsGetRaw.isEmpty {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("Raw GET JSON:")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.secondary)
                                    Text(dashboardViewModel.diagnostics.dnsGetRaw)
                                        .font(.caption2.monospaced())
                                        .textSelection(.enabled)
                                }
                                .padding(.vertical, 2)
                            }

                            if !dashboardViewModel.diagnostics.dnsPostRaw.isEmpty {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("Last POST Response:")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.secondary)
                                    Text(dashboardViewModel.diagnostics.dnsPostRaw)
                                        .font(.caption2.monospaced())
                                        .textSelection(.enabled)
                                }
                                .padding(.vertical, 2)
                            }

                            Button {
                                let d = dashboardViewModel.diagnostics
                                let combined = [
                                    "DNS Endpoint: \(d.dnsEndpoint)",
                                    "Active Profile: \(activeProfile.title) (manual=\(activeConfig.isManualDNSEnabled), primary=\(activeConfig.cleanedPrimaryDNS), secondary=\(activeConfig.cleanedSecondaryDNS))",
                                    "Probe Log:\n\(d.dnsProbeLog)",
                                    "GET:\n\(d.dnsGetRaw)",
                                    "POST:\n\(d.dnsPostRaw)"
                                ].joined(separator: "\n\n")
                                UIPasteboard.general.string = combined
                                copiedDiagnostics = true
                                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                                    copiedDiagnostics = false
                                }
                            } label: {
                                Label(copiedDiagnostics ? "Copied Diagnostics" : "Copy DNS Diagnostics", systemImage: copiedDiagnostics ? "checkmark" : "doc.on.doc")
                                    .font(.subheadline)
                            }
                        }
                        .font(.subheadline)
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .refreshable {
                await dashboardViewModel.refreshDNSConfig()
                syncFromRouter(forceSelection: true)
            }
            .navigationTitle("DNS Filter")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        Task {
                            await dashboardViewModel.refreshDNSConfig()
                            syncFromRouter(forceSelection: true)
                        }
                    } label: {
                        if dashboardViewModel.isLoadingDNS {
                            ProgressView()
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }
                    }
                    .disabled(dashboardViewModel.isLoadingDNS || dashboardViewModel.isApplyingDNS)
                    .accessibilityLabel("Refresh DNS Settings")
                }
            }
            .task {
                loadSavedCustomInputsIfEmpty()
                if !dashboardViewModel.dnsLoaded {
                    await dashboardViewModel.refreshDNSConfig()
                }
                syncFromRouter(forceSelection: !hasSyncedInitialSelection)
                hasSyncedInitialSelection = true
            }
            .onChange(of: dashboardViewModel.dnsLoaded) { loaded in
                if loaded {
                    syncFromRouter(forceSelection: true)
                }
            }
            .onChange(of: dashboardViewModel.dnsConfig) { _ in
                syncFromRouter(forceSelection: false)
            }
            .onChange(of: nextDNSURLInput) { newValue in
                let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.isEmpty {
                    customDNSStore.saveNextDNSUpdateURL("")
                } else if CustomDNSStore.validatedNextDNSURL(trimmed) != nil {
                    customDNSStore.saveNextDNSUpdateURL(trimmed)
                }
            }
        }
    }

    // MARK: - Subviews

    private var activeStatusCard: some View {
        let profile = activeProfile
        let profileTint = tint(for: profile)

        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(profileTint.opacity(0.16))
                        .frame(width: 44, height: 44)
                    Image(systemName: profile.systemImage)
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(profileTint)
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(dashboardViewModel.dnsLoaded ? profile.shortTitle : "Checking Router...")
                            .font(.headline)
                            .foregroundStyle(.primary)
                        if dashboardViewModel.dnsLoaded {
                            BadgePill(
                                text: profile == .auto ? "OFF" : "ACTIVE",
                                systemImage: profile == .auto ? "circle" : "checkmark.shield.fill",
                                tint: profile == .auto ? .secondary : profileTint
                            )
                        }
                    }
                    Text(profile.subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Divider()

            if !dashboardViewModel.dnsLoaded {
                Text("Waiting for router DHCP DNS configuration...")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if profile == .auto {
                HStack(spacing: 8) {
                    Image(systemName: "network")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("Using ISP Automatic DNS")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.secondary)
                }
            } else {
                HStack(spacing: 10) {
                    dnsIPChip(label: "Primary DNS", value: activeConfig.cleanedPrimaryDNS.isEmpty ? "—" : activeConfig.cleanedPrimaryDNS, tint: profileTint)
                    dnsIPChip(label: "Secondary DNS", value: activeConfig.cleanedSecondaryDNS.isEmpty ? "None" : activeConfig.cleanedSecondaryDNS, tint: profileTint)
                }
            }
        }
    }

    private func dnsIPChip(label: String, value: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.caption.weight(.semibold).monospaced())
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(tint.opacity(0.08))
        )
    }

    private func presetRow(for profile: DNSFilterProfile) -> some View {
        let isSelected = selectedProfile == profile
        let isCurrentlyActive = dashboardViewModel.dnsLoaded && activeProfile == profile
        let profileTint = tint(for: profile)

        return Button {
            withAnimation(.easeInOut(duration: 0.2)) {
                selectedProfile = profile
            }
            if profile == .custom {
                loadSavedCustomInputsIfEmpty()
            }
        } label: {
            HStack(alignment: .center, spacing: 12) {
                ZStack {
                    Circle()
                        .fill(profileTint.opacity(isSelected ? 0.20 : 0.12))
                        .frame(width: 36, height: 36)
                    Image(systemName: profile.systemImage)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(profileTint)
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(profile.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .fixedSize(horizontal: false, vertical: true)

                        if isCurrentlyActive {
                            BadgePill(text: "Active", tint: profileTint)
                        }
                    }

                    Text(profile.subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    if let ipSummary = profile.presetIPSummary {
                        Text(ipSummary)
                            .font(.caption2.monospaced())
                            .foregroundStyle(profileTint)
                    } else if profile == .custom {
                        Text(customPreviewText)
                            .font(.caption2.monospaced())
                            .foregroundStyle(customDNSStore.hasSavedDNS || !customPrimaryInput.isEmpty ? profileTint : .secondary)
                    }
                }

                Spacer(minLength: 8)

                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(isSelected ? profileTint : Color.secondary.opacity(0.45))
            }
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(dashboardViewModel.isApplyingDNS)
    }

    // MARK: - Helpers & Actions

    private var customPreviewText: String {
        let trimmedPrimary = customPrimaryInput.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedSecondary = customSecondaryInput.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedPrimary.isEmpty {
            return trimmedSecondary.isEmpty ? trimmedPrimary : "\(trimmedPrimary)  •  \(trimmedSecondary)"
        }
        return customDNSStore.summaryText
    }

    private var applyButtonTitle: String {
        if selectedProfile == .custom {
            return isSelectedAlreadyActiveOnRouter ? "Re-apply Custom DNS" : "Save & Apply Custom DNS"
        }
        if selectedProfile == .auto {
            return isSelectedAlreadyActiveOnRouter ? "Re-apply Auto / ISP Default" : "Revert to Auto / ISP Default"
        }
        return isSelectedAlreadyActiveOnRouter ? "Re-apply \(selectedProfile.shortTitle)" : "Apply \(selectedProfile.shortTitle)"
    }

    private func tint(for profile: DNSFilterProfile) -> Color {
        switch profile {
        case .auto:
            return .gray
        case .adGuard:
            return .blue
        case .familyProtection:
            return .green
        case .custom:
            return .purple
        }
    }

    private func buttonTint(for profile: DNSFilterProfile) -> Color {
        switch profile {
        case .auto:
            return .accentColor
        case .adGuard:
            return .blue
        case .familyProtection:
            return .green
        case .custom:
            return .purple
        }
    }

    private func loadSavedCustomInputsIfEmpty() {
        if customPrimaryInput.isEmpty && !customDNSStore.primaryDNS.isEmpty {
            customPrimaryInput = customDNSStore.primaryDNS
        }
        if customSecondaryInput.isEmpty && !customDNSStore.secondaryDNS.isEmpty {
            customSecondaryInput = customDNSStore.secondaryDNS
        }
        if nextDNSURLInput.isEmpty && !customDNSStore.nextDNSUpdateURL.isEmpty {
            nextDNSURLInput = customDNSStore.nextDNSUpdateURL
        }
    }

    private func syncFromRouter(forceSelection: Bool) {
        if forceSelection {
            selectedProfile = activeProfile
        }
        if dashboardViewModel.dnsLoaded {
            customDNSStore.setCustomDNSSelected(activeProfile == .custom)
        }
        // If router is currently using a custom DNS IP and user hasn't saved one locally yet, pre-fill it for convenience
        if activeProfile == .custom && customPrimaryInput.isEmpty && !activeConfig.cleanedPrimaryDNS.isEmpty {
            customPrimaryInput = activeConfig.cleanedPrimaryDNS
            customSecondaryInput = activeConfig.cleanedSecondaryDNS
        }
        loadSavedCustomInputsIfEmpty()
    }

    private func saveNextDNSURLIfValid() {
        let trimmed = nextDNSURLInput.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            customDNSStore.saveNextDNSUpdateURL("")
            nextDNSURLInput = ""
        } else if CustomDNSStore.validatedNextDNSURL(trimmed) != nil {
            customDNSStore.saveNextDNSUpdateURL(trimmed)
            nextDNSURLInput = customDNSStore.nextDNSUpdateURL
        }
    }

    private func triggerManualNextDNSLink() {
        guard isNextDNSURLValid else { return }
        let urlString = nextDNSURLInput.trimmingCharacters(in: .whitespacesAndNewlines)
        customDNSStore.saveNextDNSUpdateURL(urlString)
        nextDNSURLInput = customDNSStore.nextDNSUpdateURL

        Task {
            let success = await customDNSStore.linkNextDNSIP(using: urlString)
            if success {
                dashboardViewModel.showBanner(customDNSStore.lastLinkStatus, style: .success)
            } else {
                dashboardViewModel.showBanner(customDNSStore.lastLinkStatus, style: .error)
            }
        }
    }

    private func saveCustomDNSLocally() {
        guard isCustomInputValid else { return }
        customDNSStore.save(primary: customPrimaryInput, secondary: customSecondaryInput)
        customPrimaryInput = customDNSStore.primaryDNS
        customSecondaryInput = customDNSStore.secondaryDNS
        saveNextDNSURLIfValid()
        dashboardViewModel.showBanner("Saved Custom DNS locally.", style: .success)
    }

    private func applySelectedProfile() {
        if selectedProfile == .custom {
            guard isCustomInputValid else { return }
            customDNSStore.save(primary: customPrimaryInput, secondary: customSecondaryInput)
            customPrimaryInput = customDNSStore.primaryDNS
            customSecondaryInput = customDNSStore.secondaryDNS
            saveNextDNSURLIfValid()
        }

        let targetProfile = selectedProfile
        let targetPrimary = customPrimaryInput
        let targetSecondary = customSecondaryInput

        Task {
            let success = await dashboardViewModel.applyDNSProfile(
                targetProfile,
                customPrimary: targetPrimary,
                customSecondary: targetSecondary
            )
            if success {
                customDNSStore.setCustomDNSSelected(targetProfile == .custom)
                syncFromRouter(forceSelection: true)
            }
        }
    }
}
