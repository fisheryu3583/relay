import Foundation

// Host check for the selector rewrite used by SubscriptionManager.setSelectedNode.
// Build with the Library/Subscription sources (no Libbox/ExtensionProfile).
//
// swiftc -O -o /tmp/m4-node-selection \
//   Library/Subscription/SubscriptionModels.swift \
//   Library/Subscription/MiniYAML.swift \
//   Library/Subscription/SubscriptionParser.swift \
//   Library/Subscription/SubscriptionConfigBuilder.swift \
//   Library/Subscription/SubscriptionStorage.swift \
//   Library/Subscription/RuleSetProvider.swift \
//   Library/Subscription/RouteMode.swift \
//   M4/verify_node_selection.swift
// /tmp/m4-node-selection

@main
struct VerifyNodeSelection {
    static func main() throws {
        let nodeA = SubscriptionNode(
            tag: "Node-A",
            name: "Node A",
            type: "ss",
            server: "198.51.100.10",
            port: 8388,
            outboundJSON: #"{"type":"shadowsocks","tag":"Node-A","server":"198.51.100.10","server_port":8388,"method":"aes-128-gcm","password":"test-password"}"#
        )
        let nodeB = SubscriptionNode(
            tag: "Node-B",
            name: "Node B",
            type: "ss",
            server: "198.51.100.11",
            port: 8388,
            outboundJSON: #"{"type":"shadowsocks","tag":"Node-B","server":"198.51.100.11","server_port":8388,"method":"aes-128-gcm","password":"test-password"}"#
        )
        let result = try SubscriptionConfigBuilder.build(
            nodes: [nodeA, nodeB],
            selectedTag: nodeA.tag,
            mode: .config
        )
        let before = try jsonObject(result.configJSON)
        try require(selectorDefault(before) == nodeA.tag, "initial selector default is not Node-A")
        try require(SubscriptionConfigBuilder.hasTunInbound(configJSON: result.configJSON), "initial config missing TUN inbound")

        guard let switchedJSON = SubscriptionConfigBuilder.settingSelectorDefault(
            in: result.configJSON,
            to: nodeB.tag
        ) else {
            throw testError("settingSelectorDefault returned nil for an existing node")
        }
        let switched = try jsonObject(switchedJSON)
        try require(selectorDefault(switched) == nodeB.tag, "selector default was not switched to Node-B")
        try require((switched["inbounds"] as? [[String: Any]])?.count == 1, "inbounds changed while switching nodes")
        try require((switched["outbounds"] as? [[String: Any]])?.count == (before["outbounds"] as? [[String: Any]])?.count, "outbounds changed while switching nodes")
        try require((switched["route"] as? [String: Any])?["final"] as? String == "M1-Proxy", "route final changed while switching nodes")

        try require(
            SubscriptionConfigBuilder.settingSelectorDefault(in: result.configJSON, to: "Missing-Node") == nil,
            "settingSelectorDefault accepted a node outside the selector"
        )

        let noSelector = #"{"outbounds":[{"type":"direct","tag":"direct"}]}"#
        try require(
            SubscriptionConfigBuilder.settingSelectorDefault(in: noSelector, to: nodeB.tag) == nil,
            "settingSelectorDefault accepted a config without M1-Proxy"
        )

        print("node selection: selector default \(nodeA.tag) -> \(nodeB.tag)")
        print("node selection: TUN inbound preserved")
        print("node selection: unknown node rejected")
        print("node selection: missing selector rejected")
        print("node selection verification passed")
    }

    private static func selectorDefault(_ root: [String: Any]) -> String? {
        let outbounds = root["outbounds"] as? [[String: Any]] ?? []
        let selector = outbounds.first {
            ($0["type"] as? String) == "selector" &&
                ($0["tag"] as? String) == SubscriptionConfigBuilder.proxyTag
        }
        return selector?["default"] as? String
    }

    private static func jsonObject(_ text: String) throws -> [String: Any] {
        guard let data = text.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else {
            throw testError("not a JSON object")
        }
        return object
    }

    private static func require(_ condition: @autoclosure () -> Bool, _ message: String) throws {
        guard condition() else {
            throw testError(message)
        }
    }

    private static func testError(_ message: String) -> NSError {
        NSError(domain: "M4NodeSelectionVerify", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }
}
