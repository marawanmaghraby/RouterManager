import Foundation
import WidgetKit

/// Lightweight Codable snapshot shared between the Main App and the WidgetKit Extension.
struct RouterWidgetSnapshot: Codable, Equatable, Sendable {
    var connectedDevicesCount: Int
    var totalDevicesCount: Int
    var blockedDevicesCount: Int
    var dnsProfileTitle: String
    var nextDNSStatus: String
    var nextDNSLastLinked: Date?
    var vdslDownstreamMbps: Double
    var vdslUpstreamMbps: Double
    var vdslHealthLabel: String
    var vdslHealthLevel: String // "good", "fair", "poor", "unknown"
    var primaryWoLPCName: String?
    var updatedAt: Date

    static let placeholder = RouterWidgetSnapshot(
        connectedDevicesCount: 6,
        totalDevicesCount: 10,
        blockedDevicesCount: 0,
        dnsProfileTitle: "AdGuard Family",
        nextDNSStatus: "Not Configured",
        nextDNSLastLinked: nil,
        vdslDownstreamMbps: 30.5,
        vdslUpstreamMbps: 5.2,
        vdslHealthLabel: "Good",
        vdslHealthLevel: "good",
        primaryWoLPCName: "My PC",
        updatedAt: Date()
    )

    static let empty = RouterWidgetSnapshot(
        connectedDevicesCount: 0,
        totalDevicesCount: 0,
        blockedDevicesCount: 0,
        dnsProfileTitle: "Not Synced",
        nextDNSStatus: "Not Linked",
        nextDNSLastLinked: nil,
        vdslDownstreamMbps: 0,
        vdslUpstreamMbps: 0,
        vdslHealthLabel: "Unknown",
        vdslHealthLevel: "unknown",
        primaryWoLPCName: nil,
        updatedAt: Date()
    )
}

enum WidgetSnapshotStore {
    private static let storageKey = "rm_widget_snapshot_v1"

    static func load() -> RouterWidgetSnapshot {
        guard let data = SharedAppStorage.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode(RouterWidgetSnapshot.self, from: data) else {
            return .empty
        }
        return decoded
    }

    static func save(_ snapshot: RouterWidgetSnapshot) {
        if let encoded = try? JSONEncoder().encode(snapshot) {
            SharedAppStorage.defaults.set(encoded, forKey: storageKey)
        }
        WidgetCenter.shared.reloadAllTimelines()
    }

    static func update(_ mutate: (inout RouterWidgetSnapshot) -> Void) {
        var current = load()
        mutate(&current)
        current.updatedAt = Date()
        save(current)
    }
}
