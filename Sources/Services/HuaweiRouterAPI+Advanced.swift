import Foundation

// MARK: - Huawei HG630 V2 Advanced Modules API Extension
// Covers: VDSL Line Health, PPPoE Reconnect, Reboot,
// Wi-Fi Channel & Transmit Power, DHCP Static IP Leases, and System Logs.

extension HuaweiRouterAPI {

    // MARK: - 1. VDSL Line Health Dashboard

    func fetchVDSLLineStats() async throws -> VDSLLineStats {
        try await withAutoReauth {
            try await fetchVDSLLineStatsOnce()
        }
    }

    private func fetchVDSLLineStatsOnce() async throws -> VDSLLineStats {
        var candidates: [String] = []
        if let cached = discoveredVDSLPath {
            candidates.append(cached)
        }
        let defaults = [
            "/api/ntwk/dslinfo",
            "/api/ntwk/DslInfo",
            "/api/ntwk/dsl",
            "/api/ntwk/Dsl",
            "/api/ntwk/dsl_info",
            "/api/ntwk/wan_dsl",
            "/api/device/dslinfo",
            "/api/ntwk/wanstatus",
            "/api/ntwk/WanStatus"
        ]
        for path in defaults where !candidates.contains(path) {
            candidates.append(path)
        }

        var probeLines: [String] = []
        if let found = try await probeVDSLCandidates(candidates, probeLog: &probeLines) {
            discoveredVDSLPath = found.endpointPath
            diagnostics.vdslEndpoint = found.endpointPath
            return found
        }

        let jsPaths = await discoverRouterPaths(
            matchingKeywords: ["dsl", "line", "vdsl", "wanstatus", "wan_info"],
            excludingKeywords: ["wlan", "filter", "dns"]
        ).filter { !candidates.contains($0) }

        if !jsPaths.isEmpty {
            if let found = try await probeVDSLCandidates(jsPaths, probeLog: &probeLines) {
                discoveredVDSLPath = found.endpointPath
                diagnostics.vdslEndpoint = found.endpointPath
                return found
            }
        }

        diagnostics.vdslGetRaw = "Probe failed:\n\(probeLines.joined(separator: "\n"))"
        if discoveredVDSLPath != nil {
            throw RouterError.sessionExpired
        }
        throw RouterError.invalidResponse("Could not locate VDSL line info endpoint on router.\n\(probeLines.joined(separator: "\n"))")
    }

    private func probeVDSLCandidates(
        _ paths: [String],
        probeLog: inout [String]
    ) async throws -> VDSLLineStats? {
        for path in paths {
            let (data, response) = try await performGET(path: path, isXHR: true, refererPath: "/html/advance.html")
            if response.statusCode == 401 || response.statusCode == 403 {
                throw RouterError.sessionExpired
            }
            if response.statusCode == 404 {
                probeLog.append("\(path) → 404")
                continue
            }
            let cleanData = HuaweiJSONSanitizer.sanitize(data)
            let rawText = String(data: cleanData, encoding: .utf8) ?? ""
            let lower = rawText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if lower.hasPrefix("<!doctype html") || lower.hasPrefix("<html") || response.statusCode >= 400 {
                probeLog.append("\(path) → HTTP \(response.statusCode)")
                continue
            }
            guard let objects = try? decodeJSONObjectArray(
                from: cleanData,
                rawText: rawText,
                statusCode: response.statusCode,
                endpointLabel: path
            ), !objects.isEmpty else {
                probeLog.append("\(path) → empty")
                continue
            }

            let dslObj = objects.first { obj in
                obj.keys.contains { key in
                    let k = key.lowercased()
                    return k.contains("curr") || k.contains("snr") || k.contains("margin") || k.contains("attenuation") || k.contains("downstream") || k.contains("upstream") || k.contains("maxrate") || k.contains("modulation")
                }
            }

            guard let obj = dslObj else {
                probeLog.append("\(path) → no DSL keys")
                continue
            }

            diagnostics.vdslGetRaw = "GET \(path) (HTTP \(response.statusCode))\n\(formatPrettyJSON(objects))"
            return parseVDSLStats(from: obj, endpointPath: path)
        }
        return nil
    }

    private func parseVDSLStats(from raw: [String: JSONValue], endpointPath: String) -> VDSLLineStats {
        func extractNumeric(from value: JSONValue) -> (number: Double, rawString: String?)? {
            switch value {
            case .int(let i):
                return (Double(i), nil)
            case .double(let d):
                return (d, nil)
            case .string(let str):
                let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { return nil }
                // Match optional sign + integer/decimal number even when followed by units like "kbps", "Mbps", "dB"
                let pattern = #"[-+]?\d+(?:\.\d+)?"#
                guard let regex = try? NSRegularExpression(pattern: pattern),
                      let match = regex.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..<trimmed.endIndex, in: trimmed)),
                      let range = Range(match.range, in: trimmed),
                      let num = Double(trimmed[range]) else {
                    return nil
                }
                return (num, trimmed)
            default:
                return nil
            }
        }

        func convertRateToKbps(from value: JSONValue) -> Double? {
            guard let parsed = extractNumeric(from: value) else { return nil }
            let lowerUnit = parsed.rawString?.lowercased() ?? ""
            if lowerUnit.contains("mbps") || lowerUnit.contains("mb/s") {
                return parsed.number * 1000.0
            }
            if lowerUnit.contains("kbps") || lowerUnit.contains("kb/s") {
                return parsed.number
            }
            if lowerUnit.contains("bps") && !lowerUnit.contains("kbps") && !lowerUnit.contains("mbps") {
                return parsed.number / 1000.0
            }
            // Some Huawei firmwares return raw bps (> 500_000) instead of kbps
            return parsed.number > 500_000 ? (parsed.number / 1000.0) : parsed.number
        }

        func parseRateKbps(
            _ keys: [String],
            fuzzyMatch: ((String) -> Bool)? = nil
        ) -> Double? {
            if let direct = raw.firstValue(forCaseInsensitiveKeys: keys),
               let kbps = convertRateToKbps(from: direct.value) {
                return kbps
            }
            if let predicate = fuzzyMatch {
                for key in raw.keys.sorted() {
                    if predicate(key.lowercased()),
                       let val = raw[key],
                       let kbps = convertRateToKbps(from: val) {
                        return kbps
                    }
                }
            }
            return nil
        }

        func convertDecibels(from value: JSONValue, tenthThreshold: Double) -> Double? {
            guard let parsed = extractNumeric(from: value) else { return nil }
            let rawStr = parsed.rawString ?? ""
            let lower = rawStr.lowercased()

            // Explicit tenth-of-dB unit (e.g. "0.1dB")
            if lower.contains("0.1") {
                return parsed.number / 10.0
            }
            // Already decimal string (e.g. "18.5" or "18.5 dB") or non-integer Double -> keep as is
            if rawStr.contains(".") || parsed.number.truncatingRemainder(dividingBy: 1.0) != 0 {
                return parsed.number
            }
            // Huawei TR-069 often reports integer tenths of dB (e.g. 185 -> 18.5 dB, 120 -> 12.0 dB)
            if abs(parsed.number) > tenthThreshold {
                return parsed.number / 10.0
            }
            return parsed.number
        }

        func parseDecibels(
            _ keys: [String],
            tenthThreshold: Double,
            fuzzyMatch: ((String) -> Bool)? = nil
        ) -> Double? {
            if let direct = raw.firstValue(forCaseInsensitiveKeys: keys),
               let db = convertDecibels(from: direct.value, tenthThreshold: tenthThreshold) {
                return db
            }
            if let predicate = fuzzyMatch {
                for key in raw.keys.sorted() {
                    if predicate(key.lowercased()),
                       let val = raw[key],
                       let db = convertDecibels(from: val, tenthThreshold: tenthThreshold) {
                        return db
                    }
                }
            }
            return nil
        }

        let actualDown = parseRateKbps([
            "DownstreamCurrRate", "DownCurrRate", "CurrDownRate", "ActualDownRate",
            "DownstreamActualRate", "DownRate", "DataRateDown", "X_DownstreamCurrRate",
            "DownstreamBitRate", "DownBitRate"
        ]) ?? 0

        let actualUp = parseRateKbps([
            "UpstreamCurrRate", "UpCurrRate", "CurrUpRate", "ActualUpRate",
            "UpstreamActualRate", "UpRate", "DataRateUp", "X_UpstreamCurrRate",
            "UpstreamBitRate", "UpBitRate"
        ]) ?? 0

        let maxDown = parseRateKbps(
            [
                "DownMaxRate", "MaxDownRate", "DownstreamMaxRate",
                "DownMaxBitRate", "DownstreamMaxBitRate",
                "DownAttainableRate", "DownstreamAttainableRate", "AttainableDownRate",
                "MaxRateDown", "MaxBitRateDown", "MaxDownstreamRate",
                "X_DownstreamMaxRate", "X_DownMaxRate",
                "DownMaxDataRate", "DownstreamMaxDataRate"
            ],
            fuzzyMatch: { k in
                (k.contains("max") || k.contains("attain"))
                    && (k.contains("rate") || k.contains("bit") || k.contains("speed"))
                    && (k.contains("down") || k.hasPrefix("ds"))
                    && !k.contains("err") && !k.contains("power")
            }
        )

        let maxUp = parseRateKbps(
            [
                "UpMaxRate", "MaxUpRate", "UpstreamMaxRate",
                "UpMaxBitRate", "UpstreamMaxBitRate",
                "UpAttainableRate", "UpstreamAttainableRate", "AttainableUpRate",
                "MaxRateUp", "MaxBitRateUp", "MaxUpstreamRate",
                "X_UpstreamMaxRate", "X_UpMaxRate",
                "UpMaxDataRate", "UpstreamMaxDataRate"
            ],
            fuzzyMatch: { k in
                (k.contains("max") || k.contains("attain"))
                    && (k.contains("rate") || k.contains("bit") || k.contains("speed"))
                    && (k.contains("up") || k.hasPrefix("us"))
                    && !k.contains("err") && !k.contains("power") && !k.contains("uptime")
            }
        )

        let snrDown = parseDecibels(
            [
                "DownNoiseMargin", "DownMargin", "DownSnrMargin", "DownSNR",
                "DownstreamNoiseMargin", "DownstreamSnrMargin", "DownstreamSNR", "DownstreamMargin",
                "SnrMarginDown", "NoiseMarginDown", "SNRDown", "LineSnrDown",
                "X_DownstreamNoiseMargin", "X_DownNoiseMargin", "X_DownSnr", "DownstreamSnr"
            ],
            tenthThreshold: 45.0,
            fuzzyMatch: { k in
                (k.contains("snr") || k.contains("noise") || k.contains("margin"))
                    && (k.contains("down") || k.hasPrefix("ds"))
            }
        )

        let snrUp = parseDecibels(
            [
                "UpNoiseMargin", "UpMargin", "UpSnrMargin", "UpSNR",
                "UpstreamNoiseMargin", "UpstreamSnrMargin", "UpstreamSNR", "UpstreamMargin",
                "SnrMarginUp", "NoiseMarginUp", "SNRUp", "LineSnrUp",
                "X_UpstreamNoiseMargin", "X_UpNoiseMargin", "X_UpSnr", "UpstreamSnr"
            ],
            tenthThreshold: 45.0,
            fuzzyMatch: { k in
                (k.contains("snr") || k.contains("noise") || k.contains("margin"))
                    && (k.contains("up") || k.hasPrefix("us"))
                    && !k.contains("uptime")
            }
        )

        let attDown = parseDecibels(
            [
                "DownstreamAttenuation", "DownAttenuation", "LineAttenuationDown",
                "AttenuationDown", "X_DownstreamAttenuation", "DownLineAttenuation"
            ],
            tenthThreshold: 65.0,
            fuzzyMatch: { k in
                k.contains("atten") && (k.contains("down") || k.hasPrefix("ds"))
            }
        )

        let attUp = parseDecibels(
            [
                "UpstreamAttenuation", "UpAttenuation", "LineAttenuationUp",
                "AttenuationUp", "X_UpstreamAttenuation", "UpLineAttenuation"
            ],
            tenthThreshold: 65.0,
            fuzzyMatch: { k in
                k.contains("atten") && (k.contains("up") || k.hasPrefix("us"))
            }
        )

        let status = raw.firstValue(forCaseInsensitiveKeys: ["Status", "LinkStatus", "LineStatus", "ConnectionStatus"])?.value.stringValue ?? (actualDown > 0 ? "Up" : "Unknown")
        let modulation = raw.firstValue(forCaseInsensitiveKeys: ["ModulationType", "Modulation", "StandardUsed", "LineType"])?.value.stringValue ?? "VDSL2"
        let uptime = raw.firstValue(forCaseInsensitiveKeys: ["ShowtimeStart", "UpTime", "Uptime"])?.value.intValue

        return VDSLLineStats(
            endpointPath: endpointPath,
            linkStatus: status,
            modulation: modulation,
            actualDownKbps: actualDown,
            actualUpKbps: actualUp,
            maxDownKbps: maxDown,
            maxUpKbps: maxUp,
            snrDownDB: snrDown,
            snrUpDB: snrUp,
            attenuationDownDB: attDown,
            attenuationUpDB: attUp,
            uptimeSeconds: uptime
        )
    }

    // MARK: - 2. Quick Maintenance Actions (Reboot, PPPoE Reconnect, Wi-Fi Channel & Transmit Power)

    func rebootRouter() async throws {
        try await withAutoReauth {
            let candidates = [
                "/api/service/reboot.cgi",
                "/api/system/reboot",
                "/api/device/reboot",
                "/api/system/Reboot"
            ]
            var lastError: Error = RouterError.serverError("Could not find reboot endpoint on router.")

            for path in candidates {
                let csrf = try await fetchAdvancePageCSRF()
                currentCSRF = csrf

                let payload = HuaweiDynamicPostRequest(
                    csrf: HuaweiCSRFPayload(csrf),
                    data: [:]
                )
                let (data, response) = try await performPOST(
                    path: path,
                    body: payload,
                    refererPath: "/html/advance.html"
                )
                if response.statusCode == 404 {
                    continue
                }
                if response.statusCode == 401 || response.statusCode == 403 {
                    throw RouterError.sessionExpired
                }
                let clean = HuaweiJSONSanitizer.sanitize(data)
                let rawText = String(data: clean, encoding: .utf8) ?? ""
                diagnostics.maintenanceRaw = "POST \(path) (HTTP \(response.statusCode))\n\(String(rawText.prefix(600)))"

                if response.statusCode >= 200 && response.statusCode < 300 {
                    if let decoded = try? JSONDecoder().decode(HuaweiGenericResponseDTO.self, from: clean) {
                        do {
                            try validateGenericAPIResponse(decoded, rawBody: rawText, statusCode: response.statusCode)
                            return
                        } catch {
                            lastError = error
                            continue
                        }
                    }
                    try validatePlainTextErrorIfPresent(rawText, statusCode: response.statusCode)
                    return
                } else {
                    lastError = RouterError.serverError("HTTP \(response.statusCode): \(rawText)")
                }
            }
            throw lastError
        }
    }

    /// Reconnects the active PPPoE WAN session without rebooting the router.
    func reconnectPPPoE() async throws {
        try await withAutoReauth {
            var candidates: [String] = []
            if let cached = discoveredWANPath { candidates.append(cached) }
            let defaults = [
                "/api/ntwk/wan",
                "/api/ntwk/Wan",
                "/api/ntwk/wan_info",
                "/api/ntwk/wanconnect",
                "/api/ntwk/WlanWan"
            ]
            for p in defaults where !candidates.contains(p) { candidates.append(p) }

            var wanObject: [String: JSONValue]? = nil
            var wanPath: String? = nil

            for path in candidates {
                let (data, response) = try await performGET(path: path, isXHR: true, refererPath: "/html/advance.html")
                if response.statusCode == 401 || response.statusCode == 403 {
                    throw RouterError.sessionExpired
                }
                guard response.statusCode == 200 else { continue }
                let clean = HuaweiJSONSanitizer.sanitize(data)
                let rawText = String(data: clean, encoding: .utf8) ?? ""
                guard let objects = try? decodeJSONObjectArray(from: clean, rawText: rawText, statusCode: 200, endpointLabel: path),
                      !objects.isEmpty else { continue }

                // Prefer the PPPoE / INTERNET WAN entry
                if let ppp = objects.first(where: { obj in
                    let typeStr = obj.firstValue(forCaseInsensitiveKeys: ["ConnectionType", "ServiceList", "Name", "ID", "AccessType"])?.value.stringValue?.lowercased() ?? ""
                    return typeStr.contains("ppp") || typeStr.contains("internet")
                }) ?? objects.first {
                    wanObject = ppp
                    wanPath = path
                    discoveredWANPath = path
                    break
                }
            }

            guard let activeWAN = wanObject, let path = wanPath else {
                throw RouterError.serverError("Could not locate PPPoE WAN interface on router.")
            }

            // Cycle WAN Enable or Action to trigger a clean PPPoE redial without rebooting
            let enableKey = activeWAN.firstValue(forCaseInsensitiveKeys: ["Enable", "WanEnable", "ConnectionEnable"])?.key
            let triggerKey = activeWAN.firstValue(forCaseInsensitiveKeys: ["ConnectionTrigger", "Action"])?.key

            // Step 1: Disconnect
            let csrf1 = try await fetchAdvancePageCSRF()
            currentCSRF = csrf1
            var downData = activeWAN
            if let eKey = enableKey {
                downData[eKey] = .bool(false)
            } else if let tKey = triggerKey {
                downData[tKey] = .string("Manual")
            } else {
                downData["Enable"] = .bool(false)
            }

            let (d1, r1) = try await performPOST(
                path: path,
                body: HuaweiDynamicPostRequest(csrf: HuaweiCSRFPayload(csrf1), data: downData),
                refererPath: "/html/advance.html"
            )
            if r1.statusCode == 404 { throw RouterError.sessionExpired }
            try ensureAuthenticatedResponse(data: d1, response: r1)

            // Wait briefly for PPPoE teardown
            try? await Task.sleep(nanoseconds: 1_500_000_000)

            // Step 2: Reconnect
            let csrf2 = try await fetchAdvancePageCSRF()
            currentCSRF = csrf2
            var upData = activeWAN
            if let eKey = enableKey {
                upData[eKey] = .bool(true)
            } else if let tKey = triggerKey {
                upData[tKey] = .string("AlwaysOn")
            } else {
                upData["Enable"] = .bool(true)
            }

            let (d2, r2) = try await performPOST(
                path: path,
                body: HuaweiDynamicPostRequest(csrf: HuaweiCSRFPayload(csrf2), data: upData),
                refererPath: "/html/advance.html"
            )
            if r2.statusCode == 404 { throw RouterError.sessionExpired }
            try ensureAuthenticatedResponse(data: d2, response: r2)

            let rawText = String(data: HuaweiJSONSanitizer.sanitize(d2), encoding: .utf8) ?? ""
            diagnostics.maintenanceRaw = "PPPoE Reconnect via \(path) (HTTP \(r2.statusCode))\n\(String(rawText.prefix(600)))"
            if r2.statusCode >= 400 {
                throw RouterError.serverError("PPPoE reconnect failed (HTTP \(r2.statusCode)): \(rawText)")
            }
            try validatePlainTextErrorIfPresent(rawText, statusCode: r2.statusCode)
        }
    }

    func updateWiFiChannel(_ channel: Int) async throws -> [SSIDSlot: WLANBasicConfig] {
        let configs = try await fetchWLANBasicConfigs()
        guard var ssid1 = configs[.ssid1], !ssid1.rawFields.isEmpty else {
            throw RouterError.invalidResponse("Wi-Fi configuration not loaded.")
        }
        ssid1.channel = channel
        try await updateWLANBasic(ssid1, updatePassword: false)
        var updated = configs
        updated[.ssid1] = ssid1
        if var ssid2 = updated[.ssid2] {
            ssid2.channel = channel
            updated[.ssid2] = ssid2
        }
        return updated
    }

    func updateWiFiTransmitPower(_ power: Int) async throws -> [SSIDSlot: WLANBasicConfig] {
        let configs = try await fetchWLANBasicConfigs()
        guard var ssid1 = configs[.ssid1], !ssid1.rawFields.isEmpty else {
            throw RouterError.invalidResponse("Wi-Fi configuration not loaded.")
        }
        ssid1.transmitPower = power
        try await updateWLANBasic(ssid1, updatePassword: false)
        var updated = configs
        updated[.ssid1] = ssid1
        if var ssid2 = updated[.ssid2] {
            ssid2.transmitPower = power
            updated[.ssid2] = ssid2
        }
        return updated
    }

    // MARK: - 8. DHCP Static IP Lease

    func fetchDHCPStaticLeases() async throws -> [DHCPStaticLease] {
        try await withAutoReauth {
            try await fetchDHCPStaticLeasesOnce()
        }
    }

    private func fetchDHCPStaticLeasesOnce() async throws -> [DHCPStaticLease] {
        var candidates: [String] = []
        if let cached = discoveredDHCPLeasePath { candidates.append(cached) }
        let defaults = [
            "/api/ntwk/lan_dhcpstatic",
            "/api/ntwk/LanDhcpStatic",
            "/api/ntwk/dhcpstatic",
            "/api/ntwk/DhcpStatic",
            "/api/ntwk/lan_static",
            "/api/ntwk/staticip",
            "/api/ntwk/StaticIP",
            "/api/ntwk/lan_bind",
            "/api/ntwk/dhcp_static"
        ]
        for p in defaults where !candidates.contains(p) { candidates.append(p) }

        var probeLines: [String] = []
        if let found = try await probeDHCPLeaseCandidates(candidates, probeLog: &probeLines) {
            discoveredDHCPLeasePath = found.path
            diagnostics.dhcpLeaseEndpoint = found.path
            return found.leases
        }

        let jsPaths = await discoverRouterPaths(
            matchingKeywords: ["static", "dhcp", "bind", "lease", "reserve"],
            excludingKeywords: ["wlan", "filter", "dns", "lan_server"]
        ).filter { !candidates.contains($0) }

        if !jsPaths.isEmpty, let found = try await probeDHCPLeaseCandidates(jsPaths, probeLog: &probeLines) {
            discoveredDHCPLeasePath = found.path
            diagnostics.dhcpLeaseEndpoint = found.path
            return found.leases
        }

        diagnostics.dhcpLeaseRaw = "Probe log:\n\(probeLines.joined(separator: "\n"))"
        return []
    }

    private func probeDHCPLeaseCandidates(
        _ paths: [String],
        probeLog: inout [String]
    ) async throws -> (path: String, leases: [DHCPStaticLease])? {
        for path in paths {
            let (data, response) = try await performGET(path: path, isXHR: true, refererPath: "/html/advance.html")
            if response.statusCode == 401 || response.statusCode == 403 {
                throw RouterError.sessionExpired
            }
            if response.statusCode == 404 {
                probeLog.append("\(path) → 404")
                continue
            }
            let clean = HuaweiJSONSanitizer.sanitize(data)
            let rawText = String(data: clean, encoding: .utf8) ?? ""
            let lower = rawText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if lower.hasPrefix("<!doctype html") || lower.hasPrefix("<html") || response.statusCode >= 400 {
                probeLog.append("\(path) → HTTP \(response.statusCode)")
                continue
            }

            // Empty JSON array `[]` on a 200 endpoint is a valid empty DHCP reservation table!
            guard let objects = try? decodeJSONObjectArray(from: clean, rawText: rawText, statusCode: 200, endpointLabel: path) else {
                probeLog.append("\(path) → non-JSON")
                continue
            }

            let leases: [DHCPStaticLease] = objects.compactMap { obj in
                let rawMAC = obj.firstValue(forCaseInsensitiveKeys: ["Chaddr", "MACAddress", "MacAddress", "SourceMACAddress", "MAC"])?.value.stringValue ?? ""
                let rawIP = obj.firstValue(forCaseInsensitiveKeys: ["Yiaddr", "IPAddress", "IpAddress", "IP"])?.value.stringValue ?? ""
                let host = obj.firstValue(forCaseInsensitiveKeys: ["HostName", "DeviceName", "Name", "Comment"])?.value.stringValue ?? ""
                let id = obj.firstValue(forCaseInsensitiveKeys: ["ID", "id"])?.value.stringValue ?? "\(rawMAC)-\(rawIP)"
                guard let normalizedMAC = MACAddressAnalyzer.normalize(rawMAC), !rawIP.isEmpty else {
                    return nil
                }
                return DHCPStaticLease(
                    id: id,
                    macAddress: normalizedMAC,
                    ipAddress: rawIP,
                    hostName: host,
                    endpointPath: path,
                    rawFields: obj
                )
            }

            diagnostics.dhcpLeaseRaw = "GET \(path) (HTTP \(response.statusCode)) • \(leases.count) leases\n\(String(rawText.prefix(1500)))"
            return (path, leases)
        }
        return nil
    }

    func reserveStaticIP(macAddress: String, ipAddress: String, hostName: String?) async throws -> [DHCPStaticLease] {
        guard let normalizedMAC = MACAddressAnalyzer.normalize(macAddress) else {
            throw RouterError.invalidMACAddress
        }
        guard let normalizedIP = IPv4Validator.normalize(ipAddress) else {
            throw RouterError.invalidDNSAddress("Enter a valid local IPv4 address (e.g. 192.168.1.50).")
        }

        return try await withAutoReauth {
            // Ensure endpoint is discovered
            let existing = try await fetchDHCPStaticLeasesOnce()
            let path = discoveredDHCPLeasePath ?? "/api/ntwk/lan_dhcpstatic"

            // Match router's field naming convention from existing entries if present (TR-069 uses Chaddr/Yiaddr or MACAddress/IPAddress)
            let usesTR069Names = existing.first?.rawFields.value(forCaseInsensitiveKey: "Chaddr") != nil
            var dataPayload: [String: JSONValue] = [
                "Enable": .bool(true)
            ]
            if usesTR069Names {
                dataPayload["Chaddr"] = .string(normalizedMAC)
                dataPayload["Yiaddr"] = .string(normalizedIP)
            } else {
                dataPayload["MACAddress"] = .string(normalizedMAC)
                dataPayload["IPAddress"] = .string(normalizedIP)
                dataPayload["Chaddr"] = .string(normalizedMAC)
                dataPayload["Yiaddr"] = .string(normalizedIP)
            }
            if let name = hostName?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
                dataPayload["HostName"] = .string(name)
            }

            let csrf = try await fetchAdvancePageCSRF()
            currentCSRF = csrf

            struct HuaweiActionPostRequest: Encodable {
                let csrf: HuaweiCSRFPayload
                let action: String
                let data: [String: JSONValue]
            }

            let (data, response) = try await performPOST(
                path: path,
                body: HuaweiActionPostRequest(csrf: HuaweiCSRFPayload(csrf), action: "add", data: dataPayload),
                refererPath: "/html/advance.html"
            )
            if response.statusCode == 404 {
                throw RouterError.serverError("DHCP static lease endpoint (\(path)) not supported on this router firmware.")
            }
            try ensureAuthenticatedResponse(data: data, response: response)

            let clean = HuaweiJSONSanitizer.sanitize(data)
            let rawText = String(data: clean, encoding: .utf8) ?? ""
            diagnostics.dhcpLeaseRaw = "POST \(path) (HTTP \(response.statusCode))\nSent \(normalizedMAC) → \(normalizedIP)\nResponse: \(String(rawText.prefix(1200)))"

            if response.statusCode >= 400 {
                throw RouterError.serverError("HTTP \(response.statusCode): \(rawText)")
            }
            if let decoded = try? JSONDecoder().decode(HuaweiGenericResponseDTO.self, from: clean) {
                try validateGenericAPIResponse(decoded, rawBody: rawText, statusCode: response.statusCode)
            } else {
                try validatePlainTextErrorIfPresent(rawText, statusCode: response.statusCode)
            }

            return (try? await fetchDHCPStaticLeasesOnce()) ?? existing + [
                DHCPStaticLease(
                    id: "\(normalizedMAC)-\(normalizedIP)",
                    macAddress: normalizedMAC,
                    ipAddress: normalizedIP,
                    hostName: hostName ?? "",
                    endpointPath: path,
                    rawFields: dataPayload
                )
            ]
        }
    }

    func deleteStaticLease(_ lease: DHCPStaticLease) async throws -> [DHCPStaticLease] {
        try await withAutoReauth {
            let path = discoveredDHCPLeasePath ?? lease.endpointPath
            let csrf = try await fetchAdvancePageCSRF()
            currentCSRF = csrf

            struct HuaweiDeleteRequest: Encodable {
                let csrf: HuaweiCSRFPayload
                let action: String
                let data: [String: JSONValue]
            }

            var payloadData = lease.rawFields
            if payloadData["ID"] == nil {
                payloadData["ID"] = .string(lease.id)
            }

            let (data, response) = try await performPOST(
                path: path,
                body: HuaweiDeleteRequest(csrf: HuaweiCSRFPayload(csrf), action: "delete", data: payloadData),
                refererPath: "/html/advance.html"
            )
            if response.statusCode == 404 { throw RouterError.sessionExpired }
            try ensureAuthenticatedResponse(data: data, response: response)

            let clean = HuaweiJSONSanitizer.sanitize(data)
            let rawText = String(data: clean, encoding: .utf8) ?? ""
            diagnostics.dhcpLeaseRaw = "DELETE \(path) (HTTP \(response.statusCode))\nResponse: \(String(rawText.prefix(800)))"

            if let decoded = try? JSONDecoder().decode(HuaweiGenericResponseDTO.self, from: clean) {
                try validateGenericAPIResponse(decoded, rawBody: rawText, statusCode: response.statusCode)
            } else {
                try validatePlainTextErrorIfPresent(rawText, statusCode: response.statusCode)
            }

            return (try? await fetchDHCPStaticLeasesOnce()) ?? []
        }
    }

    // MARK: - 9. Router System Logs Viewer

    func fetchSystemLogs() async throws -> [RouterLogEntry] {
        try await withAutoReauth {
            try await fetchSystemLogsOnce()
        }
    }

    private func fetchSystemLogsOnce() async throws -> [RouterLogEntry] {
        var candidates: [String] = []
        if let cached = discoveredLogsPath { candidates.append(cached) }
        let defaults = [
            "/api/system/diagnose_log",
            "/api/system/syslog",
            "/api/system/SysLog",
            "/api/system/log",
            "/api/system/SystemLog",
            "/api/system/userlog",
            "/api/system/loginfo",
            "/api/system/LogInfo",
            "/api/system/diagnose_syslog"
        ]
        for p in defaults where !candidates.contains(p) { candidates.append(p) }

        var probeLines: [String] = []
        if let found = try await probeLogCandidates(candidates, probeLog: &probeLines) {
            discoveredLogsPath = found.path
            diagnostics.logsEndpoint = found.path
            return found.entries
        }

        let jsPaths = await discoverRouterPaths(
            matchingKeywords: ["log", "syslog", "diagnose"],
            excludingKeywords: ["login", "logout", "wlan", "filter"]
        ).filter { !candidates.contains($0) }

        if !jsPaths.isEmpty, let found = try await probeLogCandidates(jsPaths, probeLog: &probeLines) {
            discoveredLogsPath = found.path
            diagnostics.logsEndpoint = found.path
            return found.entries
        }

        diagnostics.logsRaw = "Probe log:\n\(probeLines.joined(separator: "\n"))"
        if discoveredLogsPath != nil {
            throw RouterError.sessionExpired
        }
        throw RouterError.invalidResponse("Could not locate system logs endpoint on router.\n\(probeLines.joined(separator: "\n"))")
    }

    private func probeLogCandidates(
        _ paths: [String],
        probeLog: inout [String]
    ) async throws -> (path: String, entries: [RouterLogEntry])? {
        for path in paths {
            let (data, response) = try await performGET(path: path, isXHR: true, refererPath: "/html/advance.html")
            if response.statusCode == 401 || response.statusCode == 403 {
                throw RouterError.sessionExpired
            }
            if response.statusCode == 404 {
                probeLog.append("\(path) → 404")
                continue
            }
            let clean = HuaweiJSONSanitizer.sanitize(data)
            let rawText = String(data: clean, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) ?? ""
            let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
            let lower = trimmed.lowercased()
            if trimmed.isEmpty || lower.hasPrefix("<!doctype html") || lower.hasPrefix("<html") || response.statusCode >= 400 {
                probeLog.append("\(path) → HTTP \(response.statusCode)")
                continue
            }

            diagnostics.logsRaw = "GET \(path) (HTTP \(response.statusCode))\n\(String(trimmed.prefix(2500)))"

            let entries = parseSystemLogs(from: clean, rawText: trimmed)
            return (path, entries)
        }
        return nil
    }

    private func parseSystemLogs(from cleanData: Data, rawText: String) -> [RouterLogEntry] {
        // Case 1: JSON array of log objects or single object containing log text blob
        if let objects = try? decodeJSONObjectArray(from: cleanData, rawText: rawText, statusCode: 200, endpointLabel: "logs"),
           !objects.isEmpty {
            // Check if a single object holds a multiline log string (e.g. `LogContent`, `Log`, `SysLog`, `content`)
            if objects.count == 1,
               let blob = objects[0].firstValue(forCaseInsensitiveKeys: ["LogContent", "SysLog", "Log", "Content", "LogInfo", "Data", "Logs"])?.value.stringValue,
               blob.contains("\n") {
                return parsePlainTextLogLines(blob)
            }

            let structured: [RouterLogEntry] = objects.compactMap { obj in
                let message = obj.firstValue(forCaseInsensitiveKeys: ["Message", "Content", "LogContent", "Info", "Description", "Log", "Detail"])?.value.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                guard !message.isEmpty else { return nil }
                let time = obj.firstValue(forCaseInsensitiveKeys: ["Time", "Date", "Timestamp", "LogTime", "DateTime"])?.value.stringValue ?? ""
                let level = obj.firstValue(forCaseInsensitiveKeys: ["Level", "Severity", "Type", "LogLevel"])?.value.stringValue ?? "Info"
                return RouterLogEntry(
                    timestamp: time,
                    level: level,
                    category: categorizeLog(message: message, level: level),
                    message: message
                )
            }
            if !structured.isEmpty {
                return structured
            }
        }

        // Case 2: Plain-text syslog lines
        return parsePlainTextLogLines(rawText)
    }

    private func parsePlainTextLogLines(_ text: String) -> [RouterLogEntry] {
        let lines = text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        return lines.reversed().prefix(250).map { line in
            // Attempt to extract leading timestamp if present (e.g., `2026-12-30 14:22:01 ...` or `Dec 30 14:22:01 ...`)
            var timestamp = ""
            var message = line
            if let regex = try? NSRegularExpression(pattern: #"^(\d{4}-\d{2}-\d{2}[ T]\d{2}:\d{2}:\d{2}|[A-Z][a-z]{2}\s+\d{1,2}\s+\d{2}:\d{2}:\d{2})\s+(.*)$"#),
               let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..<line.endIndex, in: line)),
               match.numberOfRanges >= 3,
               let tsRange = Range(match.range(at: 1), in: line),
               let msgRange = Range(match.range(at: 2), in: line) {
                timestamp = String(line[tsRange])
                message = String(line[msgRange])
            }

            let level = inferLogLevel(from: message)
            return RouterLogEntry(
                timestamp: timestamp,
                level: level,
                category: categorizeLog(message: message, level: level),
                message: message
            )
        }
    }

    private func inferLogLevel(from text: String) -> String {
        let lower = text.lowercased()
        if lower.contains("err") || lower.contains("fail") || lower.contains("crit") || lower.contains("alert") {
            return "Error"
        }
        if lower.contains("warn") || lower.contains("down") || lower.contains("disconnect") || lower.contains("denied") {
            return "Warning"
        }
        return "Info"
    }

    private func categorizeLog(message: String, level: String) -> RouterLogCategory {
        let combined = "\(message) \(level)".lowercased()
        let securityKeywords = ["login", "logout", "auth", "password", "admin", "user", "csrf", "firewall", "attack", "dos", "blocked", "security", "ssh", "telnet", "web"]
        if securityKeywords.contains(where: { combined.contains($0) }) {
            return .securityLogin
        }
        let wanKeywords = ["ppp", "pppoe", "wan", "dsl", "vdsl", "adsl", "link", "disconnect", "reconnect", "lcp", "ipcp", "dhcp", "down", "showtime", "carrier", "timeout"]
        if wanKeywords.contains(where: { combined.contains($0) }) {
            return .wanDisconnect
        }
        return .all
    }

    // MARK: - Generic Router UI JS Endpoint Scanner

    func discoverRouterPaths(
        matchingKeywords: [String],
        excludingKeywords: [String]
    ) async -> [String] {
        var foundPaths: [String] = []
        var seen = Set<String>()

        func collect(from text: String) {
            guard let regex = try? NSRegularExpression(pattern: #"/?api/(?:ntwk|system|device|service)/[A-Za-z0-9_.-]+"#, options: [.caseInsensitive]) else {
                return
            }
            let nsRange = NSRange(text.startIndex..<text.endIndex, in: text)
            for match in regex.matches(in: text, options: [], range: nsRange) {
                guard let range = Range(match.range, in: text) else { continue }
                var candidate = String(text[range])
                if !candidate.hasPrefix("/") { candidate = "/" + candidate }
                let lower = candidate.lowercased()
                let matches = matchingKeywords.contains { lower.contains($0) }
                let excluded = excludingKeywords.contains { lower.contains($0) }
                if matches && !excluded && !seen.contains(candidate) {
                    seen.insert(candidate)
                    foundPaths.append(candidate)
                }
            }
        }

        guard let (htmlData, _) = try? await performGET(path: "/html/advance.html", isXHR: false, refererPath: "/"),
              let html = String(data: htmlData, encoding: .utf8) ?? String(data: htmlData, encoding: .isoLatin1) else {
            return []
        }
        collect(from: html)

        if let scriptRegex = try? NSRegularExpression(pattern: #"<script[^>]*\bsrc\s*=\s*["']([^"']+\.js[^"']*)["']"#, options: [.caseInsensitive]) {
            let nsRange = NSRange(html.startIndex..<html.endIndex, in: html)
            var scripts: [String] = []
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
                if !scripts.contains(src) { scripts.append(src) }
            }

            for jsPath in scripts.prefix(8) {
                if let (jsData, jsResp) = try? await performGET(path: jsPath, isXHR: false, refererPath: "/html/advance.html"),
                   jsResp.statusCode == 200,
                   let jsText = String(data: jsData, encoding: .utf8) ?? String(data: jsData, encoding: .isoLatin1) {
                    collect(from: jsText)
                }
            }
        }

        return foundPaths
    }
}
