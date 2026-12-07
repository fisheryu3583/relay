import Foundation

/// Shadowrocket-style global routing mode for subscription profiles.
public enum RouteMode: Int, Codable, CaseIterable, Identifiable, Sendable {
    /// Follow the subscription rules (or the built-in CN/direct defaults).
    case config = 0
    /// Send all traffic through the selected node.
    case proxy = 1
    /// Send all traffic direct.
    case direct = 2

    public var id: Int { rawValue }

    public var title: String {
        switch self {
        case .config:
            return String(localized: "Rules")
        case .proxy:
            return String(localized: "Global")
        case .direct:
            return String(localized: "Direct")
        }
    }

    public var detail: String {
        switch self {
        case .config:
            return String(localized: "Use subscription rules; fall back to local/CN direct.")
        case .proxy:
            return String(localized: "All traffic goes through the selected node.")
        case .direct:
            return String(localized: "All traffic bypasses the proxy.")
        }
    }

    /// Applies the global mode to a base "config" route dictionary while
    /// preserving non-rule route options (DNS, marks, interface detection).
    public func apply(baseRoute: [String: Any], proxyTag: String, directTag: String) -> [String: Any] {
        var route = baseRoute
        switch self {
        case .config:
            if route["rules"] == nil {
                route["rules"] = [[String: Any]]()
            }
            if route["final"] == nil {
                route["final"] = proxyTag
            }
        case .proxy:
            route["rules"] = [[String: Any]]()
            route["final"] = proxyTag
            route.removeValue(forKey: "rule_set")
        case .direct:
            route["rules"] = [[String: Any]]()
            route["final"] = directTag
            route.removeValue(forKey: "rule_set")
        }
        // Sniff before any routing decision so TLS SNI / HTTP Host / QUIC
        // domains can be used by domain rules when the client connected by
        // IP. sing-box 1.14 keeps the dialed IP; the DNS hijack plus the
        // per-mode DNS configuration is what supplies usable addresses.
        // The DNS hijack action must also come before ordinary rules.
        var rules = (route["rules"] as? [[String: Any]]) ?? []
        rules.removeAll { rule in
            let action = rule["action"] as? String
            if action == "sniff" || action == "hijack-dns" {
                return true
            }
            // Avoid duplicating the exact private-IP direct rule that the
            // packaged CN defaults and converted GEOIP,CN,DIRECT rules add.
            return rule.count == 2 &&
                (rule["ip_is_private"] as? Bool) == true &&
                (rule["outbound"] as? String) == directTag
        }
        rules.insert(contentsOf: [
            ["action": "sniff"],
            ["protocol": "dns", "action": "hijack-dns"],
            ["ip_is_private": true, "outbound": directTag],
        ], at: 0)
        route["rules"] = rules
        route["default_domain_resolver"] = "local"
        return route
    }
}

/// Persists the global route mode in a UserDefaults suite (the App Group on
/// device). Kept independent of the app's Database preferences so it can be
/// tested on the host with a temporary suite.
public struct RouteModeStore {
    public static let key = "route_mode"

    private let defaults: UserDefaults

    public init?(suiteName: String) {
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            return nil
        }
        self.defaults = defaults
    }

    public init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    public func load() -> RouteMode {
        guard let raw = defaults.object(forKey: Self.key) as? Int,
              let mode = RouteMode(rawValue: raw)
        else {
            return .config
        }
        return mode
    }

    public func save(_ mode: RouteMode) {
        defaults.set(mode.rawValue, forKey: Self.key)
        // Keep the App Group value available to the extension and to a
        // subsequent process immediately.
        defaults.synchronize()
    }

    public func clear() {
        defaults.removeObject(forKey: Self.key)
    }
}
