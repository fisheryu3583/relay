import Foundation

// Host-side verification for the M1 subscription parser and config builder.
// Compile with:
//   swiftc -o /tmp/m1-verify Library/Subscription/*.swift M1/verify_configs.swift
// Run with:
//   /tmp/m1-verify M1/fixtures /tmp/m1-configs

@main
struct VerifyConfigs {
    static func main() throws {
        let args = CommandLine.arguments
        let fixtures = args.count > 1 ? args[1] : "M1/fixtures"
        let output = args.count > 2 ? args[2] : "/tmp/m1-configs"
        let fileManager = FileManager.default
        try fileManager.createDirectory(atPath: output, withIntermediateDirectories: true)

        let metadataPath = SubscriptionStorage.metadataPath(forProfilePath: "configs/config_3.json")
        guard metadataPath == "configs/config_3.subscription.json" else {
            throw NSError(domain: "M1Verify", code: 2, userInfo: [NSLocalizedDescriptionKey: "Unexpected sidecar path: \(metadataPath)"])
        }
        print("sidecar path: \(metadataPath)")

        let names = try fileManager.contentsOfDirectory(atPath: fixtures)
            .filter { !$0.hasPrefix(".") }
            .sorted()
        var failures = 0
        for name in names {
            let path = (fixtures as NSString).appendingPathComponent(name)
            guard let content = try? String(contentsOfFile: path, encoding: .utf8) else {
                continue
            }
            do {
                let parsed = try SubscriptionParser.parse(content)
                print("\(name): format=\(parsed.format.rawValue) nodes=\(parsed.nodes.count) groups=\(parsed.clashGroups.count) rules=\(parsed.clashRules.count)")
                for node in parsed.nodes {
                    print("  - \(node.name) [\(node.type)] \(node.server ?? "?"):\(node.port ?? 0) tag=\(node.tag)")
                }
                let result = try SubscriptionConfigBuilder.build(
                    nodes: parsed.nodes,
                    groups: parsed.clashGroups,
                    clashRules: parsed.clashRules,
                    nativeConfig: parsed.nativeConfig
                )
                let configPath = (output as NSString).appendingPathComponent(name + ".json")
                try result.configJSON.write(toFile: configPath, atomically: true, encoding: .utf8)
                print("  => config nodes=\(result.nodeCount) rules=\(result.ruleCount) groups=\(result.groupCount) selected=\(result.selectedTag)")
                print("  => wrote \(configPath)")
            } catch {
                failures += 1
                print("\(name): FAILED \(error.localizedDescription)")
            }
        }
        if failures > 0 {
            throw NSError(domain: "M1Verify", code: 1, userInfo: [NSLocalizedDescriptionKey: "\(failures) fixture(s) failed"])
        }
    }
}
