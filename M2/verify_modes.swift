import Foundation

// M2 host verification: builds Config / Proxy / Direct configs from the M2
// Clash fixture, proves node selection survives a route-mode switch, and
// proves the mode persists through a fresh RouteModeStore instance.
//
// Build:
//   swiftc -O -o /tmp/m2-verify \
//     Library/Subscription/SubscriptionModels.swift \
//     Library/Subscription/MiniYAML.swift \
//     Library/Subscription/SubscriptionParser.swift \
//     Library/Subscription/SubscriptionConfigBuilder.swift \
//     Library/Subscription/SubscriptionStorage.swift \
//     Library/Subscription/RuleSetProvider.swift \
//     Library/Subscription/RouteMode.swift \
//     M2/verify_modes.swift
// Run:
//   /tmp/m2-verify M2/fixtures /tmp/m2-configs com.example.m2test

@main
struct VerifyModes {
    static func main() throws {
        let args = CommandLine.arguments
        let fixtures = args.count > 1 ? args[1] : "M2/fixtures"
        let output = args.count > 2 ? args[2] : "/tmp/m2-configs"
        let suite = args.count > 3 ? args[3] : "com.example.sfibox.m2test"
        try FileManager.default.createDirectory(atPath: output, withIntermediateDirectories: true)

        let clashURL = URL(fileURLWithPath: fixtures).appendingPathComponent("clash-m2.yaml")
        let providerURL = URL(fileURLWithPath: fixtures).appendingPathComponent("rules-direct.yaml")
        let plainURL = URL(fileURLWithPath: fixtures).appendingPathComponent("plain-no-rules.txt")
        let parsed = try SubscriptionParser.parse(try String(contentsOf: clashURL, encoding: .utf8))
        let providerContent = try String(contentsOf: providerURL, encoding: .utf8)
        guard let provider = RuleSetProvider.parsePayload(providerContent, behavior: "domain") else {
            throw testError("cannot parse RULE-SET provider")
        }
        print("M2 fixture: nodes=\(parsed.nodes.count) groups=\(parsed.clashGroups.count) rules=\(parsed.clashRules.count) providers=\(parsed.ruleProviders.count)")
        print("RULE-SET payload: domains=\(provider.domains.count)")

        var results: [RouteMode: SubscriptionConfigBuilder.BuildResult] = [:]
        for mode in RouteMode.allCases {
            let result = try SubscriptionConfigBuilder.build(
                nodes: parsed.nodes,
                groups: parsed.clashGroups,
                clashRules: parsed.clashRules,
                mode: mode,
                ruleSetPayloads: ["m2-direct": provider]
            )
            results[mode] = result
            let path = (output as NSString).appendingPathComponent("config-\(mode.title.lowercased()).json")
            try result.configJSON.write(toFile: path, atomically: true, encoding: .utf8)
            let root = try jsonObject(result.configJSON)
            let route = root["route"] as! [String: Any]
            let rules = route["rules"] as? [[String: Any]] ?? []
            print("mode=\(mode.title) rules=\(rules.count) final=\(route["final"] as? String ?? "?") selected=\(result.selectedTag) skipped=\(result.skippedRules.count) -> \(path)")
        }

        let configResult = results[.config]!
        let proxyResult = results[.proxy]!
        let directResult = results[.direct]!
        let configRoot = try jsonObject(configResult.configJSON)
        let proxyRoot = try jsonObject(proxyResult.configJSON)
        let directRoot = try jsonObject(directResult.configJSON)
        let configRoute = configRoot["route"] as! [String: Any]
        let proxyRoute = proxyRoot["route"] as! [String: Any]
        let directRoute = directRoot["route"] as! [String: Any]
        let configRules = configRoute["rules"] as! [[String: Any]]

        try require(configRoute["final"] as? String == "M1-Proxy", "config final is not M1-Proxy")
        try require(proxyRoute["final"] as? String == "M1-Proxy", "proxy final is not M1-Proxy")
        try require(directRoute["final"] as? String == "direct", "direct final is not direct")
        try require(configRules.count >= 3, "config mode missing leading rules")
        try require(configRules[0]["action"] as? String == "sniff", "config mode missing sniff")
        try require(configRules[1]["action"] as? String == "hijack-dns", "config mode missing hijack-dns")
        try require((configRules[2]["ip_is_private"] as? Bool) == true, "config mode missing private-IP direct rule")
        try require(configRules[2]["outbound"] as? String == "direct", "config private-IP rule is not direct")
        try require((configRoot["dns"] as? [String: Any])?["final"] as? String == "remote", "config DNS final is not remote")
        try require((proxyRoot["dns"] as? [String: Any])?["final"] as? String == "remote", "proxy DNS final is not remote")
        try require((directRoot["dns"] as? [String: Any])?["final"] as? String == "local", "direct DNS final is not local")
        let roots: [(String, [String: Any], String)] = [
            ("config", configRoot, configResult.configJSON),
            ("proxy", proxyRoot, proxyResult.configJSON),
            ("direct", directRoot, directResult.configJSON),
        ]
        for (label, root, json) in roots {
            let inbounds = root["inbounds"] as? [[String: Any]] ?? []
            let tun = inbounds.first { ($0["type"] as? String) == "tun" }
            try require(tun != nil, "\(label) mode missing TUN inbound")
            try require(tun?["auto_route"] as? Bool == true, "\(label) TUN auto_route is not true")
            try require((tun?["address"] as? [String])?.contains("172.19.0.1/30") == true, "\(label) TUN missing IPv4 address")
            try require((tun?["address"] as? [String])?.contains("fdfe:dcba:9876::1/126") == true, "\(label) TUN missing IPv6 address")
            try require(SubscriptionConfigBuilder.hasTunInbound(configJSON: json), "\(label) hasTunInbound failed")
        }
        for (label, root) in [("config", configRoot), ("proxy", proxyRoot), ("direct", directRoot)] {
            let dnsRules = (root["dns"] as? [String: Any])?["rules"] as? [[String: Any]] ?? []
            try require(!dnsRules.contains { $0["ip_is_private"] != nil || $0["ip_cidr"] != nil }, "\(label) DNS rules contain legacy address fields")
        }
        for (label, route) in [("proxy", proxyRoute), ("direct", directRoute)] {
            let rules = route["rules"] as? [[String: Any]] ?? []
            try require(rules.count == 3, "\(label) mode should have sniff + hijack-dns + private-IP")
            try require(rules[0]["action"] as? String == "sniff", "\(label) mode missing sniff")
            try require(rules[1]["action"] as? String == "hijack-dns", "\(label) mode missing hijack-dns")
            try require((rules[2]["ip_is_private"] as? Bool) == true, "\(label) mode missing private-IP direct rule")
            try require(rules[2]["outbound"] as? String == "direct", "\(label) private-IP rule is not direct")
            try require(route["default_domain_resolver"] as? String == "local", "\(label) mode default_domain_resolver is not local")
        }
        try require(configRules.contains { rule in
            (rule["domain_suffix"] as? [String])?.contains("direct.localtest.me") == true && (rule["outbound"] as? String) == "direct"
        }, "missing direct domain rule")
        try require(configRules.contains { rule in
            (rule["domain_suffix"] as? [String])?.contains("proxy.localtest.me") == true && (rule["outbound"] as? String) == "M1-Proxy"
        }, "missing proxy domain rule")
        try require(configRules.contains { rule in
            (rule["domain_suffix"] as? [String])?.contains("direct-m2.test") == true && (rule["outbound"] as? String) == "direct"
        }, "missing RULE-SET domain rule")
        try require(configRules.contains { rule in
            (rule["ip_is_private"] as? Bool) == true
        }, "missing private-IP direct rule")

        let selector = try firstSelector(configRoot)
        try require(selector["default"] as? String == "M2-Local-SS", "selector default changed in config mode")
        for mode in [RouteMode.proxy, .direct] {
            let root = try jsonObject(results[mode]!.configJSON)
            let selector = try firstSelector(root)
            try require(selector["default"] as? String == "M2-Local-SS", "selector default changed in \(mode.title) mode")
        }

        // Simulate the app's mode switch: rewrite only the route from the
        // stored base route and check node selection and outbounds survive.
        let baseRouteJSON = configResult.baseRouteJSON
        let baseRoute = try jsonObject(baseRouteJSON)
        var switched = configRoot
        switched["route"] = RouteMode.proxy.apply(baseRoute: baseRoute, proxyTag: "M1-Proxy", directTag: "direct")
        let switchedSelector = try firstSelector(switched)
        try require(switchedSelector["default"] as? String == "M2-Local-SS", "selector default lost after proxy switch")
        try require((switched["outbounds"] as? [[String: Any]])?.count == (configRoot["outbounds"] as? [[String: Any]])?.count, "outbounds changed after proxy switch")
        switched["route"] = RouteMode.config.apply(baseRoute: baseRoute, proxyTag: "M1-Proxy", directTag: "direct")
        let restoredRules = (switched["route"] as! [String: Any])["rules"] as! [[String: Any]]
        try require(restoredRules.count == configRules.count, "config rules not restored after switch")

        // A subscription with no Clash rules must use the packaged CN direct list.
        let plainParsed = try SubscriptionParser.parse(try String(contentsOf: plainURL, encoding: .utf8))
        let plainResult = try SubscriptionConfigBuilder.build(nodes: plainParsed.nodes, mode: .config)
        let plainRoot = try jsonObject(plainResult.configJSON)
        let plainRules = (plainRoot["route"] as! [String: Any])["rules"] as! [[String: Any]]
        try require(plainRules.contains { ($0["ip_is_private"] as? Bool) == true }, "default rules missing private IP")
        try require(plainRules.contains { (($0["domain_suffix"] as? [String])?.contains("cn") ?? false) }, "default rules missing CN suffix")
        try plainResult.configJSON.write(toFile: (output as NSString).appendingPathComponent("plain-defaults.json"), atomically: true, encoding: .utf8)
        print("no-rule default: rules=\(plainRules.count) final=\((plainRoot["route"] as! [String: Any])["final"] as? String ?? "?")")

        // Unsupported Clash rules are skipped and listed, not fatal.
        let unsupportedURL = URL(fileURLWithPath: fixtures).appendingPathComponent("clash-unsupported.yaml")
        let unsupportedParsed = try SubscriptionParser.parse(try String(contentsOf: unsupportedURL, encoding: .utf8))
        let unsupportedResult = try SubscriptionConfigBuilder.build(nodes: unsupportedParsed.nodes, clashRules: unsupportedParsed.clashRules)
        try require(unsupportedResult.skippedRules.count == 4, "expected 4 skipped rules, got \(unsupportedResult.skippedRules.count): \(unsupportedResult.skippedRules)")
        try require(unsupportedResult.skippedRules.contains { $0.contains("PROCESS-NAME") }, "missing PROCESS-NAME in skipped rules")
        try require(unsupportedResult.skippedRules.contains { $0.contains("RULE-SET,missing") }, "missing missing RULE-SET in skipped rules")
        let unsupportedRoot = try jsonObject(unsupportedResult.configJSON)
        let unsupportedRules = (unsupportedRoot["route"] as! [String: Any])["rules"] as! [[String: Any]]
        try require(unsupportedRules.contains { ($0["domain_suffix"] as? [String])?.contains("supported.test") == true }, "supported rule missing")
        try unsupportedResult.configJSON.write(toFile: (output as NSString).appendingPathComponent("unsupported.json"), atomically: true, encoding: .utf8)
        print("skipped rules: \(unsupportedResult.skippedRules.count)")

        // Persistence across a fresh store instance ("app restart").
        guard let store = RouteModeStore(suiteName: suite) else { throw testError("cannot open route mode suite") }
        store.clear()
        try require(store.load() == .config, "default route mode is not config")
        store.save(.proxy)
        guard let reopened = RouteModeStore(suiteName: suite) else { throw testError("cannot reopen route mode suite") }
        try require(reopened.load() == .proxy, "route mode did not persist")
        store.save(.config)
        try require(RouteModeStore(suiteName: suite)?.load() == .config, "route mode reset did not persist")
        print("persistence: suite=\(suite) route_mode=\(RouteModeStore(suiteName: suite)!.load().title)")

        print("M2 verification passed")
    }

    private static func jsonObject(_ text: String) throws -> [String: Any] {
        let data = Data(text.utf8)
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw testError("not a JSON object")
        }
        return object
    }

    private static func firstSelector(_ root: [String: Any]) throws -> [String: Any] {
        guard let outbounds = root["outbounds"] as? [[String: Any]],
              let selector = outbounds.first(where: { ($0["tag"] as? String) == "M1-Proxy" })
        else {
            throw testError("selector not found")
        }
        return selector
    }

    private static func require(_ condition: @autoclosure () -> Bool, _ message: String) throws {
        guard condition() else { throw testError(message) }
    }

    private static func testError(_ message: String) -> NSError {
        NSError(domain: "M2Verify", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }
}
