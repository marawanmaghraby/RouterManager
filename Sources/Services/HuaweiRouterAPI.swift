import Foundation

// MARK: - Huawei API Request / Response DTOs

private struct HuaweiCSRFPayload: Encodable {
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

private struct HuaweiWLANFilterPostRequest: Encodable {
    struct DataBody: Encodable {
        let ID: String
        let FrequencyBand: String
        let MACAddressControlEnabled: Bool
        let MacFilterPolicy: Int
        let MacFilters: [MACFilterEntry]
    }

    let csrf: HuaweiCSRFPayload
    let data: DataBody
}

private struct HuaweiWLANBasicPostRequest: Encodable {
    let csrf: HuaweiCSRFPayload
    let data: [String: JSONValue]
}

private struct HuaweiGenericResponseDTO: Decodable {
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

private struct HuaweiHostDTO: Decodable {
    let hostName: String?
    let actualName: String?
    let ipAddress: String?
    let macAddress: String?
    let active: Bool?
    let interfaceType: String?
    let layer2Interface: String?
    let addressSource: String?
    let leaseTimeRemaining: Int?

    enum CodingKeys: String, CodingKey {
        case hostName = "HostName"
        case actualName = "ActualName"
        case ipAddress = "IPAddress"
        case macAddress = "MACAddress"
        case active = "Active"
        case interfaceType = "InterfaceType"
        case layer2Interface = "Layer2Interface"
        case addressSource = "AddressSource"
        case leaseTimeRemaining = "LeaseTimeRemaining"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        hostName = try? container.decodeIfPresent(String.self, forKey: .hostName)
        actualName = try? container.decodeIfPresent(String.self, forKey: .actualName)
        ipAddress = try? container.decodeIfPresent(String.self, forKey: .ipAddress)
        macAddress = try? container.decodeIfPresent(String.self, forKey: .macAddress)
        active = container.decodeFlexibleBool(forKey: .active)
        interfaceType = try? container.decodeIfPresent(String.self, forKey: .interfaceType)
        layer2Interface = try? container.decodeIfPresent(String.self, forKey: .layer2Interface)
        addressSource = try? container.decodeIfPresent(String.self, forKey: .addressSource)
        leaseTimeRemaining = container.decodeFlexibleInt(forKey: .leaseTimeRemaining)
    }
}

private struct HuaweiHostListWrapperDTO: Decodable {
    let data: [HuaweiHostDTO]?
    let hosts: [HuaweiHostDTO]?

    enum CodingKeys: String, CodingKey {
        case data
        case hosts = "Hosts"
    }
}

private struct HuaweiWLANFilterDTO: Decodable {
    let id: String?
    let frequencyBand: String?
    let macAddressControlEnabled: Bool?
    let macFilterPolicy: Int?
    let macFilters: [MACFilterEntry]?

    enum CodingKeys: String, CodingKey {
        case id = "ID"
        case frequencyBand = "FrequencyBand"
        case macAddressControlEnabled = "MACAddressControlEnabled"
        case macFilterPolicy = "MacFilterPolicy"
        case macFilters = "MacFilters"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try? container.decodeIfPresent(String.self, forKey: .id)
        frequencyBand = try? container.decodeIfPresent(String.self, forKey: .frequencyBand)
        macAddressControlEnabled = container.decodeFlexibleBool(forKey: .macAddressControlEnabled)
        macFilterPolicy = container.decodeFlexibleInt(forKey: .macFilterPolicy)
        macFilters = try? container.decodeIfPresent([MACFilterEntry].self, forKey: .macFilters)
    }
}

private struct HuaweiWLANFilterWrapperDTO: Decodable {
    let data: [HuaweiWLANFilterDTO]?
}

// MARK: - Flexible Decoding Helpers

private extension KeyedDecodingContainer {
    func decodeFlexibleBool(forKey key: K) -> Bool? {
        if let boolValue = try? decodeIfPresent(Bool.self, forKey: key) {
            return boolValue
        }
        if let intValue = try? decodeIfPresent(Int.self, forKey: key) {
            return intValue != 0
        }
        if let stringValue = try? decodeIfPresent(String.self, forKey: key) {
            switch stringValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            case "1", "true", "yes":
                return true
            case "0", "false", "no":
                return false
            default:
                return nil
            }
        }
        return nil
    }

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

    private var routerHost: String = "192.168.1.1"
    private var currentCSRF: CSRFTokens?
    private var sessionCookieHeader: String?

    init() {
        let delegate = RouterSessionDelegate(trustedHost: "192.168.1.1")

        let config = URLSessionConfiguration.ephemeral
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

    func login(routerIP: String, username: String, password: String) async throws {
        let sanitizedHost = try normalizeRouterHost(routerIP)
        routerHost = sanitizedHost
        sessionDelegate.trustedHost = sanitizedHost

        clearSessionState()

        // Step 1: GET https://<router>/ to capture SessionID_R3 cookie and initial CSRF tokens
        let csrf = try await fetchInitialSessionAndCSRF()
        currentCSRF = csrf

        // Step 2: Compute Huawei HG630 V2 login hash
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

        // Step 3: POST /api/system/user_login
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

        // Pre-warm CSRF tokens from /html/advance.html after successful login
        if let refreshedCSRF = try? await fetchAdvancePageCSRF() {
            currentCSRF = refreshedCSRF
        }
    }

    func logout() async {
        defer {
            clearSessionState()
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

    func fetchConnectedDevices() async throws -> [RouterDevice] {
        let (data, httpResponse) = try await performGET(
            path: "/api/system/HostInfo",
            isXHR: true,
            refererPath: "/html/advance.html"
        )

        try ensureAuthenticatedResponse(data: data, response: httpResponse)

        let cleanData = HuaweiJSONSanitizer.sanitize(data)
        let decoder = JSONDecoder()

        let dtos: [HuaweiHostDTO]
        if let array = try? decoder.decode([HuaweiHostDTO].self, from: cleanData) {
            dtos = array
        } else if let wrapper = try? decoder.decode(HuaweiHostListWrapperDTO.self, from: cleanData),
                  let items = wrapper.data ?? wrapper.hosts {
            dtos = items
        } else if let generic = try? decoder.decode(HuaweiGenericResponseDTO.self, from: cleanData) {
            try validateGenericAPIResponse(generic)
            dtos = []
        } else {
            let preview = String(data: cleanData, encoding: .utf8) ?? "unreadable payload"
            throw RouterError.invalidResponse("Unable to parse HostInfo: \(String(preview.prefix(120)))")
        }

        let devices: [RouterDevice] = dtos.compactMap { dto in
            let rawMAC = (dto.macAddress ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let normalizedMAC = MACAddressAnalyzer.normalize(rawMAC) ?? rawMAC.uppercased()
            let ip = (dto.ipAddress ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let name = (dto.hostName?.isEmpty == false ? dto.hostName : dto.actualName) ?? ""

            guard !normalizedMAC.isEmpty || !ip.isEmpty else {
                return nil
            }

            let connection = ConnectionType.infer(
                interfaceType: dto.interfaceType,
                layer2Interface: dto.layer2Interface
            )
            let isPrivate = MACAddressAnalyzer.isLocallyAdministered(normalizedMAC)
            let vendor = isPrivate ? nil : MACAddressAnalyzer.vendorName(for: normalizedMAC)
            let identifier = normalizedMAC.isEmpty ? "\(ip)-\(name)" : normalizedMAC

            return RouterDevice(
                id: identifier,
                hostName: name,
                ipAddress: ip.isEmpty ? "—" : ip,
                macAddress: normalizedMAC,
                connectionType: connection,
                isActive: dto.active ?? false,
                addressSource: dto.addressSource,
                leaseTimeRemaining: dto.leaseTimeRemaining,
                vendorName: vendor,
                isPrivateMAC: isPrivate
            )
        }

        // Deduplicate by MAC address (preferring active entries) and sort online first
        var deduplicated: [String: RouterDevice] = [:]
        for device in devices {
            if let existing = deduplicated[device.id] {
                if !existing.isActive && device.isActive {
                    deduplicated[device.id] = device
                }
            } else {
                deduplicated[device.id] = device
            }
        }

        return deduplicated.values.sorted { lhs, rhs in
            if lhs.isActive != rhs.isActive {
                return lhs.isActive && !rhs.isActive
            }
            return lhs.ipAddress.localizedStandardCompare(rhs.ipAddress) == .orderedAscending
        }
    }

    func fetchWLANFilterConfigs() async throws -> [SSIDSlot: WLANFilterConfig] {
        let (data, httpResponse) = try await performGET(
            path: "/api/ntwk/wlanfilterone",
            isXHR: true,
            refererPath: "/html/advance.html"
        )

        try ensureAuthenticatedResponse(data: data, response: httpResponse)

        let cleanData = HuaweiJSONSanitizer.sanitize(data)
        let decoder = JSONDecoder()

        let dtos: [HuaweiWLANFilterDTO]
        if let array = try? decoder.decode([HuaweiWLANFilterDTO].self, from: cleanData) {
            dtos = array
        } else if let single = try? decoder.decode(HuaweiWLANFilterDTO.self, from: cleanData),
                  single.id != nil || single.macAddressControlEnabled != nil {
            dtos = [single]
        } else if let wrapper = try? decoder.decode(HuaweiWLANFilterWrapperDTO.self, from: cleanData),
                  let items = wrapper.data {
            dtos = items
        } else if let generic = try? decoder.decode(HuaweiGenericResponseDTO.self, from: cleanData) {
            try validateGenericAPIResponse(generic)
            dtos = []
        } else {
            let preview = String(data: cleanData, encoding: .utf8) ?? "unreadable payload"
            throw RouterError.invalidResponse("Unable to parse WLAN filter config: \(String(preview.prefix(120)))")
        }

        var result: [SSIDSlot: WLANFilterConfig] = [
            .ssid1: .empty(for: .ssid1),
            .ssid2: .empty(for: .ssid2)
        ]

        for (index, dto) in dtos.enumerated() {
            let rawID = dto.id?.trimmingCharacters(in: .whitespacesAndNewlines)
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

            let sanitizedFilters = deduplicateMACFilters(dto.macFilters ?? [])
            result[slot] = WLANFilterConfig(
                id: rawID?.isEmpty == false ? rawID! : slot.wlanConfigurationID,
                frequencyBand: dto.frequencyBand?.isEmpty == false ? dto.frequencyBand! : "2.4GHz",
                macAddressControlEnabled: dto.macAddressControlEnabled ?? false,
                macFilterPolicy: dto.macFilterPolicy ?? 0,
                macFilters: sanitizedFilters
            )
        }

        return result
    }

    func updateWLANFilter(_ config: WLANFilterConfig) async throws {
        try await postWLANFilter(config, allowCSRFRetry: true)
    }

    func fetchWLANBasicConfigs() async throws -> [SSIDSlot: WLANBasicConfig] {
        let (data, httpResponse) = try await performGET(
            path: "/api/ntwk/wlanbasic",
            isXHR: true,
            refererPath: "/html/advance.html"
        )

        try ensureAuthenticatedResponse(data: data, response: httpResponse)

        let cleanData = HuaweiJSONSanitizer.sanitize(data)
        let rawText = String(data: cleanData, encoding: .utf8) ?? "<unreadable>"
        let decoder = JSONDecoder()

        let rawObjects: [[String: JSONValue]]
        if let array = try? decoder.decode([[String: JSONValue]].self, from: cleanData) {
            rawObjects = array
        } else if let object = try? decoder.decode([String: JSONValue].self, from: cleanData) {
            if case .array(let nested)? = object["data"] {
                rawObjects = nested.compactMap { item in
                    if case .object(let dict) = item { return dict }
                    return nil
                }
            } else if object["ID"] != nil || object["SSID"] != nil {
                rawObjects = [object]
            } else {
                if let generic = try? decoder.decode(HuaweiGenericResponseDTO.self, from: cleanData) {
                    try validateGenericAPIResponse(generic, rawBody: rawText, statusCode: httpResponse.statusCode)
                }
                rawObjects = []
            }
        } else {
            throw RouterError.invalidResponse("Unable to parse /api/ntwk/wlanbasic (HTTP \(httpResponse.statusCode)): \(String(rawText.prefix(240)))")
        }

        var result: [SSIDSlot: WLANBasicConfig] = [
            .ssid1: .empty(for: .ssid1),
            .ssid2: .empty(for: .ssid2)
        ]

        let passwordCandidateKeys = ["PreSharedKey", "KeyPassphrase", "WPAPreSharedKey", "X_PreSharedKey", "WifiAuthKey", "Password"]
        let maxDevicesCandidateKeys = ["MaxAssociateNum", "X_MaxUserNum", "AssociateDeviceNum"]

        for (index, raw) in rawObjects.enumerated() {
            let rawID = raw["ID"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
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
            let ssid = raw["SSID"]?.stringValue ?? ""
            let isEnabled = raw["Enable"]?.boolValue ?? true
            let frequencyBand = raw["FrequencyBand"]?.stringValue ?? "2.4GHz"
            let beaconType = raw["BeaconType"]?.stringValue

            // Detect exact password key from router response
            let detectedPasswordKey = passwordCandidateKeys.first { raw[$0] != nil } ?? "PreSharedKey"
            let rawPassword = raw[detectedPasswordKey]?.stringValue ?? ""
            let masked = rawPassword.isEmpty || rawPassword == "********" || rawPassword.allSatisfy { $0 == "*" }

            // Detect exact max-devices key from router response (preferring MaxAssociateNum over AssociateDeviceNum if both exist)
            let detectedMaxKey = maxDevicesCandidateKeys.first { raw[$0] != nil } ?? "MaxAssociateNum"
            let rawMaxValue = raw[detectedMaxKey]?.intValue ?? 32
            let clampedMax = min(max(rawMaxValue > 0 ? rawMaxValue : 32, 1), 32)

            result[slot] = WLANBasicConfig(
                id: resolvedID,
                ssid: ssid,
                password: masked ? "" : rawPassword,
                isPasswordMasked: masked,
                maxConnectedDevices: clampedMax,
                isEnabled: isEnabled,
                frequencyBand: frequencyBand,
                beaconType: beaconType,
                passwordFieldKey: detectedPasswordKey,
                maxDevicesFieldKey: detectedMaxKey,
                rawFields: raw
            )
        }

        return result
    }

    func updateWLANBasic(_ config: WLANBasicConfig, updatePassword: Bool) async throws {
        try await postWLANBasic(config, updatePassword: updatePassword, allowCSRFRetry: true)
    }

    // MARK: - Private Networking & CSRF Helpers

    private func postWLANBasic(
        _ config: WLANBasicConfig,
        updatePassword: Bool,
        allowCSRFRetry: Bool
    ) async throws {
        let csrf = try await fetchAdvancePageCSRF()
        currentCSRF = csrf

        // Start from original GET fields so required sibling keys (Enable, BeaconType, encryption modes, etc.) are preserved
        var dataPayload = config.rawFields
        dataPayload["ID"] = .string(config.id)
        dataPayload["SSID"] = .string(config.ssid)

        if dataPayload["FrequencyBand"] == nil {
            dataPayload["FrequencyBand"] = .string(config.frequencyBand.isEmpty ? "2.4GHz" : config.frequencyBand)
        }
        if dataPayload["Enable"] == nil {
            dataPayload["Enable"] = .bool(config.isEnabled)
        }

        dataPayload[config.maxDevicesFieldKey] = .int(config.maxConnectedDevices)

        if updatePassword {
            dataPayload[config.passwordFieldKey] = .string(config.password)
            // Keep alternate passphrase key in sync if the firmware returned both keys in GET
            if dataPayload["KeyPassphrase"] != nil && config.passwordFieldKey != "KeyPassphrase" {
                dataPayload["KeyPassphrase"] = .string(config.password)
            }
            if dataPayload["PreSharedKey"] != nil && config.passwordFieldKey != "PreSharedKey" {
                dataPayload["PreSharedKey"] = .string(config.password)
            }
        }

        let payload = HuaweiWLANBasicPostRequest(
            csrf: HuaweiCSRFPayload(csrf),
            data: dataPayload
        )

        let (data, httpResponse) = try await performPOST(
            path: "/api/ntwk/wlanbasic",
            body: payload,
            refererPath: "/html/advance.html"
        )

        try ensureAuthenticatedResponse(data: data, response: httpResponse)

        let cleanData = HuaweiJSONSanitizer.sanitize(data)
        let rawText = String(data: cleanData, encoding: .utf8) ?? "<binary \(cleanData.count) bytes>"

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
                try await postWLANBasic(config, updatePassword: updatePassword, allowCSRFRetry: false)
                return
            }

            try validateGenericAPIResponse(decoded, rawBody: rawText, statusCode: httpResponse.statusCode)
        }
    }

    private func postWLANFilter(_ config: WLANFilterConfig, allowCSRFRetry: Bool) async throws {
        // Always re-fetch fresh CSRF tokens from /html/advance.html before every POST
        let csrf = try await fetchAdvancePageCSRF()
        currentCSRF = csrf

        let normalizedFilters = deduplicateMACFilters(config.macFilters)
        let payload = HuaweiWLANFilterPostRequest(
            csrf: HuaweiCSRFPayload(csrf),
            data: HuaweiWLANFilterPostRequest.DataBody(
                ID: config.id,
                FrequencyBand: config.frequencyBand.isEmpty ? "2.4GHz" : config.frequencyBand,
                MACAddressControlEnabled: config.macAddressControlEnabled,
                MacFilterPolicy: config.macFilterPolicy,
                MacFilters: normalizedFilters
            )
        )

        let (data, httpResponse) = try await performPOST(
            path: "/api/ntwk/wlanfilterone",
            body: payload,
            refererPath: "/html/advance.html"
        )

        try ensureAuthenticatedResponse(data: data, response: httpResponse)

        let cleanData = HuaweiJSONSanitizer.sanitize(data)
        let rawText = String(data: cleanData, encoding: .utf8) ?? "<binary \(cleanData.count) bytes>"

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

            // If router signals a CSRF token mismatch, retry once with newly fetched tokens
            if allowCSRFRetry,
               let category = decoded.errorCategory?.lowercased(),
               category.contains("csrf") {
                try await postWLANFilter(config, allowCSRFRetry: false)
                return
            }

            try validateGenericAPIResponse(decoded, rawBody: rawText, statusCode: httpResponse.statusCode)
        }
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

    private func fetchAdvancePageCSRF() async throws -> CSRFTokens {
        let (data, httpResponse) = try await performGET(
            path: "/html/advance.html",
            isXHR: false,
            refererPath: "/"
        )

        if httpResponse.statusCode == 401 || httpResponse.statusCode == 403 {
            throw RouterError.sessionExpired
        }

        if let html = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) {
            // If the router redirected us back to the login form on an unauthenticated request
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

        // Fallback to root page if advance.html did not expose meta tags directly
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

    private func performGET(
        path: String,
        isXHR: Bool,
        refererPath: String?
    ) async throws -> (Data, HTTPURLResponse) {
        let url = try makeURL(path: path)
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData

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

    private func performPOST<Body: Encodable>(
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

        // Also parse raw Set-Cookie header in case iOS skips Secure/IP cookies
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

    private func clearSessionState() {
        currentCSRF = nil
        sessionCookieHeader = nil
        if let cookies = cookieStorage?.cookies {
            for cookie in cookies {
                cookieStorage?.deleteCookie(cookie)
            }
        }
    }

    private func makeURL(path: String) throws -> URL {
        guard let url = URL(string: "https://\(routerHost)\(path)") else {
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

    private func ensureAuthenticatedResponse(data: Data, response: HTTPURLResponse) throws {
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

    private func validateGenericAPIResponse(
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
