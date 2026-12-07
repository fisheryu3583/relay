import Foundation

public enum SubscriptionParseError: LocalizedError {
    case empty
    case unsupported
    case invalidURL(String)
    case invalidBase64
    case noSupportedNodes
    case allNodesRequirePlugin
    case allNodesAreInfo
    case invalidYAML(String)
    case invalidJSON(String)
    case invalidConfig(String)

    public var errorDescription: String? {
        switch self {
        case .empty:
            return String(localized: "The subscription is empty.")
        case .unsupported:
            return String(localized: "The subscription format is not supported.")
        case let .invalidURL(value):
            return String(localized: "Invalid subscription URL: \(value)")
        case .invalidBase64:
            return String(localized: "The subscription looks like Base64 but could not be decoded.")
        case .noSupportedNodes:
            return String(localized: "No supported proxy nodes were found.")
        case .allNodesRequirePlugin:
            return String(localized: "All nodes require a plugin executable that is not supported by this build.")
        case .allNodesAreInfo:
            return String(localized: "The subscription contains only informational entries, not usable nodes.")
        case let .invalidYAML(message):
            return String(localized: "Invalid Clash YAML: \(message)")
        case let .invalidJSON(message):
            return String(localized: "Invalid JSON subscription: \(message)")
        case let .invalidConfig(message):
            return String(localized: "Generated subscription config is invalid: \(message)")
        }
    }
}

public enum SubscriptionParser {
    private static let uriSchemes: Set<String> = [
        "ss", "vmess", "vless", "trojan", "hysteria2", "hy2", "tuic", "socks", "socks5", "socks5h", "http", "https",
    ]

    public static func parse(_ content: String) throws -> ParsedSubscription {
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw SubscriptionParseError.empty
        }

        if trimmed.hasPrefix("{") || trimmed.hasPrefix("[") {
            return try parseJSON(trimmed)
        }

        if looksLikeClash(trimmed) {
            return try parseClash(trimmed)
        }

        if let decoded = decodeBase64Text(trimmed), containsURILines(decoded) {
            let nodes = try parseURIList(decoded)
            return ParsedSubscription(format: .base64URI, nodes: nodes)
        }

        if containsURILines(trimmed) {
            let nodes = try parseURIList(trimmed)
            return ParsedSubscription(format: .uriList, nodes: nodes)
        }

        // Last chance: a YAML document with proxies but an unusual preamble.
        if trimmed.contains("proxies:") {
            return try parseClash(trimmed)
        }

        throw SubscriptionParseError.unsupported
    }

    private static func looksLikeClash(_ content: String) -> Bool {
        for line in content.split(separator: "\n", omittingEmptySubsequences: true) {
            let value = line.trimmingCharacters(in: .whitespaces)
            if value.hasPrefix("proxies:") || value.hasPrefix("proxy-groups:") || value.hasPrefix("rules:") {
                return true
            }
        }
        return false
    }

    private static func containsURILines(_ content: String) -> Bool {
        var found = false
        for line in content.split(separator: "\n") {
            let value = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty, !value.hasPrefix("#") else { continue }
            guard let scheme = value.split(separator: ":", maxSplits: 1).first.map(String.init)?.lowercased(), uriSchemes.contains(scheme) else {
                return false
            }
            found = true
        }
        return found
    }

    private static func decodeBase64Text(_ content: String) -> String? {
        var value = content
            .replacingOccurrences(of: "\r", with: "")
            .replacingOccurrences(of: "\n", with: "")
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        while value.count % 4 != 0 {
            value += "="
        }
        guard let data = Data(base64Encoded: value), let text = String(data: data, encoding: .utf8) else {
            return nil
        }
        return text
    }

    private static func parseJSON(_ content: String) throws -> ParsedSubscription {
        let object: Any
        do {
            object = try JSONSerialization.jsonObject(with: Data(content.utf8))
        } catch {
            throw SubscriptionParseError.invalidJSON(error.localizedDescription)
        }
        guard let root = object as? [String: Any] else {
            throw SubscriptionParseError.invalidJSON("Top level is not an object")
        }
        if let servers = root["servers"] as? [[String: Any]] {
            return try parseSIP008(servers)
        }
        if root["proxies"] is [[String: Any]] {
            return try parseClash(root: root)
        }
        if root["outbounds"] is [[String: Any]] {
            return try parseSingBox(root)
        }
        throw SubscriptionParseError.unsupported
    }

    private static func parseSIP008(_ servers: [[String: Any]]) throws -> ParsedSubscription {
        var nodes: [SubscriptionNode] = []
        var tags = Set<String>()
        for server in servers {
            guard let host = (server["server"] as? String) ?? (server["server_address"] as? String) else { continue }
            guard let port = intValue(server["server_port"]) ?? intValue(server["port"]), let method = server["method"] as? String, let password = server["password"] as? String else { continue }
            let name = (server["remarks"] as? String) ?? (server["name"] as? String) ?? "\(host):\(port)"
            let tag = uniqueTag(name, tags: &tags)
            var outbound: [String: Any] = [
                "type": "shadowsocks",
                "tag": tag,
                "server": host,
                "server_port": port,
                "method": method,
                "password": password,
            ]
            if let plugin = server["plugin"] as? String, !plugin.isEmpty {
                outbound["plugin"] = plugin
                if let options = server["plugin_opts"] as? String {
                    outbound["plugin_opts"] = options
                }
            }
            let json = try encode(outbound)
            nodes.append(SubscriptionNode(tag: tag, name: name, type: "ss", server: host, port: port, outboundJSON: json))
        }
        guard !nodes.isEmpty else {
            throw SubscriptionParseError.noSupportedNodes
        }
        return ParsedSubscription(format: .sip008, nodes: nodes)
    }

    private static func parseSingBox(_ root: [String: Any]) throws -> ParsedSubscription {
        guard let outbounds = root["outbounds"] as? [[String: Any]] else {
            throw SubscriptionParseError.invalidJSON("Missing outbounds")
        }
        var nodes: [SubscriptionNode] = []
        var tags = Set<String>()
        for outbound in outbounds {
            guard let type = outbound["type"] as? String else { continue }
            if ["selector", "urltest", "direct", "block", "dns"].contains(type) {
                continue
            }
            guard let server = outbound["server"] as? String, let port = intValue(outbound["server_port"]) else {
                continue
            }
            let name = (outbound["tag"] as? String) ?? "\(server):\(port)"
            let tag = uniqueTag(name, tags: &tags)
            var copy = outbound
            copy["tag"] = tag
            let json = try encode(copy)
            let displayType = type == "shadowsocks" ? "ss" : type
            nodes.append(SubscriptionNode(tag: tag, name: name, type: displayType, server: server, port: port, outboundJSON: json))
        }
        guard !nodes.isEmpty else {
            throw SubscriptionParseError.noSupportedNodes
        }
        return ParsedSubscription(format: .singBox, nodes: nodes, nativeConfig: root)
    }

    private static func parseClash(_ content: String) throws -> ParsedSubscription {
        let object: Any
        do {
            object = try MiniYAML.parse(content)
        } catch {
            throw SubscriptionParseError.invalidYAML(error.localizedDescription)
        }
        guard let root = object as? [String: Any] else {
            throw SubscriptionParseError.invalidYAML("Top level is not a map")
        }
        return try parseClash(root: root)
    }

    private static func parseClash(root: [String: Any]) throws -> ParsedSubscription {
        let proxyObjects = (root["proxies"] as? [[String: Any]]) ?? []
        var nodes: [SubscriptionNode] = []
        var tags = Set<String>()
        for proxy in proxyObjects {
            guard let type = (proxy["type"] as? String)?.lowercased(), let host = proxy["server"] as? String, let port = intValue(proxy["port"]) else {
                continue
            }
            let name = (proxy["name"] as? String) ?? "\(host):\(port)"
            guard let outbound = makeClashOutbound(type: type, proxy: proxy, host: host, port: port, tag: uniqueTag(name, tags: &tags)) else {
                continue
            }
            let tag = outbound["tag"] as! String
            let json = try encode(outbound)
            nodes.append(SubscriptionNode(tag: tag, name: name, type: type == "socks5" ? "socks" : type, server: host, port: port, outboundJSON: json))
        }
        guard !nodes.isEmpty else {
            throw SubscriptionParseError.noSupportedNodes
        }
        var groups: [ClashProxyGroup] = []
        for group in (root["proxy-groups"] as? [[String: Any]]) ?? [] {
            guard let name = group["name"] as? String, let type = group["type"] as? String else { continue }
            let members = (group["proxies"] as? [String]) ?? []
            groups.append(ClashProxyGroup(name: name, type: type, proxies: members, url: group["url"] as? String))
        }
        var providers: [String: ClashRuleProvider] = [:]
        for (name, value) in (root["rule-providers"] as? [String: Any]) ?? [:] {
            guard let object = value as? [String: Any] else { continue }
            providers[name] = ClashRuleProvider(
                type: object["type"] as? String,
                behavior: object["behavior"] as? String,
                url: object["url"] as? String,
                path: object["path"] as? String,
                format: object["format"] as? String
            )
        }
        let rules = (root["rules"] as? [String]) ?? []
        return ParsedSubscription(format: .clash, nodes: nodes, clashGroups: groups, clashRules: rules, ruleProviders: providers)
    }

    private static func makeClashOutbound(type: String, proxy: [String: Any], host: String, port: Int, tag: String) -> [String: Any]? {
        var outbound: [String: Any] = [
            "type": type,
            "tag": tag,
            "server": host,
            "server_port": port,
        ]
        switch type {
        case "ss":
            outbound["type"] = "shadowsocks"
            guard let method = proxy["cipher"] as? String, let password = proxy["password"] as? String else { return nil }
            outbound["method"] = method
            outbound["password"] = password
            if let plugin = proxy["plugin"] as? String, !plugin.isEmpty {
                outbound["plugin"] = plugin
                if let opts = proxy["plugin-opts"] as? [String: Any] {
                    outbound["plugin_opts"] = opts.map { "\($0.key)=\($0.value)" }.joined(separator: ";")
                }
            }
        case "vmess":
            guard let uuid = proxy["uuid"] as? String else { return nil }
            outbound["uuid"] = uuid
            outbound["alter_id"] = intValue(proxy["alterId"]) ?? 0
            outbound["security"] = (proxy["cipher"] as? String) ?? "auto"
            applyClashTLS(&outbound, proxy: proxy, host: host)
            applyClashTransport(&outbound, proxy: proxy)
        case "vless":
            guard let uuid = proxy["uuid"] as? String else { return nil }
            outbound["uuid"] = uuid
            if let flow = proxy["flow"] as? String, !flow.isEmpty {
                outbound["flow"] = flow
            }
            applyClashTLS(&outbound, proxy: proxy, host: host)
            applyClashReality(&outbound, proxy: proxy)
            applyClashTransport(&outbound, proxy: proxy)
        case "trojan":
            guard let password = proxy["password"] as? String else { return nil }
            outbound["password"] = password
            applyClashTLS(&outbound, proxy: proxy, host: host, defaultEnabled: true)
            applyClashReality(&outbound, proxy: proxy)
            applyClashTransport(&outbound, proxy: proxy)
        case "hysteria2", "hy2":
            guard let password = proxy["password"] as? String else { return nil }
            outbound["type"] = "hysteria2"
            outbound["password"] = password
            applyClashTLS(&outbound, proxy: proxy, host: host, defaultEnabled: true)
            if let obfs = proxy["obfs"] as? String, !obfs.isEmpty {
                outbound["obfs"] = ["type": obfs, "password": (proxy["obfs-password"] as? String) ?? ""]
            }
        case "tuic":
            guard let uuid = proxy["uuid"] as? String, let password = proxy["password"] as? String else { return nil }
            outbound["uuid"] = uuid
            outbound["password"] = password
            if let congestion = (proxy["congestion-controller"] as? String) ?? (proxy["congestion_control"] as? String) {
                outbound["congestion_control"] = congestion
            }
            applyClashTLS(&outbound, proxy: proxy, host: host, defaultEnabled: true)
        case "socks5", "socks":
            outbound["type"] = "socks"
            outbound["version"] = "5"
            if let username = proxy["username"] as? String {
                outbound["username"] = username
            }
            if let password = proxy["password"] as? String {
                outbound["password"] = password
            }
        case "http":
            if let username = proxy["username"] as? String {
                outbound["username"] = username
            }
            if let password = proxy["password"] as? String {
                outbound["password"] = password
            }
            applyClashTLS(&outbound, proxy: proxy, host: host, defaultEnabled: false)
        default:
            return nil
        }
        return outbound
    }

    private static func applyClashTLS(_ outbound: inout [String: Any], proxy: [String: Any], host: String, defaultEnabled: Bool = false) {
        let enabled = (proxy["tls"] as? Bool) ?? defaultEnabled
        guard enabled else { return }
        var tls: [String: Any] = ["enabled": true]
        if let sni = (proxy["sni"] as? String) ?? (proxy["servername"] as? String), !sni.isEmpty {
            tls["server_name"] = sni
        } else {
            tls["server_name"] = host
        }
        if let insecure = proxy["skip-cert-verify"] as? Bool, insecure {
            tls["insecure"] = true
        }
        if let alpn = proxy["alpn"] as? [String], !alpn.isEmpty {
            tls["alpn"] = alpn
        }
        if let fingerprint = proxy["client-fingerprint"] as? String, !fingerprint.isEmpty {
            tls["utls"] = ["enabled": true, "fingerprint": fingerprint]
        }
        outbound["tls"] = tls
    }

    private static func applyClashReality(_ outbound: inout [String: Any], proxy: [String: Any]) {
        guard let options = proxy["reality-opts"] as? [String: Any] else { return }
        var reality: [String: Any] = ["enabled": true]
        if let publicKey = (options["public-key"] as? String) ?? (options["public_key"] as? String), !publicKey.isEmpty {
            reality["public_key"] = publicKey
        }
        if let shortID = (options["short-id"] as? String) ?? (options["short_id"] as? String), !shortID.isEmpty {
            reality["short_id"] = shortID
        }
        guard let tls = outbound["tls"] as? [String: Any] else { return }
        var updated = tls
        updated["reality"] = reality
        if updated["utls"] == nil {
            // sing-box requires a uTLS fingerprint for REALITY.
            updated["utls"] = ["enabled": true, "fingerprint": "chrome"]
        }
        outbound["tls"] = updated
    }

    private static func applyClashTransport(_ outbound: inout [String: Any], proxy: [String: Any]) {
        let network = (proxy["network"] as? String) ?? "tcp"
        switch network {
        case "ws":
            var transport: [String: Any] = ["type": "ws"]
            if let options = proxy["ws-opts"] as? [String: Any] {
                if let path = options["path"] as? String {
                    transport["path"] = path
                }
                if let headers = options["headers"] as? [String: Any] {
                    var mapped: [String: String] = [:]
                    for (key, value) in headers {
                        if let value = value as? String {
                            mapped[key] = value
                        }
                    }
                    if !mapped.isEmpty {
                        transport["headers"] = mapped
                    }
                }
            }
            outbound["transport"] = transport
        case "grpc":
            var transport: [String: Any] = ["type": "grpc"]
            if let options = proxy["grpc-opts"] as? [String: Any], let serviceName = options["grpc-service-name"] as? String {
                transport["service_name"] = serviceName
            }
            outbound["transport"] = transport
        case "http", "h2":
            var transport: [String: Any] = ["type": "http"]
            if let options = proxy["h2-opts"] as? [String: Any] {
                if let hosts = options["host"] as? [String], !hosts.isEmpty {
                    transport["host"] = hosts
                }
                if let path = options["path"] as? String {
                    transport["path"] = path
                }
            }
            outbound["transport"] = transport
        default:
            break
        }
    }

    private static func parseURIList(_ content: String) throws -> [SubscriptionNode] {
        var nodes: [SubscriptionNode] = []
        var tags = Set<String>()
        for line in content.split(separator: "\n") {
            let value = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty, !value.hasPrefix("#") else { continue }
            guard let scheme = value.split(separator: ":", maxSplits: 1).first.map(String.init)?.lowercased(), uriSchemes.contains(scheme) else {
                continue
            }
            do {
                if let node = try parseURI(value, scheme: scheme, tags: &tags) {
                    nodes.append(node)
                }
            } catch {
                // Keep going: a subscription may contain one unsupported URI.
                continue
            }
        }
        guard !nodes.isEmpty else {
            throw SubscriptionParseError.noSupportedNodes
        }
        return nodes
    }

    private static func parseURI(_ value: String, scheme: String, tags: inout Set<String>) throws -> SubscriptionNode? {
        switch scheme {
        case "ss":
            return try parseShadowsocks(value, tags: &tags)
        case "vmess":
            return try parseVmess(value, tags: &tags)
        case "vless":
            return try parseVless(value, tags: &tags)
        case "trojan":
            return try parseTrojan(value, tags: &tags)
        case "hysteria2", "hy2":
            return try parseHysteria2(value, tags: &tags)
        case "tuic":
            return try parseTUIC(value, tags: &tags)
        case "socks", "socks5", "socks5h":
            return try parseSocks(value, tags: &tags)
        case "http", "https":
            return try parseHTTP(value, tags: &tags)
        default:
            return nil
        }
    }

    private static func parseShadowsocks(_ value: String, tags: inout Set<String>) throws -> SubscriptionNode? {
        var body = String(value.dropFirst("ss://".count))
        var name: String?
        if let hash = body.firstIndex(of: "#") {
            name = percentDecode(String(body[body.index(after: hash)...]))
            body = String(body[..<hash])
        }
        var query = ""
        if let question = body.firstIndex(of: "?") {
            query = String(body[body.index(after: question)...])
            body = String(body[..<question])
        }
        var userInfo: String?
        var hostPort: String
        if let at = body.lastIndex(of: "@") {
            userInfo = String(body[..<at])
            hostPort = String(body[body.index(after: at)...])
        } else {
            guard let decoded = decodeBase64(body) else { throw SubscriptionParseError.invalidBase64 }
            guard let at = decoded.lastIndex(of: "@") else { throw SubscriptionParseError.invalidURL(value) }
            userInfo = String(decoded[..<at])
            hostPort = String(decoded[decoded.index(after: at)...])
        }
        guard var userInfo else { return nil }
        if !userInfo.contains(":") {
            guard let decoded = decodeBase64(userInfo) else { throw SubscriptionParseError.invalidBase64 }
            userInfo = decoded
        }
        guard let colon = userInfo.firstIndex(of: ":") else { throw SubscriptionParseError.invalidURL(value) }
        let method = String(userInfo[..<colon])
        let password = String(userInfo[userInfo.index(after: colon)...])
        guard let (host, port) = parseHostPort(hostPort) else { throw SubscriptionParseError.invalidURL(value) }
        let displayName = name ?? "\(host):\(port)"
        let tag = uniqueTag(displayName, tags: &tags)
        var outbound: [String: Any] = [
            "type": "shadowsocks",
            "tag": tag,
            "server": host,
            "server_port": port,
            "method": method,
            "password": password,
        ]
        if !query.isEmpty, let plugin = queryValue(query, "plugin") {
            let parts = plugin.split(separator: ";", maxSplits: 1).map(String.init)
            outbound["plugin"] = parts.first ?? plugin
            if parts.count > 1 {
                outbound["plugin_opts"] = parts[1]
            }
        }
        return SubscriptionNode(tag: tag, name: displayName, type: "ss", server: host, port: port, outboundJSON: try encode(outbound))
    }

    private static func parseVmess(_ value: String, tags: inout Set<String>) throws -> SubscriptionNode? {
        let body = String(value.dropFirst("vmess://".count))
        guard let decoded = decodeBase64(body), let data = decoded.data(using: .utf8), let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw SubscriptionParseError.invalidBase64
        }
        guard let host = object["add"] as? String, let port = intValue(object["port"]), let uuid = object["id"] as? String else {
            throw SubscriptionParseError.invalidURL(value)
        }
        let name = (object["ps"] as? String) ?? "\(host):\(port)"
        let tag = uniqueTag(name, tags: &tags)
        var outbound: [String: Any] = [
            "type": "vmess",
            "tag": tag,
            "server": host,
            "server_port": port,
            "uuid": uuid,
            "alter_id": intValue(object["aid"]) ?? 0,
            "security": (object["scy"] as? String) ?? "auto",
        ]
        let tls = (object["tls"] as? String) ?? ""
        if tls == "tls" || tls == "reality" {
            var tlsOptions: [String: Any] = ["enabled": true]
            if let sni = object["sni"] as? String, !sni.isEmpty {
                tlsOptions["server_name"] = sni
            } else if let hostHeader = object["host"] as? String, !hostHeader.isEmpty {
                tlsOptions["server_name"] = hostHeader
            }
            if let alpn = object["alpn"] as? String, !alpn.isEmpty {
                tlsOptions["alpn"] = alpn.split(separator: ",").map(String.init)
            }
            if let insecure = object["verify_cert"] as? Bool, !insecure {
                tlsOptions["insecure"] = true
            }
            outbound["tls"] = tlsOptions
        }
        let network = (object["net"] as? String) ?? "tcp"
        switch network {
        case "ws":
            var transport: [String: Any] = ["type": "ws"]
            if let path = object["path"] as? String, !path.isEmpty {
                transport["path"] = path
            }
            if let hostHeader = object["host"] as? String, !hostHeader.isEmpty {
                transport["headers"] = ["Host": hostHeader]
            }
            outbound["transport"] = transport
        case "grpc":
            var transport: [String: Any] = ["type": "grpc"]
            if let path = object["path"] as? String, !path.isEmpty {
                transport["service_name"] = path
            }
            outbound["transport"] = transport
        case "h2", "http":
            var transport: [String: Any] = ["type": "http"]
            if let path = object["path"] as? String, !path.isEmpty {
                transport["path"] = path
            }
            if let hostHeader = object["host"] as? String, !hostHeader.isEmpty {
                transport["host"] = [hostHeader]
            }
            outbound["transport"] = transport
        default:
            break
        }
        return SubscriptionNode(tag: tag, name: name, type: "vmess", server: host, port: port, outboundJSON: try encode(outbound))
    }

    private static func parseVless(_ value: String, tags: inout Set<String>) throws -> SubscriptionNode? {
        guard let components = URLComponents(string: value), let host = components.host, let port = components.port, let uuid = components.user?.removingPercentEncoding, !uuid.isEmpty else {
            throw SubscriptionParseError.invalidURL(value)
        }
        let query = queryMap(components)
        let name = fragmentName(components) ?? "\(host):\(port)"
        let tag = uniqueTag(name, tags: &tags)
        var outbound: [String: Any] = [
            "type": "vless",
            "tag": tag,
            "server": host,
            "server_port": port,
            "uuid": uuid,
        ]
        if let flow = query["flow"], !flow.isEmpty {
            outbound["flow"] = flow
        }
        applyURITLS(&outbound, host: host, query: query, defaultEnabled: query["security"] == "tls" || query["security"] == "reality")
        applyURITransport(&outbound, query: query)
        return SubscriptionNode(tag: tag, name: name, type: "vless", server: host, port: port, outboundJSON: try encode(outbound))
    }

    private static func parseTrojan(_ value: String, tags: inout Set<String>) throws -> SubscriptionNode? {
        guard let components = URLComponents(string: value), let host = components.host, let port = components.port, let password = components.user?.removingPercentEncoding, !password.isEmpty else {
            throw SubscriptionParseError.invalidURL(value)
        }
        let query = queryMap(components)
        let name = fragmentName(components) ?? "\(host):\(port)"
        let tag = uniqueTag(name, tags: &tags)
        var outbound: [String: Any] = [
            "type": "trojan",
            "tag": tag,
            "server": host,
            "server_port": port,
            "password": password,
        ]
        applyURITLS(&outbound, host: host, query: query, defaultEnabled: true)
        applyURITransport(&outbound, query: query)
        return SubscriptionNode(tag: tag, name: name, type: "trojan", server: host, port: port, outboundJSON: try encode(outbound))
    }

    private static func parseHysteria2(_ value: String, tags: inout Set<String>) throws -> SubscriptionNode? {
        guard let components = URLComponents(string: value), let host = components.host, let port = components.port, let password = components.user?.removingPercentEncoding, !password.isEmpty else {
            throw SubscriptionParseError.invalidURL(value)
        }
        let query = queryMap(components)
        let name = fragmentName(components) ?? "\(host):\(port)"
        let tag = uniqueTag(name, tags: &tags)
        var outbound: [String: Any] = [
            "type": "hysteria2",
            "tag": tag,
            "server": host,
            "server_port": port,
            "password": password,
        ]
        var tls: [String: Any] = ["enabled": true]
        if let sni = query["sni"] ?? query["peer"], !sni.isEmpty {
            tls["server_name"] = sni
        }
        if query["insecure"] == "1" || query["insecure"] == "true" {
            tls["insecure"] = true
        }
        tls["alpn"] = ["h3"]
        outbound["tls"] = tls
        if let obfs = query["obfs"], !obfs.isEmpty {
            outbound["obfs"] = ["type": obfs, "password": query["obfs-password"] ?? ""]
        }
        return SubscriptionNode(tag: tag, name: name, type: "hysteria2", server: host, port: port, outboundJSON: try encode(outbound))
    }

    private static func parseTUIC(_ value: String, tags: inout Set<String>) throws -> SubscriptionNode? {
        guard let components = URLComponents(string: value), let host = components.host, let port = components.port else {
            throw SubscriptionParseError.invalidURL(value)
        }
        // Foundation splits userinfo into `user` and `password`; some clients still
        // percent-encode the whole `uuid:password` pair into `user`.
        var parts: [String]
        if let user = components.user?.removingPercentEncoding, let password = components.password?.removingPercentEncoding {
            parts = [user, password]
        } else if let user = components.user?.removingPercentEncoding {
            parts = user.split(separator: ":", maxSplits: 1).map(String.init)
        } else {
            throw SubscriptionParseError.invalidURL(value)
        }
        guard parts.count == 2 else { throw SubscriptionParseError.invalidURL(value) }
        let query = queryMap(components)
        let name = fragmentName(components) ?? "\(host):\(port)"
        let tag = uniqueTag(name, tags: &tags)
        var outbound: [String: Any] = [
            "type": "tuic",
            "tag": tag,
            "server": host,
            "server_port": port,
            "uuid": parts[0],
            "password": parts[1],
        ]
        if let congestion = query["congestion_control"] ?? query["congestion-controller"], !congestion.isEmpty {
            outbound["congestion_control"] = congestion
        }
        var tls: [String: Any] = ["enabled": true]
        if let sni = query["sni"], !sni.isEmpty {
            tls["server_name"] = sni
        }
        if query["insecure"] == "1" || query["insecure"] == "true" {
            tls["insecure"] = true
        }
        if let alpn = query["alpn"], !alpn.isEmpty {
            tls["alpn"] = alpn.split(separator: ",").map(String.init)
        }
        outbound["tls"] = tls
        return SubscriptionNode(tag: tag, name: name, type: "tuic", server: host, port: port, outboundJSON: try encode(outbound))
    }

    private static func parseSocks(_ value: String, tags: inout Set<String>) throws -> SubscriptionNode? {
        guard let components = URLComponents(string: value), let host = components.host, let port = components.port else {
            throw SubscriptionParseError.invalidURL(value)
        }
        var username: String?
        var password: String?
        if let user = components.user?.removingPercentEncoding {
            if let pass = components.password?.removingPercentEncoding {
                username = user
                password = pass
            } else if user.contains(":") {
                let parts = user.split(separator: ":", maxSplits: 1).map(String.init)
                username = parts[0]
                password = parts.count > 1 ? parts[1] : ""
            } else if let decoded = decodeBase64(user), decoded.contains(":") {
                let parts = decoded.split(separator: ":", maxSplits: 1).map(String.init)
                username = parts[0]
                password = parts.count > 1 ? parts[1] : ""
            }
        }
        let name = fragmentName(components) ?? "\(host):\(port)"
        let tag = uniqueTag(name, tags: &tags)
        var outbound: [String: Any] = [
            "type": "socks",
            "tag": tag,
            "server": host,
            "server_port": port,
            "version": "5",
        ]
        if let username {
            outbound["username"] = username
        }
        if let password {
            outbound["password"] = password
        }
        return SubscriptionNode(tag: tag, name: name, type: "socks", server: host, port: port, outboundJSON: try encode(outbound))
    }

    private static func parseHTTP(_ value: String, tags: inout Set<String>) throws -> SubscriptionNode? {
        guard let components = URLComponents(string: value), let host = components.host, let port = components.port else {
            throw SubscriptionParseError.invalidURL(value)
        }
        let name = fragmentName(components) ?? "\(host):\(port)"
        let tag = uniqueTag(name, tags: &tags)
        var outbound: [String: Any] = [
            "type": "http",
            "tag": tag,
            "server": host,
            "server_port": port,
        ]
        if let user = components.user?.removingPercentEncoding {
            outbound["username"] = user
            if let password = components.password?.removingPercentEncoding {
                outbound["password"] = password
            } else if let colon = user.firstIndex(of: ":") {
                outbound["username"] = String(user[..<colon])
                outbound["password"] = String(user[user.index(after: colon)...])
            }
        }
        if components.scheme?.lowercased() == "https" {
            outbound["tls"] = ["enabled": true, "server_name": host]
        }
        return SubscriptionNode(tag: tag, name: name, type: "http", server: host, port: port, outboundJSON: try encode(outbound))
    }

    private static func applyURITLS(_ outbound: inout [String: Any], host: String, query: [String: String], defaultEnabled: Bool) {
        let security = (query["security"] ?? "").lowercased()
        guard defaultEnabled || security == "tls" || security == "reality" else {
            return
        }
        var tls: [String: Any] = ["enabled": true]
        if let sni = query["sni"] ?? query["peer"], !sni.isEmpty {
            tls["server_name"] = sni
        } else {
            tls["server_name"] = host
        }
        if query["allowInsecure"] == "1" || query["insecure"] == "1" || query["allow_insecure"] == "1" {
            tls["insecure"] = true
        }
        if let alpn = query["alpn"], !alpn.isEmpty {
            tls["alpn"] = alpn.split(separator: ",").map(String.init)
        }
        if security == "reality" {
            var reality: [String: Any] = ["enabled": true]
            if let publicKey = query["pbk"], !publicKey.isEmpty {
                reality["public_key"] = publicKey
            }
            if let shortID = query["sid"], !shortID.isEmpty {
                reality["short_id"] = shortID
            }
            if let fingerprint = query["fp"], !fingerprint.isEmpty {
                tls["utls"] = ["enabled": true, "fingerprint": fingerprint]
            } else {
                // sing-box requires a uTLS fingerprint for REALITY.
                tls["utls"] = ["enabled": true, "fingerprint": "chrome"]
            }
            tls["reality"] = reality
        }
        outbound["tls"] = tls
    }

    private static func applyURITransport(_ outbound: inout [String: Any], query: [String: String]) {
        let network = (query["type"] ?? "tcp").lowercased()
        switch network {
        case "ws":
            var transport: [String: Any] = ["type": "ws"]
            if let path = query["path"], !path.isEmpty {
                transport["path"] = path
            }
            if let host = query["host"], !host.isEmpty {
                transport["headers"] = ["Host": host]
            }
            outbound["transport"] = transport
        case "grpc":
            var transport: [String: Any] = ["type": "grpc"]
            if let serviceName = query["serviceName"] ?? query["service_name"], !serviceName.isEmpty {
                transport["service_name"] = serviceName
            }
            outbound["transport"] = transport
        case "http", "h2":
            var transport: [String: Any] = ["type": "http"]
            if let path = query["path"], !path.isEmpty {
                transport["path"] = path
            }
            if let host = query["host"], !host.isEmpty {
                transport["host"] = [host]
            }
            outbound["transport"] = transport
        default:
            break
        }
    }

    private static func fragmentName(_ components: URLComponents) -> String? {
        guard let fragment = components.fragment, !fragment.isEmpty else { return nil }
        return fragment.removingPercentEncoding ?? fragment
    }

    private static func queryMap(_ components: URLComponents) -> [String: String] {
        var map: [String: String] = [:]
        for item in components.queryItems ?? [] {
            if let value = item.value {
                map[item.name] = value
            }
        }
        return map
    }

    private static func queryValue(_ query: String, _ name: String) -> String? {
        for pair in query.split(separator: "&") {
            let parts = pair.split(separator: "=", maxSplits: 1).map(String.init)
            guard parts.count == 2, parts[0] == name else { continue }
            return parts[1].removingPercentEncoding ?? parts[1]
        }
        return nil
    }

    private static func parseHostPort(_ value: String) -> (String, Int)? {
        if value.hasPrefix("[") {
            guard let close = value.firstIndex(of: "]") else { return nil }
            let host = String(value[value.index(after: value.startIndex)..<close])
            let rest = value[value.index(after: close)...]
            guard rest.hasPrefix(":") else { return nil }
            guard let port = Int(rest.dropFirst()) else { return nil }
            return (host, port)
        }
        guard let colon = value.lastIndex(of: ":") else { return nil }
        let host = String(value[..<colon])
        guard let port = Int(value[value.index(after: colon)...]) else { return nil }
        return (host, port)
    }

    private static func decodeBase64(_ value: String) -> String? {
        var text = value.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while text.count % 4 != 0 {
            text += "="
        }
        guard let data = Data(base64Encoded: text) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private static func percentDecode(_ value: String) -> String {
        value.removingPercentEncoding ?? value
    }

    private static func intValue(_ value: Any?) -> Int? {
        if let value = value as? Int {
            return value
        }
        if let value = value as? NSNumber {
            return value.intValue
        }
        if let value = value as? String {
            return Int(value)
        }
        return nil
    }

    private static func uniqueTag(_ name: String, tags: inout Set<String>) -> String {
        let base = name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "node" : name
        var candidate = base
        var index = 2
        while tags.contains(candidate) {
            candidate = "\(base) #\(index)"
            index += 1
        }
        tags.insert(candidate)
        return candidate
    }

    private static func encode(_ object: [String: Any]) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        return String(data: data, encoding: .utf8)!
    }
}
