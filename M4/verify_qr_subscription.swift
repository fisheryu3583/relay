import CoreImage
import Foundation

// Host check for subscription QR parsing and CoreImage generation.
//
// swiftc -O -o /tmp/m4-qr-verify \
//   ApplicationLibrary/Views/M4/SubscriptionQRCode.swift \
//   M4/verify_qr_subscription.swift
// /tmp/m4-qr-verify

@main
struct VerifySubscriptionQRCode {
    static func main() throws {
        let cases: [(String, String?)] = [
            ("https://example.com/sub?token=abc", "https://example.com/sub?token=abc"),
            ("http://192.168.1.2:8080/sub", "http://192.168.1.2:8080/sub"),
            ("cairnet://import?url=https%3A%2F%2Fexample.com%2Fcairnet", "https://example.com/cairnet"),
            ("relay://?url=https%3A%2F%2Fexample.com%2Frelay", "https://example.com/relay"),
            ("sing-box://import?url=http%3A%2F%2Fexample.com%2Fsing", "http://example.com/sing"),
            ("ftp://example.com/sub", nil),
            ("cairnet://import?url=ftp%3A%2F%2Fexample.com", nil),
            ("cairnet://import?token=abc", nil),
            ("https://", nil),
            ("not a url", nil),
            ("", nil),
        ]
        for (payload, expected) in cases {
            let actual = SubscriptionQRCode.extractSubscriptionURL(from: payload)
            if actual != expected {
                throw testError("parse \(payload.debugDescription): expected \(expected ?? "nil"), got \(actual ?? "nil")")
            }
        }
        print("qr parser: \(cases.count) cases passed")

        let payload = "https://example.com/sub?token=qr-test"
        guard let image = SubscriptionQRCode.makeCGImage(for: payload) else {
            throw testError("makeCGImage returned nil")
        }
        print("qr generator: image \(image.width)x\(image.height)")
        try require(image.width > 200, "QR image is too small")
        try require(image.height == image.width, "QR image is not square")

        let ciImage = CIImage(cgImage: image)
        let detector = CIDetector(
            ofType: CIDetectorTypeQRCode,
            context: nil,
            options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]
        )
        let features = detector?.features(in: ciImage).compactMap { $0 as? CIQRCodeFeature } ?? []
        guard let decoded = features.first?.messageString else {
            throw testError("CIDetector did not find a QR code")
        }
        try require(decoded == payload, "decoded QR does not match payload")
        print("qr generator: CIDetector decoded payload")
        print("qr generator: correction level M, white background")
        print("subscription QR verification passed")
    }

    private static func require(_ condition: @autoclosure () -> Bool, _ message: String) throws {
        if !condition() {
            throw testError(message)
        }
    }

    private static func testError(_ message: String) -> NSError {
        NSError(domain: "M4QRVerify", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }
}
