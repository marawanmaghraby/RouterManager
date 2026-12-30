import Foundation
import Combine

enum DeviceStatusFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case online = "Online"
    case offline = "Offline"

    var id: String { rawValue }
}

struct StatusBanner: Identifiable, Equatable {
    enum Style {
        case success
        case error
        case warning
    }

    let id = UUID()
    let message: String
    let style: Style
}

@MainActor
final class RouterDashboardViewModel: ObservableObject {
    @Published var devices: [RouterDevice] = []
    @Published var wlanFilters: [SSIDSlot: WLANFilterConfig] = [
        .ssid1: .empty(for: .ssid1),
        .ssid2: .empty(for: .ssid2)
    ]
    @Published var wlanBasicConfigs: [SSIDSlot: WLANBasicConfig] = [
        .ssid1: .empty(for: .ssid1),
        .ssid2: .empty(for: .ssid2)
    ]
    @Published var selectedSSID: SSIDSlot = .ssid1
    @Published var searchText: String = ""
    @Published var statusFilter: DeviceStatusFilter = .all

    @Published var isLoading: Bool = false
    @Published var isUpdatingFilter: Bool = false
    @Published var isLoadingWiFiSettings: Bool = false
    @Published var isSavingWiFiSettings: Bool = false
    @Published var isLoadingDNS: Bool = false
    @Published var isApplyingDNS: Bool = false
    @Published var isLoadingVDSL: Bool = false
    @Published var isRunningPing: Bool = false
    @Published var isRunningMaintenance: Bool = false
    @Published var maintenanceActionLabel: String = ""
    @Published var isLoadingLeases: Bool = false
    @Published var isSavingLease: Bool = false
    @Published var isLoadingLogs: Bool = false
    @Published var busyDeviceMACs: Set<String> = []
    @Published var errorMessage: String?
    @Published var wifiSettingsError: String?
    @Published var dnsError: String?
    @Published var vdslError: String?
    @Published var logsError: String?
    @Published var banner: StatusBanner?
    @Published var lastUpdated: Date?
    @Published var wifiSettingsLoaded: Bool = false
    @Published var dnsLoaded: Bool = false
    @Published var vdslLoaded: Bool = false
    @Published var dnsConfig: RouterDNSConfig = .empty
    @Published var vdslStats: VDSLLineStats = .empty
    @Published var pingSummary: PingDiagnosticsSummary?
    @Published var dhcpLeases: [DHCPStaticLease] = []
    @Published var systemLogs: [RouterLogEntry] = []
    @Published var diagnostics: RouterDiagnostics = .empty

    let api: HuaweiRouterAPI
    var onSessionExpired: (() -> Void)?
    weak var dismissedDevicesStore: DismissedDevicesStore?

    private var bannerDismissTask: Task<Void, Never>?

    init(api: HuaweiRouterAPI) {
        self.api = api
    }

    // MARK: - Computed Summaries

    var onlineCount: Int {
        devices.filter { $0.isActive }.count
    }

    var offlineCount: Int {
        devices.filter { !$0.isActive }.count
    }

    func visibleDevices(excluding dismissedStore: DismissedDevicesStore?) -> [RouterDevice] {
        guard let store = dismissedStore else { return devices }
        return devices.filter { device in
            // Smart Re-appear Rule: Online devices are NEVER hidden
            if device.isActive { return true }
            if device.macAddress.isEmpty { return true }
            return !store.isDismissed(device.macAddress)
        }
    }

    func visibleOfflineCount(excluding dismissedStore: DismissedDevicesStore?) -> Int {
        visibleDevices(excluding: dismissedStore).filter { !$0.isActive }.count
    }

    var blockedDevicesCount: Int {
        let deviceBlocked = devices.filter { isDeviceBlocked($0) }.count
        let activeBlacklistCount = currentFilterConfig.activeBlockedFilters.count
        return max(deviceBlocked, activeBlacklistCount)
    }

    /// Total number of actively blocked MAC addresses (0 when MAC filtering is disabled or in Whitelist mode).
    var blockedTabBadgeCount: Int {
        currentFilterConfig.activeBlockedFilters.count
    }

    var currentFilterConfig: WLANFilterConfig {
        wlanFilters[selectedSSID] ?? .empty(for: selectedSSID)
    }

    func filterConfig(for slot: SSIDSlot) -> WLANFilterConfig {
        wlanFilters[slot] ?? .empty(for: slot)
    }

    func basicConfig(for slot: SSIDSlot) -> WLANBasicConfig {
        wlanBasicConfigs[slot] ?? .empty(for: slot)
    }

    func filteredDevices(
        using nicknameStore: NicknameStore,
        excluding dismissedStore: DismissedDevicesStore? = nil
    ) -> [RouterDevice] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let baseDevices = visibleDevices(excluding: dismissedStore ?? dismissedDevicesStore)

        return baseDevices.filter { device in
            switch statusFilter {
            case .all:
                break
            case .online:
                if !device.isActive { return false }
            case .offline:
                if device.isActive { return false }
            }

            guard !query.isEmpty else { return true }

            let nickname = nicknameStore.nickname(for: device.macAddress)?.lowercased() ?? ""
            let host = device.hostName.lowercased()
            let ip = device.ipAddress.lowercased()
            let mac = device.macAddress.lowercased()
            let vendor = device.vendorName?.lowercased() ?? ""
            let connection = device.connectionType.displayName.lowercased()
            let privateTag = device.isPrivateMAC ? "private mac randomized" : ""

            return nickname.contains(query)
                || host.contains(query)
                || ip.contains(query)
                || mac.contains(query)
                || vendor.contains(query)
                || connection.contains(query)
                || privateTag.contains(query)
        }
    }

    // MARK: - Offline Device Removal & Clearing

    func removeOfflineDevice(_ device: RouterDevice, dismissedStore: DismissedDevicesStore) {
        guard !device.isActive else { return }
        if !device.macAddress.isEmpty {
            dismissedStore.dismiss(macAddress: device.macAddress)
        }
        devices.removeAll { $0.id == device.id || (!device.macAddress.isEmpty && $0.macAddress.caseInsensitiveCompare(device.macAddress) == .orderedSame && !$0.isActive) }
        showBanner("Removed offline device.", style: .success)
    }

    @discardableResult
    func clearOfflineDevices(
        keepSavedAndPinned: Bool,
        nicknameStore: NicknameStore,
        dismissedStore: DismissedDevicesStore
    ) -> Int {
        let candidates = visibleDevices(excluding: dismissedStore).filter { device in
            guard !device.isActive else { return false }
            if keepSavedAndPinned && !device.macAddress.isEmpty {
                let isSaved = nicknameStore.hasNickname(for: device.macAddress)
                let isPinned = staticLease(forMAC: device.macAddress) != nil
                if isSaved || isPinned {
                    return false
                }
            }
            return true
        }

        guard !candidates.isEmpty else { return 0 }

        let macsToDismiss = candidates.compactMap { $0.macAddress.isEmpty ? nil : $0.macAddress }
        dismissedStore.dismiss(macAddresses: macsToDismiss)

        let removedIDs = Set(candidates.map(\.id))
        devices.removeAll { removedIDs.contains($0.id) }
        showBanner("Cleared \(candidates.count) offline device\(candidates.count == 1 ? "" : "s").", style: .success)
        return candidates.count
    }

    /// Resolves which SSID slot applies to a device.
    /// If the device is offline and its MAC is actively blocked on SSID2 (and not SSID1), targets SSID2.
    func targetSSID(for device: RouterDevice) -> SSIDSlot {
        if device.connectionType == .wifiSSID2 {
            return .ssid2
        }
        if device.connectionType == .wifiSSID1 {
            return .ssid1
        }
        if !device.macAddress.isEmpty {
            let blockedOnSSID1 = filterConfig(for: .ssid1).isActivelyBlocked(mac: device.macAddress)
            let blockedOnSSID2 = filterConfig(for: .ssid2).isActivelyBlocked(mac: device.macAddress)
            if blockedOnSSID2 && !blockedOnSSID1 {
                return .ssid2
            }
        }
        return .ssid1
    }

    /// A device is ONLY considered blocked when `MACAddressControlEnabled == true`:
    /// - Blacklist (`MacFilterPolicy == 0`): blocked iff its MAC is in `MACAddresses`/`MacFilters`.
    /// - Whitelist (`MacFilterPolicy == 1`): blocked iff its MAC is NOT in the whitelist.
    /// - Disabled (`MACAddressControlEnabled == false`): NEVER blocked (even if router retained stale MACs).
    func isDeviceBlocked(_ device: RouterDevice) -> Bool {
        guard !device.macAddress.isEmpty else { return false }
        let slot = targetSSID(for: device)
        let config = filterConfig(for: slot)

        guard config.macAddressControlEnabled else {
            return false
        }

        switch config.mode {
        case .allowAll:
            return false
        case .blacklist:
            return config.contains(mac: device.macAddress)
        case .whitelist:
            return !config.contains(mac: device.macAddress)
        }
    }

    func deviceMatching(mac: String) -> RouterDevice? {
        let normalized = MACAddressAnalyzer.normalize(mac) ?? mac.uppercased()
        return devices.first { $0.macAddress.caseInsensitiveCompare(normalized) == .orderedSame }
    }

    /// Online devices without a saved custom nickname and not currently blocked (Unknown Devices Radar).
    func unknownConnectedDevices(using nicknameStore: NicknameStore) -> [RouterDevice] {
        devices.filter { device in
            device.isActive
                && !device.macAddress.isEmpty
                && !nicknameStore.hasNickname(for: device.macAddress)
                && !isDeviceBlocked(device)
        }
    }

    func staticLease(forMAC mac: String) -> DHCPStaticLease? {
        let normalized = MACAddressAnalyzer.normalize(mac) ?? mac.uppercased()
        return dhcpLeases.first { $0.macAddress.caseInsensitiveCompare(normalized) == .orderedSame }
    }

    // MARK: - Data Loading

    func loadInitialDataIfNeeded(dataTracker: MonthlyDataTrackerStore? = nil) async {
        if devices.isEmpty && lastUpdated == nil {
            await refreshAll(dataTracker: dataTracker)
        }
    }

    func refreshAll(dataTracker: MonthlyDataTrackerStore? = nil) async {
        isLoading = true
        errorMessage = nil

        do {
            // Sequential requests avoid SessionID_R3 race conditions on Huawei HG630 V2 during auto re-auth
            let newDevices = try await api.fetchConnectedDevices()
            let newFilters = try await api.fetchWLANFilterConfigs()
            // Smart Re-appear Rule: un-dismiss any device that came back Online
            dismissedDevicesStore?.unDismissOnlineDevices(newDevices)
            devices = newDevices
            wlanFilters = newFilters
            lastUpdated = Date()

            // Preload Wi-Fi basic settings opportunistically
            do {
                let basic = try await api.fetchWLANBasicConfigs()
                wlanBasicConfigs = basic
                wifiSettingsLoaded = true
                wifiSettingsError = nil
            } catch let basicError as RouterError {
                if basicError != .sessionExpired {
                    wifiSettingsError = basicError.localizedDescription
                }
            } catch {
                wifiSettingsError = error.localizedDescription
            }

            // Preload LAN DHCP DNS settings opportunistically
            do {
                let dns = try await api.fetchDNSConfig()
                dnsConfig = dns
                dnsLoaded = true
                dnsError = nil
            } catch let dnsErr as RouterError {
                if dnsErr != .sessionExpired {
                    dnsError = dnsErr.localizedDescription
                }
            } catch {
                dnsError = error.localizedDescription
            }

            // Preload VDSL line stats & WAN traffic counters
            do {
                let stats = try await api.fetchVDSLLineStats()
                vdslStats = stats
                vdslLoaded = true
                vdslError = nil
                if let tracker = dataTracker {
                    if let rx = stats.rxBytes, let tx = stats.txBytes, (rx > 0 || tx > 0) {
                        tracker.ingestRouterCounters(downBytes: rx, upBytes: tx)
                    } else if let counters = try? await api.fetchWANTrafficCounters() {
                        tracker.ingestRouterCounters(downBytes: counters.downBytes, upBytes: counters.upBytes)
                    }
                }
            } catch let vdslErr as RouterError {
                if vdslErr != .sessionExpired {
                    vdslError = vdslErr.localizedDescription
                }
            } catch {
                vdslError = error.localizedDescription
            }

            // Preload DHCP static IP reservations
            if let leases = try? await api.fetchDHCPStaticLeases() {
                dhcpLeases = leases
            }
        } catch let routerError as RouterError {
            handle(routerError)
        } catch {
            errorMessage = error.localizedDescription
        }

        syncWidgetSnapshot()
        await syncDiagnostics()
        isLoading = false
    }

    func refreshFiltersOnly() async {
        isUpdatingFilter = true
        errorMessage = nil
        do {
            wlanFilters = try await api.fetchWLANFilterConfigs()
            lastUpdated = Date()
        } catch let routerError as RouterError {
            handle(routerError)
        } catch {
            errorMessage = error.localizedDescription
        }
        await syncDiagnostics()
        isUpdatingFilter = false
    }

    func refreshWiFiSettings() async {
        isLoadingWiFiSettings = true
        wifiSettingsError = nil

        do {
            wlanBasicConfigs = try await api.fetchWLANBasicConfigs()
            wifiSettingsLoaded = true
        } catch let routerError as RouterError {
            if routerError == .sessionExpired {
                onSessionExpired?()
            } else {
                wifiSettingsError = routerError.localizedDescription
            }
        } catch {
            wifiSettingsError = error.localizedDescription
        }

        await syncDiagnostics()
        isLoadingWiFiSettings = false
    }

    func refreshDNSConfig() async {
        isLoadingDNS = true
        dnsError = nil

        do {
            dnsConfig = try await api.fetchDNSConfig()
            dnsLoaded = true
        } catch let routerError as RouterError {
            if routerError == .sessionExpired {
                onSessionExpired?()
            } else {
                dnsError = routerError.localizedDescription
            }
        } catch {
            dnsError = error.localizedDescription
        }

        await syncDiagnostics()
        isLoadingDNS = false
    }

    // MARK: - Dedicated Direct Unblock (Handles Huawei Error 40108035)

    /// Removes ONLY the specified MAC address from `MacFilters`:
    /// - If 1+ MACs remain, keeps `MACAddressControlEnabled: true` and `MacFilterPolicy: 0` (Blacklist).
    /// - If removing this MAC empties `MacFilters` (`count == 0`), sets `MACAddressControlEnabled: false`
    ///   because Huawei HG630 V2 rejects `MACAddressControlEnabled: true` with an empty list (`error: 40108035`).
    func unblockMAC(_ macAddress: String, on slot: SSIDSlot) async {
        guard let normalizedMAC = MACAddressAnalyzer.normalize(macAddress) else {
            showBanner("Invalid MAC address format.", style: .error)
            return
        }

        busyDeviceMACs.insert(normalizedMAC)
        defer { busyDeviceMACs.remove(normalizedMAC) }

        var config = filterConfig(for: slot)
        config.macFilters.removeAll { $0.macAddress.caseInsensitiveCompare(normalizedMAC) == .orderedSame }
        config.macFilterPolicy = 0
        let clearedLastEntry = config.macFilters.isEmpty
        config.macAddressControlEnabled = !clearedLastEntry

        do {
            try await api.updateWLANFilter(config)
            await api.setRecentlyUnblockedMAC(normalizedMAC)
            // Update local UI state immediately so the unblocked device disappears from Blocked right away
            wlanFilters[slot] = config
            if clearedLastEntry {
                showBanner("Unblocked last device on \(slot.displayName). Refreshing devices...", style: .success)
            } else {
                showBanner("Unblocked \(normalizedMAC) on \(slot.displayName) (\(config.macFilters.count) still blocked). Refreshing...", style: .success)
            }

            // Wait ~2s for the router to finish applying changes, then fetch fresh wlanfilterone + HostInfo
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            await refreshDevicesAndFiltersQuietly()
        } catch let routerError as RouterError {
            handle(routerError)
        } catch {
            showBanner(error.localizedDescription, style: .error)
        }

        await syncDiagnostics()
    }

    private func refreshDevicesAndFiltersQuietly() async {
        do {
            let newFilters = try await api.fetchWLANFilterConfigs()
            wlanFilters = newFilters
            let newDevices = try await api.fetchConnectedDevices()
            dismissedDevicesStore?.unDismissOnlineDevices(newDevices)
            devices = newDevices
            lastUpdated = Date()
        } catch let routerError as RouterError {
            if routerError == .sessionExpired {
                onSessionExpired?()
            }
        } catch {
            // Keep optimistic state on transient Wi-Fi reconnect hiccup; user can pull-to-refresh
        }
    }

    // MARK: - Quick Block / Unblock from Devices Tab

    func toggleBlock(for device: RouterDevice) async {
        guard let normalizedMAC = MACAddressAnalyzer.normalize(device.macAddress) else {
            showBanner("Cannot filter device with invalid MAC address.", style: .error)
            return
        }

        let slot = targetSSID(for: device)
        let existingConfig = filterConfig(for: slot)

        // Only treat as an active unblock when Blacklist is actually enabled (`MACAddressControlEnabled == true && policy == 0`)
        if existingConfig.isActivelyBlocked(mac: normalizedMAC) {
            await unblockMAC(normalizedMAC, on: slot)
            return
        }

        busyDeviceMACs.insert(normalizedMAC)
        defer { busyDeviceMACs.remove(normalizedMAC) }

        var config = existingConfig
        let message: String

        switch config.mode {
        case .allowAll:
            // Filtering was OFF: start a clean Blacklist with ONLY this device so stale router MACs are not re-blocked
            config.macAddressControlEnabled = true
            config.macFilterPolicy = 0
            config.macFilters = [MACFilterEntry(macAddress: normalizedMAC)]
            message = "Blocked on \(slot.displayName) (Blacklist enabled)."

        case .blacklist:
            config.macAddressControlEnabled = true
            config.macFilterPolicy = 0
            if !config.contains(mac: normalizedMAC) {
                config.macFilters.append(MACFilterEntry(macAddress: normalizedMAC))
            }
            message = "Blocked on \(slot.displayName)."

        case .whitelist:
            if config.contains(mac: normalizedMAC) {
                config.macFilters.removeAll { $0.macAddress.caseInsensitiveCompare(normalizedMAC) == .orderedSame }
                message = "Removed from \(slot.displayName) Whitelist (Blocked)."
            } else {
                config.macFilters.append(MACFilterEntry(macAddress: normalizedMAC))
                message = "Added to \(slot.displayName) Whitelist (Allowed)."
            }
        }

        do {
            try await api.updateWLANFilter(config)
            wlanFilters[slot] = config
            showBanner(message, style: .success)

            try? await Task.sleep(nanoseconds: 500_000_000)
            if let refreshed = try? await api.fetchWLANFilterConfigs() {
                wlanFilters = refreshed
            }
        } catch let routerError as RouterError {
            handle(routerError)
        } catch {
            showBanner(error.localizedDescription, style: .error)
        }

        await syncDiagnostics()
    }

    // MARK: - Access Control Management

    func setAccessControlMode(_ newMode: AccessControlMode, for slot: SSIDSlot) async {
        var config = filterConfig(for: slot)
        guard config.mode != newMode else { return }

        config.macAddressControlEnabled = newMode.isFilterEnabled
        config.macFilterPolicy = newMode.huaweiPolicyValue

        isUpdatingFilter = true
        defer { isUpdatingFilter = false }

        do {
            try await api.updateWLANFilter(config)
            wlanFilters[slot] = config
            showBanner("\(slot.displayName) set to \(newMode.title).", style: .success)

            try? await Task.sleep(nanoseconds: 500_000_000)
            if let refreshed = try? await api.fetchWLANFilterConfigs() {
                wlanFilters = refreshed
            }
        } catch let routerError as RouterError {
            handle(routerError)
        } catch {
            showBanner(error.localizedDescription, style: .error)
        }

        await syncDiagnostics()
    }

    func addMACAddress(_ rawMAC: String, to slot: SSIDSlot, ensureBlacklistActive: Bool = false) async throws {
        guard let normalized = MACAddressAnalyzer.normalize(rawMAC) else {
            throw RouterError.invalidMACAddress
        }

        var config = filterConfig(for: slot)
        if ensureBlacklistActive && !config.macAddressControlEnabled {
            // Blocking from the Blocked tab while filter is OFF starts a clean Blacklist without resurrecting stale entries
            config.macFilters = [MACFilterEntry(macAddress: normalized)]
            config.macAddressControlEnabled = true
            config.macFilterPolicy = 0
        } else {
            if config.contains(mac: normalized) {
                throw RouterError.macAlreadyExists
            }
            config.macFilters.append(MACFilterEntry(macAddress: normalized))
            if ensureBlacklistActive {
                config.macAddressControlEnabled = true
                config.macFilterPolicy = 0
            }
        }

        isUpdatingFilter = true
        defer { isUpdatingFilter = false }

        do {
            try await api.updateWLANFilter(config)
            wlanFilters[slot] = config
            showBanner("Added \(normalized) to \(slot.displayName).", style: .success)

            try? await Task.sleep(nanoseconds: 450_000_000)
            if let refreshed = try? await api.fetchWLANFilterConfigs() {
                wlanFilters = refreshed
            }
            await syncDiagnostics()
        } catch let routerError as RouterError {
            await syncDiagnostics()
            if routerError == .sessionExpired {
                onSessionExpired?()
            }
            throw routerError
        }
    }

    func removeMACAddress(_ macAddress: String, from slot: SSIDSlot) async {
        let normalized = MACAddressAnalyzer.normalize(macAddress) ?? macAddress.uppercased()
        var config = filterConfig(for: slot)
        let originalCount = config.macFilters.count
        config.macFilters.removeAll { $0.macAddress.caseInsensitiveCompare(normalized) == .orderedSame }

        guard config.macFilters.count != originalCount else { return }

        // Prevent Huawei HG630 V2 error 40108035 when deleting the last MAC while filter is enabled
        if config.macFilters.isEmpty {
            config.macAddressControlEnabled = false
        }

        isUpdatingFilter = true
        defer { isUpdatingFilter = false }

        do {
            try await api.updateWLANFilter(config)
            await api.setRecentlyUnblockedMAC(normalized)
            wlanFilters[slot] = config
            showBanner("Removed \(normalized) from \(slot.displayName). Refreshing devices...", style: .success)

            try? await Task.sleep(nanoseconds: 2_500_000_000)
            await refreshDevicesAndFiltersQuietly()
        } catch let routerError as RouterError {
            handle(routerError)
        } catch {
            showBanner(error.localizedDescription, style: .error)
        }

        await syncDiagnostics()
    }

    // MARK: - Wi-Fi Settings (/api/ntwk/WlanBasic)

    @discardableResult
    func saveWiFiSettings(
        for slot: SSIDSlot,
        ssid: String,
        password: String,
        maxConnectedDevices: Int,
        updatePassword: Bool,
        isEnabled: Bool? = nil,
        isHidden: Bool? = nil,
        isolateControl: Bool? = nil,
        channel: Int? = nil,
        transmitPower: Int? = nil
    ) async -> Bool {
        let trimmedSSID = ssid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedSSID.isEmpty && trimmedSSID.count <= 32 else {
            wifiSettingsError = RouterError.invalidSSID.localizedDescription
            return false
        }

        var updatedConfig = basicConfig(for: slot)
        let secLower = (updatedConfig.beaconType ?? "").lowercased()
        let isOpenSecurity = (secLower == "none" || secLower == "basic")

        if updatePassword && !isOpenSecurity {
            guard password.count >= 8 && password.count <= 63 else {
                wifiSettingsError = RouterError.invalidWiFiPassword.localizedDescription
                return false
            }
        }

        let upperLimit = max(32, updatedConfig.maxConnectedDevices)
        updatedConfig.ssid = trimmedSSID
        updatedConfig.maxConnectedDevices = min(max(maxConnectedDevices, 1), upperLimit)
        if let enabled = isEnabled {
            updatedConfig.isEnabled = enabled
        }
        if let hidden = isHidden {
            updatedConfig.isHidden = hidden
        }
        if let isolate = isolateControl {
            updatedConfig.isolateControl = isolate
        }
        if let ch = channel {
            updatedConfig.channel = ch
        }
        if let pwr = transmitPower {
            updatedConfig.transmitPower = pwr
        }
        if updatePassword && !password.isEmpty {
            updatedConfig.password = password
            updatedConfig.isPasswordMasked = false
        }

        isSavingWiFiSettings = true
        wifiSettingsError = nil
        defer { isSavingWiFiSettings = false }

        do {
            try await api.updateWLANBasic(updatedConfig, updatePassword: updatePassword && !password.isEmpty)
            wlanBasicConfigs[slot] = updatedConfig
            showBanner("Saved \(slot.displayName) Wi-Fi settings. Wi-Fi may restart briefly.", style: .success)

            if let refreshed = try? await api.fetchWLANBasicConfigs() {
                wlanBasicConfigs = refreshed
            }
            await syncDiagnostics()
            return true
        } catch let routerError as RouterError {
            await syncDiagnostics()
            if routerError == .sessionExpired {
                onSessionExpired?()
            } else {
                wifiSettingsError = routerError.localizedDescription
                showBanner("Failed to save Wi-Fi settings.", style: .error)
            }
            return false
        } catch {
            await syncDiagnostics()
            wifiSettingsError = error.localizedDescription
            showBanner("Failed to save Wi-Fi settings.", style: .error)
            return false
        }
    }

    @discardableResult
    func setWiFiChannel(_ channel: Int) async -> Bool {
        isSavingWiFiSettings = true
        wifiSettingsError = nil
        defer { isSavingWiFiSettings = false }

        do {
            wlanBasicConfigs = try await api.updateWiFiChannel(channel)
            let label = channel == 0 ? "Auto" : "Channel \(channel)"
            showBanner("Switched 2.4GHz Wi-Fi to \(label). Wi-Fi may reconnect briefly.", style: .success)
            await syncDiagnostics()
            return true
        } catch let routerError as RouterError {
            await syncDiagnostics()
            handle(routerError)
            return false
        } catch {
            await syncDiagnostics()
            showBanner(error.localizedDescription, style: .error)
            return false
        }
    }

    @discardableResult
    func setWiFiTransmitPower(_ power: Int) async -> Bool {
        isRunningMaintenance = true
        maintenanceActionLabel = "Setting Wi-Fi Power (\(power)%)..."
        defer {
            isRunningMaintenance = false
            maintenanceActionLabel = ""
        }

        do {
            wlanBasicConfigs = try await api.updateWiFiTransmitPower(power)
            showBanner("Wi-Fi transmit power set to \(power)%.", style: .success)
            await syncDiagnostics()
            return true
        } catch let routerError as RouterError {
            await syncDiagnostics()
            handle(routerError)
            return false
        } catch {
            await syncDiagnostics()
            showBanner(error.localizedDescription, style: .error)
            return false
        }
    }

    // MARK: - VDSL Line Health, Traffic, Ping & Maintenance

    func refreshVDSLAndTraffic(dataTracker: MonthlyDataTrackerStore? = nil) async {
        isLoadingVDSL = true
        vdslError = nil
        defer { isLoadingVDSL = false }

        do {
            let stats = try await api.fetchVDSLLineStats()
            vdslStats = stats
            vdslLoaded = true

            if let tracker = dataTracker {
                if let rx = stats.rxBytes, let tx = stats.txBytes, (rx > 0 || tx > 0) {
                    tracker.ingestRouterCounters(downBytes: rx, upBytes: tx)
                } else if let counters = try? await api.fetchWANTrafficCounters() {
                    tracker.ingestRouterCounters(downBytes: counters.downBytes, upBytes: counters.upBytes)
                }
            }
        } catch let routerError as RouterError {
            if routerError == .sessionExpired {
                onSessionExpired?()
            } else {
                vdslError = routerError.localizedDescription
            }
        } catch {
            vdslError = error.localizedDescription
        }

        syncWidgetSnapshot()
        await syncDiagnostics()
    }

    func runPingMonitor(routerHost: String) async {
        guard !isRunningPing else { return }
        isRunningPing = true
        defer { isRunningPing = false }

        pingSummary = await PingMonitorService.runDiagnostic(routerHost: routerHost, sampleCount: 5)
    }

    func reconnectPPPoE() async {
        guard !isRunningMaintenance else { return }
        isRunningMaintenance = true
        maintenanceActionLabel = "Reconnecting PPPoE..."
        defer {
            isRunningMaintenance = false
            maintenanceActionLabel = ""
        }

        do {
            try await api.reconnectPPPoE()
            showBanner("PPPoE reconnect triggered. WAN will renew in ~10 seconds.", style: .success)
        } catch let routerError as RouterError {
            handle(routerError)
        } catch {
            showBanner(error.localizedDescription, style: .error)
        }
        await syncDiagnostics()
    }

    @discardableResult
    func rebootRouter() async -> Bool {
        guard !isRunningMaintenance else { return false }
        isRunningMaintenance = true
        maintenanceActionLabel = "Rebooting Router..."
        defer {
            isRunningMaintenance = false
            maintenanceActionLabel = ""
        }

        do {
            try await api.rebootRouter()
            showBanner("Router reboot initiated! Wi-Fi will return in ~60–90 seconds.", style: .warning)
            await syncDiagnostics()
            return true
        } catch let routerError as RouterError {
            await syncDiagnostics()
            handle(routerError)
            return false
        } catch {
            await syncDiagnostics()
            showBanner(error.localizedDescription, style: .error)
            return false
        }
    }

    // MARK: - DHCP Static IP Leases

    func refreshDHCPLeases() async {
        isLoadingLeases = true
        defer { isLoadingLeases = false }

        do {
            dhcpLeases = try await api.fetchDHCPStaticLeases()
        } catch let routerError as RouterError {
            if routerError == .sessionExpired {
                onSessionExpired?()
            }
        } catch {
            // Non-fatal
        }
        await syncDiagnostics()
    }

    @discardableResult
    func reserveStaticIP(mac: String, ip: String, hostName: String?) async -> Bool {
        isSavingLease = true
        defer { isSavingLease = false }

        do {
            dhcpLeases = try await api.reserveStaticIP(macAddress: mac, ipAddress: ip, hostName: hostName)
            showBanner("Reserved \(ip) for \(mac).", style: .success)
            await syncDiagnostics()
            return true
        } catch let routerError as RouterError {
            await syncDiagnostics()
            handle(routerError)
            return false
        } catch {
            await syncDiagnostics()
            showBanner(error.localizedDescription, style: .error)
            return false
        }
    }

    func deleteStaticLease(_ lease: DHCPStaticLease) async {
        isSavingLease = true
        defer { isSavingLease = false }

        do {
            dhcpLeases = try await api.deleteStaticLease(lease)
            showBanner("Removed IP reservation for \(lease.ipAddress).", style: .success)
        } catch let routerError as RouterError {
            handle(routerError)
        } catch {
            showBanner(error.localizedDescription, style: .error)
        }
        await syncDiagnostics()
    }

    // MARK: - Router System Logs

    func refreshSystemLogs() async {
        isLoadingLogs = true
        logsError = nil
        defer { isLoadingLogs = false }

        do {
            systemLogs = try await api.fetchSystemLogs()
        } catch let routerError as RouterError {
            if routerError == .sessionExpired {
                onSessionExpired?()
            } else {
                logsError = routerError.localizedDescription
            }
        } catch {
            logsError = error.localizedDescription
        }
        await syncDiagnostics()
    }

    // MARK: - DNS Filter / Protection (/api/ntwk/lan_server)

    @discardableResult
    func applyDNSProfile(
        _ profile: DNSFilterProfile,
        customPrimary: String = "",
        customSecondary: String = ""
    ) async -> Bool {
        if profile == .custom {
            if let primaryErr = IPv4Validator.validationError(for: customPrimary, fieldLabel: "Primary DNS", isRequired: true) {
                dnsError = primaryErr
                showBanner(primaryErr, style: .error)
                return false
            }
            if let secondaryErr = IPv4Validator.validationError(for: customSecondary, fieldLabel: "Secondary DNS", isRequired: false) {
                dnsError = secondaryErr
                showBanner(secondaryErr, style: .error)
                return false
            }
        }

        isApplyingDNS = true
        dnsError = nil
        defer { isApplyingDNS = false }

        do {
            let updated = try await api.updateDNSConfig(
                profile: profile,
                primaryDNS: customPrimary,
                secondaryDNS: customSecondary
            )
            dnsConfig = updated
            dnsLoaded = true
            showBanner("Applied \(profile.shortTitle) on router.", style: .success)

            // Wait briefly and confirm the router's saved state via fresh GET
            try? await Task.sleep(nanoseconds: 500_000_000)
            if let refreshed = try? await api.fetchDNSConfig() {
                dnsConfig = refreshed
            }
            syncWidgetSnapshot()
            await syncDiagnostics()
            return true
        } catch let routerError as RouterError {
            await syncDiagnostics()
            if routerError == .sessionExpired {
                onSessionExpired?()
            } else {
                dnsError = routerError.localizedDescription
                showBanner("Failed to apply DNS profile.", style: .error)
            }
            return false
        } catch {
            await syncDiagnostics()
            dnsError = error.localizedDescription
            showBanner("Failed to apply DNS profile.", style: .error)
            return false
        }
    }

    func syncWidgetSnapshot() {
        WidgetSnapshotStore.update { snapshot in
            snapshot.connectedDevicesCount = onlineCount
            snapshot.totalDevicesCount = devices.count
            snapshot.blockedDevicesCount = blockedDevicesCount
            if dnsLoaded {
                snapshot.dnsProfileTitle = dnsConfig.activeProfile.shortTitle
            }
            if vdslLoaded {
                snapshot.vdslDownstreamMbps = vdslStats.actualDownMbps
                snapshot.vdslUpstreamMbps = vdslStats.actualUpMbps
                snapshot.vdslHealthLabel = vdslStats.overallHealth.title
                snapshot.vdslHealthLevel = vdslStats.overallHealth.rawValue
            }
        }
    }

    func resetState() {
        devices = []
        wlanFilters = [
            .ssid1: .empty(for: .ssid1),
            .ssid2: .empty(for: .ssid2)
        ]
        wlanBasicConfigs = [
            .ssid1: .empty(for: .ssid1),
            .ssid2: .empty(for: .ssid2)
        ]
        dnsConfig = .empty
        vdslStats = .empty
        pingSummary = nil
        dhcpLeases = []
        systemLogs = []
        searchText = ""
        statusFilter = .all
        errorMessage = nil
        wifiSettingsError = nil
        dnsError = nil
        vdslError = nil
        logsError = nil
        banner = nil
        lastUpdated = nil
        wifiSettingsLoaded = false
        dnsLoaded = false
        vdslLoaded = false
        isLoadingDNS = false
        isApplyingDNS = false
        isLoadingVDSL = false
        isRunningPing = false
        isRunningMaintenance = false
        maintenanceActionLabel = ""
        isLoadingLeases = false
        isSavingLease = false
        isLoadingLogs = false
        diagnostics = .empty
        busyDeviceMACs = []
    }

    // MARK: - Helpers

    private func syncDiagnostics() async {
        diagnostics = await api.getDiagnostics()
    }

    private func handle(_ error: RouterError) {
        if error == .sessionExpired {
            onSessionExpired?()
        } else {
            errorMessage = error.localizedDescription
            showBanner(error.localizedDescription, style: .error)
        }
    }

    func showBanner(_ message: String, style: StatusBanner.Style) {
        bannerDismissTask?.cancel()
        banner = StatusBanner(message: message, style: style)
        bannerDismissTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 3_500_000_000)
            guard !Task.isCancelled else { return }
            self?.banner = nil
        }
    }
}
