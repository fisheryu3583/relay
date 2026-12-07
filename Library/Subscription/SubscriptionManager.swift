import Foundation
import Libbox
import Network

public enum SubscriptionManager {
    public static let selectorTag = SubscriptionConfigBuilder.proxyTag

    /// Subscription servers commonly use these status codes to reject a
    /// client's User-Agent rather than the URL itself. Retrying with another
    /// UA is safe for them; 5xx and transport errors are not retried.
    private static let retryableHTTPStatusCodes: Set<Int> = [400, 401, 403, 406]

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 25
        configuration.timeoutIntervalForResource = 45
        configuration.httpAdditionalHeaders = ["Accept": "*/*"]
        return URLSession(configuration: configuration)
    }()

    // MARK: - Paths and metadata

    public static func metadataPath(for profile: Profile) -> String {
        metadataPath(forPath: profile.path)
    }

    private static func metadataPath(forPath path: String) -> String {
        SubscriptionStorage.metadataPath(forProfilePath: path)
    }

    public static func isSubscription(_ profile: Profile) -> Bool {
        FileManager.default.fileExists(atPath: FilePath.sharedDirectory.appendingPathComponent(metadataPath(for: profile)).path)
    }

    public static func loadMetadata(for profile: Profile) throws -> SubscriptionMetadata? {
        let url = FilePath.sharedDirectory.appendingPathComponent(metadataPath(for: profile))
        guard FileManager.default.fileExists(atPath: url.path) else {
            return nil
        }
        let data = try Data(contentsOf: url)
        return try JSONDecoder().decode(SubscriptionMetadata.self, from: data)
    }

    private static func saveMetadata(_ metadata: SubscriptionMetadata, for profile: Profile) throws {
        let url = FilePath.sharedDirectory.appendingPathComponent(metadataPath(for: profile))
        let data = try JSONEncoder().encode(metadata)
        try data.write(to: url, options: .atomic)
    }

    /// Removes the generated config and sidecar for a subscription. Called
    /// before the profile row is deleted so stale files do not accumulate.
    public static func removeFiles(for profile: Profile) {
        guard profile.type == .remote else { return }
        let fileManager = FileManager.default
        let configURL = FilePath.sharedDirectory.appendingPathComponent(profile.path)
        let metadataURL = FilePath.sharedDirectory.appendingPathComponent(metadataPath(for: profile))
        try? fileManager.removeItem(at: configURL)
        try? fileManager.removeItem(at: metadataURL)
    }

    /// Deletes a subscription profile. ProfileManager refuses to remove the
    /// profile that the connected tunnel is using.
    public static func delete(profile: Profile) async throws {
        try await ProfileManager.delete(profile)
    }

    // MARK: - Create / update

    public static func create(
        name: String,
        url: String,
        userAgent: String,
        autoUpdate: Bool,
        autoUpdateInterval: Int32
    ) async throws -> Profile {
        try await create(
            name: name,
            url: url,
            userAgent: userAgent,
            autoUpdate: autoUpdate,
            autoUpdateInterval: autoUpdateInterval,
            recordConfigDiagnostics: true
        )
    }

    static func create(
        name: String,
        url: String,
        userAgent: String,
        autoUpdate: Bool,
        autoUpdateInterval: Int32,
        recordConfigDiagnostics: Bool
    ) async throws -> Profile {
        let nextID = try await ProfileManager.nextID()
        let path = "configs/config_\(nextID).json"
        let normalizedURL = normalizeURLInput(url)
        let (content, headers) = try await download(url: normalizedURL, userAgent: userAgent)
        let parsed = try SubscriptionParser.parse(content)
        let mode = RouteModeStore.appGroup.load()
        let ruleSetPayloads = await fetchRuleSetPayloads(parsed, userAgent: userAgent)
        let normalized = normalize(parsed.nodes)
        logSkippedNodes(normalized)
        guard !normalized.nodes.isEmpty else {
            if normalized.allNodesAreInfo {
                throw SubscriptionParseError.allNodesAreInfo
            }
            if normalized.allNodesSkippedForPlugin {
                throw SubscriptionParseError.allNodesRequirePlugin
            }
            throw SubscriptionParseError.noSupportedNodes
        }
        var nodes = normalized.nodes
        let result: SubscriptionConfigBuilder.BuildResult
        do {
            result = try SubscriptionConfigBuilder.build(
                nodes: nodes,
                groups: parsed.clashGroups,
                clashRules: parsed.clashRules,
                nativeConfig: parsed.nativeConfig,
                mode: mode,
                ruleSetPayloads: ruleSetPayloads
            )
        } catch let error as SubscriptionParseError {
            if recordConfigDiagnostics, case let .invalidConfig(detail) = error {
                recordConfigValidationFailure(detail, userAgent: userAgent, nodes: nodes)
            }
            throw error
        }
        nodes = apply(result.selectedTag, to: nodes)
        try await writeConfig(result.configJSON, path: path)
        let metadata = SubscriptionMetadata(
            userAgent: userAgent,
            format: parsed.format,
            nodes: nodes,
            selectedNodeTag: result.selectedTag,
            traffic: parseTraffic(headers),
            updatedAt: .now,
            lastError: nil,
            groupCount: result.groupCount,
            ruleCount: result.ruleCount,
            baseRouteJSON: result.baseRouteJSON,
            routeMode: result.routeMode.rawValue,
            skippedRules: result.skippedRules,
            skippedPluginNodeCount: normalized.skippedPluginNodeCount,
            skippedInfoNodeCount: normalized.skippedInfoNodeCount
        )
        logSkippedRules(result.skippedRules, profileName: name)
        try saveMetadata(metadata, forPath: path)
        let uniqueName = try await ProfileManager.uniqueName(name)
        let profile = Profile(
            name: uniqueName,
            type: .remote,
            path: path,
            remoteURL: normalizedURL,
            autoUpdate: autoUpdate,
            autoUpdateInterval: autoUpdateInterval,
            lastUpdated: .now
        )
        try await ProfileManager.create(profile)
        return profile
    }

    /// Creates a subscription, retrying with alternate User-Agents when the
    /// server rejects the current one (HTTP 400/401/403/406) or returns a
    /// format/config the first UA could not use. Transport errors, timeouts,
    /// and 5xx responses are not retried because changing the UA cannot fix
    /// them.
    ///
    /// A config or parse error from an earlier UA is more actionable than a
    /// later UA's HTTP rejection, so it wins when every attempt fails.
    public static func createWithFallback(
        name: String,
        url: String,
        userAgents: [String],
        autoUpdate: Bool,
        autoUpdateInterval: Int32
    ) async throws -> Profile {
        clearImportDiagnostics()
        var firstConfigError: SubscriptionParseError?
        var firstParseError: SubscriptionParseError?
        var lastHTTPError: NSError?
        var didRecordConfigFailure = false
        for userAgent in userAgents where !userAgent.isEmpty {
            do {
                return try await create(
                    name: name,
                    url: url,
                    userAgent: userAgent,
                    autoUpdate: autoUpdate,
                    autoUpdateInterval: autoUpdateInterval,
                    recordConfigDiagnostics: !didRecordConfigFailure
                )
            } catch let error as SubscriptionParseError {
                if case .invalidConfig = error {
                    if firstConfigError == nil {
                        firstConfigError = error
                    }
                    didRecordConfigFailure = true
                } else if firstParseError == nil {
                    firstParseError = error
                }
                continue
            } catch let error where isRetryableHTTPError(error) {
                lastHTTPError = error as NSError
                continue
            } catch {
                throw error
            }
        }
        if let firstConfigError {
            throw firstConfigError
        }
        if let firstParseError {
            throw firstParseError
        }
        if let lastHTTPError {
            throw lastHTTPError
        }
        throw SubscriptionParseError.unsupported
    }

    private static func isRetryableHTTPError(_ error: Error) -> Bool {
        let nsError = error as NSError
        return nsError.domain == "SubscriptionManager" && retryableHTTPStatusCodes.contains(nsError.code)
    }

    /// Returns true when the generated config changed.
    @discardableResult
    public static func update(profile: Profile) async throws -> Bool {
        guard profile.type == .remote, let remoteURL = profile.remoteURL else {
            return false
        }
        let previousMetadata = (try? loadMetadata(for: profile)) ?? nil
        let previousConfig = try? await profile.readAsync()
        let userAgent = previousMetadata?.userAgent ?? defaultUserAgent
        do {
            let (content, headers) = try await download(url: normalizeURLInput(remoteURL), userAgent: userAgent)
            let parsed = try SubscriptionParser.parse(content)
            let mode = RouteModeStore.appGroup.load()
            let ruleSetPayloads = await fetchRuleSetPayloads(parsed, userAgent: userAgent)
            let normalized = normalize(parsed.nodes)
            logSkippedNodes(normalized)
            guard !normalized.nodes.isEmpty else {
                if normalized.allNodesAreInfo {
                    throw SubscriptionParseError.allNodesAreInfo
                }
                if normalized.allNodesSkippedForPlugin {
                    throw SubscriptionParseError.allNodesRequirePlugin
                }
                throw SubscriptionParseError.noSupportedNodes
            }
            var nodes = normalized.nodes
            let selected = previousMetadata?.selectedNodeTag
            let result = try SubscriptionConfigBuilder.build(
                nodes: nodes,
                groups: parsed.clashGroups,
                clashRules: parsed.clashRules,
                nativeConfig: parsed.nativeConfig,
                selectedTag: selected,
                mode: mode,
                ruleSetPayloads: ruleSetPayloads
            )
            nodes = apply(result.selectedTag, to: nodes)
            try await writeConfig(result.configJSON, path: profile.path)
            let metadata = SubscriptionMetadata(
                userAgent: userAgent,
                format: parsed.format,
                nodes: nodes,
                selectedNodeTag: result.selectedTag,
                traffic: parseTraffic(headers),
                updatedAt: .now,
                lastError: nil,
                groupCount: result.groupCount,
                ruleCount: result.ruleCount,
                baseRouteJSON: result.baseRouteJSON,
                routeMode: result.routeMode.rawValue,
                skippedRules: result.skippedRules,
                skippedPluginNodeCount: normalized.skippedPluginNodeCount,
                skippedInfoNodeCount: normalized.skippedInfoNodeCount
            )
            logSkippedRules(result.skippedRules, profileName: profile.name)
            try saveMetadata(metadata, for: profile)
            try await ProfileManager.updateLastUpdated(profile.mustID, .now)
            return previousConfig != result.configJSON
        } catch {
            // Keep the last good config. Only record a redacted error in metadata.
            if var metadata = previousMetadata {
                metadata.lastError = redact(error.localizedDescription)
                try? saveMetadata(metadata, for: profile)
            }
            throw error
        }
    }

    public static func setSelectedNode(profile: Profile, nodeTag: String) async throws {
        var metadata = try loadMetadata(for: profile) ?? SubscriptionMetadata(
            userAgent: defaultUserAgent,
            format: .singBox,
            nodes: [],
            selectedNodeTag: nil
        )
        guard metadata.nodes.contains(where: { $0.tag == nodeTag }) else {
            return
        }
        let config = try await profile.readAsync()
        guard let json = SubscriptionConfigBuilder.settingSelectorDefault(in: config, to: nodeTag) else {
            return
        }
        try await profile.writeAsync(json)
        metadata.selectedNodeTag = nodeTag
        metadata.lastError = nil
        try saveMetadata(metadata, for: profile)
        guard await SharedPreferences.selectedProfileID.get() == profile.id else {
            return
        }
        if let extensionProfile = try? await ExtensionProfile.load(), await extensionProfile.status.isConnectedStrict {
            do {
                try await extensionProfile.reloadService()
            } catch {
                NSLog("[M4] node selection saved but tunnel reload failed: %@", redact(error.localizedDescription))
            }
        }
    }

    public static func refreshMetadataNodes(for profile: Profile, nodes: [SubscriptionNode]) throws {
        guard var metadata = try loadMetadata(for: profile) else { return }
        metadata.nodes = nodes
        if let selected = metadata.selectedNodeTag, !nodes.contains(where: { $0.tag == selected }) {
            metadata.selectedNodeTag = nodes.first?.tag
        }
        try saveMetadata(metadata, for: profile)
    }

    // MARK: - Route mode

    /// Applies the global route mode to an existing subscription config without
    /// downloading anything. Node outbounds and the selector default are kept.
    public static func setRouteMode(profile: Profile, mode: RouteMode) async throws {
        guard profile.type == .remote else { return }
        guard var metadata = try loadMetadata(for: profile) else { return }
        let config = try await profile.readAsync()
        guard var root = try JSONSerialization.jsonObject(with: Data(config.utf8)) as? [String: Any] else {
            throw SubscriptionParseError.invalidJSON("Profile config is not a JSON object")
        }
        let baseRoute: [String: Any]
        if let baseRouteJSON = metadata.baseRouteJSON,
           let data = baseRouteJSON.data(using: .utf8),
           let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        {
            baseRoute = object
        } else if let currentRoute = root["route"] as? [String: Any] {
            // M1 sidecars do not have baseRouteJSON yet. M1 always generated
            // Config-mode routes, so the current route is the base route.
            baseRoute = currentRoute
        } else {
            baseRoute = [
                "rules": [[String: Any]](),
                "final": selectorTag,
                "auto_detect_interface": true,
            ]
        }

        var updatedBaseRoute = baseRoute
        updatedBaseRoute["default_domain_resolver"] = SubscriptionConfigBuilder.localDNSTag
        let route = mode.apply(
            baseRoute: updatedBaseRoute,
            proxyTag: selectorTag,
            directTag: SubscriptionConfigBuilder.directTag
        )
        root["dns"] = SubscriptionConfigBuilder.dnsConfiguration(mode: mode)
        root["inbounds"] = [SubscriptionConfigBuilder.tunInbound]
        root["route"] = route
        let data = try JSONSerialization.data(withJSONObject: root, options: [.sortedKeys])
        guard let json = String(data: data, encoding: .utf8) else {
            throw SubscriptionParseError.invalidJSON("Failed to encode profile config")
        }
        var error: NSError?
        LibboxCheckConfig(json, &error)
        if let error {
            throw error
        }
        try await profile.writeAsync(json)
        metadata.baseRouteJSON = try SubscriptionConfigBuilder.encode(updatedBaseRoute)
        metadata.routeMode = mode.rawValue
        metadata.ruleCount = (route["rules"] as? [Any])?.count ?? 0
        metadata.lastError = nil
        try saveMetadata(metadata, for: profile)
        try await profile.onProfileUpdated()
    }

    /// Ensures the selected profile's config matches the persisted global mode.
    /// Safe to call before start; it never downloads the subscription.
    public static func syncRouteMode(profile: Profile) async throws {
        guard profile.type == .remote, isSubscription(profile) else { return }
        guard let metadata = try loadMetadata(for: profile) else { return }
        let mode = RouteModeStore.appGroup.load()
        let config = try? await profile.readAsync()
        let hasTun = config.map { SubscriptionConfigBuilder.hasTunInbound(configJSON: $0) } ?? false
        if metadata.routeMode == mode.rawValue, metadata.baseRouteJSON != nil, hasTun {
            return
        }
        try await setRouteMode(profile: profile, mode: mode)
    }

    /// Called before starting the tunnel so whichever profile is selected uses
    /// the current global route mode.
    public static func syncSelectedProfileRouteMode() async {
        let profileID = await SharedPreferences.selectedProfileID.get()
        guard profileID > 0, let profile = try? await ProfileManager.get(profileID)
        else {
            return
        }
        do {
            try await syncRouteMode(profile: profile)
        } catch {
            NSLog("[M2] sync route mode before start failed: %@", redact(error.localizedDescription))
        }
    }

    // MARK: - Rule providers

    private static func fetchRuleSetPayloads(_ parsed: ParsedSubscription, userAgent: String) async -> [String: ClashRuleSetPayload] {
        guard !parsed.ruleProviders.isEmpty else { return [:] }
        var names = Set<String>()
        for rule in parsed.clashRules {
            let parts = rule.split(separator: ",", omittingEmptySubsequences: false)
                .map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count >= 2, parts[0].uppercased() == "RULE-SET" else { continue }
            names.insert(parts[1])
        }
        guard !names.isEmpty else { return [:] }
        var result: [String: ClashRuleSetPayload] = [:]
        for name in names.sorted() {
            guard let provider = parsed.ruleProviders[name] else { continue }
            let behavior = (provider.behavior ?? "").lowercased()
            guard behavior == "domain" || behavior == "ipcidr" else { continue }
            guard let providerURL = provider.url, !providerURL.isEmpty else { continue }
            do {
                let (content, _) = try await download(url: providerURL, userAgent: userAgent)
                if let payload = RuleSetProvider.parsePayload(content, behavior: behavior), !payload.isEmpty {
                    result[name] = payload
                }
            } catch {
                NSLog("[M2] rule provider %@ skipped: %@", name, redact(error.localizedDescription))
            }
        }
        return result
    }

    private static func logSkippedRules(_ rules: [String], profileName: String) {
        guard !rules.isEmpty else { return }
        NSLog("[M2] %@: skipped %d Clash rules", profileName, rules.count)
        for rule in rules.prefix(20) {
            NSLog("[M2] skipped rule: %@", redact(rule))
        }
    }


    // MARK: - Latency

    public static func tcpLatency(host: String, port: Int, timeout: TimeInterval = 4) async -> Int? {
        guard let nwPort = NWEndpoint.Port(rawValue: UInt16(clamping: port)) else {
            return nil
        }
        return await withCheckedContinuation { continuation in
            let once = ResumeOnce(continuation)
            let queue = DispatchQueue(label: "io.nekohasekai.sfibox.subscription-latency")
            let connection = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: .tcp)
            let startedAt = DispatchTime.now().uptimeNanoseconds
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    let elapsed = DispatchTime.now().uptimeNanoseconds - startedAt
                    once.resume(Int(elapsed / 1_000_000))
                    connection.cancel()
                case .failed, .cancelled:
                    once.resume(nil)
                default:
                    break
                }
            }
            connection.start(queue: queue)
            queue.asyncAfter(deadline: .now() + timeout) {
                once.resume(nil)
                connection.cancel()
            }
        }
    }

    // MARK: - Download

    private static func download(url: String, userAgent: String) async throws -> (String, [AnyHashable: Any]) {
        let normalizedURL = normalizeURLInput(url)
        guard !normalizedURL.isEmpty, let parsedURL = URL(string: normalizedURL) else {
            throw SubscriptionParseError.invalidURL(redactedHost(normalizedURL))
        }
        try validate(url: parsedURL)
        var request = URLRequest(url: parsedURL)
        request.httpMethod = "GET"
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("*/*", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw SubscriptionParseError.invalidURL(redactedHost(normalizedURL))
        }
        // A redirect may have left HTTPS or the original host; reject it before
        // the body is parsed and persisted.
        try validate(url: httpResponse.url ?? parsedURL)
        guard (200 ..< 300).contains(httpResponse.statusCode) else {
            throw NSError(domain: "SubscriptionManager", code: httpResponse.statusCode, userInfo: [
                NSLocalizedDescriptionKey: String(localized: "Subscription server returned HTTP \(httpResponse.statusCode)"),
            ])
        }
        guard data.count <= 8 * 1024 * 1024 else {
            throw NSError(domain: "SubscriptionManager", code: -2, userInfo: [
                NSLocalizedDescriptionKey: String(localized: "Subscription response is larger than 8 MB"),
            ])
        }
        guard let content = String(data: data, encoding: .utf8) else {
            throw NSError(domain: "SubscriptionManager", code: -1, userInfo: [
                NSLocalizedDescriptionKey: String(localized: "Subscription response is not UTF-8 text"),
            ])
        }
        return (content, httpResponse.allHeaderFields)
    }

    private static func validate(url: URL) throws {
        guard let scheme = url.scheme?.lowercased(), let host = url.host?.lowercased() else {
            throw SubscriptionParseError.invalidURL(redactedHost(url.absoluteString))
        }
        if scheme == "https" {
            return
        }
        guard scheme == "http", isLocalHost(host) else {
            throw SubscriptionParseError.invalidURL("Only HTTPS subscriptions are allowed (HTTP is allowed for local test hosts)")
        }
    }

    private static func isLocalHost(_ host: String) -> Bool {
        if host == "localhost" || host == "127.0.0.1" || host == "::1" {
            return true
        }
        if host.hasSuffix(".local") {
            return true
        }
        let parts = host.split(separator: ".").compactMap { Int($0) }
        guard parts.count == 4 else { return false }
        if parts[0] == 10 || parts[0] == 127 {
            return true
        }
        if parts[0] == 192 && parts[1] == 168 {
            return true
        }
        if parts[0] == 172 && (16 ... 31).contains(parts[1]) {
            return true
        }
        if parts[0] == 169 && parts[1] == 254 {
            return true
        }
        return false
    }

    // MARK: - Helpers

    private static func clearImportDiagnostics() {
        for relativePath in ["m4-last-import-error.txt", "Library/m4-last-import-error.txt"] {
            let url = FilePath.sharedDirectory.appendingPathComponent(relativePath)
            try? FileManager.default.removeItem(at: url)
        }
    }

    /// Writes a config-validation failure for post-install diagnosis. Both the
    /// App Group root (backward compatible) and Library/ (readable by
    /// devicectl) receive the same overwritten text. Only the sanitized detail
    /// is persisted; the generated config and credentials are never written.
    private static func recordConfigValidationFailure(_ detail: String, userAgent: String, nodes: [SubscriptionNode]) {
        let sanitized = sanitizedConfigErrorDetail(detail, nodes: nodes)
        let content = """
        date: \(Date().ISO8601Format())
        user-agent: \(userAgent)
        detail: \(sanitized)
        """
        let fileManager = FileManager.default
        for relativePath in ["m4-last-import-error.txt", "Library/m4-last-import-error.txt"] {
            let url = FilePath.sharedDirectory.appendingPathComponent(relativePath)
            do {
                try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try content.write(to: url, atomically: true, encoding: .utf8)
            } catch {
                NSLog("[M4] failed to write import diagnostic: %@", redact(error.localizedDescription))
            }
        }
    }

    /// Sanitizes free-form diagnostic text before it is written to the App
    /// Group. Removes URLs, credential fields, and actual node secret values.
    public static func sanitizedDiagnostic(_ value: String, nodes: [SubscriptionNode]) -> String {
        sanitizedConfigErrorDetail(value, nodes: nodes)
    }

    private static func sanitizedConfigErrorDetail(_ detail: String, nodes: [SubscriptionNode]) -> String {
        var value = redact(detail)
        let patterns: [(String, String)] = [
            (
                "(?i)(\"(?:password|passwd|pwd|uuid|auth|auth_str|auth-str|token|secret|psk|private[_-]key|obfs[_-]password)\"\\s*:\\s*\")[^\"]*(\")",
                "$1<redacted>$2"
            ),
            (
                "(?i)((?:password|passwd|pwd|uuid|auth|auth_str|auth-str|token|secret|psk|private[_-]key|obfs[_-]password)\\s*[=:]\\s*)[^\\s,;\\\"']+",
                "$1<redacted>"
            ),
            (
                "(?i)(\\b(?:ss|vmess|vless|trojan|hysteria2|hy2|tuic)://)[^\\s\\\"']+",
                "$1<redacted>"
            ),
        ]
        for (pattern, template) in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            let range = NSRange(value.startIndex..., in: value)
            value = regex.stringByReplacingMatches(in: value, options: [], range: range, withTemplate: template)
        }
        // The generated config is never written. As a second guard, remove the
        // actual credential values from node outbounds if an error echoes one
        // without its key. Short values are skipped to avoid mangling text.
        for secret in nodeSecrets(nodes) where secret.count >= 4 {
            value = value.replacingOccurrences(of: secret, with: "<redacted>", options: .caseInsensitive)
        }
        return value
    }

    private static func nodeSecrets(_ nodes: [SubscriptionNode]) -> [String] {
        let secretKeys: Set<String> = [
            "password", "passwd", "pwd", "uuid", "auth", "auth_str", "auth-str",
            "token", "secret", "psk", "private_key", "private-key", "obfs-password", "obfs_password",
        ]
        var secrets = Set<String>()
        for node in nodes {
            guard let data = node.outboundJSON.data(using: .utf8),
                  let object = try? JSONSerialization.jsonObject(with: data)
            else {
                continue
            }
            collectSecrets(from: object, keys: secretKeys, into: &secrets)
        }
        return secrets.sorted { $0.count > $1.count }
    }

    private static func collectSecrets(from value: Any, keys: Set<String>, into secrets: inout Set<String>) {
        if let object = value as? [String: Any] {
            for (key, child) in object {
                if keys.contains(key.lowercased()), let string = child as? String, !string.isEmpty {
                    secrets.insert(string)
                }
                collectSecrets(from: child, keys: keys, into: &secrets)
            }
        } else if let array = value as? [Any] {
            for child in array {
                collectSecrets(from: child, keys: keys, into: &secrets)
            }
        }
    }

    /// Removes whitespace, line breaks, and invisible formatting characters
    /// that clipboard copies often leave at either end of a subscription URL.
    public static func normalizeURLInput(_ raw: String) -> String {
        var trimSet = CharacterSet.whitespacesAndNewlines
        trimSet.formUnion(CharacterSet(charactersIn: "\u{00AD}\u{061C}\u{180E}\u{200B}\u{200C}\u{200D}\u{200E}\u{200F}\u{202A}\u{202B}\u{202C}\u{202D}\u{202E}\u{2060}\u{2061}\u{2062}\u{2063}\u{2064}\u{2066}\u{2067}\u{2068}\u{2069}\u{FEFF}"))
        return raw.trimmingCharacters(in: trimSet)
    }

    public static var defaultUserAgent: String {
        "Cairnet \(LibboxVersion())"
    }

    private static func writeConfig(_ content: String, path: String) async throws {
        try await BlockingIO.run {
            let url = FilePath.sharedDirectory.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try content.write(to: url, atomically: true, encoding: .utf8)
        }
    }

    private static func saveMetadata(_ metadata: SubscriptionMetadata, forPath path: String) throws {
        let url = FilePath.sharedDirectory.appendingPathComponent(metadataPath(forPath: path))
        let data = try JSONEncoder().encode(metadata)
        try data.write(to: url, options: .atomic)
    }

    private static func apply(_ selectedTag: String, to nodes: [SubscriptionNode]) -> [SubscriptionNode] {
        nodes.map { node in
            var node = node
            if node.tag == selectedTag {
                node.latencyMs = nil
            }
            return node
        }
    }

    private struct NormalizedNodes {
        var nodes: [SubscriptionNode]
        var skippedPluginNodeCount: Int
        var skippedPlugins: [String]
        var skippedInfoNodeCount: Int
        var skippedInfoNames: [String]

        var allNodesSkippedForPlugin: Bool {
            nodes.isEmpty && skippedPluginNodeCount > 0 && skippedInfoNodeCount == 0
        }

        var allNodesAreInfo: Bool {
            nodes.isEmpty && skippedInfoNodeCount > 0 && skippedPluginNodeCount == 0
        }
    }

    private static func normalize(_ nodes: [SubscriptionNode]) -> NormalizedNodes {
        let filtered = SubscriptionNodeFilter.filter(nodes)
        let reserved = Set([selectorTag, SubscriptionConfigBuilder.directTag, "block"])
        var used = Set<String>()
        var kept: [SubscriptionNode] = []
        for var node in filtered.nodes {
            var tag = node.tag
            if reserved.contains(tag) || used.contains(tag) {
                var candidate = "\(tag) (node)"
                var index = 2
                while reserved.contains(candidate) || used.contains(candidate) {
                    candidate = "\(tag) (node \(index))"
                    index += 1
                }
                tag = candidate
            }
            used.insert(tag)
            if tag != node.tag {
                if let data = node.outboundJSON.data(using: .utf8),
                   let object = try? JSONSerialization.jsonObject(with: data),
                   var outbound = object as? [String: Any]
                {
                    outbound["tag"] = tag
                    if let encoded = try? JSONSerialization.data(withJSONObject: outbound, options: [.sortedKeys]) {
                        node.outboundJSON = String(data: encoded, encoding: .utf8) ?? node.outboundJSON
                    }
                }
                node.tag = tag
            }
            kept.append(node)
        }
        return NormalizedNodes(
            nodes: kept,
            skippedPluginNodeCount: filtered.skippedPluginNodeCount,
            skippedPlugins: filtered.skippedPlugins,
            skippedInfoNodeCount: filtered.skippedInfoNodeCount,
            skippedInfoNames: filtered.skippedInfoNames
        )
    }

    private static func logSkippedNodes(_ normalized: NormalizedNodes) {
        if normalized.skippedInfoNodeCount > 0 {
            NSLog(
                "[M4] skipped %d info node(s): %@",
                normalized.skippedInfoNodeCount,
                normalized.skippedInfoNames.joined(separator: ", ")
            )
        }
        if normalized.skippedPluginNodeCount > 0 {
            NSLog(
                "[M4] skipped %d node(s) requiring an unsupported plugin: %@",
                normalized.skippedPluginNodeCount,
                normalized.skippedPlugins.joined(separator: ", ")
            )
        }
    }

    private static func parseTraffic(_ headers: [AnyHashable: Any]) -> SubscriptionTraffic? {
        var value: String?
        for (key, headerValue) in headers {
            if let key = key as? String, key.lowercased() == "subscription-userinfo", let headerValue = headerValue as? String {
                value = headerValue
                break
            }
        }
        guard let value else { return nil }
        var upload: Int64 = 0
        var download: Int64 = 0
        var total: Int64 = 0
        var expire: Date?
        for item in value.split(separator: ";") {
            let pair = item.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard pair.count == 2 else { continue }
            switch pair[0].lowercased() {
            case "upload":
                upload = Int64(pair[1]) ?? 0
            case "download":
                download = Int64(pair[1]) ?? 0
            case "total":
                total = Int64(pair[1]) ?? 0
            case "expire":
                if let timestamp = TimeInterval(pair[1]), timestamp > 0 {
                    expire = Date(timeIntervalSince1970: timestamp)
                }
            default:
                break
            }
        }
        let traffic = SubscriptionTraffic(upload: upload, download: download, total: total, expire: expire)
        return traffic.isEmpty ? nil : traffic
    }

    public static func redactedHost(_ value: String) -> String {
        guard let url = URL(string: value), let host = url.host else {
            return "<invalid URL>"
        }
        return "\(url.scheme ?? "?")://\(host)"
    }

    public static func redact(_ value: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: "(https?://)[^\\s]+", options: [.caseInsensitive]) else {
            return value
        }
        let range = NSRange(value.startIndex..., in: value)
        return regex.stringByReplacingMatches(in: value, options: [], range: range, withTemplate: "$1<redacted>")
    }
}

private final class ResumeOnce {
    private let lock = NSLock()
    private var resumed = false
    private let continuation: CheckedContinuation<Int?, Never>

    init(_ continuation: CheckedContinuation<Int?, Never>) {
        self.continuation = continuation
    }

    func resume(_ value: Int?) {
        lock.lock()
        guard !resumed else {
            lock.unlock()
            return
        }
        resumed = true
        lock.unlock()
        continuation.resume(returning: value)
    }
}
