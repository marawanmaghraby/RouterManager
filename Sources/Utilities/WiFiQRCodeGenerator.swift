import Foundation
import UIKit
import CoreImage
import CoreImage.CIFilterBuiltins

/// Generates crisp, scannable Wi-Fi QR codes using `CIQRCodeGenerator`.
enum WiFiQRCodeGenerator {
    static func payloadString(ssid: String, password: String, isHidden: Bool) -> String {
        let escapedSSID = escape(ssid)
        let escapedPassword = escape(password)
        let security = password.isEmpty ? "nopass" : "WPA"
        let hiddenFlag = isHidden ? "true" : "false"
        return "WIFI:T:\(security);S:\(escapedSSID);P:\(escapedPassword);H:\(hiddenFlag);;"
    }

    static func generateImage(ssid: String, password: String, isHidden: Bool, scale: CGFloat = 10.0) -> UIImage? {
        let payload = payloadString(ssid: ssid, password: password, isHidden: isHidden)
        guard let data = payload.data(using: .utf8) else { return nil }

        let filter = CIFilter.qrCodeGenerator()
        filter.message = data
        filter.correctionLevel = "M"

        guard let outputImage = filter.outputImage else { return nil }
        let transformed = outputImage.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let context = CIContext()
        guard let cgImage = context.createCGImage(transformed, from: transformed.extent) else {
            return nil
        }
        return UIImage(cgImage: cgImage)
    }

    private static func escape(_ input: String) -> String {
        var result = ""
        result.reserveCapacity(input.count)
        for ch in input {
            switch ch {
            case "\\", ";", ",", "\"", ":":
                result.append("\\")
                result.append(ch)
            default:
                result.append(ch)
            }
        }
        return result
    }
}
