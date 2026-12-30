import Foundation
import Combine
import Darwin
import Network

// MARK: - Wake-on-LAN Device Model

struct WoLDevice: Codable, Identifiable, Hashable, Sendable {
    var id: UUID
    var name: String
    var macAddress: String
    var ipAddress: String
    var broadcastAddress: String
    var lastWokenAt: Date?

    init(
        id: UUID = UUID(),
        name: String,
        macAddress: String,
        ipAddress: String = "",
        broadcastAddress: String = "192.168.1.255",
        lastWokenAt: Date? = nil
    ) {
        self.id = id
        self.name = name
        self.macAddress = WakeOnLANService.normalizeMAC(macAddress) ?? macAddress.uppercased()
        self.ipAddress = ipAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedBroadcast = broadcastAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        self.broadcastAddress = trimmedBroadcast.isEmpty ? "192.168.1.255" : trimmedBroadcast
        self.lastWokenAt = lastWokenAt
    }
}

// MARK: - Wake-on-LAN Errors

enum WakeOnLANError: LocalizedError, Sendable {
    case invalidMACAddress
    case invalidBroadcastAddress(String)
    case socketCreationFailed(Int32)
    case broadcastOptionFailed(Int32)
    case sendFailed(Int32)

    var errorDescription: String? {
        switch self {
        case .invalidMACAddress:
            return "Invalid MAC address. Enter 12 hex digits (e.g. AA:BB:CC:DD:EE:FF)."
        case .invalidBroadcastAddress(let ip):
            return "Invalid broadcast IPv4 address: \(ip)."
        case .socketCreationFailed(let code):
            return "Failed to open UDP socket (errno \(code))."
        case .broadcastOptionFailed(let code):
            return "Failed to enable SO_BROADCAST on UDP socket (errno \(code))."
        case .sendFailed(let code):
            return "Failed to transmit Magic Packet (errno \(code)). Ensure Local Network permission is granted."
        }
    }
}

// MARK: - BSD Sockets Wake-on-LAN Service (Works Without Router Login)

enum WakeOnLANService {
    static let defaultBroadcastAddress = "192.168.1.255"
    static let defaultPorts: [UInt16] = [9, 7]

    static func normalizeMAC(_ raw: String) -> String? {
        let hexOnly = raw.uppercased().filter { ($0 >= "0" && $0 <= "9") || ($0 >= "A" && $0 <= "F") }
        guard hexOnly.count == 12 else { return nil }
        var pairs: [String] = []
        pairs.reserveCapacity(6)
        var index = hexOnly.startIndex
        for _ in 0..<6 {
            let next = hexOnly.index(index, offsetBy: 2)
            pairs.append(String(hexOnly[index..<next]))
            index = next
        }
        return pairs.joined(separator: ":")
    }

    /// Builds the 102-byte Wake-on-LAN Magic Packet (`6x 0xFF` + `16x MAC bytes`).
    static func buildMagicPacket(macAddress: String) throws -> [UInt8] {
        guard let normalized = normalizeMAC(macAddress) else {
            throw WakeOnLANError.invalidMACAddress
        }
        let hexPairs = normalized.split(separator: ":")
        var macBytes: [UInt8] = []
        macBytes.reserveCapacity(6)
        for pair in hexPairs {
            guard let byte = UInt8(pair, radix: 16) else {
                throw WakeOnLANError.invalidMACAddress
            }
            macBytes.append(byte)
        }
        guard macBytes.count == 6 else {
            throw WakeOnLANError.invalidMACAddress
        }

        var packet = [UInt8](repeating: 0xFF, count: 6)
        packet.reserveCapacity(102)
        for _ in 0..<16 {
            packet.append(contentsOf: macBytes)
        }
        return packet
    }

    /// Sends the WoL Magic Packet over UDP broadcast using BSD sockets (`AF_INET`, `SOCK_DGRAM`, `IPPROTO_UDP`, `SO_BROADCAST`)
    /// to both UDP ports `9` and `7`. Does NOT require logging into the router.
    static func sendMagicPacket(
        macAddress: String,
        broadcastAddress: String = defaultBroadcastAddress,
        ports: [UInt16] = defaultPorts
    ) throws {
        let packet = try buildMagicPacket(macAddress: macAddress)
        let targetBroadcast = broadcastAddress.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? defaultBroadcastAddress
            : broadcastAddress.trimmingCharacters(in: .whitespacesAndNewlines)

        let sock = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard sock >= 0 else {
            throw WakeOnLANError.socketCreationFailed(errno)
        }
        defer { close(sock) }

        var broadcastEnable: Int32 = 1
        let optResult = setsockopt(
            sock,
            SOL_SOCKET,
            SO_BROADCAST,
            &broadcastEnable,
            socklen_t(MemoryLayout<Int32>.size)
        )
        guard optResult == 0 else {
            throw WakeOnLANError.broadcastOptionFailed(errno)
        }

        var sentAtLeastOnce = false
        var lastError: Int32 = 0

        for port in ports {
            var addr = sockaddr_in()
            addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            addr.sin_family = sa_family_t(AF_INET)
            addr.sin_port = port.bigEndian

            let ptonResult = targetBroadcast.withCString { cstr in
                inet_pton(AF_INET, cstr, &addr.sin_addr)
            }
            guard ptonResult == 1 else {
                throw WakeOnLANError.invalidBroadcastAddress(targetBroadcast)
            }

            let sentBytes: Int = packet.withUnsafeBytes { rawBuffer in
                guard let baseAddress = rawBuffer.baseAddress else { return -1 }
                return withUnsafePointer(to: &addr) { addrPtr in
                    addrPtr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPtr in
                        sendto(
                            sock,
                            baseAddress,
                            packet.count,
                            0,
                            sockaddrPtr,
                            socklen_t(MemoryLayout<sockaddr_in>.size)
                        )
                    }
                }
            }

            if sentBytes == packet.count {
                sentAtLeastOnce = true
            } else {
                lastError = errno
            }
        }

        guard sentAtLeastOnce else {
            throw WakeOnLANError.sendFailed(lastError)
        }
    }

    /// Lightweight local host reachability probe after sending a WoL packet.
    /// Probes common Windows/Linux/macOS LAN ports (445 SMB, 3389 RDP, 22 SSH, 80 HTTP, 135 RPC).
    /// Even a TCP RST (connection refused) proves the host's IP stack is awake and Online!
    static func checkHostOnline(ipAddress: String, timeoutSeconds: Double = 1.6) async -> Bool {
        let trimmed = ipAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != "—" else { return false }

        let probePorts: [UInt16] = [445, 3389, 22, 80, 135]
        return await withTaskGroup(of: Bool.self) { group in
            for port in probePorts {
                group.addTask {
                    await tcpProbeHost(trimmed, port: port, timeoutSeconds: timeoutSeconds)
                }
            }
            for await isReachable in group {
                if isReachable {
                    group.cancelAll()
                    return true
                }
            }
            return false
        }
    }

    private static func tcpProbeHost(_ host: String, port: UInt16, timeoutSeconds: Double) async -> Bool {
        guard let nwPort = NWEndpoint.Port(rawValue: port) else { return false }

        return await withCheckedContinuation { continuation in
            let queue = DispatchQueue(label: "com.routermanager.wol.probe.\(port)")
            let connection = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: .tcp)
            let stateBox = ProbeCompletionBox(continuation: continuation)

            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    connection.cancel()
                    stateBox.finish(with: true)
                case .failed(let error):
                    connection.cancel()
                    // POSIX ECONNREFUSED (61) means the PC's OS actively replied with TCP RST -> host IS Online!
                    if case .posix(let code) = error, code == .ECONNREFUSED {
                        stateBox.finish(with: true)
                    } else {
                        stateBox.finish(with: false)
                    }
                case .waiting(let error):
                    if case .posix(let code) = error, code == .ECONNREFUSED {
                        connection.cancel()
                        stateBox.finish(with: true)
                    }
                default:
                    break
                }
            }

            connection.start(queue: queue)

            queue.asyncAfter(deadline: .now() + timeoutSeconds) {
                connection.cancel()
                stateBox.finish(with: false)
            }
        }
    }
}

private final class ProbeCompletionBox: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Bool, Never>?

    init(continuation: CheckedContinuation<Bool, Never>) {
        self.continuation = continuation
    }

    func finish(with value: Bool) {
        lock.lock()
        let cont = continuation
        continuation = nil
        lock.unlock()
        cont?.resume(returning: value)
    }
}

// MARK: - Shared Wake-on-LAN Persistence Store

@MainActor
final class WakeOnLANStore: ObservableObject {
    static let storageKey = "rm_wol_devices_v1"

    @Published private(set) var devices: [WoLDevice] = []
    @Published private(set) var onlineDeviceIDs: Set<UUID> = []
    @Published private(set) var checkingDeviceIDs: Set<UUID> = []

    init() {
        load()
    }

    nonisolated static func loadDevicesSnapshot() -> [WoLDevice] {
        guard let data = SharedAppStorage.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode([WoLDevice].self, from: data) else {
            return []
        }
        return decoded
    }

    func reload() {
        load()
    }

    func addOrUpdate(name: String, macAddress: String, ipAddress: String, broadcastAddress: String = WakeOnLANService.defaultBroadcastAddress) -> Bool {
        guard let normalizedMAC = WakeOnLANService.normalizeMAC(macAddress) else {
            return false
        }
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalName = trimmedName.isEmpty ? "PC (\(normalizedMAC.suffix(5)))" : trimmedName
        let trimmedIP = ipAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalIP = trimmedIP == "—" ? "" : trimmedIP

        if let existingIndex = devices.firstIndex(where: { $0.macAddress.caseInsensitiveCompare(normalizedMAC) == .orderedSame }) {
            devices[existingIndex].name = finalName
            devices[existingIndex].ipAddress = finalIP
            devices[existingIndex].broadcastAddress = broadcastAddress.isEmpty ? WakeOnLANService.defaultBroadcastAddress : broadcastAddress
        } else {
            let newDevice = WoLDevice(
                name: finalName,
                macAddress: normalizedMAC,
                ipAddress: finalIP,
                broadcastAddress: broadcastAddress
            )
            devices.append(newDevice)
        }
        persist()
        return true
    }

    func remove(id: UUID) {
        devices.removeAll { $0.id == id }
        onlineDeviceIDs.remove(id)
        persist()
    }

    func contains(macAddress: String) -> Bool {
        guard let normalized = WakeOnLANService.normalizeMAC(macAddress) else { return false }
        return devices.contains { $0.macAddress.caseInsensitiveCompare(normalized) == .orderedSame }
    }

    func wake(_ device: WoLDevice) async throws -> Bool {
        try WakeOnLANService.sendMagicPacket(
            macAddress: device.macAddress,
            broadcastAddress: device.broadcastAddress
        )

        if let idx = devices.firstIndex(where: { $0.id == device.id }) {
            devices[idx].lastWokenAt = Date()
            persist()
        }

        // Perform a short ping/reachability check to update status to Online
        guard !device.ipAddress.isEmpty else { return false }
        checkingDeviceIDs.insert(device.id)
        defer { checkingDeviceIDs.remove(device.id) }

        // Give the PC network card a brief moment, then probe twice
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        if await WakeOnLANService.checkHostOnline(ipAddress: device.ipAddress, timeoutSeconds: 1.5) {
            onlineDeviceIDs.insert(device.id)
            return true
        }

        try? await Task.sleep(nanoseconds: 2_000_000_000)
        let secondCheck = await WakeOnLANService.checkHostOnline(ipAddress: device.ipAddress, timeoutSeconds: 1.5)
        if secondCheck {
            onlineDeviceIDs.insert(device.id)
        } else {
            onlineDeviceIDs.remove(device.id)
        }
        return secondCheck
    }

    func checkOnlineStatus(for device: WoLDevice) async {
        guard !device.ipAddress.isEmpty else { return }
        checkingDeviceIDs.insert(device.id)
        defer { checkingDeviceIDs.remove(device.id) }

        let reachable = await WakeOnLANService.checkHostOnline(ipAddress: device.ipAddress, timeoutSeconds: 1.4)
        if reachable {
            onlineDeviceIDs.insert(device.id)
        } else {
            onlineDeviceIDs.remove(device.id)
        }
    }

    private func load() {
        devices = Self.loadDevicesSnapshot()
    }

    private func persist() {
        if let encoded = try? JSONEncoder().encode(devices) {
            SharedAppStorage.defaults.set(encoded, forKey: Self.storageKey)
        }
        WidgetSnapshotStore.update { snapshot in
            snapshot.primaryWoLPCName = devices.first?.name
        }
    }
}
