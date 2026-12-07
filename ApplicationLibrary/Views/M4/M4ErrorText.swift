import Foundation
import Library

enum M4ErrorText {
    static func invalidURL() -> String {
        String(localized: "Invalid link: paste a subscription URL that starts with http:// or https://.")
    }

    static func clipboardEmpty() -> String {
        String(localized: "No link in the clipboard. Copy a subscription URL first.")
    }

    static func importMessage(_ error: Error) -> String {
        if let parseError = error as? SubscriptionParseError {
            switch parseError {
            case .noSupportedNodes:
                return String(localized: "No usable nodes in this subscription. Try a different subscription URL.")
            case .allNodesRequirePlugin:
                return String(localized: "All nodes require plugins such as obfs, which this version does not support. Try another subscription or node.")
            case .allNodesAreInfo:
                return String(localized: "The subscription contains only informational nodes. Try a different subscription URL.")
            case .empty:
                return String(localized: "The subscription is empty. Check what the link returns.")
            case .unsupported:
                return String(localized: "Could not parse the subscription. Make sure the link returns Base64, Clash, or Cairnet subscription content.")
            case .invalidURL:
                return String(localized: "The node links in the subscription are invalid. Try a different subscription URL.")
            case .invalidBase64:
                return String(localized: "Could not parse the subscription: the Base64 content cannot be decoded. Try a different subscription URL.")
            case .invalidYAML:
                return String(localized: "Could not parse the subscription: the Clash content is malformed. Try a different subscription URL.")
            case .invalidJSON:
                return String(localized: "Could not parse the subscription: the JSON content is malformed. Try a different subscription URL.")
            case let .invalidConfig(detail):
                let redacted = SubscriptionManager.redact(detail).trimmingCharacters(in: .whitespacesAndNewlines)
                let shown = redacted.isEmpty ? String(localized: "Unknown error") : redacted
                return String(localized: "Failed to generate the subscription configuration: \(shown). Try changing the User-Agent under Advanced, or send me this text.")
            }
        }
        if error is URLError {
            return String(localized: "Network connection failed. Check your network or the subscription URL and try again.")
        }
        let nsError = error as NSError
        if nsError.domain == "SubscriptionManager", [400, 401, 403].contains(nsError.code) {
            return String(localized: "The link may have expired or been rejected by the server. Copy the subscription URL again; if it opens in Safari, send me the link so I can adapt to the server.")
        }
        if nsError.domain == "SubscriptionManager", (400 ..< 600).contains(nsError.code) {
            return String(localized: "The subscription URL returned HTTP \(nsError.code). Check that the link is valid.")
        }
        return String(localized: "Subscription import failed. Check the link and try again.")
    }

    static func connectionMessage(_ error: Error) -> String {
        let detail = SubscriptionManager.redact(error.localizedDescription)
        if detail.isEmpty {
            return String(localized: "Connection failed. Tap Connect on the Home screen to retry, or choose another node.")
        }
        return String(localized: "Connection failed. Tap Connect on the Home screen to retry, or choose another node.\n\(detail)")
    }

    static func importedButNotConnected() -> String {
        String(localized: "The subscription was imported, but the connection did not succeed. Tap Connect on the Home screen to retry.")
    }
}
