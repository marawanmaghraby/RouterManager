import SwiftUI
import UIKit

struct RouterStatusDashboardView: View {
    @EnvironmentObject private var authViewModel: AuthViewModel
    @EnvironmentObject private var dashboardViewModel: RouterDashboardViewModel
    @EnvironmentObject private var wolStore: WakeOnLANStore

    @State private var showRebootAlert: Bool = false
    @State private var showPPPoEAlert: Bool = false
    @State private var showVDSLDiagnostics: Bool = false
    @State private var showRawDSLSheet: Bool = false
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

                // 2. Ping & Jitter Monitor
                Section {
                    pingMonitorCard
                } header: {
                    Text("Ping & Jitter Monitor")
                } footer: {
                    Text("Compares Local Router (\(authViewModel.activeRouterIP)) vs External Servers (1.1.1.1 & 8.8.8.8) to isolate Wi-Fi lag from ISP lag.")
                }

                // 3. Quick Maintenance Actions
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
                                        Text(LocalizedStringKey(option.subtitle))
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

                // 4. Tools: Wake-on-LAN & Router System Logs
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

                // 5. Line & Maintenance Diagnostics (with Last DSL Response)
                Section {
                    DisclosureGroup("Line & Maintenance Diagnostics", isExpanded: $showVDSLDiagnostics) {
                        LabeledContent("VDSL Endpoint") {
                            Text(dashboardViewModel.diagnostics.vdslEndpoint)
                                .font(.caption.monospaced())
                                .ltrTechnical()
                        }

                        if !dashboardViewModel.diagnostics.vdslGetRaw.isEmpty {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Last DSL Response")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                Text(dashboardViewModel.diagnostics.vdslGetRaw)
                                    .font(.caption2.monospaced())
                                    .textSelection(.enabled)
                                    .lineLimit(12)
                                    .ltrTechnical()
                            }
                            .padding(.vertical, 2)
                        }

                        if !dashboardViewModel.diagnostics.maintenanceRaw.isEmpty {
                            Text(dashboardViewModel.diagnostics.maintenanceRaw)
                                .font(.caption2.monospaced())
                                .textSelection(.enabled)
                                .ltrTechnical()
                        }

                        Button {
                            showRawDSLSheet = true
                        } label: {
                            Label("View Last DSL Response", systemImage: "doc.text.magnifyingglass")
                        }

                        Button {
                            UIPasteboard.general.string = combinedLineDebugText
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
                await dashboardViewModel.refreshVDSLStats()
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
                            await dashboardViewModel.refreshVDSLStats()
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
                    await dashboardViewModel.refreshVDSLStats()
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
            .sheet(isPresented: $showingSettingsSheet) {
                AppSettingsSheet()
            }
            .sheet(isPresented: $showRawDSLSheet) {
                DSLResponseDebugSheet(debugText: combinedLineDebugText)
            }
        }
    }

    private var combinedLineDebugText: String {
        let d = dashboardViewModel.diagnostics
        return [
            "VDSL Endpoint: \(d.vdslEndpoint)",
            "Last DSL Response:\n\(d.vdslGetRaw.isEmpty ? "No DSL response captured yet. Pull to refresh." : d.vdslGetRaw)",
            "Maintenance:\n\(d.maintenanceRaw.isEmpty ? "N/A" : d.maintenanceRaw)"
        ].joined(separator: "\n\n")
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
                        primary: stats.maxDownMbps.map { String(format: "↓ %.1f Mbps", $0) } ?? "—",
                        secondary: stats.maxUpMbps.map { String(format: "↑ %.1f Mbps", $0) } ?? "—",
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

    // MARK: - Styling Helpers

    private func color(for level: LineHealthLevel) -> Color {
        switch level {
        case .good: return .green
        case .fair: return .orange
        case .poor: return .red
        case .connected: return .blue
        case .unknown: return .secondary
        }
    }

    private func healthBadge(_ level: LineHealthLevel) -> some View {
        let icon: String
        switch level {
        case .good: icon = "checkmark.circle.fill"
        case .fair: icon = "exclamationmark.circle.fill"
        case .poor: icon = "xmark.octagon.fill"
        case .connected: icon = "arrow.up.circle.fill"
        case .unknown: icon = "questionmark.circle"
        }
        return BadgePill(
            text: level.title,
            systemImage: icon,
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

// MARK: - Last DSL Response Debug Info Sheet

private struct DSLResponseDebugSheet: View {
    let debugText: String

    @Environment(\.dismiss) private var dismiss
    @State private var copied = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Raw JSON returned by the router's DSL endpoint for field inspection.")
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
            .navigationTitle("Last DSL Response")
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
