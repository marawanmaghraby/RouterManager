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
        let normalized = configurationID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if normalized.contains("wlanconfiguration.1") || normalized == "ssid1" {
            return .ssid1
        }
        if normalized.contains("wlanconfiguration.2") || normalized == "ssid2" {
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

    static func infer(
        interfaceType: String?,
        layer2Interface: String?,
        extraHints: [String?] = []
    ) -> ConnectionType {
        let allValues = ([interfaceType, layer2Interface] + extraHints)
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .filter { !$0.isEmpty }
        let combined = allValues.joined(separator: " ")

        if combined.contains("wlanconfiguration.2") || combined.contains("ssid2") || combined.contains("ssid 2") || combined.contains("wlan2") {
            return .wifiSSID2
        }
        if combined.contains("wlanconfiguration.1") || combined.contains("ssid1") || combined.contains("ssid 1") || combined.contains("wlan1") {
            return .wifiSSID1
        }
        if combined.contains("802.11") || combined.contains("wifi") || combined.contains("wi-fi") || combined.contains("wireless") || combined.contains("wlan") || combined.contains("ssid") {
            return .wifi
        }
        if combined.contains("ethernet") || combined.contains("lanethernet") || combined.contains("eth") || combined.contains("lan1") || combined.contains("lan2") || combined.contains("lan3") || combined.contains("lan4") || allValues.contains("lan") {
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
    /// Human-readable SSID name returned by `/api/ntwk/wlanfilterone` (e.g. "HomeWiFi").
    var ssidName: String? = nil
    /// Exact container key detected from GET `/api/ntwk/wlanfilterone` (e.g. `"MACAddresses"`).
    var macFiltersFieldKey: String = "MACAddresses"
    /// Exact per-item MAC key detected from GET `/api/ntwk/wlanfilterone` (typically `"MACAddress"`).
    var macEntryFieldKey: String = "MACAddress"
    /// Preserved raw JSON dictionary returned by the router for this SSID.
    var rawFields: [String: JSONValue] = [:]

    var ssidSlot: SSIDSlot? {
        SSIDSlot.from(configurationID: id)
    }

    var mode: AccessControlMode {
        AccessControlMode.from(enabled: macAddressControlEnabled, policy: macFilterPolicy)
    }

    /// Active blocked MAC addresses: ONLY non-empty when Blacklist is enabled
    /// (`MACAddressControlEnabled == true` and `MacFilterPolicy == 0`).
    /// Huawei HG630 V2 may retain stale MACs in `MACAddresses` after filtering is turned off.
    var activeBlockedFilters: [MACFilterEntry] {
        guard macAddressControlEnabled && macFilterPolicy == 0 else {
            return []
        }
        return macFilters
    }

    func contains(mac: String) -> Bool {
        let normalized = MACAddressAnalyzer.normalize(mac) ?? mac.uppercased()
        return macFilters.contains { $0.macAddress.caseInsensitiveCompare(normalized) == .orderedSame }
    }

    func isActivelyBlocked(mac: String) -> Bool {
        let normalized = MACAddressAnalyzer.normalize(mac) ?? mac.uppercased()
        return activeBlockedFilters.contains { $0.macAddress.caseInsensitiveCompare(normalized) == .orderedSame }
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

// MARK: - Dynamic JSON Value (Preserves Firmware-Specific Router Fields)

enum JSONValue: Codable, Equatable, Hashable, Sendable {
    case string(String)
    case int(Int)
    case double(Double)
    case bool(Bool)
    case array([JSONValue])
    case object([String: JSONValue])
    case null

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let boolVal = try? container.decode(Bool.self) {
            self = .bool(boolVal)
        } else if let intVal = try? container.decode(Int.self) {
            self = .int(intVal)
        } else if let doubleVal = try? container.decode(Double.self) {
            self = .double(doubleVal)
        } else if let stringVal = try? container.decode(String.self) {
            self = .string(stringVal)
        } else if let arrayVal = try? container.decode([JSONValue].self) {
            self = .array(arrayVal)
        } else if let objectVal = try? container.decode([String: JSONValue].self) {
            self = .object(objectVal)
        } else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unsupported JSON value")
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let value):
            try container.encode(value)
        case .int(let value):
            try container.encode(value)
        case .double(let value):
            try container.encode(value)
        case .bool(let value):
            try container.encode(value)
        case .array(let value):
            try container.encode(value)
        case .object(let value):
            try container.encode(value)
        case .null:
            try container.encodeNil()
        }
    }

    var stringValue: String? {
        switch self {
        case .string(let s): return s
        case .int(let i): return String(i)
        case .double(let d): return String(d)
        case .bool(let b): return b ? "true" : "false"
        default: return nil
        }
    }

    var intValue: Int? {
        switch self {
        case .int(let i): return i
        case .double(let d): return Int(d)
        case .string(let s): return Int(s.trimmingCharacters(in: .whitespacesAndNewlines))
        case .bool(let b): return b ? 1 : 0
        default: return nil
        }
    }

    var doubleValue: Double? {
        switch self {
        case .double(let d): return d
        case .int(let i): return Double(i)
        case .string(let s):
            let cleaned = s.trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: "dB", with: "", options: .caseInsensitive)
                .replacingOccurrences(of: "kbps", with: "", options: .caseInsensitive)
                .replacingOccurrences(of: "mbps", with: "", options: .caseInsensitive)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return Double(cleaned)
        default: return nil
        }
    }

    var uint64Value: UInt64? {
        switch self {
        case .int(let i): return i >= 0 ? UInt64(i) : nil
        case .double(let d): return d >= 0 ? UInt64(d) : nil
        case .string(let s): return UInt64(s.trimmingCharacters(in: .whitespacesAndNewlines))
        default: return nil
        }
    }

    var boolValue: Bool? {
        switch self {
        case .bool(let b): return b
        case .int(let i): return i != 0
        case .string(let s):
            switch s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            case "1", "true", "yes": return true
            case "0", "false", "no": return false
            default: return nil
            }
        default: return nil
        }
    }
}

// MARK: - Wi-Fi Channel & Transmit Power Options

enum WiFiChannelOption: Int, CaseIterable, Identifiable, Hashable, Sendable {
    case auto = 0
    case ch1 = 1
    case ch6 = 6
    case ch11 = 11

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .auto: return "Auto"
        case .ch1: return "Ch 1"
        case .ch6: return "Ch 6"
        case .ch11: return "Ch 11"
        }
    }
}

enum WiFiTransmitPowerOption: Int, CaseIterable, Identifiable, Hashable, Sendable {
    case medium = 50
    case high = 75
    case max = 100

    var id: Int { rawValue }

    var title: String {
        "\(rawValue)%"
    }

    var subtitle: String {
        switch self {
        case .medium: return "Balanced"
        case .high: return "Strong"
        case .max: return "Maximum"
        }
    }
}

// MARK: - WLAN Basic Settings (/api/ntwk/WlanBasic)

struct WLANBasicConfig: Hashable, Equatable, Sendable {
    var id: String
    var ssid: String
    var password: String
    var isPasswordMasked: Bool
    var maxConnectedDevices: Int
    var isEnabled: Bool
    var isHidden: Bool = false
    var isolateControl: Bool = false
    var channel: Int = 0
    var transmitPower: Int = 100
    var frequencyBand: String
    var beaconType: String?
    var wpaMixEncModes: String? = nil
    /// Exact password field key returned by the router (`WpaPreSharedKey`, `PreSharedKey`, etc.)
    var passwordFieldKey: String
    /// Exact max-clients field key returned by the router (`X_AssociateDeviceNum`, `AssociateDeviceNum`, etc.)
    var maxDevicesFieldKey: String
    /// Whether the max-clients key was actually present in the router's JSON response
    var maxDevicesFieldFound: Bool = false
    /// Exact SSID enable key returned by the router (`WifiSsidEnable` for WlanBasic, `Enable` for wlan_ssids)
    var enableFieldKey: String = "WifiSsidEnable"
    /// Exact hide-SSID key returned by the router (`WifiHideBroadcast` for WlanBasic, `HideBroadcast` for wlan_ssids)
    var hideFieldKey: String = "WifiHideBroadcast"
    /// Exact channel key returned by the router (`Channel`)
    var channelFieldKey: String = "Channel"
    /// Exact transmit power key returned by the router (`TransmitPower`)
    var transmitPowerFieldKey: String = "TransmitPower"
    /// Full raw JSON dictionary returned by GET so untouched fields are preserved on POST
    var rawFields: [String: JSONValue]
    /// Discovered router endpoint path that served this config (`/api/ntwk/WlanBasic` for SSID 1, `/api/ntwk/wlan_ssids` for SSID 2)
    var endpointPath: String = "/api/ntwk/WlanBasic"
    /// `true` when this SSID uses the `/api/ntwk/wlan_ssids` schema (Guest / Other SSIDs)
    var usesMultiSSIDSchema: Bool = false
    /// `true` only when this SSID entry was genuinely returned by the router (not synthesized empty)
    var isLoadedFromRouter: Bool = false

    var ssidSlot: SSIDSlot? {
        SSIDSlot.from(configurationID: id)
    }

    static func empty(for slot: SSIDSlot) -> WLANBasicConfig {
        let isGuest = (slot == .ssid2)
        return WLANBasicConfig(
            id: slot.wlanConfigurationID,
            ssid: "",
            password: "",
            isPasswordMasked: isGuest,
            maxConnectedDevices: 32,
            isEnabled: !isGuest,
            isHidden: false,
            isolateControl: false,
            channel: 0,
            transmitPower: 100,
            frequencyBand: "2.4GHz",
            beaconType: isGuest ? "WPAand11i" : nil,
            wpaMixEncModes: isGuest ? "TKIPandAESEncryption" : nil,
            passwordFieldKey: "WpaPreSharedKey",
            maxDevicesFieldKey: "X_AssociateDeviceNum",
            maxDevicesFieldFound: false,
            enableFieldKey: isGuest ? "Enable" : "WifiSsidEnable",
            hideFieldKey: isGuest ? "HideBroadcast" : "WifiHideBroadcast",
            channelFieldKey: "Channel",
            transmitPowerFieldKey: "TransmitPower",
            rawFields: [:],
            endpointPath: isGuest ? "/api/ntwk/wlan_ssids" : "/api/ntwk/WlanBasic",
            usesMultiSSIDSchema: isGuest,
            isLoadedFromRouter: false
        )
    }
}

extension Dictionary where Key == String, Value == JSONValue {
    func value(forCaseInsensitiveKey target: String) -> JSONValue? {
        if let exact = self[target] {
            return exact
        }
        let lower = target.lowercased()
        for (key, value) in self where key.lowercased() == lower {
            return value
        }
        return nil
    }

    func firstValue(forCaseInsensitiveKeys candidates: [String]) -> (key: String, value: JSONValue)? {
        for candidate in candidates {
            if let exact = self[candidate] {
                return (candidate, exact)
            }
            let lower = candidate.lowercased()
            for (key, value) in self where key.lowercased() == lower {
                return (key, value)
            }
        }
        return nil
    }
}

// MARK: - DNS Filter / Protection Models

enum DNSFilterProfile: String, CaseIterable, Identifiable, Hashable, Sendable {
    case auto
    case adGuard
    case familyProtection
    case custom

    var id: String { rawValue }

    var title: String {
        switch self {
        case .auto:
            return "Auto / Default (OFF)"
        case .adGuard:
            return "Ad Blocker (AdGuard)"
        case .familyProtection:
            return "Family Protection (AdGuard Family)"
        case .custom:
            return "Custom DNS"
        }
    }

    var shortTitle: String {
        switch self {
        case .auto:
            return "Auto (ISP Default)"
        case .adGuard:
            return "AdGuard Ad Blocker"
        case .familyProtection:
            return "AdGuard Family"
        case .custom:
            return "Custom DNS"
        }
    }

    var subtitle: String {
        switch self {
        case .auto:
            return "Reverts router DNS to automatic ISP default."
        case .adGuard:
            return "Blocks ads and trackers network-wide."
        case .familyProtection:
            return "Blocks ads, trackers, and adult content."
        case .custom:
            return "Use NextDNS, Cloudflare, Gambling Block, or any IPv4 DNS."
        }
    }

    var systemImage: String {
        switch self {
        case .auto:
            return "globe"
        case .adGuard:
            return "shield.lefthalf.filled"
        case .familyProtection:
            return "lock.shield.fill"
        case .custom:
            return "slider.horizontal.3"
        }
    }

    var presetPrimaryDNS: String? {
        switch self {
        case .adGuard:
            return "94.140.14.14"
        case .familyProtection:
            return "94.140.14.15"
        case .auto, .custom:
            return nil
        }
    }

    var presetSecondaryDNS: String? {
        switch self {
        case .adGuard:
            return "94.140.15.15"
        case .familyProtection:
            return "94.140.15.16"
        case .auto, .custom:
            return nil
        }
    }

    var presetIPSummary: String? {
        guard let primary = presetPrimaryDNS, let secondary = presetSecondaryDNS else {
            return nil
        }
        return "\(primary)  •  \(secondary)"
    }
}

struct RouterDNSConfig: Hashable, Equatable, Sendable {
    var endpointPath: String
    var isManualDNSEnabled: Bool
    var primaryDNS: String
    var secondaryDNS: String

    /// Exact JSON keys detected from the router so POST modifies ONLY DNS fields
    /// while preserving DHCP pool (`MinIP`, `MaxIP`, `ServerEnable`, etc.).
    var primaryFieldKey: String
    var secondaryFieldKey: String
    var usesCombinedDNSListField: Bool
    var combinedDNSFieldKey: String
    var modeFieldKey: String?
    var modeFieldOriginalValue: JSONValue?
    /// `true` when the router's mode field represents Auto/ISP mode (e.g. Huawei `dnsmode: true` = Auto, `false` = Manual).
    /// `false` when the mode field represents Manual/Static mode (e.g. `ManualDNS: true` = Manual).
    var modeMeansAuto: Bool
    var rawFields: [String: JSONValue]

    var cleanedPrimaryDNS: String {
        let trimmed = primaryDNS.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed == "0.0.0.0" ? "" : trimmed
    }

    var cleanedSecondaryDNS: String {
        let trimmed = secondaryDNS.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed == "0.0.0.0" ? "" : trimmed
    }

    var activeProfile: DNSFilterProfile {
        if modeFieldKey != nil && !isManualDNSEnabled {
            return .auto
        }

        let primary = cleanedPrimaryDNS
        let secondary = cleanedSecondaryDNS

        if primary.isEmpty {
            return .auto
        }

        if primary == DNSFilterProfile.adGuard.presetPrimaryDNS &&
            (secondary == DNSFilterProfile.adGuard.presetSecondaryDNS || secondary.isEmpty) {
            return .adGuard
        }

        if primary == DNSFilterProfile.familyProtection.presetPrimaryDNS &&
            (secondary == DNSFilterProfile.familyProtection.presetSecondaryDNS || secondary.isEmpty) {
            return .familyProtection
        }

        return .custom
    }

    static let empty = RouterDNSConfig(
        endpointPath: "/api/ntwk/lan_server",
        isManualDNSEnabled: false,
        primaryDNS: "",
        secondaryDNS: "",
        primaryFieldKey: "DNSServerone",
        secondaryFieldKey: "DNSServertwo",
        usesCombinedDNSListField: false,
        combinedDNSFieldKey: "DNSServers",
        modeFieldKey: "dnsmode",
        modeFieldOriginalValue: .bool(true),
        modeMeansAuto: true,
        rawFields: [:]
    )
}

// MARK: - VDSL Line Health Models

enum LineHealthLevel: String, Equatable, Hashable, Sendable {
    case good
    case fair
    case poor
    case connected
    case unknown

    var title: String {
        switch self {
        case .good: return "Good"
        case .fair: return "Fair"
        case .poor: return "Poor"
        case .connected: return "Up"
        case .unknown: return "Unknown"
        }
    }
}

struct VDSLLineStats: Equatable, Hashable, Sendable {
    var endpointPath: String
    var linkStatus: String
    var modulation: String
    var actualDownKbps: Double
    var actualUpKbps: Double
    var maxDownKbps: Double?
    var maxUpKbps: Double?
    var snrDownDB: Double?
    var snrUpDB: Double?
    var attenuationDownDB: Double?
    var attenuationUpDB: Double?
    var uptimeSeconds: Int?

    var actualDownMbps: Double { actualDownKbps / 1000.0 }
    var actualUpMbps: Double { actualUpKbps / 1000.0 }
    var maxDownMbps: Double? { maxDownKbps.map { $0 / 1000.0 } }
    var maxUpMbps: Double? { maxUpKbps.map { $0 / 1000.0 } }

    var isLinkUp: Bool {
        let lower = linkStatus.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lower == "up" || lower.contains("showtime") || lower == "connected" || lower == "active" {
            return true
        }
        return actualDownKbps > 0
    }

    /// Standard VDSL2 SNR Margin rating: >= 10 dB Good, 6..<10 dB Fair, < 6 dB Poor
    var snrHealth: LineHealthLevel {
        guard let snr = snrDownDB else { return .unknown }
        if snr >= 10.0 { return .good }
        if snr >= 6.0 { return .fair }
        return .poor
    }

    /// Standard VDSL2 Attenuation rating: <= 20 dB Good, 20..<35 dB Fair, >= 35 dB Poor
    var attenuationHealth: LineHealthLevel {
        guard let att = attenuationDownDB else { return .unknown }
        if att <= 20.0 { return .good }
        if att < 35.0 { return .fair }
        return .poor
    }

    /// Overall badge is based strictly on downstream SNR Margin when present.
    /// If SNR Margin is missing while the link is Up, shows a neutral "Up" badge instead of forcing "Good".
    var overallHealth: LineHealthLevel {
        if snrDownDB != nil {
            return snrHealth
        }
        return isLinkUp ? .connected : .unknown
    }

    static let empty = VDSLLineStats(
        endpointPath: "/api/ntwk/dslinfo",
        linkStatus: "Unknown",
        modulation: "VDSL2",
        actualDownKbps: 0,
        actualUpKbps: 0,
        maxDownKbps: nil,
        maxUpKbps: nil,
        snrDownDB: nil,
        snrUpDB: nil,
        attenuationDownDB: nil,
        attenuationUpDB: nil,
        uptimeSeconds: nil
    )
}

// MARK: - DHCP Static IP Lease

struct DHCPStaticLease: Identifiable, Equatable, Hashable, Sendable {
    var id: String
    var macAddress: String
    var ipAddress: String
    var hostName: String
    var endpointPath: String
    var rawFields: [String: JSONValue]
}

// MARK: - Router System Logs

enum RouterLogCategory: String, CaseIterable, Identifiable, Hashable, Sendable {
    case all = "All"
    case wanDisconnect = "Disconnects / WAN"
    case securityLogin = "Security / Login"

    var id: String { rawValue }
}

struct RouterLogEntry: Identifiable, Equatable, Hashable, Sendable {
    let id: UUID
    let timestamp: String
    let level: String
    let category: RouterLogCategory
    let message: String

    init(
        id: UUID = UUID(),
        timestamp: String,
        level: String,
        category: RouterLogCategory,
        message: String
    ) {
        self.id = id
        self.timestamp = timestamp
        self.level = level
        self.category = category
        self.message = message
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
    case invalidSSID
    case invalidWiFiPassword
    case invalidDNSAddress(String)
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
        case .invalidSSID:
            return "Wi-Fi name (SSID) must be between 1 and 32 characters."
        case .invalidWiFiPassword:
            return "Wi-Fi password must be between 8 and 63 characters."
        case .invalidDNSAddress(let detail):
            return detail
        case .networkError(let detail):
            return "Network error: \(detail)"
        }
    }
}


