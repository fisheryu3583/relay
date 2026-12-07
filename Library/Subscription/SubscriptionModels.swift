import Foundation

public enum SubscriptionFormat: String, Codable, CaseIterable {
    case base64URI = "base64"
    case uriList = "uri"
    case clash = "clash"
    case sip008 = "sip008"
    case singBox = "sing-box"

    public var displayName: String {
        switch self {
        case .base64URI:
            return "Base64 URI"
        case .uriList:
            return "URI List"
        case .clash:
            return "Clash YAML"
        case .sip008:
            return "SIP008"
        case .singBox:
            return "sing-box JSON"
        }
    }
}

public struct SubscriptionTraffic: Codable, Hashable {
    public var upload: Int64
    public var download: Int64
    public var total: Int64
    public var expire: Date?

    public init(upload: Int64 = 0, download: Int64 = 0, total: Int64 = 0, expire: Date? = nil) {
        self.upload = upload
        self.download = download
        self.total = total
        self.expire = expire
    }

    public var used: Int64 {
        upload + download
    }

    public var remaining: Int64? {
        guard total > 0 else { return nil }
        return max(0, total - used)
    }

    public var isEmpty: Bool {
        upload == 0 && download == 0 && total == 0 && expire == nil
    }
}

public struct SubscriptionNode: Codable, Hashable, Identifiable {
    public var tag: String
    public var name: String
    public var type: String
    public var server: String?
    public var port: Int?
    public var outboundJSON: String
    public var latencyMs: Int?

    public var id: String {
        tag
    }

    public init(tag: String, name: String, type: String, server: String?, port: Int?, outboundJSON: String, latencyMs: Int? = nil) {
        self.tag = tag
        self.name = name
        self.type = type
        self.server = server
        self.port = port
        self.outboundJSON = outboundJSON
        self.latencyMs = latencyMs
    }

    /// Returns the plugin name when this node needs a plugin executable that
    /// is not shipped in the app. Empty plugin strings are ignored.
    public var requiredPlugin: String? {
        guard let data = outboundJSON.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else {
            return nil
        }
        return Self.pluginName(in: object)
    }

    public static func pluginName(in outbound: [String: Any]) -> String? {
        guard let value = outbound["plugin"], !(value is NSNull) else {
            return nil
        }
        if let string = value as? String {
            let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        return "plugin"
    }

    private static let infoNamePrefixes: [String] = [
        "expire", "expired", "traffic", "sync", "reset", "remaining",
        "website", "official", "telegram", "customer", "support",
        "subscribe", "subscription",
        "到期", "流量", "剩余", "重置", "官网", "客服", "套餐", "订阅",
    ]

    private static let placeholderHosts: Set<String> = [
        "127.0.0.1", "0.0.0.0", "localhost", "::1",
        "example.com", "example.org", "example.net", "example.test",
    ]

    /// True when the name is a subscription information label rather than a
    /// real proxy node. Percent escapes are decoded first; leading decorations
    /// such as "#" or brackets are ignored. English keywords must be followed
    /// by a delimiter or the end, so a real "Supportive-JP" node is not killed.
    public static func isInfoName(_ rawName: String) -> Bool {
        let decoded = rawName.removingPercentEncoding ?? rawName
        let trimmed = decoded.trimmingCharacters(in: .whitespacesAndNewlines)
        let decorations: Set<Character> = ["#", "＃", "[", "]", "【", "】", "(", ")", "-", "_", "*", "•", "·", "|"]
        let stripped = trimmed.drop { character in
            character.isWhitespace || decorations.contains(character)
        }
        let lower = String(stripped).lowercased()
        guard !lower.isEmpty else { return false }
        for keyword in infoNamePrefixes where lower.hasPrefix(keyword) {
            let rest = lower.dropFirst(keyword.count)
            if rest.isEmpty {
                return true
            }
            if keyword.unicodeScalars.contains(where: { $0.value > 127 }) {
                return true
            }
            if let first = rest.first, !first.isLetter, !first.isNumber {
                return true
            }
        }
        return false
    }

    public static func isPlaceholderServer(_ raw: String?) -> Bool {
        guard var host = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !host.isEmpty
        else {
            return false
        }
        if host.hasPrefix("["), host.hasSuffix("]") {
            host = String(host.dropFirst().dropLast())
        }
        if host.hasSuffix(".") {
            host.removeLast()
        }
        if placeholderHosts.contains(host) || host.hasSuffix(".localhost") {
            return true
        }
        return ["example.com", "example.org", "example.net", "example.test"].contains {
            host.hasSuffix(".\($0)")
        }
    }

    public var isInfoNode: Bool {
        Self.isInfoName(name) || Self.isPlaceholderServer(server)
    }

    /// Info labels can also appear as native outbounds; groups are never
    /// treated as info nodes.
    public static func isInfoOutbound(_ outbound: [String: Any]) -> Bool {
        let type = (outbound["type"] as? String ?? "").lowercased()
        if ["selector", "urltest", "direct", "block", "dns"].contains(type) {
            return false
        }
        let tag = outbound["tag"] as? String ?? ""
        return isInfoName(tag) || isPlaceholderServer(outbound["server"] as? String)
    }
}

/// Host-testable plugin-node filter shared by SubscriptionManager and the
/// config builder. A node is skipped only when its outbound has a non-empty
/// `plugin` field; empty strings are kept.
public enum SubscriptionNodeFilter {
    public struct Result {
        public var nodes: [SubscriptionNode]
        public var skippedPluginNodeCount: Int
        public var skippedPlugins: [String]
        public var skippedInfoNodeCount: Int
        public var skippedInfoNames: [String]

        public init(
            nodes: [SubscriptionNode],
            skippedPluginNodeCount: Int,
            skippedPlugins: [String],
            skippedInfoNodeCount: Int,
            skippedInfoNames: [String]
        ) {
            self.nodes = nodes
            self.skippedPluginNodeCount = skippedPluginNodeCount
            self.skippedPlugins = skippedPlugins
            self.skippedInfoNodeCount = skippedInfoNodeCount
            self.skippedInfoNames = skippedInfoNames
        }

        public var allNodesSkippedForPlugin: Bool {
            nodes.isEmpty && skippedPluginNodeCount > 0 && skippedInfoNodeCount == 0
        }

        public var allNodesAreInfo: Bool {
            nodes.isEmpty && skippedInfoNodeCount > 0 && skippedPluginNodeCount == 0
        }

        public var skippedNodeCount: Int {
            skippedPluginNodeCount + skippedInfoNodeCount
        }
    }

    public static func filter(_ nodes: [SubscriptionNode]) -> Result {
        var kept: [SubscriptionNode] = []
        var skippedPlugins: [String] = []
        var skippedInfoNames: [String] = []
        for node in nodes {
            if let plugin = node.requiredPlugin {
                skippedPlugins.append(plugin)
            } else if node.isInfoNode {
                skippedInfoNames.append(node.name)
            } else {
                kept.append(node)
            }
        }
        return Result(
            nodes: kept,
            skippedPluginNodeCount: skippedPlugins.count,
            skippedPlugins: Array(Set(skippedPlugins)).sorted(),
            skippedInfoNodeCount: skippedInfoNames.count,
            skippedInfoNames: Array(Set(skippedInfoNames)).sorted()
        )
    }
}

public struct SubscriptionMetadata: Codable {
    public var userAgent: String
    public var format: SubscriptionFormat
    public var nodes: [SubscriptionNode]
    public var selectedNodeTag: String?
    public var traffic: SubscriptionTraffic?
    public var updatedAt: Date?
    public var lastError: String?
    public var groupCount: Int
    public var ruleCount: Int
    /// Route dictionary for the "Config" mode, kept so mode switches never
    /// need to download the subscription again. Optional for M1 sidecars.
    public var baseRouteJSON: String?
    /// Last applied global route mode (RouteMode.rawValue).
    public var routeMode: Int?
    /// Clash rules that could not be converted. Never contains credentials.
    public var skippedRules: [String]?
    /// Nodes removed because they require a plugin executable not bundled with
    /// the app (simple-obfs, v2ray-plugin, etc.).
    public var skippedPluginNodeCount: Int?
    /// Informational entries such as "#Expire" / "#Traffic" removed from the
    /// node list.
    public var skippedInfoNodeCount: Int?

    public init(userAgent: String, format: SubscriptionFormat, nodes: [SubscriptionNode], selectedNodeTag: String? = nil, traffic: SubscriptionTraffic? = nil, updatedAt: Date? = nil, lastError: String? = nil, groupCount: Int = 0, ruleCount: Int = 0, baseRouteJSON: String? = nil, routeMode: Int? = nil, skippedRules: [String]? = nil, skippedPluginNodeCount: Int? = nil, skippedInfoNodeCount: Int? = nil) {
        self.userAgent = userAgent
        self.format = format
        self.nodes = nodes
        self.selectedNodeTag = selectedNodeTag
        self.traffic = traffic
        self.updatedAt = updatedAt
        self.lastError = lastError
        self.groupCount = groupCount
        self.ruleCount = ruleCount
        self.baseRouteJSON = baseRouteJSON
        self.routeMode = routeMode
        self.skippedRules = skippedRules
        self.skippedPluginNodeCount = skippedPluginNodeCount
        self.skippedInfoNodeCount = skippedInfoNodeCount
    }
}

public struct ClashProxyGroup {
    public var name: String
    public var type: String
    public var proxies: [String]
    public var url: String?

    public init(name: String, type: String, proxies: [String], url: String? = nil) {
        self.name = name
        self.type = type
        self.proxies = proxies
        self.url = url
    }
}

public struct ClashRuleProvider: Codable, Hashable {
    public var type: String?
    public var behavior: String?
    public var url: String?
    public var path: String?
    public var format: String?

    public init(type: String? = nil, behavior: String? = nil, url: String? = nil, path: String? = nil, format: String? = nil) {
        self.type = type
        self.behavior = behavior
        self.url = url
        self.path = path
        self.format = format
    }
}

public struct ClashRuleSetPayload: Codable, Hashable {
    public var domains: [String]
    public var ipCIDRs: [String]

    public init(domains: [String] = [], ipCIDRs: [String] = []) {
        self.domains = domains
        self.ipCIDRs = ipCIDRs
    }

    public var isEmpty: Bool {
        domains.isEmpty && ipCIDRs.isEmpty
    }
}

public struct ParsedSubscription {
    public var format: SubscriptionFormat
    public var nodes: [SubscriptionNode]
    public var nativeConfig: [String: Any]?
    public var clashGroups: [ClashProxyGroup]
    public var clashRules: [String]
    public var ruleProviders: [String: ClashRuleProvider]

    public init(format: SubscriptionFormat, nodes: [SubscriptionNode], nativeConfig: [String: Any]? = nil, clashGroups: [ClashProxyGroup] = [], clashRules: [String] = [], ruleProviders: [String: ClashRuleProvider] = [:]) {
        self.format = format
        self.nodes = nodes
        self.nativeConfig = nativeConfig
        self.clashGroups = clashGroups
        self.clashRules = clashRules
        self.ruleProviders = ruleProviders
    }
}
