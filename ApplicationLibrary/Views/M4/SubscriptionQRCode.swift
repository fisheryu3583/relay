import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation

enum SubscriptionQRCode {
    /// Extracts an HTTP(S) subscription URL from a raw QR payload.
    ///
    /// Supports direct URLs and app-scheme wrappers:
    /// `cairnet://...?url=...`, `relay://...?url=...`, `sing-box://...?url=...`.
    static func extractSubscriptionURL(from payload: String) -> String? {
        let trimmed = payload.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return nil
        }
        if let direct = httpURL(from: trimmed) {
            return direct
        }
        guard let components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(),
              ["cairnet", "relay", "sing-box"].contains(scheme),
              let nested = components.queryItems?.first(where: { $0.name.lowercased() == "url" })?.value
        else {
            return nil
        }
        return httpURL(from: nested)
    }

    /// Generates a black-on-white QR image with correction level M.
    static func makeCGImage(for payload: String, scale: CGFloat = 12) -> CGImage? {
        guard !payload.isEmpty else {
            return nil
        }
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(payload.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else {
            return nil
        }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let white = CIImage(color: CIColor.white).cropped(to: scaled.extent)
        let composited = scaled.composited(over: white)
        let context = CIContext(options: [.useSoftwareRenderer: false])
        return context.createCGImage(composited, from: composited.extent)
    }

    private static func httpURL(from string: String) -> String? {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = url.host,
              !host.isEmpty
        else {
            return nil
        }
        return url.absoluteString
    }
}
