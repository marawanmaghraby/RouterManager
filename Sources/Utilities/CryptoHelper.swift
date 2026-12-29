import Foundation
import CryptoKit

enum CryptoHelper {
    /// Returns the lowercase hexadecimal SHA-256 digest of a UTF-8 string.
    static func sha256Hex(_ input: String) -> String {
        let data = Data(input.utf8)
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    /// Computes the Huawei HG630 V2 login password hash:
    /// `SHA256(username + Base64(SHA256_hex(rawPassword)) + csrf_param + csrf_token)` (lowercase hex)
    static func huaweiLoginPasswordHash(
        username: String,
        password: String,
        csrfParam: String,
        csrfToken: String
    ) -> String {
        let passwordSha256Hex = sha256Hex(password)
        let passwordBase64 = Data(passwordSha256Hex.utf8).base64EncodedString()
        let combined = username + passwordBase64 + csrfParam + csrfToken
        return sha256Hex(combined)
    }
}
