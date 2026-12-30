import Foundation
import Combine

/// Persists cumulative monthly Download & Upload data usage locally so router reboots or power outages
/// never reset the monthly quota tracker.
@MainActor
final class MonthlyDataTrackerStore: ObservableObject {
    private static let quotaGBKey = "rm_data_tracker_quota_gb_v1"
    private static let accumulatedDownKey = "rm_data_tracker_acc_down_v1"
    private static let accumulatedUpKey = "rm_data_tracker_acc_up_v1"
    private static let lastRouterDownKey = "rm_data_tracker_last_router_down_v1"
    private static let lastRouterUpKey = "rm_data_tracker_last_router_up_v1"
    private static let hasBaselineKey = "rm_data_tracker_has_baseline_v1"
    private static let cycleStartKey = "rm_data_tracker_cycle_start_v1"
    private static let lastSyncKey = "rm_data_tracker_last_sync_v1"

    @Published var monthlyQuotaGB: Double = 250.0 {
        didSet {
            guard isLoaded else { return }
            let clamped = max(1.0, monthlyQuotaGB)
            if clamped != monthlyQuotaGB {
                monthlyQuotaGB = clamped
                return
            }
            SharedAppStorage.defaults.set(clamped, forKey: Self.quotaGBKey)
        }
    }

    @Published private(set) var accumulatedDownBytes: UInt64 = 0
    @Published private(set) var accumulatedUpBytes: UInt64 = 0
    @Published private(set) var lastRouterDownBytes: UInt64 = 0
    @Published private(set) var lastRouterUpBytes: UInt64 = 0
    @Published private(set) var hasRouterSample: Bool = false
    @Published private(set) var cycleStartDate: Date = Date()
    @Published private(set) var lastSyncedAt: Date?

    private var isLoaded = false

    init() {
        load()
        isLoaded = true
    }

    var totalUsedBytes: UInt64 {
        accumulatedDownBytes &+ accumulatedUpBytes
    }

    var totalUsedGB: Double {
        Double(totalUsedBytes) / 1_073_741_824.0
    }

    var downloadGB: Double {
        Double(accumulatedDownBytes) / 1_073_741_824.0
    }

    var uploadGB: Double {
        Double(accumulatedUpBytes) / 1_073_741_824.0
    }

    var remainingGB: Double {
        max(0, monthlyQuotaGB - totalUsedGB)
    }

    var progressFraction: Double {
        guard monthlyQuotaGB > 0 else { return 0 }
        return min(1.0, totalUsedGB / monthlyQuotaGB)
    }

    var percentUsed: Int {
        Int((progressFraction * 100.0).rounded())
    }

    /// Incorporates fresh router byte counters without losing usage across router restarts or power outages.
    func ingestRouterCounters(downBytes: UInt64, upBytes: UInt64) {
        if !hasRouterSample {
            // First reading of a fresh cycle: include current session traffic so tracker isn't stuck at 0
            accumulatedDownBytes = downBytes
            accumulatedUpBytes = upBytes
            lastRouterDownBytes = downBytes
            lastRouterUpBytes = upBytes
            hasRouterSample = true
        } else {
            let downDelta: UInt64 = (downBytes >= lastRouterDownBytes)
                ? (downBytes - lastRouterDownBytes)
                : downBytes // Router rebooted or 32-bit counter wrapped
            let upDelta: UInt64 = (upBytes >= lastRouterUpBytes)
                ? (upBytes - lastRouterUpBytes)
                : upBytes

            accumulatedDownBytes = accumulatedDownBytes &+ downDelta
            accumulatedUpBytes = accumulatedUpBytes &+ upDelta
            lastRouterDownBytes = downBytes
            lastRouterUpBytes = upBytes
        }

        lastSyncedAt = Date()
        persist()
    }

    func setQuotaGB(_ quota: Double) {
        monthlyQuotaGB = max(1.0, quota)
    }

    /// Manually resets the billing cycle to 0 GB while keeping the current router counters as the new baseline.
    func resetCycle() {
        accumulatedDownBytes = 0
        accumulatedUpBytes = 0
        cycleStartDate = Date()
        // Keep lastRouterDownBytes / lastRouterUpBytes so only NEW traffic after reset counts!
        persist()
    }

    nonisolated static func formatBytes(_ bytes: UInt64) -> String {
        let gb = Double(bytes) / 1_073_741_824.0
        if gb >= 1.0 {
            return String(format: "%.2f GB", gb)
        }
        let mb = Double(bytes) / 1_048_576.0
        return String(format: "%.1f MB", mb)
    }

    private func load() {
        let savedQuota = SharedAppStorage.double(forKey: Self.quotaGBKey)
        monthlyQuotaGB = savedQuota >= 1.0 ? savedQuota : 250.0

        accumulatedDownBytes = readUInt64(forKey: Self.accumulatedDownKey)
        accumulatedUpBytes = readUInt64(forKey: Self.accumulatedUpKey)
        lastRouterDownBytes = readUInt64(forKey: Self.lastRouterDownKey)
        lastRouterUpBytes = readUInt64(forKey: Self.lastRouterUpKey)
        hasRouterSample = SharedAppStorage.bool(forKey: Self.hasBaselineKey, defaultValue: false)

        let cycleTS = SharedAppStorage.double(forKey: Self.cycleStartKey)
        cycleStartDate = cycleTS > 0 ? Date(timeIntervalSince1970: cycleTS) : Date()

        let syncTS = SharedAppStorage.double(forKey: Self.lastSyncKey)
        lastSyncedAt = syncTS > 0 ? Date(timeIntervalSince1970: syncTS) : nil
    }

    private func persist() {
        let store = SharedAppStorage.defaults
        store.set(monthlyQuotaGB, forKey: Self.quotaGBKey)
        store.set(String(accumulatedDownBytes), forKey: Self.accumulatedDownKey)
        store.set(String(accumulatedUpBytes), forKey: Self.accumulatedUpKey)
        store.set(String(lastRouterDownBytes), forKey: Self.lastRouterDownKey)
        store.set(String(lastRouterUpBytes), forKey: Self.lastRouterUpKey)
        store.set(hasRouterSample, forKey: Self.hasBaselineKey)
        store.set(cycleStartDate.timeIntervalSince1970, forKey: Self.cycleStartKey)
        if let sync = lastSyncedAt {
            store.set(sync.timeIntervalSince1970, forKey: Self.lastSyncKey)
        }
    }

    private func readUInt64(forKey key: String) -> UInt64 {
        if let str = SharedAppStorage.string(forKey: key), let val = UInt64(str) {
            return val
        }
        return 0
    }
}
