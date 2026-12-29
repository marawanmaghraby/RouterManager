import Foundation

// MARK: - CSRF Tokens

struct CSRFTokens: Equatable, Sendable {
    let param: String
    let token: String
}

// MARK: - SSID Configuration

enum SSIDSlot: String, CaseIterable, Identifiable, Hashable, Sendable {
    case ssid1
    case ssid2

    var id: String { rawValue }

    var wlanConfigurationID: String {
        switch self {
        case .ssid1:
            return "InternetGatewayDevice.LANDevice.1.WLANConfiguration.1."
        case .ssid2:
            return "InternetGatewayDevice.LANDevice.1.WLANConfiguration.2."
        }
    }

    var displayName: String {
        switch self {
        case .ssid1:
            return "SSID 1"
        case .ssid2:
            return "SSID 2"
        }
    }

    var subtitle: String {
        switch self {
        case .ssid1:
            return "Primary 2.4GHz Wi-Fi"
        case .ssid2:
            return "Secondary 2.4GHz Wi-Fi"
        }
    }

    static func from(configurationID: String) -> SSIDSlot? {
        let normalized = configurationID.trimmingCharacters(in: .whitespacesAndNewlines)
        if normalized.contains("WLANConfiguration.1") {
            return .ssid1
        }
        if normalized.contains("WLANConfiguration.2") {
            return .ssid2
        }
        return nil
    }
}

// MARK: - Access Control Mode

enum AccessControlMode: Int, CaseIterable, Identifiable, Hashable, Sendable {
    case allowAll = 0
    case blacklist = 1
    case whitelist = 2

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .allowAll:
            return "Allow All"
        case .blacklist:
            return "Blacklist"
        case .whitelist:
            return "Whitelist"
        }
    }

    var description: String {
        switch self {
        case .allowAll:
            return "MAC filtering is disabled. Any device with the Wi-Fi password can connect."
        case .blacklist:
            return "Devices listed below are blocked from connecting to this Wi-Fi network."
        case .whitelist:
            return "ONLY devices listed below are allowed to connect. All other devices are blocked."
        }
    }

    var isFilterEnabled: Bool {
        self != .allowAll
    }

    /// Huawei HG630 V2 `MacFilterPolicy`: 0 = Blacklist (Disallow), 1 = Whitelist (Allow Only)
    var huaweiPolicyValue: Int {
        switch self {
        case .allowAll, .blacklist:
            return 0
        case .whitelist:
            return 1
        }
    }

    static func from(enabled: Bool, policy: Int) -> AccessControlMode {
        guard enabled else { return .allowAll }
        return policy == 1 ? .whitelist : .blacklist
    }
}

// MARK: - Connection Type

enum ConnectionType: Hashable, Sendable {
    case wifiSSID1
    case wifiSSID2
    case wifi
    case lan
    case unknown

    var displayName: String {
        switch self {
        case .wifiSSID1:
            return "Wi-Fi (SSID 1)"
        case .wifiSSID2:
            return "Wi-Fi (SSID 2)"
        case .wifi:
            return "Wi-Fi"
        case .lan:
            return "Ethernet (LAN)"
        case .unknown:
            return "Network"
        }
    }

    var shortBadge: String {
        switch self {
        case .wifiSSID1:
            return "SSID 1"
        case .wifiSSID2:
            return "SSID 2"
        case .wifi:
            return "Wi-Fi"
        case .lan:
            return "LAN"
        case .unknown:
            return "Unknown"
        }
    }

    var systemImage: String {
        switch self {
        case .wifiSSID1, .wifiSSID2, .wifi:
            return "wifi"
        case .lan:
            return "cable.connector"
        case .unknown:
            return "network"
        }
    }

    var isWiFi: Bool {
        switch self {
        case .wifiSSID1, .wifiSSID2, .wifi:
            return true
        case .lan, .unknown:
            return false
        }
    }

    var associatedSSID: SSIDSlot {
        switch self {
        case .wifiSSID2:
            return .ssid2
        default:
            return .ssid1
        }
    }

    static func infer(interfaceType: String?, layer2Interface: String?) -> ConnectionType {
        let iface = (interfaceType ?? "").lowercased()
        let layer2 = (layer2Interface ?? "").lowercased()

        if layer2.contains("wlanconfiguration.2") || iface.contains("ssid2") {
            return .wifiSSID2
        }
        if layer2.contains("wlanconfiguration.1") || iface.contains("ssid1") {
            return .wifiSSID1
        }
        if iface.contains("802.11") || iface.contains("wifi") || iface.contains("wi-fi") || iface.contains("wireless") || iface.contains("wlan") || layer2.contains("wlan") {
            return .wifi
        }
        if iface.contains("ethernet") || iface.contains("lan") || layer2.contains("lanethernet") || layer2.contains("ethernet") {
            return .lan
        }
        return .unknown
    }
}

// MARK: - Router Device

struct RouterDevice: Identifiable, Hashable, Sendable {
    let id: String
    let hostName: String
    let ipAddress: String
    let macAddress: String
    let connectionType: ConnectionType
    let isActive: Bool
    let addressSource: String?
    let leaseTimeRemaining: Int?
    let vendorName: String?
    let isPrivateMAC: Bool

    var rawDisplayName: String {
        let trimmed = hostName.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed.lowercased() == "unknown" || trimmed == "*" {
            if let vendor = vendorName {
                return "\(vendor) Device"
            }
            return macAddress.isEmpty ? "Unknown Device" : macAddress
        }
        return trimmed
    }
}

// MARK: - WLAN MAC Filter Models

struct MACFilterEntry: Codable, Hashable, Identifiable, Sendable {
    let macAddress: String

    var id: String { macAddress }

    enum CodingKeys: String, CodingKey {
        case macAddress = "MACAddress"
    }

    init(macAddress: String) {
        self.macAddress = MACAddressAnalyzer.normalize(macAddress) ?? macAddress.uppercased()
    }
}

struct WLANFilterConfig: Hashable, Equatable, Sendable {
    var id: String
    var frequencyBand: String
    var macAddressControlEnabled: Bool
    var macFilterPolicy: Int
    var macFilters: [MACFilterEntry]

    var ssidSlot: SSIDSlot? {
        SSIDSlot.from(configurationID: id)
    }

    var mode: AccessControlMode {
        AccessControlMode.from(enabled: macAddressControlEnabled, policy: macFilterPolicy)
    }

    func contains(mac: String) -> Bool {
        let normalized = MACAddressAnalyzer.normalize(mac) ?? mac.uppercased()
        return macFilters.contains { $0.macAddress.caseInsensitiveCompare(normalized) == .orderedSame }
    }

    static func empty(for slot: SSIDSlot) -> WLANFilterConfig {
        WLANFilterConfig(
            id: slot.wlanConfigurationID,
            frequencyBand: "2.4GHz",
            macAddressControlEnabled: false,
            macFilterPolicy: 0,
            macFilters: []
        )
    }
}

// MARK: - Router Errors

enum RouterError: LocalizedError, Equatable, Sendable {
    case invalidRouterAddress
    case unreachable(String)
    case csrfExtractionFailed
    case invalidCredentials(remainingAttempts: Int?)
    case accountLocked
    case alreadyLoggedInElsewhere
    case sessionExpired
    case invalidResponse(String)
    case serverError(String)
    case invalidMACAddress
    case macAlreadyExists
    case networkError(String)

    var errorDescription: String? {
        switch self {
        case .invalidRouterAddress:
            return "Invalid router IP address. Use a local address such as 192.168.1.1."
        case .unreachable(let host):
            return "Could not reach router at \(host). Make sure your device is connected to the Huawei router's Wi-Fi and Local Network permission is enabled."
        case .csrfExtractionFailed:
            return "Failed to retrieve security (CSRF) tokens from the router. Verify the router IP and try again."
        case .invalidCredentials(let remaining):
            if let remaining = remaining, remaining > 0 {
                return "Invalid username or password. \(remaining) attempt\(remaining == 1 ? "" : "s") remaining."
            }
            return "Invalid username or password. Please check your credentials and try again."
        case .accountLocked:
            return "Too many failed login attempts. The router has temporarily locked logins; wait a minute and try again."
        case .alreadyLoggedInElsewhere:
            return "Another user session is currently active on the router. Wait briefly or log out from the other device."
        case .sessionExpired:
            return "Your router session expired. Please sign in again."
        case .invalidResponse(let detail):
            return "Unexpected response from router: \(detail)"
        case .serverError(let detail):
            return "Router rejected the request: \(detail)"
        case .invalidMACAddress:
            return "Please enter a valid 12-digit hexadecimal MAC address (e.g. AA:BB:CC:DD:EE:FF)."
        case .macAlreadyExists:
            return "This MAC address is already in the filter list."
        case .networkError(let detail):
            return "Network error: \(detail)"
        }
    }
}
