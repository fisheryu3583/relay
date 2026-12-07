import Foundation
#if canImport(Libbox)
    import Libbox
#endif

public enum SubscriptionConfigBuilder {
    public static let proxyTag = "M1-Proxy"
    public static let directTag = "direct"
    public static let localDNSTag = "local"
    public static let remoteDNSTag = "remote"
    public static let tunInboundTag = "tun-in"

    /// NetworkExtension only installs default IPv4/IPv6 routes and DNS when
    /// Libbox reports `auto_route = true`, which comes from a TUN inbound in
    /// the generated config. Without this inbound the tunnel starts but does
    /// not carry traffic.
    public static let tunInbound: [String: Any] = [
        "type": "tun",
        "tag": tunInboundTag,
        "address": ["172.19.0.1/30", "fdfe:dcba:9876::1/126"],
        "mtu": 9000,
        "auto_route": true,
        "strict_route": true,
        "stack": "system",
    ]

    /// Whether a generated profile already has the TUN inbound. Used by the
    /// pre-start migration so profiles created by older builds are upgraded
    /// even when their route mode did not change.
    public static func hasTunInbound(configJSON: String) -> Bool {
        guard let data = configJSON.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let inbounds = object["inbounds"] as? [[String: Any]]
        else {
            return false
        }
        return inbounds.contains {
            ($0["type"] as? String) == "tun" && ($0["auto_route"] as? Bool) == true
        }
    }

    /// Rewrites the `M1-Proxy` selector default in an existing generated
    /// config. Kept separate from ExtensionProfile so the selector rewrite can
    /// be checked on the host without a running tunnel.
    public static func settingSelectorDefault(in configJSON: String, to nodeTag: String) -> String? {
        guard let data = configJSON.data(using: .utf8),
              var root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              var outbounds = root["outbounds"] as? [[String: Any]],
              let index = outbounds.firstIndex(where: { ($0["tag"] as? String) == proxyTag })
        else {
            return nil
        }
        if let members = outbounds[index]["outbounds"] as? [String], !members.contains(nodeTag) {
            return nil
        }
        outbounds[index]["default"] = nodeTag
        root["outbounds"] = outbounds
        guard let data = try? JSONSerialization.data(withJSONObject: root, options: [.sortedKeys]),
              let json = String(data: data, encoding: .utf8)
        else {
            return nil
        }
        return json
    }

    /// sing-box 1.12+ DNS servers. Config/Proxy modes use DoH through the
    /// proxy selector with a local fallback; Direct mode must only use local
    /// DNS because it cannot depend on the proxy.
    public static func dnsConfiguration(mode: RouteMode) -> [String: Any] {
        // The 1.12+ DNS dialer defaults to direct. Explicit `detour: direct`
        // is rejected by sing-box when the direct outbound has no fields, so
        // local DNS intentionally omits it.
        let local: [String: Any] = [
            "type": "udp",
            "tag": localDNSTag,
            "server": "223.5.5.5",
            "server_port": 53,
        ]
        // DNS rules only use domain/domain_suffix matching. The legacy
        // address-filter fields (ip_is_private / ip_cidr) are deprecated in
        // sing-box 1.14; private destinations are handled by the route rule
        // inserted in RouteMode.apply instead.
        let rules: [[String: Any]] = [
            [
                "domain_suffix": ["localhost", ".local", ".lan", ".home.arpa", ".internal"],
                "action": "route",
                "server": localDNSTag,
            ],
            ["domain_suffix": [".cn"], "action": "route", "server": localDNSTag],
        ]
        if mode == .direct {
            return [
                "servers": [local],
                "rules": rules,
                "final": localDNSTag,
            ]
        }
        let remote: [String: Any] = [
            "type": "https",
            "tag": remoteDNSTag,
            "server": "1.1.1.1",
            "server_port": 443,
            "path": "/dns-query",
            "detour": proxyTag,
        ]
        // 1.14 has no automatic DNS failover. Keep 8.8.8.8 configured as a
        // secondary DoH server; 1.1.1.1 remains final so behavior is stable.
        let remoteBackup: [String: Any] = [
            "type": "https",
            "tag": "remote-backup",
            "server": "8.8.8.8",
            "server_port": 443,
            "path": "/dns-query",
            "detour": proxyTag,
        ]
        return [
            "servers": [remote, remoteBackup, local],
            "rules": rules,
            "final": remoteDNSTag,
        ]
    }

    public struct BuildResult {
        public var configJSON: String
        public var selectedTag: String
        public var nodeCount: Int
        public var ruleCount: Int
        public var groupCount: Int
        /// The route dictionary used by Config mode. Stored in the sidecar so
        /// switching to Proxy/Direct and back never needs a re-download.
        public var baseRouteJSON: String
        public var routeMode: RouteMode
        public var skippedRules: [String]
    }

    public static func build(
        nodes: [SubscriptionNode],
        groups: [ClashProxyGroup] = [],
        clashRules: [String] = [],
        nativeConfig: [String: Any]? = nil,
        selectedTag: String? = nil,
        mode: RouteMode = .config,
        ruleSetPayloads: [String: ClashRuleSetPayload] = [:]
    ) throws -> BuildResult {
        // Defensive filter: SubscriptionManager.normalize already removes
        // info/plugin nodes, but the builder must be safe when called directly.
        let filtered = SubscriptionNodeFilter.filter(nodes)
        let availableNodes = filtered.nodes
        guard !availableNodes.isEmpty else {
            if filtered.allNodesAreInfo {
                throw SubscriptionParseError.allNodesAreInfo
            }
            throw SubscriptionParseError.noSupportedNodes
        }

        if let nativeConfig {
            return try buildFromNative(nativeConfig, nodes: availableNodes, selectedTag: selectedTag, mode: mode)
        }

        let nodeTags = availableNodes.map(\.tag)
        let selected = selectedTag.flatMap { nodeTags.contains($0) ? $0 : nil } ?? nodeTags[0]
        let nodeOutbounds = try availableNodes.map { try decode($0.outboundJSON) }

        var outbounds: [[String: Any]] = []
        outbounds.append([
            "type": "selector",
            "tag": proxyTag,
            "outbounds": nodeTags,
            "default": selected,
        ])
        outbounds.append(contentsOf: nodeOutbounds)

        let nameToTag = Dictionary(uniqueKeysWithValues: availableNodes.map { ($0.name, $0.tag) })
        var usedGroupTags = Set<String>(nodeTags + [proxyTag, directTag])
        for group in groups {
            guard group.type == "select" || group.type == "url-test" else { continue }
            var memberTags: [String] = []
            for member in group.proxies {
                if let tag = nameToTag[member], !memberTags.contains(tag) {
                    memberTags.append(tag)
                }
            }
            guard !memberTags.isEmpty else { continue }
            var tag = group.name
            var suffix = 2
            while usedGroupTags.contains(tag) {
                tag = "\(group.name) (\(suffix))"
                suffix += 1
            }
            usedGroupTags.insert(tag)
            if group.type == "select" {
                outbounds.append([
                    "type": "selector",
                    "tag": tag,
                    "outbounds": memberTags,
                    "default": memberTags[0],
                ])
            } else {
                var groupOutbound: [String: Any] = [
                    "type": "urltest",
                    "tag": tag,
                    "outbounds": memberTags,
                    "url": group.url ?? "https://www.gstatic.com/generate_204",
                    "interval": "10m",
                ]
                groupOutbound["tolerance"] = 50
                outbounds.append(groupOutbound)
            }
        }

        outbounds.append(["type": "direct", "tag": directTag])
        outbounds.append(["type": "block", "tag": "block"])

        let converted = convertClashRules(
            clashRules,
            proxyTag: proxyTag,
            directTag: directTag,
            ruleSetPayloads: ruleSetPayloads
        )
        let baseRules: [[String: Any]]
        let baseFinal: String
        if let finalTag = converted.finalTag {
            // A Clash FINAL/MATCH rule is authoritative, even when every
            // preceding rule was unsupported.
            baseRules = converted.rules
            baseFinal = finalTag
        } else if converted.rules.isEmpty {
            baseRules = defaultRules(directTag: directTag)
            baseFinal = proxyTag
        } else {
            baseRules = converted.rules
            baseFinal = proxyTag
        }

        let baseRoute: [String: Any] = [
            "rules": baseRules,
            "final": baseFinal,
            "auto_detect_interface": true,
            "default_domain_resolver": localDNSTag,
        ]
        let route = mode.apply(baseRoute: baseRoute, proxyTag: proxyTag, directTag: directTag)
        let config: [String: Any] = [
            "log": ["level": "info", "timestamp": true],
            "dns": dnsConfiguration(mode: mode),
            "inbounds": [tunInbound],
            "outbounds": outbounds,
            "route": route,
        ]

        let json = try encode(config)
        #if canImport(Libbox)
            var error: NSError?
            LibboxCheckConfig(json, &error)
            if let error {
                throw SubscriptionParseError.invalidConfig(error.localizedDescription)
            }
        #endif
        return BuildResult(
            configJSON: json,
            selectedTag: selected,
            nodeCount: availableNodes.count,
            ruleCount: (route["rules"] as? [Any])?.count ?? 0,
            groupCount: groups.filter { $0.type == "select" || $0.type == "url-test" }.count,
            baseRouteJSON: try encode(baseRoute),
            routeMode: mode,
            skippedRules: converted.skippedRules
        )
    }

    private static func buildFromNative(_ native: [String: Any], nodes: [SubscriptionNode], selectedTag: String?, mode: RouteMode) throws -> BuildResult {
        let tags = nodes.map(\.tag)
        let selected = selectedTag.flatMap { tags.contains($0) ? $0 : nil } ?? tags[0]
        var config = native
        var outbounds = (config["outbounds"] as? [[String: Any]]) ?? []
        outbounds = removeUnsupportedOutbounds(from: outbounds)
        outbounds.removeAll { outbound in
            (outbound["tag"] as? String) == proxyTag
        }
        outbounds.insert([
            "type": "selector",
            "tag": proxyTag,
            "outbounds": tags,
            "default": selected,
        ], at: 0)
        if !outbounds.contains(where: { ($0["tag"] as? String) == directTag && ($0["type"] as? String) == "direct" }) {
            outbounds.append(["type": "direct", "tag": directTag])
        }
        if !outbounds.contains(where: { ($0["tag"] as? String) == "block" }) {
            outbounds.append(["type": "block", "tag": "block"])
        }
        config["outbounds"] = outbounds
        config["inbounds"] = [tunInbound]
        var baseRoute = (config["route"] as? [String: Any]) ?? [:]
        baseRoute["final"] = proxyTag
        baseRoute["auto_detect_interface"] = true
        baseRoute["default_domain_resolver"] = localDNSTag
        if baseRoute["rules"] == nil {
            baseRoute["rules"] = defaultRules(directTag: directTag)
        }
        let route = mode.apply(baseRoute: baseRoute, proxyTag: proxyTag, directTag: directTag)
        config["dns"] = dnsConfiguration(mode: mode)
        config["route"] = route
        let json = try encode(config)
        #if canImport(Libbox)
            var error: NSError?
            LibboxCheckConfig(json, &error)
            if let error {
                throw SubscriptionParseError.invalidConfig(error.localizedDescription)
            }
        #endif
        return BuildResult(
            configJSON: json,
            selectedTag: selected,
            nodeCount: nodes.count,
            ruleCount: (route["rules"] as? [Any])?.count ?? 0,
            groupCount: 0,
            baseRouteJSON: try encode(baseRoute),
            routeMode: mode,
            skippedRules: []
        )
    }

    /// Removes native outbounds that need an unsupported plugin or are
    /// informational entries, then prunes their tags from selector/urltest
    /// member lists. A group left with no members is removed and its tag is
    /// pruned in the next pass.
    private static func removeUnsupportedOutbounds(from outbounds: [[String: Any]]) -> [[String: Any]] {
        var remaining: [[String: Any]] = []
        var removedTags = Set<String>()
        for outbound in outbounds {
            if SubscriptionNode.pluginName(in: outbound) != nil || SubscriptionNode.isInfoOutbound(outbound) {
                if let tag = outbound["tag"] as? String {
                    removedTags.insert(tag)
                }
                continue
            }
            remaining.append(outbound)
        }
        guard !removedTags.isEmpty else {
            return remaining
        }
        var changed = true
        while changed {
            changed = false
            var next: [[String: Any]] = []
            for var outbound in remaining {
                guard let members = outbound["outbounds"] as? [String] else {
                    next.append(outbound)
                    continue
                }
                let filtered = members.filter { !removedTags.contains($0) }
                if filtered.isEmpty && !members.isEmpty {
                    if let tag = outbound["tag"] as? String {
                        removedTags.insert(tag)
                    }
                    changed = true
                    continue
                }
                if filtered.count != members.count {
                    outbound["outbounds"] = filtered
                    if let defaultTag = outbound["default"] as? String, removedTags.contains(defaultTag) {
                        outbound["default"] = filtered.first
                    }
                    changed = true
                }
                next.append(outbound)
            }
            remaining = next
        }
        return remaining
    }

    private struct ConvertedRules {
        var rules: [[String: Any]]
        var finalTag: String?
        var skippedRules: [String]
    }

    private static func convertClashRules(
        _ rules: [String],
        proxyTag: String,
        directTag: String,
        ruleSetPayloads: [String: ClashRuleSetPayload]
    ) -> ConvertedRules {
        var result: [[String: Any]] = []
        var finalTag: String?
        var skipped: [String] = []
        var geoIPCNPolicies = Set<String>()

        for raw in rules {
            let parts = raw.split(separator: ",", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count >= 2 else {
                skipped.append(raw)
                continue
            }
            let type = parts[0].uppercased()
            let value = parts[1]
            let policy = parts.count >= 3 ? parts[2] : ""
            if type == "MATCH" || type == "FINAL" {
                finalTag = mapPolicy(policy, proxyTag: proxyTag, directTag: directTag)
                continue
            }
            guard let outbound = policyOutbound(policy, proxyTag: proxyTag, directTag: directTag) else {
                skipped.append(raw)
                continue
            }
            var added = false
            switch type {
            case "DOMAIN":
                result.append(["domain": [value], "outbound": outbound])
                added = true
            case "DOMAIN-SUFFIX":
                result.append(["domain_suffix": [value], "outbound": outbound])
                added = true
            case "DOMAIN-KEYWORD":
                result.append(["domain_keyword": [value], "outbound": outbound])
                added = true
            case "IP-CIDR", "IP-CIDR6":
                result.append(["ip_cidr": [value], "outbound": outbound])
                added = true
            case "SRC-IP-CIDR":
                result.append(["source_ip_cidr": [value], "outbound": outbound])
                added = true
            case "DST-PORT":
                if let port = Int(value) {
                    result.append(["port": [port], "outbound": outbound])
                    added = true
                }
            case "GEOIP":
                if value.uppercased() == "CN", geoIPCNPolicies.insert(outbound).inserted {
                    // sing-box 1.12+ removed the geoip rule. Use the built-in
                    // CN suffix list and private IPs as a dependency-free
                    // approximation.
                    result.append(["ip_is_private": true, "outbound": outbound])
                    result.append(["domain_suffix": cnSuffixes, "outbound": outbound])
                    added = true
                }
            case "RULE-SET":
                if let payload = ruleSetPayloads[value], !payload.isEmpty {
                    let domainRules = makeDomainRules(payload.domains, outbound: outbound)
                    result.append(contentsOf: domainRules)
                    if !payload.ipCIDRs.isEmpty {
                        result.append(["ip_cidr": payload.ipCIDRs, "outbound": outbound])
                    }
                    added = !domainRules.isEmpty || !payload.ipCIDRs.isEmpty
                }
            default:
                break
            }
            if !added {
                skipped.append(raw)
            }
        }
        return ConvertedRules(rules: result, finalTag: finalTag, skippedRules: skipped)
    }

    private static func makeDomainRules(_ domains: [String], outbound: String) -> [[String: Any]] {
        var exact: [String] = []
        var suffix: [String] = []
        var seen = Set<String>()
        for raw in domains {
            var value = raw.trimmingCharacters(in: .whitespaces)
            guard !value.isEmpty, !value.hasPrefix("#"), seen.insert(value).inserted else { continue }
            if value.hasPrefix("+.") {
                value = String(value.dropFirst(2))
                if !value.isEmpty {
                    suffix.append(value)
                }
            } else if value.hasPrefix("*.") {
                value = String(value.dropFirst(2))
                if !value.isEmpty {
                    suffix.append(value)
                }
            } else if value.hasPrefix(".") {
                value = String(value.dropFirst(1))
                if !value.isEmpty {
                    suffix.append(value)
                }
            } else if value.contains("*") {
                continue
            } else {
                exact.append(value)
            }
        }
        var rules: [[String: Any]] = []
        if !exact.isEmpty {
            rules.append(["domain": exact, "outbound": outbound])
        }
        if !suffix.isEmpty {
            rules.append(["domain_suffix": suffix, "outbound": outbound])
        }
        return rules
    }

    private static func policyOutbound(_ policy: String, proxyTag: String, directTag: String) -> String? {
        let upper = policy.uppercased()
        if upper == "DIRECT" {
            return directTag
        }
        if upper == "REJECT" || upper == "REJECT-DROP" {
            return "block"
        }
        if upper.isEmpty {
            return nil
        }
        // Clash proxy group names resolve to the M1 selector, which contains
        // every node.
        return proxyTag
    }

    private static func mapPolicy(_ policy: String, proxyTag: String, directTag: String) -> String {
        let upper = policy.uppercased()
        if upper == "DIRECT" {
            return directTag
        }
        if upper == "REJECT" || upper == "REJECT-DROP" {
            return "block"
        }
        return proxyTag
    }

    static let cnSuffixes = [
        "cn", "baidu.com", "qq.com", "tencent.com", "weixin.qq.com", "wechat.com",
        "taobao.com", "tmall.com", "alicdn.com", "alipay.com", "aliyun.com",
        "jd.com", "bilibili.com", "b23.tv", "weibo.com", "sina.com.cn",
        "163.com", "126.net", "sohu.com", "iqiyi.com", "youku.com",
        "douyin.com", "toutiao.com", "xiaohongshu.com", "zhihu.com",
        "meituan.com", "dianping.com", "ctrip.com", "12306.cn",
        "mi.com", "xiaomi.com", "huawei.com", "oppo.com", "vivo.com",
        "kuaishou.com", "douban.com", "csdn.net", "gitee.com",
    ]

    private static func defaultRules(directTag: String) -> [[String: Any]] {
        // Packaged CN direct list; no geo database or network dependency.
        [
            ["ip_is_private": true, "outbound": directTag],
            ["domain_suffix": cnSuffixes, "outbound": directTag],
        ]
    }

    private static func decode(_ json: String) throws -> [String: Any] {
        guard let data = json.data(using: .utf8), let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw SubscriptionParseError.invalidJSON("Invalid node outbound")
        }
        return object
    }

    static func encode(_ object: [String: Any]) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        return String(data: data, encoding: .utf8)!
    }
}
