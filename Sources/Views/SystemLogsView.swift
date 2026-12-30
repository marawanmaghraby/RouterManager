import SwiftUI
import UIKit

struct SystemLogsView: View {
    @EnvironmentObject private var dashboardViewModel: RouterDashboardViewModel

    @State private var selectedCategory: RouterLogCategory = .all
    @State private var searchText: String = ""
    @State private var copiedLogs: Bool = false

    private var filteredLogs: [RouterLogEntry] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return dashboardViewModel.systemLogs.filter { entry in
            if selectedCategory != .all && entry.category != selectedCategory {
                return false
            }
            if query.isEmpty { return true }
            return entry.message.lowercased().contains(query)
                || entry.timestamp.lowercased().contains(query)
                || entry.level.lowercased().contains(query)
        }
    }

    var body: some View {
        List {
            Section {
                Picker("Log Category", selection: $selectedCategory) {
                    ForEach(RouterLogCategory.allCases) { category in
                        Text(category.rawValue).tag(category)
                    }
                }
                .pickerStyle(.segmented)
                .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
                .listRowBackground(Color.clear)
            }

            if let err = dashboardViewModel.logsError {
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Label("Could not load system logs", systemImage: "exclamationmark.triangle.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.red)
                        Text(err)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                }
            }

            Section {
                if dashboardViewModel.isLoadingLogs && dashboardViewModel.systemLogs.isEmpty {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Fetching Huawei HG630 V2 logs...")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 20)
                } else if filteredLogs.isEmpty {
                    EmptyStateView(
                        systemImage: "doc.text",
                        title: "No Matching Log Entries",
                        message: "Pull down to refresh logs from the router or switch the category filter to All.",
                        actionTitle: "Refresh Logs"
                    ) {
                        Task { await dashboardViewModel.refreshSystemLogs() }
                    }
                    .listRowBackground(Color.clear)
                } else {
                    ForEach(filteredLogs) { entry in
                        VStack(alignment: .leading, spacing: 5) {
                            HStack(spacing: 6) {
                                BadgePill(
                                    text: entry.level,
                                    tint: color(forLevel: entry.level)
                                )
                                if entry.category != .all {
                                    BadgePill(
                                        text: entry.category == .wanDisconnect ? "WAN" : "Security",
                                        tint: entry.category == .wanDisconnect ? .orange : .purple
                                    )
                                }
                                Spacer()
                                if !entry.timestamp.isEmpty {
                                    Text(entry.timestamp)
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                            }

                            Text(entry.message)
                                .font(.caption.monospaced())
                                .foregroundStyle(.primary)
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.vertical, 3)
                    }
                }
            } header: {
                Text("Entries (\(filteredLogs.count)) • \(dashboardViewModel.diagnostics.logsEndpoint)")
            }
        }
        .listStyle(.insetGrouped)
        .searchable(text: $searchText, prompt: "Filter log messages")
        .refreshable {
            await dashboardViewModel.refreshSystemLogs()
        }
        .navigationTitle("System Logs")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .navigationBarTrailing) {
                Button {
                    let dump = filteredLogs.map { "[\($0.timestamp)] [\($0.level)] \($0.message)" }.joined(separator: "\n")
                    UIPasteboard.general.string = dump.isEmpty ? dashboardViewModel.diagnostics.logsRaw : dump
                    copiedLogs = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                        copiedLogs = false
                    }
                } label: {
                    Image(systemName: copiedLogs ? "checkmark" : "doc.on.doc")
                }

                Button {
                    Task { await dashboardViewModel.refreshSystemLogs() }
                } label: {
                    if dashboardViewModel.isLoadingLogs {
                        ProgressView()
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                }
                .disabled(dashboardViewModel.isLoadingLogs)
            }
        }
        .task {
            if dashboardViewModel.systemLogs.isEmpty {
                await dashboardViewModel.refreshSystemLogs()
            }
        }
    }

    private func color(forLevel level: String) -> Color {
        let lower = level.lowercased()
        if lower.contains("err") || lower.contains("crit") { return .red }
        if lower.contains("warn") { return .orange }
        return .blue
    }
}
