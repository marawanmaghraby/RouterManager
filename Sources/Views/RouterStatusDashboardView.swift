import SwiftUI
import UIKit

struct RouterStatusDashboardView: View {
    @EnvironmentObject private var authViewModel: AuthViewModel
    @EnvironmentObject private var dashboardViewModel: RouterDashboardViewModel
    @EnvironmentObject private var dataTracker: MonthlyDataTrackerStore
    @EnvironmentObject private var wolStore: WakeOnLANStore

    @State private var showRebootAlert: Bool = false
    @State private var showPPPoEAlert: Bool = false
    @State private var showResetCycleAlert: Bool = false
    @State private var showQuotaSheet: Bool = false
    @State private var quotaInputText: String = ""
    @State private var showVDSLDiagnostics: Bool = false
    @State private var copiedDiagnostics: Bool = false
    @State private var showingSettingsSheet: Bool = false

    private var currentPower: Int {
        dashboardViewModel.basicConfig(for: .ssid1).transmitPower
    }

    var body: some View {
        NavigationStack {
            List {
                // 1. VDSL Line Health Dashboard
                Section {
                    vdslHealthCard
                } header: {
                    HStack {
                        Text("VDSL Line Health")
                        Spacer()
                        healthBadge(dashboardViewModel.vdslStats.overallHealth)
                            .textCase(nil)
                    }
                } footer: {
                    if let err = dashboardViewModel.vdslError {
                        Text("VDSL note: \(err)")
                            .font(.caption2)
                            .foregroundStyle(.orange)
                    } else {
                        Text("Status: \(dashboardViewModel.vdslStats.linkStatus) • \(dashboardViewModel.vdslStats.modulation) • SNR ≥10 dB Good, 6–10 dB Fair, <6 dB Poor.")
                    }
                }

                // 3. Monthly Data Tracker
                Section {
                    monthlyDataCard
                } header: {
                    HStack {
                        Text("Monthly Data Tracker")
                        Spacer()
                        Button("Set Quota") {
                            quotaInputText = String(Int(dataTracker.monthlyQuotaGB.rounded()))
                            showQuotaSheet = true
                        }
                        .font(.caption.weight(.semibold))
                        .textCase(nil)
                    }
                } footer: {
                    Text("Persisted locally across router restarts & power outages. Cycle started \(dataTracker.cycleStartDate, style: .date).")
                }

                // 5. Ping & Jitter Monitor
                Section {
                    pingMonitorCard
                } header: {
                    Text("Ping & Jitter Monitor")
                } footer: {
                    Text("Compares Local Router (\(authViewModel.activeRouterIP)) vs External Servers (1.1.1.1 & 8.8.8.8) to isolate Wi-Fi lag from ISP lag.")
                }

                // 2. Quick Maintenance Actions
                Section {
                    // Transmit Power Selector
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Label("Wi-Fi Transmit Power", systemImage: "antenna.radiowaves.left.and.right")
                                .font(.subheadline.weight(.semibold))
                            Spacer()
                            Text("\(currentPower)%")
                                .font(.caption.weight(.bold).monospacedDigit())
                                .foregroundStyle(Color.accentColor)
                        }

                        HStack(spacing: 8) {
                            ForEach(WiFiTransmitPowerOption.allCases) { option in
                                let isSelected = currentPower == option.rawValue
                                Button {
                                    Task {
                                        _ = await dashboardViewModel.setWiFiTransmitPower(option.rawValue)
                                    }
                                } label: {
                                    VStack(spacing: 2) {
                                        Text(option.title)
                                            .font(.subheadline.weight(.bold))
                                        Text(option.subtitle)
                                            .font(.caption2)
                                    }
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 8)
                                    .foregroundStyle(isSelected ? Color.white : Color.primary)
                                    .background(
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .fill(isSelected ? Color.accentColor : Color(.tertiarySystemGroupedBackground))
                                    )
                                }
                                .buttonStyle(.plain)
                                .disabled(dashboardViewModel.isRunningMaintenance)
                            }
                        }
                    }
                    .padding(.vertical, 4)

                    // Reconnect PPPoE
                    Button {
                        showPPPoEAlert = true
                    } label: {
                        HStack {
                            Label("Reconnect PPPoE", systemImage: "arrow.triangle.2.circlepath")
                                .foregroundStyle(.primary)
                            Spacer()
                            if dashboardViewModel.isRunningMaintenance && dashboardViewModel.maintenanceActionLabel.contains("PPPoE") {
                                ProgressView()
                                    .controlSize(.small)
                            } else {
                                Text("Renew WAN IP")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .disabled(dashboardViewModel.isRunningMaintenance)

                    // Reboot Router
                    Button(role: .destructive) {
                        showRebootAlert = true
                    } label: {
                        HStack {
                            Label("Reboot Router", systemImage: "power")
                                .foregroundStyle(.red)
                            Spacer()
                            if dashboardViewModel.isRunningMaintenance && dashboardViewModel.maintenanceActionLabel.contains("Reboot") {
                                ProgressView()
                                    .controlSize(.small)
                            } else {
                                Text("Full Restart")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .disabled(dashboardViewModel.isRunningMaintenance)
                } header: {
                    Text("Quick Maintenance")
                }

                // 9 & 10. Tools: Wake-on-LAN & Router System Logs
                Section {
                    NavigationLink {
                        WakeOnLANView(allowRouterImport: true)
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "bolt.horizontal.circle.fill")
                                .font(.title3)
                                .foregroundStyle(.orange)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Wake-on-LAN (WoL)")
                                    .font(.body.weight(.medium))
                                Text(wolStore.devices.isEmpty ? "Wake PCs over LAN without router login" : "\(wolStore.devices.count) saved PC\(wolStore.devices.count == 1 ? "" : "s") ready")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 2)
                    }

                    NavigationLink {
                        SystemLogsView()
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "doc.text.magnifyingglass")
                                .font(.title3)
                                .foregroundStyle(.blue)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Router System Logs")
                                    .font(.body.weight(.medium))
                                Text("Inspect WAN disconnects, logins, and events")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                } header: {
                    Text("Tools & Diagnostics")
                }

                // VDSL / Maintenance Diagnostics
                Section {
                    DisclosureGroup("Line & Maintenance Diagnostics", isExpanded: $showVDSLDiagnostics) {
                        LabeledContent("VDSL Endpoint") {
                            Text(dashboardViewModel.diagnostics.vdslEndpoint)
                                .font(.caption.monospaced())
                                .ltrTechnical()
                        }
                        if !dashboardViewModel.diagnostics.vdslGetRaw.isEmpty {
                            Text(dashboardViewModel.diagnostics.vdslGetRaw)
                                .font(.caption2.monospaced())
                                .textSelection(.enabled)
                                .ltrTechnical()
                        }
                        if !dashboardViewModel.diagnostics.maintenanceRaw.isEmpty {
                            Text(dashboardViewModel.diagnostics.maintenanceRaw)
                                .font(.caption2.monospaced())
                                .textSelection(.enabled)
                                .ltrTechnical()
                        }
                        Button {
                            let d = dashboardViewModel.diagnostics
                            UIPasteboard.general.string = [
                                "VDSL (\(d.vdslEndpoint)):\n\(d.vdslGetRaw)",
                                "Maintenance:\n\(d.maintenanceRaw)"
                            ].joined(separator: "\n\n")
                            copiedDiagnostics = true
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                                copiedDiagnostics = false
                            }
                        } label: {
                            Label(copiedDiagnostics ? "Copied Diagnostics" : "Copy Line Diagnostics", systemImage: copiedDiagnostics ? "checkmark" : "doc.on.doc")
                        }
                    }
                    .font(.subheadline)
                }
            }
            .listStyle(.insetGrouped)
            .refreshable {
                await dashboardViewModel.refreshVDSLAndTraffic(dataTracker: dataTracker)
            }
            .navigationTitle("Router Status")
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button {
                        showingSettingsSheet = true
                    } label: {
                        Image(systemName: "gearshape.fill")
                    }
                    .accessibilityLabel("Settings")
                }

                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        Task {
                            await dashboardViewModel.refreshVDSLAndTraffic(dataTracker: dataTracker)
                        }
                    } label: {
                        if dashboardViewModel.isLoadingVDSL {
                            ProgressView()
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }
                    }
                    .disabled(dashboardViewModel.isLoadingVDSL)
                    .accessibilityLabel("Refresh Line Status")
                }
            }
            .task {
                if !dashboardViewModel.vdslLoaded {
                    await dashboardViewModel.refreshVDSLAndTraffic(dataTracker: dataTracker)
                }
            }
            .alert("Reconnect PPPoE?", isPresented: $showPPPoEAlert) {
                Button("Cancel", role: .cancel) {}
                Button("Reconnect Now") {
                    Task { await dashboardViewModel.reconnectPPPoE() }
                }
            } message: {
                Text("This drops and re-establishes your WAN PPPoE session without rebooting the router. Internet will pause for ~10 seconds.")
            }
            .alert("Reboot Huawei HG630 V2?", isPresented: $showRebootAlert) {
                Button("Cancel", role: .cancel) {}
                Button("Reboot Router", role: .destructive) {
                    Task { _ = await dashboardViewModel.rebootRouter() }
                }
            } message: {
                Text("All Wi-Fi and LAN devices will disconnect for 60–90 seconds while the router restarts.")
            }
            .alert("Reset Monthly Data Cycle?", isPresented: $showResetCycleAlert) {
                Button("Cancel", role: .cancel) {}
                Button("Reset to 0 GB", role: .destructive) {
                    dataTracker.resetCycle()
                    dashboardViewModel.showBanner("Monthly data tracker reset to 0 GB.", style: .success)
                }
            } message: {
                Text("This resets your tracked Download and Upload totals to 0 GB starting today.")
            }
            .sheet(isPresented: $showQuotaSheet) {
                quotaEditorSheet
            }
            .sheet(isPresented: $showingSettingsSheet) {
                AppSettingsSheet()
            }
        }
    }

    // MARK: - VDSL Card

    private var vdslHealthCard: some View {
        let stats = dashboardViewModel.vdslStats
        return VStack(spacing: 12) {
            if dashboardViewModel.isLoadingVDSL && !dashboardViewModel.vdslLoaded {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Reading VDSL line metrics...")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
            } else {
                HStack(spacing: 10) {
                    vdslMetricBox(
                        title: "Actual Rate",
                        primary: String(format: "↓ %.1f Mbps", stats.actualDownMbps),
                        secondary: String(format: "↑ %.1f Mbps", stats.actualUpMbps),
                        tint: .blue
                    )
                    vdslMetricBox(
                        title: "Max Attainable",
                        primary: String(format: "↓ %.1f Mbps", stats.maxDownMbps),
                        secondary: String(format: "↑ %.1f Mbps", stats.maxUpMbps),
                        tint: .teal
                    )
                }

                HStack(spacing: 10) {
                    vdslMetricBox(
                        title: "SNR Margin",
                        primary: stats.snrDownDB.map { String(format: "↓ %.1f dB", $0) } ?? "—",
                        secondary: stats.snrUpDB.map { String(format: "↑ %.1f dB", $0) } ?? "—",
                        tint: color(for: stats.snrHealth),
                        badge: stats.snrHealth
                    )
                    vdslMetricBox(
                        title: "Attenuation",
                        primary: stats.attenuationDownDB.map { String(format: "↓ %.1f dB", $0) } ?? "—",
                        secondary: stats.attenuationUpDB.map { String(format: "↑ %.1f dB", $0) } ?? "—",
                        tint: color(for: stats.attenuationHealth),
                        badge: stats.attenuationHealth
                    )
                }
            }
        }
        .padding(.vertical, 4)
    }

    private func vdslMetricBox(
        title: String,
        primary: String,
        secondary: String,
        tint: Color,
        badge: LineHealthLevel? = nil
    ) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(LocalizedStringKey(title))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 2)
                if let badge = badge, badge != .unknown {
                    Circle()
                        .fill(color(for: badge))
                        .frame(width: 8, height: 8)
                }
            }
            Text(primary)
                .font(.subheadline.weight(.bold).monospacedDigit())
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .ltrTechnical()
            Text(secondary)
                .font(.caption.monospacedDigit())
                .foregroundStyle(tint)
                .lineLimit(1)
                .ltrTechnical()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(.tertiarySystemGroupedBackground))
        )
    }

    // MARK: - Monthly Data Card

    private var monthlyDataCard: some View {
        let barColor: Color = {
            if dataTracker.progressFraction >= 0.9 { return .red }
            if dataTracker.progressFraction >= 0.75 { return .orange }
            return .blue
        }()

        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(String(format: "%.2f GB", dataTracker.totalUsedGB))
                        .font(.title2.weight(.bold).monospacedDigit())
                        .ltrTechnical()
                    Text(String(format: "of %.0f GB monthly quota (%d%%)", dataTracker.monthlyQuotaGB, dataTracker.percentUsed))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text(String(format: "%.2f GB", dataTracker.remainingGB))
                        .font(.headline.weight(.semibold).monospacedDigit())
                        .foregroundStyle(barColor)
                        .ltrTechnical()
                    Text("Remaining")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            ProgressView(value: dataTracker.progressFraction)
                .tint(barColor)
                .scaleEffect(x: 1, y: 1.6, anchor: .center)

            HStack {
                Label("Down: \(MonthlyDataTrackerStore.formatBytes(dataTracker.accumulatedDownBytes))", systemImage: "arrow.down.circle.fill")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.blue)
                Spacer()
                Label("Up: \(MonthlyDataTrackerStore.formatBytes(dataTracker.accumulatedUpBytes))", systemImage: "arrow.up.circle.fill")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.purple)
            }

            HStack(spacing: 10) {
                Button {
                    Task {
                        await dashboardViewModel.refreshVDSLAndTraffic(dataTracker: dataTracker)
                    }
                } label: {
                    Label("Sync Router", systemImage: "arrow.clockwise")
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button(role: .destructive) {
                    showResetCycleAlert = true
                } label: {
                    Label("Reset Cycle", systemImage: "arrow.counterclockwise")
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .padding(.vertical, 4)
    }

    // MARK: - Ping & Jitter Monitor Card

    private var pingMonitorCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let summary = dashboardViewModel.pingSummary {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: pingSeverityIcon(summary.diagnosisSeverity))
                        .foregroundStyle(pingSeverityColor(summary.diagnosisSeverity))
                        .font(.title3)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(LocalizedStringKey(summary.diagnosisTitle))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(pingSeverityColor(summary.diagnosisSeverity))
                        Text(LocalizedStringKey(summary.diagnosisDetail))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(pingSeverityColor(summary.diagnosisSeverity).opacity(0.10))
                )

                HStack(spacing: 8) {
                    pingTargetChip(summary.localRouter)
                    pingTargetChip(summary.externalPrimary)
                    pingTargetChip(summary.externalSecondary)
                }
            } else {
                Text("Run a concurrent latency & jitter test to check whether lag is on your local Wi-Fi or your ISP line.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Button {
                Task {
                    await dashboardViewModel.runPingMonitor(routerHost: authViewModel.activeRouterIP)
                }
            } label: {
                HStack(spacing: 8) {
                    Spacer()
                    if dashboardViewModel.isRunningPing {
                        ProgressView()
                            .controlSize(.small)
                        Text("Testing Router & External Ping...")
                            .font(.subheadline.weight(.semibold))
                    } else {
                        Image(systemName: "waveform.path.ecg")
                        Text(dashboardViewModel.pingSummary == nil ? "Run Ping & Jitter Test" : "Re-test Ping & Jitter")
                            .font(.subheadline.weight(.semibold))
                    }
                    Spacer()
                }
                .padding(.vertical, 4)
            }
            .buttonStyle(.borderedProminent)
            .disabled(dashboardViewModel.isRunningPing)
        }
        .padding(.vertical, 4)
    }

    private func pingTargetChip(_ target: PingTargetResult) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(LocalizedStringKey(target.label))
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Text(target.host)
                .font(.caption2.monospaced())
                .foregroundStyle(.tertiary)
                .lineLimit(1)
                .ltrTechnical()
            if let avg = target.avgMs {
                Text(String(format: "%.1f ms", avg))
                    .font(.subheadline.weight(.bold).monospacedDigit())
                    .foregroundStyle(avg < 40 ? .green : (avg < 100 ? .orange : .red))
                    .ltrTechnical()
                Text(String(format: "Jitter %.1f ms", target.jitterMs ?? 0))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .ltrTechnical()
            } else {
                Text("Timeout")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.red)
                Text("100% loss")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(8)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(.tertiarySystemGroupedBackground))
        )
    }

    private var quotaEditorSheet: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Monthly Quota (GB)", text: $quotaInputText)
                        .keyboardType(.numberPad)
                } header: {
                    Text("Monthly Quota (GB)")
                } footer: {
                    Text("Common Egypt WE Home Internet plans: 140 GB, 200 GB, 250 GB, 400 GB, 600 GB, 1000 GB.")
                }

                Section("Quick Presets") {
                    HStack(spacing: 8) {
                        ForEach([140, 200, 250, 400, 600], id: \.self) { gb in
                            Button("\(gb)") {
                                quotaInputText = "\(gb)"
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                }
            }
            .navigationTitle("Set Monthly Quota")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { showQuotaSheet = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        if let val = Double(quotaInputText.trimmingCharacters(in: .whitespacesAndNewlines)), val >= 1 {
                            dataTracker.setQuotaGB(val)
                        }
                        showQuotaSheet = false
                    }
                    .disabled((Double(quotaInputText) ?? 0) < 1)
                }
            }
        }
        .presentationDetents([.medium])
    }

    // MARK: - Styling Helpers

    private func color(for level: LineHealthLevel) -> Color {
        switch level {
        case .good: return .green
        case .fair: return .orange
        case .poor: return .red
        case .unknown: return .secondary
        }
    }

    private func healthBadge(_ level: LineHealthLevel) -> some View {
        BadgePill(
            text: level.title,
            systemImage: level == .good ? "checkmark.circle.fill" : (level == .fair ? "exclamationmark.circle.fill" : (level == .poor ? "xmark.octagon.fill" : "questionmark.circle")),
            tint: color(for: level)
        )
    }

    private func pingSeverityColor(_ severity: PingDiagnosticsSummary.DiagnosisSeverity) -> Color {
        switch severity {
        case .good: return .green
        case .warning: return .orange
        case .critical: return .red
        }
    }

    private func pingSeverityIcon(_ severity: PingDiagnosticsSummary.DiagnosisSeverity) -> String {
        switch severity {
        case .good: return "checkmark.seal.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .critical: return "xmark.octagon.fill"
        }
    }
}
