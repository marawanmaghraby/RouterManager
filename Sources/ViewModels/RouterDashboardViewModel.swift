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
    @Published var selectedSSID: SSIDSlot = .ssid1
    @Published var searchText: String = ""
    @Published var statusFilter: DeviceStatusFilter = .all

    @Published var isLoading: Bool = false
    @Published var isUpdatingFilter: Bool = false
    @Published var busyDeviceMACs: Set<String> = []
    @Published var errorMessage: String?
    @Published var banner: StatusBanner?
    @Published var lastUpdated: Date?

    let api: HuaweiRouterAPI
    var onSessionExpired: (() -> Void)?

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

    var blockedDevicesCount: Int {
        devices.filter { isDeviceBlocked($0) }.count
    }

    var currentFilterConfig: WLANFilterConfig {
        wlanFilters[selectedSSID] ?? .empty(for: selectedSSID)
    }

    func filterConfig(for slot: SSIDSlot) -> WLANFilterConfig {
        wlanFilters[slot] ?? .empty(for: slot)
    }

    func filteredDevices(using nicknameStore: NicknameStore) -> [RouterDevice] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        return devices.filter { device in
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

    func targetSSID(for device: RouterDevice) -> SSIDSlot {
        device.connectionType.associatedSSID
    }

    /// Returns whether the device is currently blocked by its target SSID's MAC filter policy.
    func isDeviceBlocked(_ device: RouterDevice) -> Bool {
        guard !device.macAddress.isEmpty else { return false }
        let slot = targetSSID(for: device)
        let config = filterConfig(for: slot)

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

    // MARK: - Data Loading

    func loadInitialDataIfNeeded() async {
        if devices.isEmpty && lastUpdated == nil {
            await refreshAll()
        }
    }

    func refreshAll() async {
        isLoading = true
        errorMessage = nil

        do {
            async let fetchedDevices = api.fetchConnectedDevices()
            async let fetchedFilters = api.fetchWLANFilterConfigs()

            let (newDevices, newFilters) = try await (fetchedDevices, fetchedFilters)
            devices = newDevices
            wlanFilters = newFilters
            lastUpdated = Date()
        } catch let routerError as RouterError {
            handle(routerError)
        } catch {
            errorMessage = error.localizedDescription
        }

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
        isUpdatingFilter = false
    }

    // MARK: - Quick Block / Unblock from Devices Tab

    func toggleBlock(for device: RouterDevice) async {
        guard let normalizedMAC = MACAddressAnalyzer.normalize(device.macAddress) else {
            showBanner("Cannot filter device with invalid MAC address.", style: .error)
            return
        }

        busyDeviceMACs.insert(normalizedMAC)
        defer { busyDeviceMACs.remove(normalizedMAC) }

        let slot = targetSSID(for: device)
        var config = filterConfig(for: slot)
        let message: String

        switch config.mode {
        case .allowAll:
            // Turn on Blacklist mode while preserving any pre-existing entries
            config.macAddressControlEnabled = true
            config.macFilterPolicy = 0
            if !config.contains(mac: normalizedMAC) {
                config.macFilters.append(MACFilterEntry(macAddress: normalizedMAC))
            }
            message = "Blocked on \(slot.displayName) (Blacklist enabled)."

        case .blacklist:
            if config.contains(mac: normalizedMAC) {
                config.macFilters.removeAll { $0.macAddress.caseInsensitiveCompare(normalizedMAC) == .orderedSame }
                message = "Unblocked on \(slot.displayName)."
            } else {
                config.macFilters.append(MACFilterEntry(macAddress: normalizedMAC))
                message = "Blocked on \(slot.displayName)."
            }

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

            // Re-sync with router to confirm persisted state
            if let refreshed = try? await api.fetchWLANFilterConfigs() {
                wlanFilters = refreshed
            }
        } catch let routerError as RouterError {
            handle(routerError)
        } catch {
            showBanner(error.localizedDescription, style: .error)
        }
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
            // Always sends the FULL existing MacFilters array so entries are preserved
            try await api.updateWLANFilter(config)
            wlanFilters[slot] = config
            showBanner("\(slot.displayName) set to \(newMode.title).", style: .success)

            if let refreshed = try? await api.fetchWLANFilterConfigs() {
                wlanFilters = refreshed
            }
        } catch let routerError as RouterError {
            handle(routerError)
        } catch {
            showBanner(error.localizedDescription, style: .error)
        }
    }

    func addMACAddress(_ rawMAC: String, to slot: SSIDSlot) async throws {
        guard let normalized = MACAddressAnalyzer.normalize(rawMAC) else {
            throw RouterError.invalidMACAddress
        }

        var config = filterConfig(for: slot)
        if config.contains(mac: normalized) {
            throw RouterError.macAlreadyExists
        }

        // Preserve all existing entries and append the new MAC
        config.macFilters.append(MACFilterEntry(macAddress: normalized))

        isUpdatingFilter = true
        defer { isUpdatingFilter = false }

        do {
            try await api.updateWLANFilter(config)
            wlanFilters[slot] = config
            showBanner("Added \(normalized) to \(slot.displayName).", style: .success)

            if let refreshed = try? await api.fetchWLANFilterConfigs() {
                wlanFilters = refreshed
            }
        } catch let routerError as RouterError {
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

        isUpdatingFilter = true
        defer { isUpdatingFilter = false }

        do {
            // Send the FULL remaining MacFilters array
            try await api.updateWLANFilter(config)
            wlanFilters[slot] = config
            showBanner("Removed \(normalized) from \(slot.displayName).", style: .success)

            if let refreshed = try? await api.fetchWLANFilterConfigs() {
                wlanFilters = refreshed
            }
        } catch let routerError as RouterError {
            handle(routerError)
        } catch {
            showBanner(error.localizedDescription, style: .error)
        }
    }

    func removeMACAddresses(at offsets: IndexSet, from slot: SSIDSlot) async {
        var config = filterConfig(for: slot)
        let targets = offsets.compactMap { index -> String? in
            guard config.macFilters.indices.contains(index) else { return nil }
            return config.macFilters[index].macAddress
        }
        guard !targets.isEmpty else { return }

        let targetSet = Set(targets.map { $0.uppercased() })
        config.macFilters.removeAll { targetSet.contains($0.macAddress.uppercased()) }

        isUpdatingFilter = true
        defer { isUpdatingFilter = false }

        do {
            try await api.updateWLANFilter(config)
            wlanFilters[slot] = config
            showBanner("Removed \(targets.count) MAC entry\(targets.count == 1 ? "" : " entries") from \(slot.displayName).", style: .success)

            if let refreshed = try? await api.fetchWLANFilterConfigs() {
                wlanFilters = refreshed
            }
        } catch let routerError as RouterError {
            handle(routerError)
        } catch {
            showBanner(error.localizedDescription, style: .error)
        }
    }

    func resetState() {
        devices = []
        wlanFilters = [
            .ssid1: .empty(for: .ssid1),
            .ssid2: .empty(for: .ssid2)
        ]
        searchText = ""
        statusFilter = .all
        errorMessage = nil
        banner = nil
        lastUpdated = nil
        busyDeviceMACs = []
    }

    // MARK: - Helpers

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
            try? await Task.sleep(nanoseconds: 3_200_000_000)
            guard !Task.isCancelled else { return }
            self?.banner = nil
        }
    }
}
