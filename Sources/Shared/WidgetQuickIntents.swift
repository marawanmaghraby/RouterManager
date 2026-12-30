import Foundation
import AppIntents

// MARK: - Shared AppIntents (Compiled into Both Main App and Widget Extension)

@available(iOS 16.0, *)
struct LinkNextDNSIPIntent: AppIntent {
    static var title: LocalizedStringResource = "Link NextDNS IP"
    static var description = IntentDescription("Updates your NextDNS Linked IP using your locally saved Update URL.")
    static var openAppWhenRun: Bool = false

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let result = await NextDNSQuickLinker.link()
        return .result(dialog: IntentDialog(stringLiteral: result.statusMessage))
    }
}

@available(iOS 16.0, *)
struct WakePCIntent: AppIntent {
    static var title: LocalizedStringResource = "Wake PC"
    static var description = IntentDescription("Sends a Wake-on-LAN Magic Packet to a saved PC over local Wi-Fi without router login.")
    static var openAppWhenRun: Bool = false

    @Parameter(title: "PC Name")
    var pcName: String?

    init() {}

    init(pcName: String?) {
        self.pcName = pcName
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let savedPCs = WakeOnLANStore.loadDevicesSnapshot()
        guard !savedPCs.isEmpty else {
            return .result(dialog: "No saved PCs found. Add a PC in Router Manager's Wake-on-LAN screen first.")
        }

        let target: WoLDevice
        if let requested = pcName?.trimmingCharacters(in: .whitespacesAndNewlines), !requested.isEmpty,
           let matched = savedPCs.first(where: { $0.name.localizedCaseInsensitiveContains(requested) }) {
            target = matched
        } else {
            target = savedPCs[0]
        }

        do {
            try WakeOnLANService.sendMagicPacket(
                macAddress: target.macAddress,
                broadcastAddress: target.broadcastAddress
            )
            return .result(dialog: IntentDialog(stringLiteral: "Magic Packet sent to \(target.name) ✓"))
        } catch {
            return .result(dialog: IntentDialog(stringLiteral: "Failed to wake \(target.name): \(error.localizedDescription)"))
        }
    }
}
