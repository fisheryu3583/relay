import Foundation

// M4 host verification: nodes that require a plugin executable are removed,
// normal nodes survive, and an all-plugin subscription fails clearly.
//
// Build:
//   swiftc -O -o /tmp/m4-plugin-check \
//     Library/Subscription/SubscriptionModels.swift \
//     Library/Subscription/MiniYAML.swift \
//     Library/Subscription/SubscriptionParser.swift \
//     Library/Subscription/SubscriptionConfigBuilder.swift \
//     Library/Subscription/SubscriptionStorage.swift \
//     Library/Subscription/RuleSetProvider.swift \
//     Library/Subscription/RouteMode.swift \
//     M4/verify_plugin_nodes.swift
// Run:
//   /tmp/m4-plugin-check M4/fixtures/clash-plugin-nodes.yaml /tmp/m4-plugin-configs

@main
struct VerifyPluginNodes {
    static func main() throws {
        let args = CommandLine.arguments
        let fixture = args.count > 1 ? args[1] : "M4/fixtures/clash-plugin-nodes.yaml"
        let output = args.count > 2 ? args[2] : "/tmp/m4-plugin-configs"
        try FileManager.default.createDirectory(atPath: output, withIntermediateDirectories: true)

        let parsed = try SubscriptionParser.parse(try String(contentsOfFile: fixture, encoding: .utf8))
        try require(parsed.nodes.count == 2, "fixture should contain 2 nodes, got \(parsed.nodes.count)")

        let filtered = SubscriptionNodeFilter.filter(parsed.nodes)
        try require(filtered.nodes.count == 1, "filter should keep 1 normal node, got \(filtered.nodes.count)")
        try require(filtered.skippedPluginNodeCount == 1, "filter should skip 1 plugin node, got \(filtered.skippedPluginNodeCount)")
        try require(filtered.skippedPlugins == ["obfs"], "unexpected skipped plugins: \(filtered.skippedPlugins)")
        try require(filtered.nodes[0].name == "normal-node", "wrong node survived: \(filtered.nodes[0].name)")

        let mixed = try SubscriptionConfigBuilder.build(
            nodes: parsed.nodes,
            selectedTag: "plugin-node"
        )
        try require(mixed.nodeCount == 1, "config should contain 1 node, got \(mixed.nodeCount)")
        try require(mixed.selectedTag == "normal-node", "selected tag did not fall back: \(mixed.selectedTag)")
        try require(!mixed.configJSON.contains("\"plugin\""), "generated config still contains a plugin field")
        try require(!mixed.configJSON.contains("plugin-node"), "generated config still contains the plugin node")
        try require(mixed.configJSON.contains("normal-node"), "generated config lost the normal node")
        let configPath = (output as NSString).appendingPathComponent("mixed-config.json")
        try mixed.configJSON.write(toFile: configPath, atomically: true, encoding: .utf8)

        let pluginNode = parsed.nodes.first { $0.requiredPlugin != nil }!
        let allPlugin = SubscriptionNodeFilter.filter([pluginNode])
        try require(allPlugin.nodes.isEmpty, "all-plugin filter should leave no nodes")
        try require(allPlugin.allNodesSkippedForPlugin, "all-plugin filter should report the plugin-only state")

        var allPluginError: String = "none"
        do {
            _ = try SubscriptionConfigBuilder.build(nodes: [pluginNode])
        } catch let error as SubscriptionParseError {
            guard case .noSupportedNodes = error else {
                throw testError("all-plugin builder threw \(error), expected noSupportedNodes")
            }
            allPluginError = "noSupportedNodes"
        }
        try require(allPluginError == "noSupportedNodes", "all-plugin builder did not fail")

        print("fixture nodes: \(parsed.nodes.count)")
        print("kept nodes: \(filtered.nodes.count), skipped plugin nodes: \(filtered.skippedPluginNodeCount), plugins: \(filtered.skippedPlugins)")
        print("selected fallback: plugin-node -> \(mixed.selectedTag)")
        print("config plugin field: \(mixed.configJSON.contains("\"plugin\"") ? "present" : "absent")")
        print("config plugin node: \(mixed.configJSON.contains("plugin-node") ? "present" : "absent")")
        print("config normal node: \(mixed.configJSON.contains("normal-node") ? "present" : "absent")")
        print("all-plugin manager error: \(allPlugin.allNodesSkippedForPlugin ? "allNodesRequirePlugin" : "none")")
        print("all-plugin builder error: \(allPluginError)")
        print("config written: \(configPath)")
        print("plugin-node verification passed")
    }

    private static func require(_ condition: @autoclosure () -> Bool, _ message: String) throws {
        guard condition() else { throw testError(message) }
    }

    private static func testError(_ message: String) -> NSError {
        NSError(domain: "M4PluginVerify", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }
}
