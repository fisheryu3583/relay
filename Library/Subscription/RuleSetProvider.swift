import Foundation

/// Parses a Clash rule-provider payload into inline domain / CIDR lists.
/// Kept free of URLSession so it is host-testable.
public enum RuleSetProvider {
    public static func parsePayload(_ content: String, behavior: String) -> ClashRuleSetPayload? {
        var items: [String] = []
        if let object = try? MiniYAML.parse(content) as? [String: Any],
           let payload = object["payload"] as? [Any]
        {
            items = payload.compactMap { $0 as? String }
        } else {
            for line in content.split(separator: "\n") {
                var value = line.trimmingCharacters(in: .whitespacesAndNewlines)
                if value.isEmpty || value.hasPrefix("#") || value == "payload:" { continue }
                if value.hasPrefix("- ") {
                    value = String(value.dropFirst(2)).trimmingCharacters(in: .whitespaces)
                }
                if value.isEmpty || value.hasPrefix("#") { continue }
                items.append(value)
            }
        }

        var domains: [String] = []
        var ipCIDRs: [String] = []
        var seen = Set<String>()
        for item in items.prefix(5000) {
            guard seen.insert(item).inserted else { continue }
            switch behavior.lowercased() {
            case "domain":
                if !item.contains(":") {
                    domains.append(item)
                }
            case "ipcidr":
                if isValidCIDR(item) {
                    ipCIDRs.append(item)
                }
            default:
                break
            }
        }
        guard !domains.isEmpty || !ipCIDRs.isEmpty else { return nil }
        return ClashRuleSetPayload(domains: domains, ipCIDRs: ipCIDRs)
    }

    private static func isValidCIDR(_ value: String) -> Bool {
        let parts = value.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2, let prefix = Int(parts[1]), prefix >= 0 else { return false }
        let host = String(parts[0])
        if host.contains(":") {
            return prefix <= 128 && host.range(of: "^[0-9a-fA-F:]+$", options: .regularExpression) != nil
        }
        let octets = host.split(separator: ".", omittingEmptySubsequences: false)
        guard octets.count == 4, prefix <= 32 else { return false }
        return octets.allSatisfy { octet in
            guard let number = Int(octet) else { return false }
            return (0 ... 255).contains(number)
        }
    }
}
