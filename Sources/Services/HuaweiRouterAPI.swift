import Foundation

// MARK: - Router Diagnostics Snapshot

struct RouterDiagnostics: Equatable, Sendable {
    var wlanBasicEndpoint: String
    var wlanFilterGetRaw: String
    var wlanFilterPostRaw: String
    var wlanBasicGetRaw: String
    var wlanBasicPostRaw: String
    var wlanSSID2DebugRaw: String
    var hostInfoSummary: String
    var recentlyUnblockedMAC: String
    var recentlyUnblockedHostRaw: String
    var hostInfoSampleRaw: String
    var probeLog: String
    var dnsEndpoint: String
    var dnsProbeLog: String
    var dnsGetRaw: String
    var dnsPostRaw: String
    var vdslEndpoint: String
    var vdslGetRaw: String
    var dhcpLeaseEndpoint: String
    var dhcpLeaseRaw: String
    var logsEndpoint: String
    var logsRaw: String
    var maintenanceRaw: String

    static let empty = RouterDiagnostics(
        wlanBasicEndpoint: "/api/ntwk/WlanBasic",
        wlanFilterGetRaw: "",
        wlanFilterPostRaw: "",
        wlanBasicGetRaw: "",
        wlanBasicPostRaw: "",
        wlanSSID2DebugRaw: "",
        hostInfoSummary: "",
        recentlyUnblockedMAC: "",
        recentlyUnblockedHostRaw: "",
        hostInfoSampleRaw: "",
        probeLog: "",
        dnsEndpoint: "/api/ntwk/lan_server",
        dnsProbeLog: "",
        dnsGetRaw: "",
        dnsPostRaw: "",
        vdslEndpoint: "/api/ntwk/dslinfo",
        vdslGetRaw: "",
        dhcpLeaseEndpoint: "/api/ntwk/lan_dhcpstatic",
        dhcpLeaseRaw: "",
        logsEndpoint: "/api/system/diagnose_log",
        logsRaw: "",
        maintenanceRaw: ""
    )
}

// MARK: - Huawei API Request / Response DTOs

struct HuaweiCSRFPayload: Encodable {
    let csrf_param: String
    let csrf_token: String

    init(_ tokens: CSRFTokens) {
        self.csrf_param = tokens.param
        self.csrf_token = tokens.token
    }
}

private struct HuaweiLoginRequest: Encodable {
    struct DataBody: Encodable {
        let UserName: String
        let Password: String
    }

    let csrf: HuaweiCSRFPayload
    let data: DataBody
}

private struct HuaweiLogoutRequest: Encodable {
    struct EmptyData: Encodable {}
    let csrf: HuaweiCSRFPayload
    let data: EmptyData
}

struct HuaweiDynamicPostRequest: Encodable {
    let csrf: HuaweiCSRFPayload
    let data: [String: JSONValue]
}

struct HuaweiGenericResponseDTO: Decodable {
    let errorCategory: String?
    let errcode: Int?
    let err: Int?
    let count: Int?
    let csrf_param: String?
    let csrf_token: String?

    enum CodingKeys: String, CodingKey {
        case errorCategory
        case errcode
        case err
        case count
        case csrf_param
        case csrf_token
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        errorCategory = try? container.decodeIfPresent(String.self, forKey: .errorCategory)
        errcode = container.decodeFlexibleInt(forKey: .errcode)
        err = container.decodeFlexibleInt(forKey: .err)
        count = container.decodeFlexibleInt(forKey: .count)
        csrf_param = try? container.decodeIfPresent(String.self, forKey: .csrf_param)
        csrf_token = try? container.decodeIfPresent(String.self, forKey: .csrf_token)
    }
}

// MARK: - Flexible Decoding Helpers

private extension KeyedDecodingContainer {
    func decodeFlexibleInt(forKey key: K) -> Int? {
        if let intValue = try? decodeIfPresent(Int.self, forKey: key) {
            return intValue
        }
        if let stringValue = try? decodeIfPresent(String.self, forKey: key) {
            return Int(stringValue.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        if let boolValue = try? decodeIfPresent(Bool.self, forKey: key) {
            return boolValue ? 1 : 0
        }
        return nil
    }
}

// MARK: - Huawei HG630 V2 Router API Client

actor HuaweiRouterAPI {
    private let sessionDelegate: RouterSessionDelegate
    private let cookieStorage: HTTPCookieStorage?
    private let session: URLSession

    var routerHost: String = "192.168.1.1"
    var currentCSRF: CSRFTokens?
    private var sessionCookieHeader: String?
    var discoveredWLANBasicPath: String?
    var discoveredWLANSSID2Path: String?
    var discoveredDNSEndpointPath: String?
    var discoveredVDSLPath: String?
    var discoveredDHCPLeasePath: String?
    var discoveredLogsPath: String?
    var discoveredWANPath: String?
    private var lastKnownFilterSSID2Name: String?
    private var hostInfoSupportsCacheBuster: Bool = true
    private var filterSupportsCacheBuster: Bool = true
    private var dnsSupportsCacheBuster: Bool = true
    private var activeCredentials: (routerIP: String, username: String, password: String)?
    private var recentlyUnblockedMAC: String?
    var diagnostics = RouterDiagnostics.empty

    init() {
        let delegate = RouterSessionDelegate(trustedHost: "192.168.1.1")

        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpShouldSetCookies = true
        config.httpCookieAcceptPolicy = .always
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 30
        config.waitsForConnectivity = false
        config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData

        self.sessionDelegate = delegate
        self.cookieStorage = config.httpCookieStorage
        self.session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
    }

    deinit {
        session.invalidateAndCancel()
    }

    // MARK: - Public API

    func currentHost() -> String {
        routerHost
    }

    func setRecentlyUnblockedMAC(_ mac: String?) {
        let normalized = mac.flatMap { MACAddressAnalyzer.normalize($0) }
        recentlyUnblockedMAC = normalized
        diagnostics.recentlyUnblockedMAC = normalized ?? ""
    }

    func getDiagnostics() -> RouterDiagnostics {
        diagnostics
    }

    func login(routerIP: String, username: String, password: String) async throws {
        try await performLogin(routerIP: routerIP, username: username, password: password, preserveDiagnostics: false)
        activeCredentials = (routerIP, username, password)
    }

    func logout() async {
        defer {
            activeCredentials = nil
            recentlyUnblockedMAC = nil
            clearSessionState(preserveDiagnostics: false)
        }

        guard let csrf = (try? await fetchAdvancePageCSRF()) ?? currentCSRF else {
            return
        }

        let payload = HuaweiLogoutRequest(
            csrf: HuaweiCSRFPayload(csrf),
            data: HuaweiLogoutRequest.EmptyData()
        )
        _ = try? await performPOST(
            path: "/api/system/user_logout",
            body: payload,
            refererPath: "/html/advance.html"
        )
    }

    // MARK: - Connected Devices (/api/system/HostInfo)

    func fetchConnectedDevices() async throws -> [RouterDevice] {
        try await withAutoReauth {
            try await fetchConnectedDevicesOnce()
        }
    }

    private func fetchConnectedDevicesOnce() async throws -> [RouterDevice] {
        var usedPath = "/api/system/HostInfo"
        let data: Data
        let httpResponse: HTTPURLResponse

        if hostInfoSupportsCacheBuster {
            let cacheBusterPath = "/api/system/HostInfo?_=\(Int64(Date().timeIntervalSince1970 * 1000))"
            let (bustData, bustResponse) = try await performGET(
                path: cacheBusterPath,
                isXHR: true,
                refererPath: "/html/advance.html"
            )

            if bustResponse.statusCode == 404 {
                // Check whether Huawei rejected the query string OR whether the session expired
                let (plainData, plainResponse) = try await performGET(
                    path: "/api/system/HostInfo",
                    isXHR: true,
                    refererPath: "/html/advance.html"
                )
                if plainResponse.statusCode == 200 {
                    // Huawei rejects query params on HostInfo; disable cache-buster param for future calls
                    hostInfoSupportsCacheBuster = false
                    usedPath = "/api/system/HostInfo"
                    data = plainData
                    httpResponse = plainResponse
                } else {
                    // Plain HostInfo also returned 404/401/403 -> Huawei expired session!
                    data = plainData
                    httpResponse = plainResponse
                }
            } else {
                usedPath = cacheBusterPath
                data = bustData
                httpResponse = bustResponse
            }
        } else {
            let result = try await performGET(
                path: "/api/system/HostInfo",
                isXHR: true,
                refererPath: "/html/advance.html"
            )
            data = result.0
            httpResponse = result.1
        }

        // Huawei HG630 V2 returns HTTP 404 with empty body on /api/system/HostInfo when SessionID_R3 expires
        if httpResponse.statusCode == 404 {
            throw RouterError.sessionExpired
        }
        try ensureAuthenticatedResponse(data: data, response: httpResponse)

        let cleanData = HuaweiJSONSanitizer.sanitize(data)
        let rawText = String(data: cleanData, encoding: .utf8) ?? ""
        diagnostics.hostInfoSampleRaw = String(rawText.prefix(1500))

        let rawObjects = try decodeJSONObjectArray(
            from: cleanData,
            rawText: rawText,
            statusCode: httpResponse.statusCode,
            endpointLabel: "/api/system/HostInfo"
        )

        // Capture raw HostInfo JSON for the most recently unblocked MAC (for diagnostics)
        if let targetMAC = recentlyUnblockedMAC {
            let matchingRaw = rawObjects.filter { obj in
                let rawMAC = obj.firstValue(forCaseInsensitiveKeys: ["MACAddress", "MacAddress", "SourceMACAddress", "MAC"])?.value.stringValue ?? ""
                return MACAddressAnalyzer.normalize(rawMAC) == targetMAC
            }
            if matchingRaw.isEmpty {
                diagnostics.recentlyUnblockedHostRaw = "MAC \(targetMAC) not found in HostInfo (\(rawObjects.count) total entries)."
            } else {
                diagnostics.recentlyUnblockedHostRaw = formatPrettyJSON(matchingRaw)
            }
        }

        let devices: [RouterDevice] = rawObjects.compactMap { raw in
            let rawMAC = raw.firstValue(forCaseInsensitiveKeys: ["MACAddress", "MacAddress", "SourceMACAddress", "MAC"])?.value.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let normalizedMAC = MACAddressAnalyzer.normalize(rawMAC) ?? rawMAC.uppercased()
            let ip = raw.firstValue(forCaseInsensitiveKeys: ["IPAddress", "IpAddress", "IP"])?.value.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

            let hostNameCandidate = raw.firstValue(forCaseInsensitiveKeys: ["HostName", "ActualName", "DeviceName", "Name"])?.value.stringValue ?? ""
            let fallbackName = raw.value(forCaseInsensitiveKey: "ActualName")?.stringValue ?? ""
            let name = hostNameCandidate.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? fallbackName : hostNameCandidate

            guard !normalizedMAC.isEmpty || !ip.isEmpty else {
                return nil
            }

            let interfaceType = raw.firstValue(forCaseInsensitiveKeys: ["InterfaceType", "ConnectType", "AccessType", "Type"])?.value.stringValue
            let layer2Interface = raw.firstValue(forCaseInsensitiveKeys: ["Layer2Interface", "Layer2", "Interface", "Port", "PortID"])?.value.stringValue
            let ssidHint = raw.firstValue(forCaseInsensitiveKeys: ["SSID", "AssociatedDevice", "WifiMode"])?.value.stringValue
            let iconHint = raw.firstValue(forCaseInsensitiveKeys: ["IconType"])?.value.stringValue

            let connection = ConnectionType.infer(
                interfaceType: interfaceType,
                layer2Interface: layer2Interface,
                extraHints: [ssidHint, iconHint]
            )

            let isActive = parseHostIsActive(from: raw)
            let addressSource = raw.firstValue(forCaseInsensitiveKeys: ["AddressSource"])?.value.stringValue
            let leaseTime = raw.firstValue(forCaseInsensitiveKeys: ["LeaseTimeRemaining", "LeaseTime"])?.value.intValue

            let isPrivate = MACAddressAnalyzer.isLocallyAdministered(normalizedMAC)
            let vendor = isPrivate ? nil : MACAddressAnalyzer.vendorName(for: normalizedMAC)
            let identifier = normalizedMAC.isEmpty ? "\(ip)-\(name)" : normalizedMAC

            return RouterDevice(
                id: identifier,
                hostName: name,
                ipAddress: ip.isEmpty ? "—" : ip,
                macAddress: normalizedMAC,
                connectionType: connection,
                isActive: isActive,
                addressSource: addressSource,
                leaseTimeRemaining: leaseTime,
                vendorName: vendor,
                isPrivateMAC: isPrivate
            )
        }

        // Deduplicate by MAC address (preferring active entries, then known interface/IP) and sort online first
        var deduplicated: [String: RouterDevice] = [:]
        for device in devices {
            if let existing = deduplicated[device.id] {
                if shouldReplace(existing: existing, with: device) {
                    deduplicated[device.id] = device
                }
            } else {
                deduplicated[device.id] = device
            }
        }

        let sorted = deduplicated.values.sorted { lhs, rhs in
            if lhs.isActive != rhs.isActive {
                return lhs.isActive && !rhs.isActive
            }
            return lhs.ipAddress.localizedStandardCompare(rhs.ipAddress) == .orderedAscending
        }

        let activeCount = sorted.filter { $0.isActive }.count
        diagnostics.hostInfoSummary = "HTTP \(httpResponse.statusCode) • Online: \(activeCount) / Total: \(sorted.count) (raw: \(rawObjects.count))\nPath: \(usedPath)"

        return sorted
    }

    private func parseHostIsActive(from raw: [String: JSONValue]) -> Bool {
        if let val = raw.firstValue(forCaseInsensitiveKeys: ["Active", "Online", "IsActive", "Status", "State", "ConnectStatus"])?.value {
            if let b = val.boolValue {
                return b
            }
            if let s = val.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
                if ["1", "true", "yes", "online", "active", "connected", "up"].contains(s) {
                    return true
                }
                if ["0", "false", "no", "offline", "inactive", "disconnected", "down"].contains(s) {
                    return false
                }
            }
        }
        return false
    }

    private func shouldReplace(existing: RouterDevice, with candidate: RouterDevice) -> Bool {
        if !existing.isActive && candidate.isActive {
            return true
        }
        if existing.isActive == candidate.isActive {
            if existing.connectionType == .unknown && candidate.connectionType != .unknown {
                return true
            }
            if existing.ipAddress == "—" && candidate.ipAddress != "—" {
                return true
            }
        }
        return false
    }

    // MARK: - WLAN MAC Filter (/api/ntwk/wlanfilterone)

    func fetchWLANFilterConfigs() async throws -> [SSIDSlot: WLANFilterConfig] {
        try await withAutoReauth {
            try await fetchWLANFilterConfigsOnce()
        }
    }

    private func fetchWLANFilterConfigsOnce() async throws -> [SSIDSlot: WLANFilterConfig] {
        let data: Data
        let httpResponse: HTTPURLResponse

        if filterSupportsCacheBuster {
            let cacheBusterPath = "/api/ntwk/wlanfilterone?_=\(Int64(Date().timeIntervalSince1970 * 1000))"
            let (bustData, bustResponse) = try await performGET(
                path: cacheBusterPath,
                isXHR: true,
                refererPath: "/html/advance.html"
            )
            if bustResponse.statusCode == 404 {
                let (plainData, plainResponse) = try await performGET(
                    path: "/api/ntwk/wlanfilterone",
                    isXHR: true,
                    refererPath: "/html/advance.html"
                )
                if plainResponse.statusCode == 200 {
                    filterSupportsCacheBuster = false
                }
                data = plainData
                httpResponse = plainResponse
            } else {
                data = bustData
                httpResponse = bustResponse
            }
        } else {
            let result = try await performGET(
                path: "/api/ntwk/wlanfilterone",
                isXHR: true,
                refererPath: "/html/advance.html"
            )
            data = result.0
            httpResponse = result.1
        }

        if httpResponse.statusCode == 404 {
            throw RouterError.sessionExpired
        }
        try ensureAuthenticatedResponse(data: data, response: httpResponse)

        let cleanData = HuaweiJSONSanitizer.sanitize(data)
        let rawText = String(data: cleanData, encoding: .utf8) ?? "<unreadable>"
        diagnostics.wlanFilterGetRaw = "HTTP \(httpResponse.statusCode)\n\(String(rawText.prefix(2500)))"

        let rawObjects = try decodeJSONObjectArray(
            from: cleanData,
            rawText: rawText,
            statusCode: httpResponse.statusCode,
            endpointLabel: "/api/ntwk/wlanfilterone"
        )

        var result: [SSIDSlot: WLANFilterConfig] = [
            .ssid1: .empty(for: .ssid1),
            .ssid2: .empty(for: .ssid2)
        ]

        for (index, raw) in rawObjects.enumerated() {
            let rawID = raw.firstValue(forCaseInsensitiveKeys: ["ID", "id"])?.value.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
            let slot: SSIDSlot
            if let id = rawID, let matched = SSIDSlot.from(configurationID: id) {
                slot = matched
            } else if index == 0 {
                slot = .ssid1
            } else if index == 1 {
                slot = .ssid2
            } else {
                continue
            }

            let resolvedID = (rawID?.isEmpty == false ? rawID : nil) ?? slot.wlanConfigurationID
            let frequencyBand = raw.firstValue(forCaseInsensitiveKeys: ["FrequencyBand"])?.value.stringValue ?? "2.4GHz"
            let enabled = raw.firstValue(forCaseInsensitiveKeys: ["MACAddressControlEnabled", "MacAddressControlEnabled", "MacFilterEnable", "Enable"])?.value.boolValue ?? false

            let policyValue: Int = {
                guard let policyVal = raw.firstValue(forCaseInsensitiveKeys: ["MacFilterPolicy", "MACFilterPolicy", "Policy", "FilterMode"])?.value else {
                    return 0
                }
                if let intVal = policyVal.intValue {
                    return intVal
                }
                if let strVal = policyVal.stringValue?.lowercased() {
                    if strVal.contains("white") || strVal == "allow" || strVal == "1" {
                        return 1
                    }
                }
                return 0
            }()

            let extracted = extractMACFilters(from: raw)
            let deduplicated = deduplicateMACFilters(extracted.entries)
            let ssidName = raw.value(forCaseInsensitiveKey: "SSID")?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)

            if slot == .ssid2, let validName = ssidName, !validName.isEmpty {
                lastKnownFilterSSID2Name = validName
            }

            result[slot] = WLANFilterConfig(
                id: resolvedID,
                frequencyBand: frequencyBand.isEmpty ? "2.4GHz" : frequencyBand,
                macAddressControlEnabled: enabled,
                macFilterPolicy: policyValue,
                macFilters: deduplicated,
                ssidName: (ssidName?.isEmpty == false) ? ssidName : nil,
                macFiltersFieldKey: extracted.containerKey,
                macEntryFieldKey: extracted.entryKey,
                rawFields: raw
            )
        }

        return result
    }

    func updateWLANFilter(_ config: WLANFilterConfig) async throws {
        try await withAutoReauth {
            try await postWLANFilter(config, allowCSRFRetry: true)
        }
    }

    // MARK: - WLAN Basic Wi-Fi Settings (SSID 1: /api/ntwk/WlanBasic, SSID 2: /api/ntwk/wlan_ssids)

    func fetchWLANBasicConfigs() async throws -> [SSIDSlot: WLANBasicConfig] {
        try await withAutoReauth {
            try await fetchWLANBasicConfigsOnce()
        }
    }

    private func fetchWLANBasicConfigsOnce() async throws -> [SSIDSlot: WLANBasicConfig] {
        var candidates: [String] = []
        if let cached = discoveredWLANBasicPath {
            candidates.append(cached)
        }
        let standardCandidates = [
            "/api/ntwk/WlanBasic",
            "/api/ntwk/WlanBasicSettings",
            "/api/ntwk/WlanSettings",
            "/api/ntwk/WlanConfig",
            "/api/ntwk/WlanConfiguration",
            "/api/ntwk/wlanbasicone",
            "/api/ntwk/wlan_basic",
            "/api/ntwk/wlanconfig",
            "/api/ntwk/wlansettings",
            "/api/ntwk/wlanbasic",
            "/api/ntwk/Wlan"
        ]
        for path in standardCandidates where !candidates.contains(path) {
            candidates.append(path)
        }

        var probeLines: [String] = []
        var foundPrimary: (path: String, configs: [SSIDSlot: WLANBasicConfig])? = nil

        if let found = try await probeWLANBasicCandidates(candidates, probeLog: &probeLines) {
            discoveredWLANBasicPath = found.path
            diagnostics.wlanBasicEndpoint = found.path
            foundPrimary = found
        } else {
            let discoveredFromJS = await discoverWLANPathsFromRouterUI()
            let extraCandidates = discoveredFromJS.filter { !candidates.contains($0) }
            if !extraCandidates.isEmpty {
                probeLines.append("JS discovered: \(extraCandidates.joined(separator: ", "))")
                if let found = try await probeWLANBasicCandidates(extraCandidates, probeLog: &probeLines) {
                    discoveredWLANBasicPath = found.path
                    diagnostics.wlanBasicEndpoint = found.path
                    foundPrimary = found
                }
            }
        }

        guard var configs = foundPrimary?.configs else {
            let logSummary = probeLines.joined(separator: "\n")
            diagnostics.probeLog = logSummary
            if discoveredWLANBasicPath != nil {
                throw RouterError.sessionExpired
            }
            throw RouterError.invalidResponse("Could not locate Wi-Fi settings endpoint on router.\nProbed:\n\(logSummary)")
        }

        // Guest Wi-Fi (SSID 2) uses the dedicated Huawei HG630 V2 Other SSID endpoint:
        // GET /api/ntwk/wlan_ssids?showpass=true (fallback: showpass=false)
        var ssid2DebugLines: [String] = []
        if let guestConfig = try await fetchGuestSSID2Config(probeLog: &probeLines, debugLines: &ssid2DebugLines) {
            configs[.ssid2] = guestConfig
            discoveredWLANSSID2Path = "/api/ntwk/wlan_ssids"
        } else if configs[.ssid2]?.isLoadedFromRouter != true {
            var fallback = WLANBasicConfig.empty(for: .ssid2)
            if let hintName = lastKnownFilterSSID2Name, !hintName.isEmpty {
                fallback.ssid = hintName
            }
            configs[.ssid2] = fallback
            ssid2DebugLines.append("GET /api/ntwk/wlan_ssids did not return a valid SSID 2 object.")
        }

        diagnostics.wlanSSID2DebugRaw = ssid2DebugLines.joined(separator: "\n")
        diagnostics.probeLog = probeLines.joined(separator: "\n")
        return configs
    }

    func updateWLANBasic(_ config: WLANBasicConfig, updatePassword: Bool) async throws {
        try await withAutoReauth {
            if config.ssidSlot == .ssid2 || config.usesMultiSSIDSchema {
                try await postGuestSSID2(config, updatePassword: updatePassword, allowCSRFRetry: true)
                await waitForWLANEffectIfSupported()
            } else {
                let targetPath = discoveredWLANBasicPath ?? config.endpointPath
                try await postWLANBasic(config, path: targetPath, updatePassword: updatePassword, allowCSRFRetry: true)
            }
        }
    }

    // MARK: - LAN DHCP DNS Filter / Protection (/api/ntwk/lan_server + Auto-Discovery)

    func fetchDNSConfig() async throws -> RouterDNSConfig {
        try await withAutoReauth {
            try await fetchDNSConfigOnce()
        }
    }

    /// Safe `GET` -> modify ONLY DNS fields -> `POST` flow with fresh CSRF tokens from `/html/advance.html`.
    /// Preserves all untouched DHCP fields (`MinIP`, `MaxIP`, `ServerEnable`, `DHCPLeaseTime`, `ID`, etc.).
    func updateDNSConfig(
        profile: DNSFilterProfile,
        primaryDNS: String,
        secondaryDNS: String
    ) async throws -> RouterDNSConfig {
        try await withAutoReauth {
            // 1. Always fetch a fresh snapshot from the router before modifying DNS fields
            let current = try await fetchDNSConfigOnce()
            let targetPath = discoveredDNSEndpointPath ?? current.endpointPath

            let enableManual: Bool
            let resolvedPrimary: String
            let resolvedSecondary: String

            switch profile {
            case .auto:
                enableManual = false
                resolvedPrimary = ""
                resolvedSecondary = ""
            case .adGuard:
                enableManual = true
                resolvedPrimary = DNSFilterProfile.adGuard.presetPrimaryDNS ?? "94.140.14.14"
                resolvedSecondary = DNSFilterProfile.adGuard.presetSecondaryDNS ?? "94.140.15.15"
            case .familyProtection:
                enableManual = true
                resolvedPrimary = DNSFilterProfile.familyProtection.presetPrimaryDNS ?? "94.140.14.15"
                resolvedSecondary = DNSFilterProfile.familyProtection.presetSecondaryDNS ?? "94.140.15.16"
            case .custom:
                guard let normalizedPrimary = IPv4Validator.normalize(primaryDNS) else {
                    throw RouterError.invalidDNSAddress("Primary DNS must be a valid IPv4 address (e.g. 45.90.28.0).")
                }
                let trimmedSecondary = secondaryDNS.trimmingCharacters(in: .whitespacesAndNewlines)
                let normalizedSecondary: String
                if trimmedSecondary.isEmpty {
                    normalizedSecondary = ""
                } else if let validSecondary = IPv4Validator.normalize(trimmedSecondary) {
                    normalizedSecondary = validSecondary
                } else {
                    throw RouterError.invalidDNSAddress("Secondary DNS must be a valid IPv4 address or left blank.")
                }
                enableManual = true
                resolvedPrimary = normalizedPrimary
                resolvedSecondary = normalizedSecondary
            }

            try await postDNSConfig(
                baseConfig: current,
                path: targetPath,
                enableManual: enableManual,
                primaryDNS: resolvedPrimary,
                secondaryDNS: resolvedSecondary,
                allowCSRFRetry: true
            )

            // Return optimistic updated config (caller also re-fetches fresh GET after brief delay)
            var updated = current
            updated.isManualDNSEnabled = enableManual
            updated.primaryDNS = resolvedPrimary
            updated.secondaryDNS = resolvedSecondary
            return updated
        }
    }

    // MARK: - Internal Login & Auto Re-Authentication

    private func performLogin(
        routerIP: String,
        username: String,
        password: String,
        preserveDiagnostics: Bool
    ) async throws {
        let sanitizedHost = try normalizeRouterHost(routerIP)
        routerHost = sanitizedHost
        sessionDelegate.trustedHost = sanitizedHost

        clearSessionState(preserveDiagnostics: preserveDiagnostics)

        let csrf = try await fetchInitialSessionAndCSRF()
        currentCSRF = csrf

        let hashedPassword = CryptoHelper.huaweiLoginPasswordHash(
            username: username,
            password: password,
            csrfParam: csrf.param,
            csrfToken: csrf.token
        )

        let payload = HuaweiLoginRequest(
            csrf: HuaweiCSRFPayload(csrf),
            data: HuaweiLoginRequest.DataBody(
                UserName: username,
                Password: hashedPassword
            )
        )

        let (data, httpResponse) = try await performPOST(
            path: "/api/system/user_login",
            body: payload,
            refererPath: "/"
        )

        if let headerCSRF = HuaweiJSONSanitizer.extractCSRFTokens(fromHeaders: httpResponse.allHeaderFields) {
            currentCSRF = headerCSRF
        }

        let cleanData = HuaweiJSONSanitizer.sanitize(data)
        guard let decoded = try? JSONDecoder().decode(HuaweiGenericResponseDTO.self, from: cleanData) else {
            let preview = String(data: cleanData, encoding: .utf8) ?? "non-UTF8 body"
            throw RouterError.invalidResponse(String(preview.prefix(160)))
        }

        if let param = decoded.csrf_param, let token = decoded.csrf_token, !param.isEmpty, !token.isEmpty {
            currentCSRF = CSRFTokens(param: param, token: token)
        }

        try validateLoginResponse(decoded)

        if let refreshedCSRF = try? await fetchAdvancePageCSRF() {
            currentCSRF = refreshedCSRF
        }
    }

    /// Transparently re-authenticates once if Huawei HG630 V2 invalidated `SessionID_R3`
    /// (for example after Wi-Fi filter/config apply or idle timeout, where Huawei returns HTTP 404).
    func withAutoReauth<T>(_ operation: () async throws -> T) async throws -> T {
        do {
            return try await operation()
        } catch RouterError.sessionExpired {
            guard let creds = activeCredentials else {
                throw RouterError.sessionExpired
            }
            do {
                try await performLogin(
                    routerIP: creds.routerIP,
                    username: creds.username,
                    password: creds.password,
                    preserveDiagnostics: true
                )
            } catch {
                throw RouterError.sessionExpired
            }
            return try await operation()
        }
    }

    func formatPrettyJSON(_ rawObjects: [[String: JSONValue]]) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(rawObjects),
           let str = String(data: data, encoding: .utf8) {
            return String(str.prefix(3000))
        }
        return "<unable to format JSON>"
    }

    // MARK: - Private WLAN Basic Discovery & Parsing Helpers

    private func probeWLANBasicCandidates(
        _ paths: [String],
        probeLog: inout [String]
    ) async throws -> (path: String, configs: [SSIDSlot: WLANBasicConfig])? {
        for path in paths {
            let (data, httpResponse) = try await performGET(
                path: path,
                isXHR: true,
                refererPath: "/html/advance.html"
            )

            if httpResponse.statusCode == 401 || httpResponse.statusCode == 403 {
                throw RouterError.sessionExpired
            }

            if httpResponse.statusCode == 404 {
                probeLog.append("\(path) → HTTP 404")
                continue
            }

            let cleanData = HuaweiJSONSanitizer.sanitize(data)
            let rawText = String(data: cleanData, encoding: .utf8) ?? ""
            let lowerText = rawText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

            var rawObjects: [[String: JSONValue]] = []
            if lowerText.hasPrefix("<!doctype html") || lowerText.hasPrefix("<html") {
                rawObjects = extractEmbeddedJSONObjects(from: rawText)
                if rawObjects.isEmpty {
                    probeLog.append("\(path) → HTTP \(httpResponse.statusCode) (HTML)")
                    continue
                }
            } else if httpResponse.statusCode >= 400 {
                probeLog.append("\(path) → HTTP \(httpResponse.statusCode): \(String(rawText.prefix(80)))")
                continue
            } else if let decoded = try? decodeJSONObjectArray(
                from: cleanData,
                rawText: rawText,
                statusCode: httpResponse.statusCode,
                endpointLabel: path
            ) {
                rawObjects = decoded
            } else {
                rawObjects = extractEmbeddedJSONObjects(from: rawText)
            }

            guard !rawObjects.isEmpty else {
                probeLog.append("\(path) → HTTP \(httpResponse.statusCode) (empty/non-array)")
                continue
            }

            // Confirm the JSON actually contains Wi-Fi basic configuration fields
            let looksLikeWLAN = rawObjects.contains { obj in
                obj.firstValue(forCaseInsensitiveKeys: [
                    "SSID", "WifiSsid", "SsidName", "PreSharedKey", "KeyPassphrase",
                    "WpaPreSharedKey", "MaxAssociateNum", "AssociateDeviceNum", "X_AssociateDeviceNum"
                ]) != nil
            }
            guard looksLikeWLAN else {
                probeLog.append("\(path) → HTTP \(httpResponse.statusCode) (no SSID/WLAN keys)")
                continue
            }

            probeLog.append("\(path) → HTTP \(httpResponse.statusCode) ✓ (\(rawObjects.count) SSIDs)")
            let redactedJSON = formatRedactedPrettyJSON(rawObjects)
            diagnostics.wlanBasicGetRaw = "GET \(path) (HTTP \(httpResponse.statusCode))\n\(redactedJSON)"

            let configs = parseWLANBasicObjects(rawObjects, endpointPath: path)
            return (path, configs)
        }
        return nil
    }

    /// Fetches Guest Wi-Fi (SSID 2) directly from the exact Huawei HG630 V2 Other SSID endpoint:
    /// 1) Tries `GET /api/ntwk/wlan_ssids?showpass=true` first (to read real passphrase for UI & QR code).
    /// 2) Falls back to `GET /api/ntwk/wlan_ssids?showpass=false` if `showpass=true` fails or returns invalid data.
    private func fetchGuestSSID2Config(
        probeLog: inout [String],
        debugLines: inout [String]
    ) async throws -> WLANBasicConfig? {
        let paths = [
            "/api/ntwk/wlan_ssids?showpass=true",
            "/api/ntwk/wlan_ssids?showpass=false"
        ]

        var bestValidFallback: (config: WLANBasicConfig, redacted: String, path: String, statusCode: Int)? = nil

        for (index, path) in paths.enumerated() {
            let (data, httpResponse) = try await performGET(
                path: path,
                isXHR: true,
                refererPath: "/html/advance.html"
            )

            if httpResponse.statusCode == 401 || httpResponse.statusCode == 403 {
                throw RouterError.sessionExpired
            }

            if httpResponse.statusCode >= 400 {
                probeLog.append("[SSID2] \(path) → HTTP \(httpResponse.statusCode)")
                debugLines.append("GET \(path) → HTTP \(httpResponse.statusCode)")
                continue
            }

            let cleanData = HuaweiJSONSanitizer.sanitize(data)
            let rawText = String(data: cleanData, encoding: .utf8) ?? ""
            let lowerText = rawText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

            if lowerText.hasPrefix("<!doctype html") || lowerText.hasPrefix("<html") {
                probeLog.append("[SSID2] \(path) → HTTP \(httpResponse.statusCode) (HTML)")
                debugLines.append("GET \(path) → HTTP \(httpResponse.statusCode) (HTML redirect)")
                continue
            }

            guard let rawObjects = try? decodeJSONObjectArray(
                from: cleanData,
                rawText: rawText,
                statusCode: httpResponse.statusCode,
                endpointLabel: path
            ), !rawObjects.isEmpty else {
                probeLog.append("[SSID2] \(path) → HTTP \(httpResponse.statusCode) (empty/invalid JSON)")
                debugLines.append("GET \(path) → HTTP \(httpResponse.statusCode) (empty or invalid JSON)")
                continue
            }

            guard let selectedRaw = selectSSID2Object(from: rawObjects) else {
                probeLog.append("[SSID2] \(path) → HTTP \(httpResponse.statusCode) (no SSID 2 entry)")
                continue
            }

            let parsed = parseMultiSSID2Object(selectedRaw, endpointPath: "/api/ntwk/wlan_ssids")
            let redactedJSON = formatRedactedPrettyJSON(rawObjects)

            // If showpass=true succeeded with a real unmasked passphrase, use it immediately!
            // If showpass=true succeeded with a masked password (e.g. "********") or Open security,
            // keep it as valid result (no need to discard valid config, only fall back if showpass=true failed or had empty passphrase on WPA).
            let secLower = (parsed.beaconType ?? "").lowercased()
            let expectsPassphrase = !secLower.isEmpty && secLower != "none" && secLower != "basic"
            if index == 0 && expectsPassphrase && parsed.isPasswordMasked {
                bestValidFallback = (parsed, redactedJSON, path, httpResponse.statusCode)
                probeLog.append("[SSID2] \(path) → HTTP \(httpResponse.statusCode) (password masked, checking showpass=false fallback)")
                debugLines.append("GET \(path) (HTTP \(httpResponse.statusCode)) returned masked passphrase.")
                continue
            }

            probeLog.append("[SSID2] \(path) → HTTP \(httpResponse.statusCode) ✓ (\(parsed.id))")
            debugLines.append("GET \(path) (HTTP \(httpResponse.statusCode)):\n\(redactedJSON)")
            diagnostics.wlanBasicGetRaw += "\n\n--- Guest SSID 2 (/api/ntwk/wlan_ssids) ---\n\(redactedJSON)"
            return parsed
        }

        if let fallback = bestValidFallback {
            probeLog.append("[SSID2] \(fallback.path) → HTTP \(fallback.statusCode) ✓ (using masked config)")
            debugLines.append("Using GET \(fallback.path) (HTTP \(fallback.statusCode), passphrase masked):\n\(fallback.redacted)")
            diagnostics.wlanBasicGetRaw += "\n\n--- Guest SSID 2 (/api/ntwk/wlan_ssids) ---\n\(fallback.redacted)"
            return fallback.config
        }

        return nil
    }

    /// Selects the SSID 2 object from `/api/ntwk/wlan_ssids` matching `WLANConfiguration.2` or `Name == "SSID2"`,
    /// falling back to the first returned object if the endpoint only returns secondary SSIDs.
    private func selectSSID2Object(from rawObjects: [[String: JSONValue]]) -> [String: JSONValue]? {
        if let byID = rawObjects.first(where: { obj in
            guard let id = obj.firstValue(forCaseInsensitiveKeys: ["ID", "id"])?.value.stringValue else { return false }
            let trimmed = id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return trimmed.contains("wlanconfiguration.2")
        }) {
            return byID
        }

        if let byName = rawObjects.first(where: { obj in
            guard let name = obj.firstValue(forCaseInsensitiveKeys: ["Name"])?.value.stringValue else { return false }
            return name.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare("SSID2") == .orderedSame
        }) {
            return byName
        }

        return rawObjects.first
    }

    /// Parses a Huawei HG630 V2 `/api/ntwk/wlan_ssids` JSON object using its exact live schema.
    private func parseMultiSSID2Object(
        _ raw: [String: JSONValue],
        endpointPath: String
    ) -> WLANBasicConfig {
        let rawID = raw.firstValue(forCaseInsensitiveKeys: ["ID", "id"])?.value.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedID = (rawID?.isEmpty == false ? rawID : nil) ?? SSIDSlot.ssid2.wlanConfigurationID

        let ssid = raw.firstValue(forCaseInsensitiveKeys: ["Ssid", "SSID"])?.value.stringValue ?? ""
        let isEnabled = raw.firstValue(forCaseInsensitiveKeys: ["Enable"])?.value.boolValue ?? false
        let isHidden = raw.firstValue(forCaseInsensitiveKeys: ["HideBroadcast"])?.value.boolValue ?? false
        let isolateControl = raw.firstValue(forCaseInsensitiveKeys: ["IsolateControl"])?.value.boolValue ?? false

        let maxClientsMatch = raw.firstValue(forCaseInsensitiveKeys: ["X_AssociateDeviceNum"])
        let maxClients = max(1, maxClientsMatch?.value.intValue ?? 32)
        let maxClientsFound = (maxClientsMatch?.value.intValue != nil)

        let frequency = raw.firstValue(forCaseInsensitiveKeys: ["Frequency"])?.value.stringValue ?? "2.4GHz"
        let secMode = raw.firstValue(forCaseInsensitiveKeys: ["SecMode"])?.value.stringValue ?? "WPAand11i"
        let wpaMixEncModes = raw.firstValue(forCaseInsensitiveKeys: ["WpaMixEncModes"])?.value.stringValue

        let rawPassword = extractPasswordString(from: raw.firstValue(forCaseInsensitiveKeys: ["WpaPreSharedKey"])?.value)
        let masked = rawPassword.isEmpty || rawPassword == "********" || rawPassword.allSatisfy { $0 == "*" }

        return WLANBasicConfig(
            id: resolvedID,
            ssid: ssid,
            password: masked ? "" : rawPassword,
            isPasswordMasked: masked,
            maxConnectedDevices: maxClients,
            isEnabled: isEnabled,
            isHidden: isHidden,
            isolateControl: isolateControl,
            channel: 0,
            transmitPower: 100,
            frequencyBand: frequency.isEmpty ? "2.4GHz" : frequency,
            beaconType: secMode,
            wpaMixEncModes: wpaMixEncModes,
            passwordFieldKey: "WpaPreSharedKey",
            maxDevicesFieldKey: "X_AssociateDeviceNum",
            maxDevicesFieldFound: maxClientsFound,
            enableFieldKey: "Enable",
            hideFieldKey: "HideBroadcast",
            channelFieldKey: "Channel",
            transmitPowerFieldKey: "TransmitPower",
            rawFields: raw,
            endpointPath: endpointPath,
            usesMultiSSIDSchema: true,
            isLoadedFromRouter: true
        )
    }

    /// Extracts JSON object arrays embedded inside Huawei HTML/JS pages (e.g. `var WlanBasic = [...]`).
    private func extractEmbeddedJSONObjects(from text: String) -> [[String: JSONValue]] {
        let patterns = [
            #"(?:var|let|const)\s+[A-Za-z0-9_]*[Ww]lan[A-Za-z0-9_]*\s*=\s*(\[[\s\S]*?\]);"#,
            #"(\[\s*\{[\s\S]*?WLANConfiguration[\s\S]*?\}\s*\])"#
        ]
        let decoder = JSONDecoder()
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { continue }
            let nsRange = NSRange(text.startIndex..<text.endIndex, in: text)
            for match in regex.matches(in: text, options: [], range: nsRange) {
                guard match.numberOfRanges > 1,
                      let range = Range(match.range(at: 1), in: text) else { continue }
                let snippet = String(text[range])
                if let snippetData = snippet.data(using: .utf8),
                   let array = try? decoder.decode([[String: JSONValue]].self, from: snippetData),
                   !array.isEmpty {
                    return array
                }
            }
        }
        return []
    }

    private func discoverWLANPathsFromRouterUI() async -> [String] {
        var foundPaths: [String] = []
        var seen = Set<String>()

        func collectAPIPaths(from text: String) {
            guard let regex = try? NSRegularExpression(pattern: #"/?api/ntwk/[A-Za-z0-9_.-]+"#, options: [.caseInsensitive]) else {
                return
            }
            let nsRange = NSRange(text.startIndex..<text.endIndex, in: text)
            for match in regex.matches(in: text, options: [], range: nsRange) {
                guard let range = Range(match.range, in: text) else { continue }
                var candidate = String(text[range])
                if !candidate.hasPrefix("/") {
                    candidate = "/" + candidate
                }
                let lower = candidate.lowercased()
                if (lower.contains("wlan") || lower.contains("wifi") || lower.contains("ssid") || lower.contains("guest") || lower.contains("multi")),
                   !lower.contains("filter"),
                   !seen.contains(candidate) {
                    seen.insert(candidate)
                    foundPaths.append(candidate)
                }
            }
        }

        // Scan /html/advance.html first
        guard let (htmlData, _) = try? await performGET(path: "/html/advance.html", isXHR: false, refererPath: "/"),
              let html = String(data: htmlData, encoding: .utf8) ?? String(data: htmlData, encoding: .isoLatin1) else {
            return []
        }

        collectAPIPaths(from: html)

        // Extract local <script src="..."> links and scan up to 10 relevant JS bundles
        if let scriptRegex = try? NSRegularExpression(pattern: #"<script[^>]*\bsrc\s*=\s*["']([^"']+\.js[^"']*)["']"#, options: [.caseInsensitive]) {
            let nsRange = NSRange(html.startIndex..<html.endIndex, in: html)
            var scriptPaths: [String] = []
            for match in scriptRegex.matches(in: html, options: [], range: nsRange) {
                guard match.numberOfRanges > 1,
                      let range = Range(match.range(at: 1), in: html) else { continue }
                var src = String(html[range])
                if src.hasPrefix("http") { continue }
                if src.hasPrefix("../") {
                    src = "/" + src.replacingOccurrences(of: "../", with: "")
                } else if !src.hasPrefix("/") {
                    src = "/html/" + src
                }
                if !scriptPaths.contains(src) {
                    scriptPaths.append(src)
                }
            }

            // Prioritize app/ntwk/wlan/guest JS bundles first
            let prioritized = scriptPaths.sorted { lhs, rhs in
                let lLower = lhs.lowercased()
                let rLower = rhs.lowercased()
                let lScore = (lLower.contains("wlan") || lLower.contains("guest") || lLower.contains("ntwk") || lLower.contains("app")) ? 0 : 1
                let rScore = (rLower.contains("wlan") || rLower.contains("guest") || rLower.contains("ntwk") || rLower.contains("app")) ? 0 : 1
                return lScore < rScore
            }

            for jsPath in prioritized.prefix(10) {
                if let (jsData, jsResp) = try? await performGET(path: jsPath, isXHR: false, refererPath: "/html/advance.html"),
                   jsResp.statusCode == 200,
                   let jsText = String(data: jsData, encoding: .utf8) ?? String(data: jsData, encoding: .isoLatin1) {
                    collectAPIPaths(from: jsText)
                }
            }
        }

        return foundPaths
    }

    private func parseWLANBasicObjects(
        _ rawObjects: [[String: JSONValue]],
        endpointPath: String,
        preferSSID2ForSingleObject: Bool = false
    ) -> [SSIDSlot: WLANBasicConfig] {
        var result: [SSIDSlot: WLANBasicConfig] = [
            .ssid1: .empty(for: .ssid1),
            .ssid2: .empty(for: .ssid2)
        ]

        let ssidCandidateKeys = ["WifiSsid", "SSID", "SsidName", "Name"]
        let passwordCandidateKeys = ["WpaPreSharedKey", "PreSharedKey", "KeyPassphrase", "WPAPreSharedKey", "X_PreSharedKey", "WifiWpaKey", "WifiAuthKey", "Password"]
        let maxDevicesCandidateKeys = [
            "X_AssociateDeviceNum",
            "MaxAssociateNum",
            "AssociateDeviceNum",
            "MaxStaNum",
            "MaxUserNum",
            "X_MaxUserNum",
            "MaxClientNum",
            "MaxDeviceNum",
            "MaxAssociatedDevices",
            "WifiMaxAssoc",
            "TotalAssociations"
        ]

        for (index, raw) in rawObjects.enumerated() {
            let rawID = raw.firstValue(forCaseInsensitiveKeys: ["ID", "id", "Domain"])?.value.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
            let rawSSIDIndex = raw.firstValue(forCaseInsensitiveKeys: ["SSIDIndex", "SsidIndex", "InstanceID"])?.value.intValue
            let rawSlotName = raw.firstValue(forCaseInsensitiveKeys: ["Name", "SsidSlot"])?.value.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)

            let slot: SSIDSlot
            if let id = rawID, let matched = SSIDSlot.from(configurationID: id) {
                slot = matched
            } else if rawSSIDIndex == 2 {
                slot = .ssid2
            } else if rawSSIDIndex == 1 {
                slot = .ssid1
            } else if let name = rawSlotName, let matched = SSIDSlot.from(configurationID: name) {
                slot = matched
            } else if preferSSID2ForSingleObject && rawObjects.count == 1 {
                slot = .ssid2
            } else if index == 0 {
                slot = .ssid1
            } else if index == 1 {
                slot = .ssid2
            } else {
                continue
            }

            let resolvedID = (rawID?.isEmpty == false ? rawID : nil) ?? slot.wlanConfigurationID
            let ssid = raw.firstValue(forCaseInsensitiveKeys: ssidCandidateKeys)?.value.stringValue ?? ""
            let enableMatch = raw.firstValue(forCaseInsensitiveKeys: ["WifiSsidEnable", "Enable", "GuestEnable", "WifiEnable"])
            let isEnabled = enableMatch?.value.boolValue ?? (slot == .ssid1)
            let detectedEnableKey = enableMatch?.key ?? "WifiSsidEnable"

            let hideMatch = raw.firstValue(forCaseInsensitiveKeys: ["WifiHideBroadcast", "HideBroadcast", "SsidAdvertisementEnabled", "HideSSID"])
            let detectedHideKey = hideMatch?.key ?? "WifiHideBroadcast"
            let isHidden: Bool = {
                guard let match = hideMatch, let val = match.value.boolValue else { return false }
                if match.key.lowercased().contains("advertisement") {
                    return !val
                }
                return val
            }()

            let channelMatch = raw.firstValue(forCaseInsensitiveKeys: ["Channel", "WifiChannel", "AutoChannel"])
            let detectedChannelKey = channelMatch?.key ?? "Channel"
            let channel = channelMatch?.value.intValue ?? 0

            let powerMatch = raw.firstValue(forCaseInsensitiveKeys: ["TransmitPower", "TxPower", "WifiTxPower"])
            let detectedPowerKey = powerMatch?.key ?? "TransmitPower"
            let transmitPower = powerMatch?.value.intValue ?? 100

            let frequencyBand = raw.firstValue(forCaseInsensitiveKeys: ["FrequencyBand"])?.value.stringValue ?? "2.4GHz"
            let beaconType = raw.firstValue(forCaseInsensitiveKeys: ["BeaconType", "SecurityMode", "AuthMode"])?.value.stringValue

            // Extract password (supporting string or nested object/array forms)
            let passwordMatch = raw.firstValue(forCaseInsensitiveKeys: passwordCandidateKeys)
            let detectedPasswordKey = passwordMatch?.key ?? "WpaPreSharedKey"
            let rawPassword = extractPasswordString(from: passwordMatch?.value)
            let masked = rawPassword.isEmpty || rawPassword == "********" || rawPassword.allSatisfy { $0 == "*" }

            // Extract max connected devices directly from router JSON (exact key list + fuzzy fallback)
            let resolvedMax = detectMaxConnectedDevices(from: raw, candidateKeys: maxDevicesCandidateKeys)

            result[slot] = WLANBasicConfig(
                id: resolvedID,
                ssid: ssid,
                password: masked ? "" : rawPassword,
                isPasswordMasked: masked,
                maxConnectedDevices: resolvedMax.value,
                isEnabled: isEnabled,
                isHidden: isHidden,
                channel: channel,
                transmitPower: transmitPower,
                frequencyBand: frequencyBand,
                beaconType: beaconType,
                passwordFieldKey: detectedPasswordKey,
                maxDevicesFieldKey: resolvedMax.key,
                maxDevicesFieldFound: resolvedMax.found,
                enableFieldKey: detectedEnableKey,
                hideFieldKey: detectedHideKey,
                channelFieldKey: detectedChannelKey,
                transmitPowerFieldKey: detectedPowerKey,
                rawFields: raw,
                endpointPath: endpointPath,
                isLoadedFromRouter: true
            )
        }

        return result
    }

    private func detectMaxConnectedDevices(
        from raw: [String: JSONValue],
        candidateKeys: [String]
    ) -> (key: String, value: Int, found: Bool) {
        // 1. Check prioritized exact candidate keys (case-insensitive)
        for candidate in candidateKeys {
            if let match = raw.firstValue(forCaseInsensitiveKeys: [candidate]),
               let intVal = match.value.intValue,
               intVal > 0 {
                return (match.key, max(1, intVal), true)
            }
        }

        // 2. Fuzzy fallback scan for firmware-specific key names containing assoc/maxsta/maxuser/maxclient
        let sortedKeys = raw.keys.sorted()
        for key in sortedKeys {
            let lower = key.lowercased()
            let looksLikeLimit = lower.contains("assoc")
                || lower.contains("maxuser")
                || lower.contains("maxsta")
                || lower.contains("maxclient")
                || lower.contains("maxdev")
                || (lower.contains("max") && lower.contains("num"))
            if looksLikeLimit,
               let intVal = raw[key]?.intValue,
               intVal >= 1 && intVal <= 128 {
                return (key, intVal, true)
            }
        }

        return ("AssociateDeviceNum", 32, false)
    }

    private func formatRedactedPrettyJSON(_ rawObjects: [[String: JSONValue]]) -> String {
        let redactedObjects = rawObjects.map { redactSensitiveFields(in: $0) }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(redactedObjects),
           let str = String(data: data, encoding: .utf8) {
            return String(str.prefix(4000))
        }
        return "<unable to format diagnostics JSON>"
    }

    private func redactSensitiveFields(in dict: [String: JSONValue]) -> [String: JSONValue] {
        var copy: [String: JSONValue] = [:]
        for (key, value) in dict {
            let lower = key.lowercased()
            let isSecret = lower.contains("password")
                || lower.contains("passphrase")
                || lower.contains("presharedkey")
                || lower.contains("wpakey")
                || lower.contains("authkey")
                || lower.contains("wepkey")
                || lower.contains("csrf")
                || lower == "key1" || lower == "key2" || lower == "key3" || lower == "key4"

            if isSecret {
                copy[key] = .string("[REDACTED]")
            } else if case .object(let nested) = value {
                copy[key] = .object(redactSensitiveFields(in: nested))
            } else if case .array(let arr) = value {
                copy[key] = .array(arr.map { item in
                    if case .object(let nested) = item {
                        return .object(redactSensitiveFields(in: nested))
                    }
                    return item
                })
            } else {
                copy[key] = value
            }
        }
        return copy
    }

    private func redactRawResponseText(_ rawText: String) -> String {
        if let data = rawText.data(using: .utf8),
           let obj = try? JSONDecoder().decode([String: JSONValue].self, from: data) {
            return formatRedactedPrettyJSON([obj])
        }
        // Fallback regex redaction for CSRF tokens and passphrases in plain text
        var safe = rawText
        let patterns = [
            #"("csrf_param"\s*:\s*")[^"]*(")"#,
            #"("csrf_token"\s*:\s*")[^"]*(")"#,
            #"("WpaPreSharedKey"\s*:\s*")[^"]*(")"#,
            #"("PreSharedKey"\s*:\s*")[^"]*(")"#
        ]
        for pattern in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) {
                let range = NSRange(safe.startIndex..<safe.endIndex, in: safe)
                safe = regex.stringByReplacingMatches(in: safe, options: [], range: range, withTemplate: "$1[REDACTED]$2")
            }
        }
        return String(safe.prefix(1500))
    }

    private func extractPasswordString(from value: JSONValue?) -> String {
        guard let value = value else { return "" }
        switch value {
        case .string(let s):
            return s
        case .object(let dict):
            return dict.firstValue(forCaseInsensitiveKeys: ["PreSharedKey", "KeyPassphrase", "Password", "Value"])?.value.stringValue ?? ""
        case .array(let arr):
            for item in arr {
                let candidate = extractPasswordString(from: item)
                if !candidate.isEmpty {
                    return candidate
                }
            }
            return ""
        default:
            return value.stringValue ?? ""
        }
    }

    private func extractMACFilters(from raw: [String: JSONValue]) -> (entries: [MACFilterEntry], containerKey: String, entryKey: String) {
        // HG630 V2 GET /api/ntwk/wlanfilterone returns `MACAddresses`, while POST expects `MacFilters`
        let containerKeys = [
            "MACAddresses",
            "MacFilters",
            "MACFilters",
            "MacFilterList",
            "MACFilterList",
            "FilterList",
            "MacFilter",
            "MACFilter",
            "MacList",
            "SrcMacList",
            "MacAddressList"
        ]
        let macItemKeys = [
            "MACAddress",
            "MacAddress",
            "SourceMACAddress",
            "SrcMac",
            "Mac",
            "Address",
            "Value"
        ]

        var detectedContainerKey = "MACAddresses"
        var detectedEntryKey = "MACAddress"
        var parsedEntries: [MACFilterEntry] = []

        func parseValue(_ value: JSONValue) {
            switch value {
            case .array(let items):
                for item in items {
                    switch item {
                    case .string(let str):
                        if let mac = MACAddressAnalyzer.normalize(str) {
                            parsedEntries.append(MACFilterEntry(macAddress: mac))
                        }
                    case .object(let dict):
                        if let match = dict.firstValue(forCaseInsensitiveKeys: macItemKeys),
                           let str = match.value.stringValue,
                           let mac = MACAddressAnalyzer.normalize(str) {
                            detectedEntryKey = match.key
                            parsedEntries.append(MACFilterEntry(macAddress: mac))
                        } else {
                            for (key, val) in dict {
                                if let str = val.stringValue, let mac = MACAddressAnalyzer.normalize(str) {
                                    detectedEntryKey = key
                                    parsedEntries.append(MACFilterEntry(macAddress: mac))
                                    break
                                }
                            }
                        }
                    default:
                        break
                    }
                }
            case .string(let csv):
                let tokens = csv.components(separatedBy: CharacterSet(charactersIn: ",; \n\t"))
                for token in tokens {
                    if let mac = MACAddressAnalyzer.normalize(token) {
                        parsedEntries.append(MACFilterEntry(macAddress: mac))
                    }
                }
            case .object(let dict):
                if let match = dict.firstValue(forCaseInsensitiveKeys: macItemKeys),
                   let str = match.value.stringValue,
                   let mac = MACAddressAnalyzer.normalize(str) {
                    detectedEntryKey = match.key
                    parsedEntries.append(MACFilterEntry(macAddress: mac))
                }
            default:
                break
            }
        }

        if let containerMatch = raw.firstValue(forCaseInsensitiveKeys: containerKeys) {
            detectedContainerKey = containerMatch.key
            parseValue(containerMatch.value)
        } else {
            for (key, val) in raw {
                if case .array = val {
                    parseValue(val)
                    if !parsedEntries.isEmpty {
                        detectedContainerKey = key
                        break
                    }
                }
            }
        }

        return (parsedEntries, detectedContainerKey, detectedEntryKey)
    }

    // MARK: - Private POST Helpers

    private func postWLANBasic(
        _ config: WLANBasicConfig,
        path: String,
        updatePassword: Bool,
        allowCSRFRetry: Bool
    ) async throws {
        let csrf = try await fetchAdvancePageCSRF()
        currentCSRF = csrf

        var dataPayload = config.rawFields
        dataPayload["ID"] = .string(config.id)

        let ssidKey = dataPayload.firstValue(forCaseInsensitiveKeys: ["SSID", "WifiSsid", "SsidName"])?.key ?? "WifiSsid"
        dataPayload[ssidKey] = .string(config.ssid)

        if dataPayload.value(forCaseInsensitiveKey: "FrequencyBand") == nil {
            dataPayload["FrequencyBand"] = .string(config.frequencyBand.isEmpty ? "2.4GHz" : config.frequencyBand)
        }

        // Write per-SSID enable flag (preserving master radio WifiEnable=true when toggling SSID 2)
        dataPayload[config.enableFieldKey] = .bool(config.isEnabled)
        if config.ssidSlot == .ssid1 && dataPayload["WifiEnable"] != nil {
            dataPayload["WifiEnable"] = .bool(config.isEnabled)
        } else if config.ssidSlot == .ssid2 && dataPayload["WifiEnable"] != nil {
            dataPayload["WifiEnable"] = .bool(true)
        }

        // Write Hide/Broadcast SSID flag
        if config.hideFieldKey.lowercased().contains("advertisement") {
            dataPayload[config.hideFieldKey] = .bool(!config.isHidden)
        } else {
            dataPayload[config.hideFieldKey] = .bool(config.isHidden)
        }

        // Write 2.4GHz Channel and Transmit Power
        dataPayload[config.channelFieldKey] = .int(config.channel)
        dataPayload[config.transmitPowerFieldKey] = .int(config.transmitPower)

        dataPayload[config.maxDevicesFieldKey] = .int(config.maxConnectedDevices)

        if updatePassword {
            dataPayload[config.passwordFieldKey] = .string(config.password)
            if dataPayload["KeyPassphrase"] != nil && config.passwordFieldKey != "KeyPassphrase" {
                dataPayload["KeyPassphrase"] = .string(config.password)
            }
            if dataPayload["PreSharedKey"] != nil && config.passwordFieldKey != "PreSharedKey" {
                dataPayload["PreSharedKey"] = .string(config.password)
            }
            if dataPayload["WpaPreSharedKey"] != nil && config.passwordFieldKey != "WpaPreSharedKey" {
                dataPayload["WpaPreSharedKey"] = .string(config.password)
            }
        }

        let payload = HuaweiDynamicPostRequest(
            csrf: HuaweiCSRFPayload(csrf),
            data: dataPayload
        )

        let (data, httpResponse) = try await performPOST(
            path: path,
            body: payload,
            refererPath: "/html/advance.html"
        )

        if httpResponse.statusCode == 404 {
            throw RouterError.sessionExpired
        }
        try ensureAuthenticatedResponse(data: data, response: httpResponse)

        let cleanData = HuaweiJSONSanitizer.sanitize(data)
        let rawText = String(data: cleanData, encoding: .utf8) ?? "<binary \(cleanData.count) bytes>"
        diagnostics.wlanBasicPostRaw = "POST \(path) (HTTP \(httpResponse.statusCode))\nSent SSID=\(config.ssid), enabled=\(config.isEnabled), hidden=\(config.isHidden), ch=\(config.channel), power=\(config.transmitPower)%, \(config.maxDevicesFieldKey)=\(config.maxConnectedDevices), updatePassword=\(updatePassword)\nResponse: \(redactRawResponseText(rawText))"

        if httpResponse.statusCode >= 400 {
            throw RouterError.serverError("POST \(path) failed — HTTP \(httpResponse.statusCode): \(rawText)")
        }

        if cleanData.isEmpty {
            return
        }

        if let decoded = try? JSONDecoder().decode(HuaweiGenericResponseDTO.self, from: cleanData) {
            if let param = decoded.csrf_param, let token = decoded.csrf_token, !param.isEmpty, !token.isEmpty {
                currentCSRF = CSRFTokens(param: param, token: token)
            }

            if allowCSRFRetry,
               let category = decoded.errorCategory?.lowercased(),
               category.contains("csrf") {
                try await postWLANBasic(config, path: path, updatePassword: updatePassword, allowCSRFRetry: false)
                return
            }

            try validateGenericAPIResponse(decoded, rawBody: rawText, statusCode: httpResponse.statusCode)
        } else {
            try validatePlainTextErrorIfPresent(rawText, statusCode: httpResponse.statusCode)
        }
    }

    /// Saves Guest Wi-Fi (SSID 2) via `POST /api/ntwk/wlan_ssids?showpass=false` using the exact HG630 V2 Other SSID schema.
    /// Preserves all untouched raw fields from GET and keeps `"********"` when the password is masked and unchanged.
    private func postGuestSSID2(
        _ config: WLANBasicConfig,
        updatePassword: Bool,
        allowCSRFRetry: Bool
    ) async throws {
        let csrf = try await fetchAdvancePageCSRF()
        currentCSRF = csrf

        let postPath = "/api/ntwk/wlan_ssids?showpass=false"

        // Preserve all raw fields returned by GET /api/ntwk/wlan_ssids
        var dataPayload = config.rawFields

        // Ensure required schema keys exist with safe defaults if GET returned partial/empty fields
        let resolvedID = config.id.isEmpty ? SSIDSlot.ssid2.wlanConfigurationID : config.id
        dataPayload["ID"] = .string(resolvedID)
        if dataPayload["Name"] == nil {
            dataPayload["Name"] = .string("SSID2")
        }
        if dataPayload["Frequency"] == nil {
            dataPayload["Frequency"] = .string(config.frequencyBand.isEmpty ? "2.4GHz" : config.frequencyBand)
        }
        if dataPayload["SecMode"] == nil {
            dataPayload["SecMode"] = .string(config.beaconType ?? "WPAand11i")
        }
        if dataPayload["BasicAuthMode"] == nil {
            dataPayload["BasicAuthMode"] = .string("None")
        }
        if dataPayload["WepEncLevel"] == nil {
            dataPayload["WepEncLevel"] = .string("104-bit")
        }
        if dataPayload["WepKeyIndex"] == nil {
            dataPayload["WepKeyIndex"] = .int(1)
        }
        if dataPayload["WpaEncModes"] == nil {
            dataPayload["WpaEncModes"] = .string("TKIPEncryption")
        }
        if dataPayload["WpaIEEEEncModes"] == nil {
            dataPayload["WpaIEEEEncModes"] = .string("AESEncryption")
        }
        if dataPayload["WpaMixEncModes"] == nil {
            dataPayload["WpaMixEncModes"] = .string(config.wpaMixEncModes ?? "TKIPandAESEncryption")
        }

        // Override ONLY the exact user-editable /api/ntwk/wlan_ssids fields
        dataPayload["Enable"] = .bool(config.isEnabled)
        dataPayload["Ssid"] = .string(config.ssid)
        dataPayload["HideBroadcast"] = .bool(config.isHidden)
        dataPayload["IsolateControl"] = .bool(config.isolateControl)
        dataPayload["X_AssociateDeviceNum"] = .int(config.maxConnectedDevices)
        if let secMode = config.beaconType, !secMode.isEmpty {
            dataPayload["SecMode"] = .string(secMode)
        }
        if let mixModes = config.wpaMixEncModes, !mixModes.isEmpty {
            dataPayload["WpaMixEncModes"] = .string(mixModes)
        }

        // Safe masked password handling:
        // - If user entered a new password (updatePassword == true) -> send the new password
        // - If password was unmasked from showpass=true and non-empty -> preserve it
        // - If password was masked ("********") and user didn't change it -> keep "********" so router keeps existing password
        if updatePassword && !config.password.isEmpty {
            dataPayload["WpaPreSharedKey"] = .string(config.password)
        } else if !config.isPasswordMasked && !config.password.isEmpty {
            dataPayload["WpaPreSharedKey"] = .string(config.password)
        } else {
            dataPayload["WpaPreSharedKey"] = .string("********")
        }

        dataPayload["isActiveItem"] = .bool(true)

        let payload = HuaweiDynamicPostRequest(
            csrf: HuaweiCSRFPayload(csrf),
            data: dataPayload
        )

        let (data, httpResponse) = try await performPOST(
            path: postPath,
            body: payload,
            refererPath: "/html/advance.html"
        )

        if httpResponse.statusCode == 404 {
            throw RouterError.sessionExpired
        }
        try ensureAuthenticatedResponse(data: data, response: httpResponse)

        let cleanData = HuaweiJSONSanitizer.sanitize(data)
        let rawText = String(data: cleanData, encoding: .utf8) ?? "<binary \(cleanData.count) bytes>"
        let redactedSent = formatRedactedPrettyJSON([dataPayload])
        diagnostics.wlanBasicPostRaw = "POST \(postPath) (HTTP \(httpResponse.statusCode))\nSent (Passwords Redacted):\n\(redactedSent)\nResponse (CSRF Redacted):\n\(redactRawResponseText(rawText))"

        if httpResponse.statusCode >= 400 {
            throw RouterError.serverError("POST \(postPath) failed — HTTP \(httpResponse.statusCode): \(rawText)")
        }

        if cleanData.isEmpty {
            return
        }

        if let decoded = try? JSONDecoder().decode(HuaweiGenericResponseDTO.self, from: cleanData) {
            if let param = decoded.csrf_param, let token = decoded.csrf_token, !param.isEmpty, !token.isEmpty {
                currentCSRF = CSRFTokens(param: param, token: token)
            }

            if allowCSRFRetry,
               let category = decoded.errorCategory?.lowercased(),
               category.contains("csrf") {
                try await postGuestSSID2(config, updatePassword: updatePassword, allowCSRFRetry: false)
                return
            }

            try validateGenericAPIResponse(decoded, rawBody: rawText, statusCode: httpResponse.statusCode)
        } else {
            try validatePlainTextErrorIfPresent(rawText, statusCode: httpResponse.statusCode)
        }
    }

    /// Quietly checks `/api/ntwk/wlaneffect` (when supported by HG630 V2) after saving Guest Wi-Fi
    /// so subsequent GET refreshes reflect the newly applied router configuration.
    private func waitForWLANEffectIfSupported() async {
        try? await Task.sleep(nanoseconds: 600_000_000)
        for _ in 0..<2 {
            guard let (data, response) = try? await performGET(
                path: "/api/ntwk/wlaneffect",
                isXHR: true,
                refererPath: "/html/advance.html"
            ), response.statusCode == 200 else {
                return
            }
            let clean = HuaweiJSONSanitizer.sanitize(data)
            let text = (String(data: clean, encoding: .utf8) ?? "").lowercased()
            // If router reports applying/busy, wait briefly once more; otherwise done!
            if text.contains("false") || text.contains("\"effect\":0") || text.contains("\"status\":0") {
                try? await Task.sleep(nanoseconds: 800_000_000)
            } else {
                return
            }
        }
    }

    private func postWLANFilter(_ config: WLANFilterConfig, allowCSRFRetry: Bool) async throws {
        // Always re-fetch fresh CSRF tokens from /html/advance.html before every POST
        let csrf = try await fetchAdvancePageCSRF()
        currentCSRF = csrf

        let normalizedFilters = deduplicateMACFilters(config.macFilters)
        let filterArrayJSON: [JSONValue] = normalizedFilters.map { entry in
            .object(["MACAddress": .string(entry.macAddress)])
        }

        // Huawei HG630 V2 GET returns `MACAddresses`, while POST requires `MacFilters`
        let dataPayload: [String: JSONValue] = [
            "ID": .string(config.id),
            "FrequencyBand": .string(config.frequencyBand.isEmpty ? "2.4GHz" : config.frequencyBand),
            "MACAddressControlEnabled": .bool(config.macAddressControlEnabled),
            "MacFilterPolicy": .int(config.macFilterPolicy),
            "MacFilters": .array(filterArrayJSON)
        ]

        let payload = HuaweiDynamicPostRequest(
            csrf: HuaweiCSRFPayload(csrf),
            data: dataPayload
        )

        let (data, httpResponse) = try await performPOST(
            path: "/api/ntwk/wlanfilterone",
            body: payload,
            refererPath: "/html/advance.html"
        )

        if httpResponse.statusCode == 404 {
            throw RouterError.sessionExpired
        }
        try ensureAuthenticatedResponse(data: data, response: httpResponse)

        let cleanData = HuaweiJSONSanitizer.sanitize(data)
        let rawText = String(data: cleanData, encoding: .utf8) ?? "<binary \(cleanData.count) bytes>"
        diagnostics.wlanFilterPostRaw = "POST /api/ntwk/wlanfilterone (HTTP \(httpResponse.statusCode))\nSent \(normalizedFilters.count) MAC(s) in MacFilters, enabled=\(config.macAddressControlEnabled), policy=\(config.macFilterPolicy)\nResponse: \(String(rawText.prefix(1200)))"

        if httpResponse.statusCode >= 400 {
            throw RouterError.serverError("HTTP \(httpResponse.statusCode): \(rawText)")
        }

        if cleanData.isEmpty {
            return
        }

        if let decoded = try? JSONDecoder().decode(HuaweiGenericResponseDTO.self, from: cleanData) {
            if let param = decoded.csrf_param, let token = decoded.csrf_token, !param.isEmpty, !token.isEmpty {
                currentCSRF = CSRFTokens(param: param, token: token)
            }

            if allowCSRFRetry,
               let category = decoded.errorCategory?.lowercased(),
               category.contains("csrf") {
                try await postWLANFilter(config, allowCSRFRetry: false)
                return
            }

            try validateGenericAPIResponse(decoded, rawBody: rawText, statusCode: httpResponse.statusCode)
        } else {
            try validatePlainTextErrorIfPresent(rawText, statusCode: httpResponse.statusCode)
        }
    }

    /// Catches plain-text Huawei router error responses such as `error: 40108035`.
    func validatePlainTextErrorIfPresent(_ rawText: String, statusCode: Int) throws {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        if lower.hasPrefix("error") || lower.contains("error:") {
            if lower.contains("csrf") {
                throw RouterError.serverError("CSRF error (HTTP \(statusCode)): \(trimmed)")
            }
            if lower.contains("login") || lower.contains("session") {
                throw RouterError.sessionExpired
            }
            throw RouterError.serverError("HTTP \(statusCode): \(trimmed)")
        }
    }

    // MARK: - Private DNS Discovery, Parsing & POST Helpers

    private func fetchDNSConfigOnce() async throws -> RouterDNSConfig {
        var candidates: [String] = []
        if let cached = discoveredDNSEndpointPath {
            candidates.append(cached)
        }
        let standardCandidates = [
            "/api/ntwk/lan_server",
            "/api/ntwk/LanServer",
            "/api/ntwk/lan_host",
            "/api/ntwk/LanHost",
            "/api/ntwk/lanhost",
            "/api/ntwk/lan_dhcp",
            "/api/ntwk/LanDhcp",
            "/api/ntwk/dhcp",
            "/api/ntwk/Dhcp",
            "/api/ntwk/lan",
            "/api/ntwk/Lan",
            "/api/ntwk/dns",
            "/api/ntwk/Dns"
        ]
        for path in standardCandidates where !candidates.contains(path) {
            candidates.append(path)
        }

        var probeLines: [String] = []

        if let found = try await probeDNSCandidates(candidates, probeLog: &probeLines) {
            discoveredDNSEndpointPath = found.path
            diagnostics.dnsEndpoint = found.path
            diagnostics.dnsProbeLog = probeLines.joined(separator: "\n")
            return found.config
        }

        let discoveredFromJS = await discoverDNSPathsFromRouterUI()
        let extraCandidates = discoveredFromJS.filter { !candidates.contains($0) }
        if !extraCandidates.isEmpty {
            probeLines.append("JS discovered: \(extraCandidates.joined(separator: ", "))")
            if let found = try await probeDNSCandidates(extraCandidates, probeLog: &probeLines) {
                discoveredDNSEndpointPath = found.path
                diagnostics.dnsEndpoint = found.path
                diagnostics.dnsProbeLog = probeLines.joined(separator: "\n")
                return found.config
            }
        }

        let logSummary = probeLines.joined(separator: "\n")
        diagnostics.dnsProbeLog = logSummary
        if discoveredDNSEndpointPath != nil {
            throw RouterError.sessionExpired
        }
        throw RouterError.invalidResponse("Could not locate LAN DHCP / DNS endpoint on router.\nProbed:\n\(logSummary)")
    }

    private func probeDNSCandidates(
        _ paths: [String],
        probeLog: inout [String]
    ) async throws -> (path: String, config: RouterDNSConfig)? {
        for path in paths {
            let data: Data
            let httpResponse: HTTPURLResponse

            // Use safe cache-buster when re-fetching a known endpoint
            if path == discoveredDNSEndpointPath && dnsSupportsCacheBuster {
                let bustPath = "\(path)?_=\(Int64(Date().timeIntervalSince1970 * 1000))"
                let (bustData, bustResponse) = try await performGET(
                    path: bustPath,
                    isXHR: true,
                    refererPath: "/html/advance.html"
                )
                if bustResponse.statusCode == 404 {
                    let (plainData, plainResponse) = try await performGET(
                        path: path,
                        isXHR: true,
                        refererPath: "/html/advance.html"
                    )
                    if plainResponse.statusCode == 200 {
                        dnsSupportsCacheBuster = false
                    }
                    data = plainData
                    httpResponse = plainResponse
                } else {
                    data = bustData
                    httpResponse = bustResponse
                }
            } else {
                let result = try await performGET(
                    path: path,
                    isXHR: true,
                    refererPath: "/html/advance.html"
                )
                data = result.0
                httpResponse = result.1
            }

            if httpResponse.statusCode == 401 || httpResponse.statusCode == 403 {
                throw RouterError.sessionExpired
            }

            if httpResponse.statusCode == 404 {
                probeLog.append("\(path) → HTTP 404")
                continue
            }

            let cleanData = HuaweiJSONSanitizer.sanitize(data)
            let rawText = String(data: cleanData, encoding: .utf8) ?? ""
            let lowerText = rawText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

            if lowerText.hasPrefix("<!doctype html") || lowerText.hasPrefix("<html") {
                probeLog.append("\(path) → HTTP \(httpResponse.statusCode) (HTML)")
                continue
            }

            if httpResponse.statusCode >= 400 {
                probeLog.append("\(path) → HTTP \(httpResponse.statusCode): \(String(rawText.prefix(80)))")
                continue
            }

            guard let rawObjects = try? decodeJSONObjectArray(
                from: cleanData,
                rawText: rawText,
                statusCode: httpResponse.statusCode,
                endpointLabel: path
            ), !rawObjects.isEmpty else {
                probeLog.append("\(path) → HTTP \(httpResponse.statusCode) (empty/non-object)")
                continue
            }

            let matchingObj = rawObjects.first { obj in
                obj.keys.contains { key in
                    let lower = key.lowercased()
                    return lower.contains("dns")
                        || lower == "minip"
                        || lower == "maxip"
                        || lower == "dhcpleasetime"
                        || lower == "serverenable"
                }
            }

            guard let dnsObject = matchingObj else {
                probeLog.append("\(path) → HTTP \(httpResponse.statusCode) (no DNS/DHCP keys)")
                continue
            }

            probeLog.append("\(path) → HTTP \(httpResponse.statusCode) ✓ (\(dnsObject.count) keys)")
            diagnostics.dnsGetRaw = "GET \(path) (HTTP \(httpResponse.statusCode))\n\(formatPrettyJSON([dnsObject]))"

            let parsed = parseDNSConfig(from: dnsObject, endpointPath: path)
            return (path, parsed)
        }
        return nil
    }

    private func discoverDNSPathsFromRouterUI() async -> [String] {
        var foundPaths: [String] = []
        var seen = Set<String>()

        func collectAPIPaths(from text: String) {
            guard let regex = try? NSRegularExpression(pattern: #"/?api/ntwk/[A-Za-z0-9_.-]+"#, options: [.caseInsensitive]) else {
                return
            }
            let nsRange = NSRange(text.startIndex..<text.endIndex, in: text)
            for match in regex.matches(in: text, options: [], range: nsRange) {
                guard let range = Range(match.range, in: text) else { continue }
                var candidate = String(text[range])
                if !candidate.hasPrefix("/") {
                    candidate = "/" + candidate
                }
                let lower = candidate.lowercased()
                let isDNSOrLAN = lower.contains("lan") || lower.contains("dhcp") || lower.contains("dns")
                if isDNSOrLAN,
                   !lower.contains("wlan"),
                   !lower.contains("filter"),
                   !seen.contains(candidate) {
                    seen.insert(candidate)
                    foundPaths.append(candidate)
                }
            }
        }

        guard let (htmlData, _) = try? await performGET(path: "/html/advance.html", isXHR: false, refererPath: "/"),
              let html = String(data: htmlData, encoding: .utf8) ?? String(data: htmlData, encoding: .isoLatin1) else {
            return []
        }

        collectAPIPaths(from: html)

        if let scriptRegex = try? NSRegularExpression(pattern: #"<script[^>]*\bsrc\s*=\s*["']([^"']+\.js[^"']*)["']"#, options: [.caseInsensitive]) {
            let nsRange = NSRange(html.startIndex..<html.endIndex, in: html)
            var scriptPaths: [String] = []
            for match in scriptRegex.matches(in: html, options: [], range: nsRange) {
                guard match.numberOfRanges > 1,
                      let range = Range(match.range(at: 1), in: html) else { continue }
                var src = String(html[range])
                if src.hasPrefix("http") { continue }
                if src.hasPrefix("../") {
                    src = "/" + src.replacingOccurrences(of: "../", with: "")
                } else if !src.hasPrefix("/") {
                    src = "/html/" + src
                }
                if !scriptPaths.contains(src) {
                    scriptPaths.append(src)
                }
            }

            let prioritized = scriptPaths.sorted { lhs, rhs in
                let lLower = lhs.lowercased()
                let rLower = rhs.lowercased()
                let lScore = (lLower.contains("lan") || lLower.contains("dhcp") || lLower.contains("dns") || lLower.contains("ntwk") || lLower.contains("app")) ? 0 : 1
                let rScore = (rLower.contains("lan") || rLower.contains("dhcp") || rLower.contains("dns") || rLower.contains("ntwk") || rLower.contains("app")) ? 0 : 1
                return lScore < rScore
            }

            for jsPath in prioritized.prefix(8) {
                if let (jsData, jsResp) = try? await performGET(path: jsPath, isXHR: false, refererPath: "/html/advance.html"),
                   jsResp.statusCode == 200,
                   let jsText = String(data: jsData, encoding: .utf8) ?? String(data: jsData, encoding: .isoLatin1) {
                    collectAPIPaths(from: jsText)
                }
            }
        }

        return foundPaths
    }

    private func parseDNSConfig(
        from raw: [String: JSONValue],
        endpointPath: String
    ) -> RouterDNSConfig {
        let primaryKeys = [
            "DNSServerone",
            "DnsServerOne",
            "DNSServer1",
            "PrimaryDNS",
            "PrimaryDNSServer",
            "X_PrimaryDNS",
            "LanDNS1",
            "DNS1",
            "PreferredDNS",
            "PreferredDNSServer",
            "DnsOne"
        ]
        let secondaryKeys = [
            "DNSServertwo",
            "DnsServerTwo",
            "DNSServer2",
            "SecondaryDNS",
            "SecondaryDNSServer",
            "X_SecondaryDNS",
            "LanDNS2",
            "DNS2",
            "AlternateDNS",
            "AlternateDNSServer",
            "DnsTwo"
        ]
        let combinedKeys = [
            "DNSServers",
            "DnsServers",
            "DNSServer",
            "X_DNSServers"
        ]

        var primaryDNS = ""
        var secondaryDNS = ""
        var primaryFieldKey = "DNSServerone"
        var secondaryFieldKey = "DNSServertwo"
        var usesCombined = false
        var combinedKey = "DNSServers"

        let primaryMatch = raw.firstValue(forCaseInsensitiveKeys: primaryKeys)
        let secondaryMatch = raw.firstValue(forCaseInsensitiveKeys: secondaryKeys)

        if primaryMatch != nil || secondaryMatch != nil {
            if let p = primaryMatch {
                primaryFieldKey = p.key
                primaryDNS = p.value.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            }
            if let s = secondaryMatch {
                secondaryFieldKey = s.key
                secondaryDNS = s.value.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            }
        } else if let combinedMatch = raw.firstValue(forCaseInsensitiveKeys: combinedKeys) {
            usesCombined = true
            combinedKey = combinedMatch.key
            let rawList = combinedMatch.value.stringValue ?? ""
            let ips = rawList
                .components(separatedBy: CharacterSet(charactersIn: ",; "))
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            primaryDNS = ips.first ?? ""
            secondaryDNS = ips.count > 1 ? ips[1] : ""
        }

        // Detect DNS mode field (Huawei `/api/ntwk/lan_server` uses `dnsmode`: true/"true" = Auto, false/"false" = Manual)
        let autoIsTrueModeKeys = [
            "dnsmode",
            "DNSMode",
            "DNSRelayEnable",
            "AutoDNS",
            "DNSAuto",
            "IsAutoDNS",
            "X_AutoDNS"
        ]
        let manualIsTrueModeKeys = [
            "ManualDNS",
            "StaticDNS",
            "X_ManualDNS",
            "CustomDNS",
            "UseStaticDNS",
            "DNSEnable",
            "DNSOverrideAllowed",
            "X_DNSOverrideAllowed"
        ]

        var modeFieldKey: String? = nil
        var modeOriginalValue: JSONValue? = nil
        var modeMeansAuto = true
        var isManualEnabled = false

        if let autoMatch = raw.firstValue(forCaseInsensitiveKeys: autoIsTrueModeKeys) {
            modeFieldKey = autoMatch.key
            modeOriginalValue = autoMatch.value
            modeMeansAuto = true
            if let str = autoMatch.value.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
                if ["manual", "static", "custom", "user"].contains(str) {
                    isManualEnabled = true
                } else if ["auto", "dynamic", "relay", "isp", "dhcp"].contains(str) {
                    isManualEnabled = false
                } else if let boolVal = autoMatch.value.boolValue {
                    // On Huawei `dnsmode`, true = Auto/ISP, false = Manual/Static
                    isManualEnabled = !boolVal
                }
            } else if let boolVal = autoMatch.value.boolValue {
                isManualEnabled = !boolVal
            }
        } else if let manualMatch = raw.firstValue(forCaseInsensitiveKeys: manualIsTrueModeKeys) {
            modeFieldKey = manualMatch.key
            modeOriginalValue = manualMatch.value
            modeMeansAuto = false
            if let str = manualMatch.value.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
                if ["manual", "static", "custom", "user"].contains(str) {
                    isManualEnabled = true
                } else if ["auto", "dynamic", "relay", "isp", "dhcp"].contains(str) {
                    isManualEnabled = false
                } else if let boolVal = manualMatch.value.boolValue {
                    isManualEnabled = boolVal
                }
            } else if let boolVal = manualMatch.value.boolValue {
                isManualEnabled = boolVal
            }
        } else {
            let trimmedPrimary = primaryDNS.trimmingCharacters(in: .whitespacesAndNewlines)
            isManualEnabled = !trimmedPrimary.isEmpty && trimmedPrimary != "0.0.0.0"
        }

        return RouterDNSConfig(
            endpointPath: endpointPath,
            isManualDNSEnabled: isManualEnabled,
            primaryDNS: primaryDNS,
            secondaryDNS: secondaryDNS,
            primaryFieldKey: primaryFieldKey,
            secondaryFieldKey: secondaryFieldKey,
            usesCombinedDNSListField: usesCombined,
            combinedDNSFieldKey: combinedKey,
            modeFieldKey: modeFieldKey,
            modeFieldOriginalValue: modeOriginalValue,
            modeMeansAuto: modeMeansAuto,
            rawFields: raw
        )
    }

    private func encodeDNSModeValue(
        enableManual: Bool,
        original: JSONValue?,
        modeMeansAuto: Bool
    ) -> JSONValue {
        let targetBool = modeMeansAuto ? !enableManual : enableManual

        guard let original = original else {
            return .bool(targetBool)
        }

        switch original {
        case .bool:
            return .bool(targetBool)
        case .int:
            return .int(targetBool ? 1 : 0)
        case .string(let raw):
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            let lower = trimmed.lowercased()
            let capitalized = trimmed.first?.isUppercase == true

            if lower == "true" || lower == "false" {
                return .string(targetBool ? "true" : "false")
            }
            if lower == "1" || lower == "0" {
                return .string(targetBool ? "1" : "0")
            }
            if lower == "auto" || lower == "manual" {
                let value = enableManual ? "manual" : "auto"
                return .string(capitalized ? value.capitalized : value)
            }
            if lower == "dynamic" || lower == "static" {
                let value = enableManual ? "static" : "dynamic"
                return .string(capitalized ? value.capitalized : value)
            }
            if lower == "relay" {
                let value = enableManual ? "static" : "relay"
                return .string(capitalized ? value.capitalized : value)
            }
            return .string(targetBool ? "true" : "false")
        default:
            return .bool(targetBool)
        }
    }

    private func postDNSConfig(
        baseConfig: RouterDNSConfig,
        path: String,
        enableManual: Bool,
        primaryDNS: String,
        secondaryDNS: String,
        allowCSRFRetry: Bool
    ) async throws {
        // Always fetch fresh CSRF tokens from /html/advance.html before every POST
        let csrf = try await fetchAdvancePageCSRF()
        currentCSRF = csrf

        // Safe GET -> modify ONLY DNS fields -> POST (preserves MinIP, MaxIP, ServerEnable, DHCPLeaseTime, ID, etc.)
        var dataPayload = baseConfig.rawFields

        if let modeKey = baseConfig.modeFieldKey {
            let encodedMode = encodeDNSModeValue(
                enableManual: enableManual,
                original: baseConfig.modeFieldOriginalValue,
                modeMeansAuto: baseConfig.modeMeansAuto
            )
            dataPayload[modeKey] = encodedMode
        }

        if baseConfig.usesCombinedDNSListField {
            let joined: String
            if enableManual {
                joined = secondaryDNS.isEmpty ? primaryDNS : "\(primaryDNS),\(secondaryDNS)"
            } else {
                joined = ""
            }
            dataPayload[baseConfig.combinedDNSFieldKey] = .string(joined)
        } else {
            dataPayload[baseConfig.primaryFieldKey] = .string(primaryDNS)
            dataPayload[baseConfig.secondaryFieldKey] = .string(secondaryDNS)
        }

        let payload = HuaweiDynamicPostRequest(
            csrf: HuaweiCSRFPayload(csrf),
            data: dataPayload
        )

        let (data, httpResponse) = try await performPOST(
            path: path,
            body: payload,
            refererPath: "/html/advance.html"
        )

        if httpResponse.statusCode == 404 {
            throw RouterError.sessionExpired
        }
        try ensureAuthenticatedResponse(data: data, response: httpResponse)

        let cleanData = HuaweiJSONSanitizer.sanitize(data)
        let rawText = String(data: cleanData, encoding: .utf8) ?? "<binary \(cleanData.count) bytes>"

        let modeDesc: String
        if let modeKey = baseConfig.modeFieldKey, let sentMode = dataPayload[modeKey] {
            modeDesc = "\(modeKey)=\(sentMode.stringValue ?? "?")"
        } else {
            modeDesc = "mode=implicit"
        }
        let dnsDesc = baseConfig.usesCombinedDNSListField
            ? "\(baseConfig.combinedDNSFieldKey)=\(dataPayload[baseConfig.combinedDNSFieldKey]?.stringValue ?? "")"
            : "\(baseConfig.primaryFieldKey)=\(primaryDNS), \(baseConfig.secondaryFieldKey)=\(secondaryDNS)"

        diagnostics.dnsPostRaw = "POST \(path) (HTTP \(httpResponse.statusCode))\nSent \(modeDesc), \(dnsDesc) (preserved \(dataPayload.count) total keys)\nResponse: \(String(rawText.prefix(1500)))"

        if httpResponse.statusCode >= 400 {
            throw RouterError.serverError("POST \(path) failed — HTTP \(httpResponse.statusCode): \(rawText)")
        }

        if cleanData.isEmpty {
            return
        }

        if let decoded = try? JSONDecoder().decode(HuaweiGenericResponseDTO.self, from: cleanData) {
            if let param = decoded.csrf_param, let token = decoded.csrf_token, !param.isEmpty, !token.isEmpty {
                currentCSRF = CSRFTokens(param: param, token: token)
            }

            if allowCSRFRetry,
               let category = decoded.errorCategory?.lowercased(),
               category.contains("csrf") {
                try await postDNSConfig(
                    baseConfig: baseConfig,
                    path: path,
                    enableManual: enableManual,
                    primaryDNS: primaryDNS,
                    secondaryDNS: secondaryDNS,
                    allowCSRFRetry: false
                )
                return
            }

            try validateGenericAPIResponse(decoded, rawBody: rawText, statusCode: httpResponse.statusCode)
        } else {
            try validatePlainTextErrorIfPresent(rawText, statusCode: httpResponse.statusCode)
        }
    }

    // MARK: - Internal JSON & Networking Helpers

    func decodeJSONObjectArray(
        from cleanData: Data,
        rawText: String,
        statusCode: Int,
        endpointLabel: String
    ) throws -> [[String: JSONValue]] {
        let decoder = JSONDecoder()

        if let array = try? decoder.decode([[String: JSONValue]].self, from: cleanData) {
            return array
        }
        if let object = try? decoder.decode([String: JSONValue].self, from: cleanData) {
            // Check common wrapper keys (array or nested object)
            let wrapperKeys = [
                "data", "Hosts", "hosts", "list", "items",
                "WlanList", "WlanBasic", "SSIDs", "MultiSsid", "GuestWlan", "Wlans"
            ]
            for wrapperKey in wrapperKeys {
                if let wrapped = object.value(forCaseInsensitiveKey: wrapperKey) {
                    if case .array(let nested) = wrapped {
                        let dicts = nested.compactMap { item -> [String: JSONValue]? in
                            if case .object(let dict) = item { return dict }
                            return nil
                        }
                        if !dicts.isEmpty { return dicts }
                    } else if case .object(let nestedObj) = wrapped {
                        for innerKey in wrapperKeys {
                            if case .array(let innerArr)? = nestedObj.value(forCaseInsensitiveKey: innerKey) {
                                let dicts = innerArr.compactMap { item -> [String: JSONValue]? in
                                    if case .object(let dict) = item { return dict }
                                    return nil
                                }
                                if !dicts.isEmpty { return dicts }
                            }
                        }
                        if !nestedObj.isEmpty {
                            return [nestedObj]
                        }
                    }
                }
            }
            // Check if this is an error response
            if let generic = try? decoder.decode(HuaweiGenericResponseDTO.self, from: cleanData),
               (generic.errorCategory != nil || generic.errcode != nil || generic.err != nil) {
                try validateGenericAPIResponse(generic, rawBody: rawText, statusCode: statusCode)
            }
            // Single-object payload (e.g. single SSID config)
            if !object.isEmpty {
                return [object]
            }
            return []
        }

        throw RouterError.invalidResponse("Unable to parse \(endpointLabel) (HTTP \(statusCode)): \(String(rawText.prefix(240)))")
    }

    private func fetchInitialSessionAndCSRF() async throws -> CSRFTokens {
        let (data, httpResponse) = try await performGET(
            path: "/",
            isXHR: false,
            refererPath: nil
        )

        if let html = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1),
           let tokens = HuaweiJSONSanitizer.extractCSRFTokens(fromHTML: html) {
            return tokens
        }

        if let headerTokens = HuaweiJSONSanitizer.extractCSRFTokens(fromHeaders: httpResponse.allHeaderFields) {
            return headerTokens
        }

        throw RouterError.csrfExtractionFailed
    }

    func fetchAdvancePageCSRF() async throws -> CSRFTokens {
        let (data, httpResponse) = try await performGET(
            path: "/html/advance.html",
            isXHR: false,
            refererPath: "/"
        )

        if httpResponse.statusCode == 401 || httpResponse.statusCode == 403 {
            throw RouterError.sessionExpired
        }

        if let html = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) {
            if let responseURL = httpResponse.url,
               responseURL.path == "/" || responseURL.path.lowercased().contains("index.html"),
               html.lowercased().contains("user_login") || html.lowercased().contains("txt_username") {
                throw RouterError.sessionExpired
            }

            if let tokens = HuaweiJSONSanitizer.extractCSRFTokens(fromHTML: html) {
                return tokens
            }
        }

        if let headerTokens = HuaweiJSONSanitizer.extractCSRFTokens(fromHeaders: httpResponse.allHeaderFields) {
            return headerTokens
        }

        let (rootData, rootResponse) = try await performGET(
            path: "/",
            isXHR: false,
            refererPath: nil
        )
        if let rootHTML = String(data: rootData, encoding: .utf8) ?? String(data: rootData, encoding: .isoLatin1),
           let tokens = HuaweiJSONSanitizer.extractCSRFTokens(fromHTML: rootHTML) {
            return tokens
        }
        if let headerTokens = HuaweiJSONSanitizer.extractCSRFTokens(fromHeaders: rootResponse.allHeaderFields) {
            return headerTokens
        }

        if let cached = currentCSRF {
            return cached
        }

        throw RouterError.csrfExtractionFailed
    }

    func performGET(
        path: String,
        isXHR: Bool,
        refererPath: String?
    ) async throws -> (Data, HTTPURLResponse) {
        let url = try makeURL(path: path)
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        request.setValue("no-cache, no-store, must-revalidate", forHTTPHeaderField: "Cache-Control")
        request.setValue("no-cache", forHTTPHeaderField: "Pragma")

        if isXHR {
            request.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")
            request.setValue("application/json, text/javascript, */*; q=0.01", forHTTPHeaderField: "Accept")
        } else {
            request.setValue("text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8", forHTTPHeaderField: "Accept")
        }

        if let refererPath = refererPath {
            request.setValue("https://\(routerHost)\(refererPath)", forHTTPHeaderField: "Referer")
        }

        applySessionCookies(to: &request, for: url)
        return try await execute(request)
    }

    func performPOST<Body: Encodable>(
        path: String,
        body: Body,
        refererPath: String
    ) async throws -> (Data, HTTPURLResponse) {
        let url = try makeURL(path: path)
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData

        request.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")
        request.setValue("application/json;charset=UTF-8", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json, text/javascript, */*; q=0.01", forHTTPHeaderField: "Accept")
        request.setValue("https://\(routerHost)", forHTTPHeaderField: "Origin")
        request.setValue("https://\(routerHost)\(refererPath)", forHTTPHeaderField: "Referer")

        let encoder = JSONEncoder()
        request.httpBody = try encoder.encode(body)

        applySessionCookies(to: &request, for: url)
        return try await execute(request)
    }

    private func execute(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        do {
            let (data, response) = try await session.data(for: request)
            guard let httpResponse = response as? HTTPURLResponse else {
                throw RouterError.invalidResponse("Non-HTTP response received.")
            }

            captureCookies(from: httpResponse, url: request.url)

            if let headerCSRF = HuaweiJSONSanitizer.extractCSRFTokens(fromHeaders: httpResponse.allHeaderFields) {
                currentCSRF = headerCSRF
            }

            return (data, httpResponse)
        } catch let routerError as RouterError {
            throw routerError
        } catch let urlError as URLError {
            switch urlError.code {
            case .timedOut, .cannotConnectToHost, .cannotFindHost, .networkConnectionLost, .notConnectedToInternet, .dnsLookupFailed:
                throw RouterError.unreachable(routerHost)
            default:
                throw RouterError.networkError(urlError.localizedDescription)
            }
        } catch {
            throw RouterError.networkError(error.localizedDescription)
        }
    }

    private func captureCookies(from response: HTTPURLResponse, url: URL?) {
        guard let url = url,
              let headerFields = response.allHeaderFields as? [String: String] else {
            return
        }

        let cookies = HTTPCookie.cookies(withResponseHeaderFields: headerFields, for: url)
        for cookie in cookies {
            cookieStorage?.setCookie(cookie)
            if cookie.name == "SessionID_R3" {
                sessionCookieHeader = "SessionID_R3=\(cookie.value)"
            }
        }

        for (key, value) in headerFields where key.lowercased() == "set-cookie" {
            if let range = value.range(of: #"SessionID_R3=[^;,\s]+"#, options: .regularExpression) {
                sessionCookieHeader = String(value[range])
            }
        }
    }

    private func applySessionCookies(to request: inout URLRequest, for url: URL) {
        var cookiePairs: [String] = []
        var hasSessionID = false

        if let storedCookies = cookieStorage?.cookies(for: url) {
            for cookie in storedCookies {
                cookiePairs.append("\(cookie.name)=\(cookie.value)")
                if cookie.name == "SessionID_R3" {
                    hasSessionID = true
                }
            }
        }

        if !hasSessionID, let explicit = sessionCookieHeader {
            cookiePairs.append(explicit)
        }

        if !cookiePairs.isEmpty {
            request.setValue(cookiePairs.joined(separator: "; "), forHTTPHeaderField: "Cookie")
        }
    }

    private func clearSessionState(preserveDiagnostics: Bool = false) {
        currentCSRF = nil
        sessionCookieHeader = nil
        if !preserveDiagnostics {
            discoveredWLANBasicPath = nil
            discoveredWLANSSID2Path = nil
            lastKnownFilterSSID2Name = nil
            discoveredDNSEndpointPath = nil
            discoveredVDSLPath = nil
            discoveredDHCPLeasePath = nil
            discoveredLogsPath = nil
            discoveredWANPath = nil
            diagnostics = .empty
        }
        if let cookies = cookieStorage?.cookies {
            for cookie in cookies {
                cookieStorage?.deleteCookie(cookie)
            }
        }
    }

    private func makeURL(path: String) throws -> URL {
        let normalizedPath = path.hasPrefix("/") ? path : "/\(path)"
        guard let url = URL(string: "https://\(routerHost)\(normalizedPath)") else {
            throw RouterError.invalidRouterAddress
        }
        return url
    }

    private func normalizeRouterHost(_ rawInput: String) throws -> String {
        var host = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        if host.lowercased().hasPrefix("https://") {
            host = String(host.dropFirst("https://".count))
        } else if host.lowercased().hasPrefix("http://") {
            host = String(host.dropFirst("http://".count))
        }
        if let slashIndex = host.firstIndex(of: "/") {
            host = String(host[..<slashIndex])
        }
        host = host.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !host.isEmpty,
              !host.contains(" "),
              URL(string: "https://\(host)/") != nil else {
            throw RouterError.invalidRouterAddress
        }
        return host
    }

    func ensureAuthenticatedResponse(data: Data, response: HTTPURLResponse) throws {
        if response.statusCode == 401 || response.statusCode == 403 {
            throw RouterError.sessionExpired
        }

        if let text = String(data: data, encoding: .utf8) {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if trimmed.hasPrefix("<!doctype html") || trimmed.hasPrefix("<html") {
                throw RouterError.sessionExpired
            }
        }
    }

    private func validateLoginResponse(_ response: HuaweiGenericResponseDTO) throws {
        if let category = response.errorCategory?.lowercased() {
            switch category {
            case "ok", "none", "":
                return
            case "err_user_password", "user_pass_err", "password_err", "invalid_user":
                throw RouterError.invalidCredentials(remainingAttempts: response.count)
            case "err_locked", "locked", "three_times_err", "login_locked":
                throw RouterError.accountLocked
            case "err_login_repeated", "already_login", "user_already_login":
                throw RouterError.alreadyLoggedInElsewhere
            default:
                if category.contains("pass") || category.contains("user") {
                    throw RouterError.invalidCredentials(remainingAttempts: response.count)
                }
                if category.contains("lock") {
                    throw RouterError.accountLocked
                }
                throw RouterError.serverError(response.errorCategory ?? "Login failed")
            }
        }

        if let code = response.errcode ?? response.err, code != 0 {
            if code == 108006 || code == 108007 {
                throw RouterError.invalidCredentials(remainingAttempts: response.count)
            }
            if code == 108003 {
                throw RouterError.alreadyLoggedInElsewhere
            }
            throw RouterError.serverError("Error code \(code)")
        }
    }

    func validateGenericAPIResponse(
        _ response: HuaweiGenericResponseDTO,
        rawBody: String? = nil,
        statusCode: Int? = nil
    ) throws {
        if let category = response.errorCategory?.lowercased(),
           !category.isEmpty,
           category != "ok",
           category != "none" {
            if category.contains("login") || category.contains("auth") || category.contains("session") {
                throw RouterError.sessionExpired
            }
            let detail = formatServerErrorDetail(
                summary: response.errorCategory ?? "Unknown router error",
                code: response.errcode ?? response.err,
                statusCode: statusCode,
                rawBody: rawBody
            )
            throw RouterError.serverError(detail)
        }

        if let code = response.errcode ?? response.err, code != 0 {
            let detail = formatServerErrorDetail(
                summary: "errcode=\(code)",
                code: code,
                statusCode: statusCode,
                rawBody: rawBody
            )
            throw RouterError.serverError(detail)
        }
    }

    private func formatServerErrorDetail(
        summary: String,
        code: Int?,
        statusCode: Int?,
        rawBody: String?
    ) -> String {
        var parts: [String] = []
        if let statusCode = statusCode {
            parts.append("HTTP \(statusCode)")
        }
        parts.append(summary)
        if let code = code, !summary.contains("\(code)") {
            parts.append("code=\(code)")
        }
        let header = parts.joined(separator: " • ")
        if let raw = rawBody?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
            return "\(header)\nRaw API response: \(String(raw.prefix(400)))"
        }
        return header
    }

    private func deduplicateMACFilters(_ entries: [MACFilterEntry]) -> [MACFilterEntry] {
        var seen = Set<String>()
        var unique: [MACFilterEntry] = []
        for entry in entries {
            let normalized = MACAddressAnalyzer.normalize(entry.macAddress) ?? entry.macAddress.uppercased()
            guard !normalized.isEmpty, !seen.contains(normalized) else { continue }
            seen.insert(normalized)
            unique.append(MACFilterEntry(macAddress: normalized))
        }
        return unique
    }
}
