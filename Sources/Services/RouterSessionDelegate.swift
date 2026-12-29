import Foundation

/// Custom `URLSessionDelegate` that trusts the self-signed HTTPS certificate
/// presented by the local Huawei HG630 V2 router (default `192.168.1.1`).
final class RouterSessionDelegate: NSObject, URLSessionDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var _trustedHost: String

    init(trustedHost: String = "192.168.1.1") {
        self._trustedHost = trustedHost
        super.init()
    }

    var trustedHost: String {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _trustedHost
        }
        set {
            lock.lock()
            _trustedHost = newValue
            lock.unlock()
        }
    }

    func urlSession(
        _ session: URLSession,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust else {
            completionHandler(.performDefaultHandling, nil)
            return
        }

        let host = challenge.protectionSpace.host
        let allowedHost = trustedHost

        if (host == allowedHost || host == "192.168.1.1"),
           let serverTrust = challenge.protectionSpace.serverTrust {
            completionHandler(.useCredential, URLCredential(trust: serverTrust))
        } else {
            completionHandler(.performDefaultHandling, nil)
        }
    }
}
