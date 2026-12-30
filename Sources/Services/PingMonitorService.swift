import Foundation
import Network

// MARK: - Ping & Jitter Models

struct PingTargetResult: Equatable, Sendable {
    let label: String
    let host: String
    let samplesMs: [Double]
    let avgMs: Double?
    let minMs: Double?
    let maxMs: Double?
    let jitterMs: Double?
    let packetLossPercent: Double

    var isReachable: Bool {
        avgMs != nil
    }

    var qualityLabel: String {
        guard let avg = avgMs else { return "Unreachable" }
        if avg < 25 && (jitterMs ?? 0) < 10 {
            return "Excellent"
        } else if avg < 75 && (jitterMs ?? 0) < 25 {
            return "Good"
        } else if avg < 150 {
            return "Fair"
        } else {
            return "High Lag"
        }
    }
}

struct PingDiagnosticsSummary: Equatable, Sendable {
    let localRouter: PingTargetResult
    let externalPrimary: PingTargetResult
    let externalSecondary: PingTargetResult
    let diagnosisTitle: String
    let diagnosisDetail: String
    let diagnosisSeverity: DiagnosisSeverity
    let measuredAt: Date

    enum DiagnosisSeverity: Equatable, Sendable {
        case good
        case warning
        case critical
    }
}

// MARK: - Concurrent Ping & Jitter Monitor Service

enum PingMonitorService {
    /// Concurrently measures TCP connect latency and jitter to the Local Router (`192.168.1.1`)
    /// and External Servers (`1.1.1.1` and `8.8.8.8`) to distinguish Wi-Fi lag from ISP lag.
    static func runDiagnostic(
        routerHost: String = "192.168.1.1",
        sampleCount: Int = 5
    ) async -> PingDiagnosticsSummary {
        async let localTask = measureTarget(label: "Local Router", host: routerHost, port: 443, fallbackPort: 80, samples: sampleCount)
        async let cloudflareTask = measureTarget(label: "Cloudflare", host: "1.1.1.1", port: 443, fallbackPort: 53, samples: sampleCount)
        async let googleTask = measureTarget(label: "Google DNS", host: "8.8.8.8", port: 443, fallbackPort: 53, samples: sampleCount)

        let local = await localTask
        let cf = await cloudflareTask
        let google = await googleTask

        let bestExternalAvg: Double? = {
            switch (cf.avgMs, google.avgMs) {
            case (let a?, let b?): return min(a, b)
            case (let a?, nil): return a
            case (nil, let b?): return b
            case (nil, nil): return nil
            }
        }()
        let bestExternalJitter: Double = min(cf.jitterMs ?? 999, google.jitterMs ?? 999)

        let title: String
        let detail: String
        let severity: PingDiagnosticsSummary.DiagnosisSeverity

        if !local.isReachable {
            title = "Router Unreachable"
            detail = "Cannot reach \(routerHost). Check your Wi-Fi connection and Local Network permission."
            severity = .critical
        } else if bestExternalAvg == nil {
            title = "ISP / Internet Down"
            detail = "Your local Wi-Fi link to \(routerHost) is healthy, but external servers (1.1.1.1 & 8.8.8.8) are unreachable."
            severity = .critical
        } else if let localAvg = local.avgMs, localAvg > 35 || (local.jitterMs ?? 0) > 15 || local.packetLossPercent > 0 {
            title = "Local Wi-Fi Lag Detected"
            detail = "High latency or jitter (\(String(format: "%.1f", localAvg)) ms) between your iPhone and router. Try switching Wi-Fi channel (1/6/11) or moving closer."
            severity = .warning
        } else if let extAvg = bestExternalAvg, extAvg > 95 || bestExternalJitter > 25 {
            title = "ISP / External Line Lag"
            detail = "Wi-Fi to router is fast (\(String(format: "%.1f", local.avgMs ?? 0)) ms), but external ping is elevated (\(String(format: "%.1f", extAvg)) ms). Check VDSL SNR or reconnect PPPoE."
            severity = .warning
        } else {
            title = "Connection Healthy"
            detail = "Both local Wi-Fi (\(String(format: "%.1f", local.avgMs ?? 0)) ms) and ISP routing (\(String(format: "%.1f", bestExternalAvg ?? 0)) ms) have low latency and low jitter."
            severity = .good
        }

        return PingDiagnosticsSummary(
            localRouter: local,
            externalPrimary: cf,
            externalSecondary: google,
            diagnosisTitle: title,
            diagnosisDetail: detail,
            diagnosisSeverity: severity,
            measuredAt: Date()
        )
    }

    private static func measureTarget(
        label: String,
        host: String,
        port: UInt16,
        fallbackPort: UInt16,
        samples: Int
    ) async -> PingTargetResult {
        var rtts: [Double] = []
        rtts.reserveCapacity(samples)

        for i in 0..<samples {
            if let ms = await singleTCPPing(host: host, port: port, timeoutSeconds: 1.5) {
                rtts.append(ms)
            } else if let ms = await singleTCPPing(host: host, port: fallbackPort, timeoutSeconds: 1.5) {
                rtts.append(ms)
            }
            if i < samples - 1 {
                try? await Task.sleep(nanoseconds: 120_000_000)
            }
        }

        let avg = rtts.isEmpty ? nil : rtts.reduce(0, +) / Double(rtts.count)
        let minVal = rtts.min()
        let maxVal = rtts.max()

        var jitter: Double? = nil
        if rtts.count >= 2 {
            var diffs: [Double] = []
            for idx in 1..<rtts.count {
                diffs.append(abs(rtts[idx] - rtts[idx - 1]))
            }
            jitter = diffs.reduce(0, +) / Double(diffs.count)
        } else if rtts.count == 1 {
            jitter = 0
        }

        let loss = Double(samples - rtts.count) / Double(max(1, samples)) * 100.0

        return PingTargetResult(
            label: label,
            host: host,
            samplesMs: rtts,
            avgMs: avg,
            minMs: minVal,
            maxMs: maxVal,
            jitterMs: jitter,
            packetLossPercent: loss
        )
    }

    private static func singleTCPPing(host: String, port: UInt16, timeoutSeconds: Double) async -> Double? {
        guard let nwPort = NWEndpoint.Port(rawValue: port) else { return nil }
        let startTime = CFAbsoluteTimeGetCurrent()

        return await withCheckedContinuation { continuation in
            let queue = DispatchQueue(label: "com.routermanager.ping.\(host).\(port)")
            let connection = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: .tcp)
            let box = PingCompletionBox(continuation: continuation)

            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    let elapsedMs = (CFAbsoluteTimeGetCurrent() - startTime) * 1000.0
                    connection.cancel()
                    box.finish(with: elapsedMs)
                case .failed(let error):
                    let elapsedMs = (CFAbsoluteTimeGetCurrent() - startTime) * 1000.0
                    connection.cancel()
                    if case .posix(let code) = error, code == .ECONNREFUSED {
                        box.finish(with: elapsedMs)
                    } else {
                        box.finish(with: nil)
                    }
                default:
                    break
                }
            }

            connection.start(queue: queue)
            queue.asyncAfter(deadline: .now() + timeoutSeconds) {
                connection.cancel()
                box.finish(with: nil)
            }
        }
    }
}

private final class PingCompletionBox: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Double?, Never>?

    init(continuation: CheckedContinuation<Double?, Never>) {
        self.continuation = continuation
    }

    func finish(with value: Double?) {
        lock.lock()
        let cont = continuation
        continuation = nil
        lock.unlock()
        cont?.resume(returning: value)
    }
}
