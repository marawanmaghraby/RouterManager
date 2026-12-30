import WidgetKit
import SwiftUI
import UIKit
import AppIntents

// MARK: - Timeline Entry & Provider

struct RouterStatusEntry: TimelineEntry {
    let date: Date
    let snapshot: RouterWidgetSnapshot
}

struct RouterStatusProvider: TimelineProvider {
    func placeholder(in context: Context) -> RouterStatusEntry {
        RouterStatusEntry(date: Date(), snapshot: .placeholder)
    }

    func getSnapshot(in context: Context, completion: @escaping (RouterStatusEntry) -> Void) {
        let snap = context.isPreview ? .placeholder : WidgetSnapshotStore.load()
        completion(RouterStatusEntry(date: Date(), snapshot: snap))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<RouterStatusEntry>) -> Void) {
        let snap = WidgetSnapshotStore.load()
        let entry = RouterStatusEntry(date: Date(), snapshot: snap)
        let nextUpdate = Calendar.current.date(byAdding: .minute, value: 15, to: Date()) ?? Date().addingTimeInterval(900)
        completion(Timeline(entries: [entry], policy: .after(nextUpdate)))
    }
}

// MARK: - Widget View (Small & Medium, iOS 16+ Compatible with iOS 17+ Interactive Buttons)

struct RouterStatusWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: RouterStatusEntry

    private var healthColor: Color {
        switch entry.snapshot.vdslHealthLevel {
        case "good": return .green
        case "fair": return .orange
        case "poor": return .red
        case "connected": return .blue
        default: return .secondary
        }
    }

    var body: some View {
        Group {
            if family == .systemSmall {
                smallLayout
            } else {
                mediumLayout
            }
        }
        .routerWidgetBackground()
    }

    private var smallLayout: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: "wifi.router.fill")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.blue)
                Text("HG630 V2")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.secondary)
                Spacer()
                Circle()
                    .fill(healthColor)
                    .frame(width: 8, height: 8)
            }

            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text("\(entry.snapshot.connectedDevicesCount)")
                    .font(.title.weight(.bold).monospacedDigit())
                Text("Online")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text("DNS: \(entry.snapshot.dnsProfileTitle)")
                    .font(.caption2.weight(.semibold))
                    .lineLimit(1)
                Text("Line: \(entry.snapshot.vdslHealthLabel)")
                    .font(.caption2)
                    .foregroundStyle(healthColor)
                    .lineLimit(1)
            }

            Spacer(minLength: 0)

            quickLinkButton(compact: true)
        }
        .padding(12)
    }

    private var mediumLayout: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: "wifi.router.fill")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.blue)
                    Text("Huawei HG630 V2")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("\(entry.snapshot.connectedDevicesCount)")
                            .font(.title2.weight(.bold).monospacedDigit())
                        Text("Devices")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }

                    Divider().frame(height: 28)

                    VStack(alignment: .leading, spacing: 1) {
                        Text(entry.snapshot.vdslDownstreamMbps > 0 ? String(format: "%.1fM", entry.snapshot.vdslDownstreamMbps) : entry.snapshot.vdslHealthLabel)
                            .font(.title3.weight(.bold).monospacedDigit())
                            .foregroundStyle(healthColor)
                        Text("VDSL • \(entry.snapshot.vdslHealthLabel)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 0)

                VStack(alignment: .leading, spacing: 2) {
                    Text("DNS: \(entry.snapshot.dnsProfileTitle)")
                        .font(.caption2.weight(.semibold))
                        .lineLimit(1)
                    Text(entry.snapshot.nextDNSStatus)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            VStack(spacing: 8) {
                quickLinkButton(compact: false)
                quickWakeButton
            }
            .frame(width: 118)
        }
        .padding(14)
    }

    @ViewBuilder
    private func quickLinkButton(compact: Bool) -> some View {
        if #available(iOS 17.0, *) {
            Button(intent: LinkNextDNSIPIntent()) {
                Label(compact ? "Link IP" : "Link IP Now", systemImage: "link")
                    .font(.caption2.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .tint(.purple)
        } else {
            HStack(spacing: 4) {
                Image(systemName: "link")
                Text(compact ? "Link IP" : "Link IP Now")
            }
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.purple))
        }
    }

    @ViewBuilder
    private var quickWakeButton: some View {
        let label = entry.snapshot.primaryWoLPCName ?? "Wake PC"
        if #available(iOS 17.0, *) {
            Button(intent: WakePCIntent()) {
                Label(label, systemImage: "power")
                    .font(.caption2.weight(.semibold))
                    .lineLimit(1)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .tint(.orange)
        } else {
            HStack(spacing: 4) {
                Image(systemName: "power")
                Text(label).lineLimit(1)
            }
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.orange))
        }
    }
}

private extension View {
    @ViewBuilder
    func routerWidgetBackground() -> some View {
        if #available(iOS 17.0, *) {
            self.containerBackground(.fill.tertiary, for: .widget)
        } else {
            self.background(Color(.secondarySystemBackground))
        }
    }
}

// MARK: - Widget & Bundle Entry Point

struct RouterStatusWidget: Widget {
    let kind: String = "RouterStatusWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: RouterStatusProvider()) { entry in
            RouterStatusWidgetView(entry: entry)
        }
        .configurationDisplayName("Router Status")
        .description("View connected devices, DNS/NextDNS status, VDSL line health, and trigger Link IP Now or Wake PC.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

@main
struct RouterManagerWidgetBundle: WidgetBundle {
    var body: some Widget {
        RouterStatusWidget()
    }
}
