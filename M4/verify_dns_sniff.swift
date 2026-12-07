import Foundation

// Generates client configs for the DNS/sniff live test and the three-mode
// sing-box check. Run through M4/run_dns_sniff_test.sh.
//
// Build:
//   swiftc -O -o /tmp/m4-dns-sniff-gen \
//     Library/Subscription/SubscriptionModels.swift \
//     Library/Subscription/MiniYAML.swift \
//     Library/Subscription/SubscriptionParser.swift \
//     Library/Subscription/SubscriptionConfigBuilder.swift \
//     Library/Subscription/SubscriptionStorage.swift \
//     Library/Subscription/RuleSetProvider.swift \
//     Library/Subscription/RouteMode.swift \
//     M4/verify_dns_sniff.swift
// Run:
//   /tmp/m4-dns-sniff-gen <ss-host> <ss-port> <mixed-port> <output-dir>

@main
struct VerifyDNSSniff {
    static func main() throws {
        let args = CommandLine.arguments
        let ssHost = args.count > 1 ? args[1] : "127.0.0.2"
        let ssPort = args.count > 2 ? Int(args[2]) ?? 18388 : 18388
        let mixedPort = args.count > 3 ? Int(args[3]) ?? 18080 : 18080
        let output = args.count > 4 ? args[4] : "/tmp/m4-dns-sniff"
        try FileManager.default.createDirectory(atPath: output, withIntermediateDirectories: true)

        let node = makeNode(host: ssHost, port: ssPort)
        let config = try SubscriptionConfigBuilder.build(
            nodes: [node],
            selectedTag: node.tag,
            mode: .proxy
        )
        var client = try jsonObject(config.configJSON)
        client["inbounds"] = [[
            "type": "mixed",
            "tag": "mixed-in",
            "listen": "127.0.0.1",
            "listen_port": mixedPort,
            "set_system_proxy": false,
        ]]
        // Live-test only: sing-box 1.14 no longer has
        // `sniff_override_destination`; sniff fills metadata.Domain for rule
        // matching but keeps the dialed IP. This static route-options rule
        // turns the sniffed domain into the destination so the test can prove
        // the SNI was recovered. The app config does not contain this rule;
        // production uses DNS hijack + remote DoH to obtain correct IPs.
        var clientRoute = (client["route"] as? [String: Any]) ?? [:]
        var clientRules = (clientRoute["rules"] as? [[String: Any]]) ?? []
        clientRules.append([
            "domain": ["www.google.com"],
            "action": "route-options",
            "override_address": "www.google.com",
        ])
        clientRoute["rules"] = clientRules
        client["route"] = clientRoute
        try write(client, to: "client.json", output: output)

        var noSniff = client
        var noSniffRoute = (noSniff["route"] as? [String: Any]) ?? [:]
        let noSniffRules = ((noSniffRoute["rules"] as? [[String: Any]]) ?? []).filter {
            let action = $0["action"] as? String
            return action != "sniff" && action != "route-options"
        }
        noSniffRoute["rules"] = noSniffRules
        noSniff["route"] = noSniffRoute
        try write(noSniff, to: "client-no-sniff.json", output: output)

        let directNode = makeNode(host: ssHost, port: ssPort)
        let directConfig = try SubscriptionConfigBuilder.build(
            nodes: [directNode],
            clashRules: ["DOMAIN-SUFFIX,local.test,DIRECT"],
            selectedTag: directNode.tag,
            mode: .config
        )
        var direct = try jsonObject(directConfig.configJSON)
        direct["inbounds"] = [[
            "type": "mixed",
            "tag": "mixed-in",
            "listen": "127.0.0.1",
            "listen_port": mixedPort,
            "set_system_proxy": false,
        ]]
        try write(direct, to: "client-direct.json", output: output)

        // Three-mode Libbox/host check configs. Use a non-placeholder server
        // so the node filter keeps it.
        let checkNode = makeNode(host: "198.51.100.4", port: 8388)
        for mode in RouteMode.allCases {
            let result = try SubscriptionConfigBuilder.build(nodes: [checkNode], mode: mode)
            try write(try jsonObject(result.configJSON), to: "mode-\(mode.rawValue).json", output: output)
        }

        print("ss-host: \(ssHost):\(ssPort)")
        print("mixed-port: \(mixedPort)")
        print("client: \((output as NSString).appendingPathComponent("client.json"))")
        print("no-sniff: \((output as NSString).appendingPathComponent("client-no-sniff.json"))")
        print("direct-rule: \((output as NSString).appendingPathComponent("client-direct.json"))")
        print("mode configs: 0.json 1.json 2.json")
    }

    private static func makeNode(host: String, port: Int) -> SubscriptionNode {
        SubscriptionNode(
            tag: "DNS-Test-Node",
            name: "DNS-Test-Node",
            type: "ss",
            server: host,
            port: port,
            outboundJSON: #"{"type":"shadowsocks","tag":"DNS-Test-Node","server":"\#(host)","server_port":\#(port),"method":"aes-128-gcm","password":"test-password"}"#
        )
    }

    private static func jsonObject(_ text: String) throws -> [String: Any] {
        let data = Data(text.utf8)
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw testError("not a JSON object")
        }
        return object
    }

    private static func write(_ object: [String: Any], to name: String, output: String) throws {
        let data = try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: URL(fileURLWithPath: output).appendingPathComponent(name))
    }

    private static func testError(_ message: String) -> NSError {
        NSError(domain: "M4DNSSniffVerify", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }
}
