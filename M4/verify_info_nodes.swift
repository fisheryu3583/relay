import Foundation

// M4 host verification: subscription info entries (#Expire/#Traffic/#Sync) are
// removed, real nodes survive, and an all-info subscription fails clearly.
//
// Build:
//   swiftc -O -o /tmp/m4-info-check \
//     Library/Subscription/SubscriptionModels.swift \
//     Library/Subscription/MiniYAML.swift \
//     Library/Subscription/SubscriptionParser.swift \
//     Library/Subscription/SubscriptionConfigBuilder.swift \
//     Library/Subscription/SubscriptionStorage.swift \
//     Library/Subscription/RuleSetProvider.swift \
//     Library/Subscription/RouteMode.swift \
//     M4/verify_info_nodes.swift
// Run:
//   /tmp/m4-info-check M4/fixtures/clash-info-nodes.yaml /tmp/m4-info-configs

@main
struct VerifyInfoNodes {
    static func main() throws {
        let args = CommandLine.arguments
        let fixture = args.count > 1 ? args[1] : "M4/fixtures/clash-info-nodes.yaml"
        let output = args.count > 2 ? args[2] : "/tmp/m4-info-configs"
        try FileManager.default.createDirectory(atPath: output, withIntermediateDirectories: true)

        let parsed = try SubscriptionParser.parse(try String(contentsOfFile: fixture, encoding: .utf8))
        try require(parsed.nodes.count == 5, "fixture should contain 5 nodes, got \(parsed.nodes.count)")

        let filtered = SubscriptionNodeFilter.filter(parsed.nodes)
        try require(filtered.nodes.count == 1, "filter should keep 1 real node, got \(filtered.nodes.count)")
        try require(filtered.skippedInfoNodeCount == 3, "filter should skip 3 info nodes, got \(filtered.skippedInfoNodeCount)")
        try require(filtered.skippedPluginNodeCount == 1, "filter should skip 1 plugin node, got \(filtered.skippedPluginNodeCount)")
        try require(filtered.nodes[0].name == "日本 01", "wrong node survived: \(filtered.nodes[0].name)")
        try require(filtered.skippedInfoNames.contains("#Expire: 2027-07-18"), "missing Expire info name")
        try require(filtered.skippedInfoNames.contains("#Traffic: 18.71 GB | 100 GB"), "missing Traffic info name")
        try require(filtered.skippedInfoNames.contains("#Sync: 2026-12-07 11:48:25"), "missing Sync info name")

        // Conservative matching: real node names must survive, while
        // percent-encoded info labels are recognized.
        try require(!SubscriptionNode.isInfoName("日本 01"), "real Japanese node was classified as info")
        try require(!SubscriptionNode.isInfoName("节点"), "generic node name was classified as info")
        try require(!SubscriptionNode.isInfoName("Supportive-JP"), "Supportive-JP was classified as info")
        try require(SubscriptionNode.isInfoName("%23Expire%3A%202027-07-18"), "percent-encoded Expire label was not recognized")

        let infoNode = parsed.nodes.first { $0.name == "#Expire: 2027-07-18" }!
        let mixed = try SubscriptionConfigBuilder.build(
            nodes: parsed.nodes,
            selectedTag: infoNode.tag
        )
        try require(mixed.nodeCount == 1, "config should contain 1 real node, got \(mixed.nodeCount)")
        try require(mixed.selectedTag == "日本 01", "selected tag did not fall back: \(mixed.selectedTag)")
        try require(!mixed.configJSON.contains("\"plugin\""), "generated config still contains a plugin field")

        let root = try jsonObject(mixed.configJSON)
        let outbounds = root["outbounds"] as? [[String: Any]] ?? []
        let outboundTags = outbounds.compactMap { $0["tag"] as? String }
        try require(outboundTags.contains("日本 01"), "generated config lost the real node")
        try require(!outboundTags.contains("#Expire: 2027-07-18"), "generated config still contains an info node")
        try require(!outboundTags.contains("obfs-node"), "generated config still contains the plugin node")
        let configPath = (output as NSString).appendingPathComponent("mixed-config.json")
        try mixed.configJSON.write(toFile: configPath, atomically: true, encoding: .utf8)

        // Placeholder server rule, independent of the fixture name rule.
        let placeholder = SubscriptionNode(
            tag: "placeholder-node",
            name: "placeholder-node",
            type: "ss",
            server: "127.0.0.1",
            port: 8388,
            outboundJSON: #"{"type":"shadowsocks","tag":"placeholder-node","server":"127.0.0.1","server_port":8388,"method":"aes-128-gcm","password":"fixture-password"}"#
        )
        let placeholderFiltered = SubscriptionNodeFilter.filter([placeholder])
        try require(placeholderFiltered.nodes.isEmpty, "placeholder server should be filtered")
        try require(placeholderFiltered.allNodesAreInfo, "placeholder server should count as an info node")

        let infoNodes = parsed.nodes.filter { $0.isInfoNode }
        try require(infoNodes.count == 3, "fixture should have 3 info nodes, got \(infoNodes.count)")
        let allInfo = SubscriptionNodeFilter.filter(infoNodes)
        try require(allInfo.allNodesAreInfo, "all-info filter should report the info-only state")

        var allInfoError = "none"
        do {
            _ = try SubscriptionConfigBuilder.build(nodes: infoNodes)
        } catch let error as SubscriptionParseError {
            guard case .allNodesAreInfo = error else {
                throw testError("all-info builder threw \(error), expected allNodesAreInfo")
            }
            allInfoError = "allNodesAreInfo"
        }
        try require(allInfoError == "allNodesAreInfo", "all-info builder did not fail")

        print("fixture nodes: \(parsed.nodes.count)")
        print("kept nodes: \(filtered.nodes.count), info nodes: \(filtered.skippedInfoNodeCount), plugin nodes: \(filtered.skippedPluginNodeCount)")
        print("kept node: \(filtered.nodes[0].name)")
        print("info names: \(filtered.skippedInfoNames)")
        print("selected fallback: \(infoNode.name) -> \(mixed.selectedTag)")
        print("config plugin field: \(mixed.configJSON.contains("\"plugin\"") ? "present" : "absent")")
        print("config info nodes: \(outboundTags.contains { SubscriptionNode.isInfoName($0) } ? "present" : "absent")")
        print("config real node: \(outboundTags.contains("日本 01") ? "present" : "absent")")
        print("placeholder server filtered: \(placeholderFiltered.nodes.isEmpty)")
        print("all-info manager error: \(allInfo.allNodesAreInfo ? "allNodesAreInfo" : "none")")
        print("all-info builder error: \(allInfoError)")
        print("config written: \(configPath)")
        print("info-node verification passed")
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
        NSError(domain: "M4InfoVerify", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }
}
