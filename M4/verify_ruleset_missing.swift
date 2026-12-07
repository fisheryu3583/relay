import Foundation

// M4 host verification: a Clash RULE-SET whose provider payload is missing
// must be skipped, never emitted as a rule with a missing rule_set definition.
//
// Build:
//   swiftc -O -o /tmp/m4-ruleset-check \
//     Library/Subscription/SubscriptionModels.swift \
//     Library/Subscription/MiniYAML.swift \
//     Library/Subscription/SubscriptionParser.swift \
//     Library/Subscription/SubscriptionConfigBuilder.swift \
//     Library/Subscription/SubscriptionStorage.swift \
//     Library/Subscription/RuleSetProvider.swift \
//     Library/Subscription/RouteMode.swift \
//     M4/verify_ruleset_missing.swift
// Run:
//   /tmp/m4-ruleset-check

@main
struct VerifyRuleSetMissing {
    static func main() throws {
        let node = SubscriptionNode(
            tag: "M4-Test-Node",
            name: "M4-Test-Node",
            type: "shadowsocks",
            server: "127.0.0.1",
            port: 8388,
            outboundJSON: #"{"type":"shadowsocks","tag":"M4-Test-Node","server":"127.0.0.1","server_port":8388,"method":"aes-128-gcm","password":"test-password"}"#
        )

        let missingRule = "RULE-SET,missing,DIRECT"
        let domainRule = "DOMAIN-SUFFIX,example.test,DIRECT"
        let result = try SubscriptionConfigBuilder.build(
            nodes: [node],
            clashRules: [missingRule, domainRule],
            ruleSetPayloads: [:]
        )

        let root = try jsonObject(result.configJSON)
        let route = root["route"] as? [String: Any] ?? [:]
        let rules = route["rules"] as? [[String: Any]] ?? []

        try require(result.skippedRules.contains(missingRule), "missing RULE-SET was not recorded in skippedRules")
        try require(!result.configJSON.contains("rule_set"), "config contains a rule_set reference without a definition")
        try require(rules.contains { rule in
            (rule["domain_suffix"] as? [String])?.contains("example.test") == true
        }, "supported DOMAIN-SUFFIX rule was not emitted")
        try require(!rules.contains { $0["rule_set"] != nil }, "route contains a rule_set rule")

        let availableRule = "RULE-SET,available,DIRECT"
        let payload = ClashRuleSetPayload(domains: ["available.test"], ipCIDRs: [])
        let withPayload = try SubscriptionConfigBuilder.build(
            nodes: [node],
            clashRules: [availableRule, missingRule],
            ruleSetPayloads: ["available": payload]
        )
        let withPayloadRoot = try jsonObject(withPayload.configJSON)
        let withPayloadRules = (withPayloadRoot["route"] as? [String: Any])?["rules"] as? [[String: Any]] ?? []
        try require(withPayloadRules.contains { rule in
            (rule["domain"] as? [String])?.contains("available.test") == true ||
                (rule["domain_suffix"] as? [String])?.contains("available.test") == true
        }, "available RULE-SET payload was not expanded")
        try require(withPayload.skippedRules.contains(missingRule), "missing RULE-SET was not skipped when another payload exists")
        try require(!withPayload.configJSON.contains("rule_set"), "config with payloads contains a rule_set reference")

        print("missing RULE-SET skipped: \(result.skippedRules.contains(missingRule))")
        print("missing RULE-SET in skippedRules: \(result.skippedRules)")
        print("config rule_set references: \(result.configJSON.contains("rule_set") ? 1 : 0)")
        print("available payload expanded: \(withPayloadRules.contains { ($0["domain"] as? [String])?.contains("available.test") == true })")
        print("RULE-SET verification passed")
    }

    private static func jsonObject(_ text: String) throws -> [String: Any] {
        let data = Data(text.utf8)
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw testError("not a JSON object")
        }
        return object
    }

    private static func require(_ condition: @autoclosure () -> Bool, _ message: String) throws {
        guard condition() else { throw testError(message) }
    }

    private static func testError(_ message: String) -> NSError {
        NSError(domain: "M4RuleSetVerify", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }
}
