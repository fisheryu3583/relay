#if os(iOS)
    import Foundation
    import Library
    import Perception

    struct M4SelfTestProbeResult: Equatable {
        enum Outcome: Equatable {
            case success(statusCode: Int, latencyMilliseconds: Int)
            case failure(String)
        }

        let target: String
        let outcome: Outcome

        var succeeded: Bool {
            if case .success = outcome {
                return true
            }
            return false
        }

        var displayText: String {
            switch outcome {
            case let .success(statusCode, latencyMilliseconds):
                return "通过 · HTTP \(statusCode) · \(latencyMilliseconds) ms"
            case let .failure(message):
                return "失败 · \(message)"
            }
        }
    }

    struct M4SelfTestExitIPResult: Equatable {
        let ip: String?
        let error: String?
        let latencyMilliseconds: Int

        var succeeded: Bool {
            ip != nil
        }

        var displayText: String {
            if let ip {
                return "出口 IP：\(ip) · \(latencyMilliseconds) ms"
            }
            return "失败 · \(error ?? "未知错误")"
        }
    }

    enum M4SelfTestConclusion: Equatable {
        case bothSucceeded
        case bothFailed
        case domainFailedIPWorked
        case domainWorkedIPFailed

        var title: String {
            switch self {
            case .bothSucceeded:
                return "外网正常"
            case .bothFailed:
                return "代理路径/路由异常"
            case .domainFailedIPWorked:
                return "DNS 异常"
            case .domainWorkedIPFailed:
                return "IP 直连异常"
            }
        }

        var detail: String {
            switch self {
            case .bothSucceeded:
                return "域名和 IP 都通过；如果 App 仍无法访问，可能是目标站点或应用层问题。"
            case .bothFailed:
                return "域名和 IP 都失败；优先检查节点、路由规则和 TUN。"
            case .domainFailedIPWorked:
                return "IP 可达但域名失败；优先检查 DNS / DoH。"
            case .domainWorkedIPFailed:
                return "域名可达但纯 IP 失败；可能是目标限制或路由。"
            }
        }

        var isSuccess: Bool {
            self == .bothSucceeded
        }
    }

    @MainActor
    @Perceptible
    final class M4TunnelSelfTestModel {
        static let domainTarget = "https://www.gstatic.com/generate_204"
        static let ipTarget = "https://1.1.1.1/cdn-cgi/trace"
        static let exitIPTarget = "https://api.ip.sb/ip"

        var isRunning = false
        var domainResult: M4SelfTestProbeResult?
        var ipResult: M4SelfTestProbeResult?
        var exitIPResult: M4SelfTestExitIPResult?
        var lastRun: Date?
        var diagnosticPath = "Library/m4-tunnel-log.txt"
        var diagnosticError: String?

        var conclusion: M4SelfTestConclusion? {
            guard let domainResult, let ipResult else { return nil }
            return Self.conclusion(domainSucceeded: domainResult.succeeded, ipSucceeded: ipResult.succeeded)
        }

        func run(profile: Profile?, metadata: SubscriptionMetadata?, environments: ExtensionEnvironments) async {
            guard !isRunning else { return }
            isRunning = true
            diagnosticError = nil
            defer { isRunning = false }

            // Give the tunnel a moment to finish installing routes after the
            // system reports the connection as established.
            try? await Task.sleep(nanoseconds: 300_000_000)

            guard let domainURL = URL(string: Self.domainTarget),
                  let ipURL = URL(string: Self.ipTarget),
                  let exitIPURL = URL(string: Self.exitIPTarget)
            else {
                return
            }
            async let domain = Self.probe(target: Self.domainTarget, url: domainURL)
            async let ip = Self.probe(target: Self.ipTarget, url: ipURL)
            async let exitIP = Self.probeExitIP(url: exitIPURL)
            let (domainResult, ipResult, exitIPResult) = await (domain, ip, exitIP)
            self.domainResult = domainResult
            self.ipResult = ipResult
            self.exitIPResult = exitIPResult
            lastRun = Date()

            let logs = environments.commandClient.logBuffer.entries.suffix(200).map(\.message)
            await writeDiagnostic(
                profile: profile,
                metadata: metadata,
                domain: domainResult,
                ip: ipResult,
                exitIP: exitIPResult,
                logs: logs
            )
        }

        private nonisolated static func probe(target: String, url: URL) async -> M4SelfTestProbeResult {
            let start = Date()
            var request = URLRequest(url: url)
            request.httpMethod = "GET"
            request.timeoutInterval = 10
            request.cachePolicy = .reloadIgnoringLocalCacheData
            do {
                let (_, response) = try await URLSession.shared.data(for: request)
                let latency = max(0, Int(Date().timeIntervalSince(start) * 1000))
                guard let http = response as? HTTPURLResponse else {
                    return M4SelfTestProbeResult(target: target, outcome: .failure("非 HTTP 响应"))
                }
                guard (200 ..< 400).contains(http.statusCode) else {
                    return M4SelfTestProbeResult(
                        target: target,
                        outcome: .failure("HTTP \(http.statusCode)")
                    )
                }
                return M4SelfTestProbeResult(
                    target: target,
                    outcome: .success(statusCode: http.statusCode, latencyMilliseconds: latency)
                )
            } catch {
                return M4SelfTestProbeResult(target: target, outcome: .failure(errorSummary(error)))
            }
        }

        private nonisolated static func probeExitIP(url: URL) async -> M4SelfTestExitIPResult {
            let start = Date()
            var request = URLRequest(url: url)
            request.httpMethod = "GET"
            request.timeoutInterval = 10
            request.cachePolicy = .reloadIgnoringLocalCacheData
            do {
                let (data, response) = try await URLSession.shared.data(for: request)
                let latency = max(0, Int(Date().timeIntervalSince(start) * 1000))
                guard let http = response as? HTTPURLResponse else {
                    return M4SelfTestExitIPResult(ip: nil, error: "非 HTTP 响应", latencyMilliseconds: latency)
                }
                guard (200 ..< 400).contains(http.statusCode) else {
                    return M4SelfTestExitIPResult(ip: nil, error: "HTTP \(http.statusCode)", latencyMilliseconds: latency)
                }
                let body = String(data: data, encoding: .utf8)?
                    .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                guard !body.isEmpty, body.count <= 64,
                      body.range(of: #"^[0-9a-fA-F:.]+$"#, options: .regularExpression) != nil
                else {
                    return M4SelfTestExitIPResult(ip: nil, error: "响应不是 IP", latencyMilliseconds: latency)
                }
                return M4SelfTestExitIPResult(ip: body, error: nil, latencyMilliseconds: latency)
            } catch {
                return M4SelfTestExitIPResult(
                    ip: nil,
                    error: errorSummary(error),
                    latencyMilliseconds: max(0, Int(Date().timeIntervalSince(start) * 1000))
                )
            }
        }

        private nonisolated static func errorSummary(_ error: Error) -> String {
            if let urlError = error as? URLError {
                switch urlError.code {
                case .timedOut:
                    return "超时"
                case .cannotFindHost:
                    return "DNS 解析失败"
                case .cannotConnectToHost:
                    return "无法连接"
                case .networkConnectionLost:
                    return "连接中断"
                case .notConnectedToInternet:
                    return "未联网"
                case .secureConnectionFailed, .serverCertificateUntrusted,
                     .serverCertificateHasBadDate, .serverCertificateNotYetValid:
                    return "TLS 证书失败"
                default:
                    break
                }
            }
            let text = SubscriptionManager.redact(error.localizedDescription)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty {
                return "未知错误"
            }
            return text.count > 80 ? String(text.prefix(80)) + "…" : text
        }

        private static func conclusion(domainSucceeded: Bool, ipSucceeded: Bool) -> M4SelfTestConclusion {
            switch (domainSucceeded, ipSucceeded) {
            case (true, true):
                return .bothSucceeded
            case (false, false):
                return .bothFailed
            case (false, true):
                return .domainFailedIPWorked
            case (true, false):
                return .domainWorkedIPFailed
            }
        }

        private func writeDiagnostic(
            profile: Profile?,
            metadata: SubscriptionMetadata?,
            domain: M4SelfTestProbeResult,
            ip: M4SelfTestProbeResult,
            exitIP: M4SelfTestExitIPResult,
            logs: [String]
        ) async {
            let config = await loadConfig(profile)
            let route = config?["route"] as? [String: Any]
            let dns = config?["dns"] as? [String: Any]
            let routeFinal = route?["final"] as? String ?? "unknown"
            let selectedTag = metadata?.selectedNodeTag ?? "unknown"
            let modeValue = metadata?.routeMode ?? RouteModeStore.appGroup.load().rawValue
            let mode = RouteMode(rawValue: modeValue)
            let modeText = mode.map { "\($0.title) (\($0.rawValue))" } ?? "unknown (\(modeValue))"
            let outbounds = config?["outbounds"] as? [[String: Any]] ?? []
            let selectorTag = outbounds.first {
                ($0["type"] as? String) == "selector" &&
                    ($0["tag"] as? String) == SubscriptionConfigBuilder.proxyTag
            }?["tag"] as? String ?? SubscriptionConfigBuilder.proxyTag
            let result = Self.conclusion(
                domainSucceeded: domain.succeeded,
                ipSucceeded: ip.succeeded
            )
            let logText = logs.joined(separator: "\n")
            let safeLogs = SubscriptionManager.sanitizedDiagnostic(
                logText,
                nodes: metadata?.nodes ?? []
            )
            let content = """
            date: \(Date().ISO8601Format())
            version: \(Bundle.main.version) (\(Bundle.main.versionNumber))
            route-mode: \(modeText)
            selected-outbound: \(selectedTag)
            proxy-selector: \(selectorTag)
            route-final: \(routeFinal)
            inbounds:
            \(Self.inboundsSummary(config?["inbounds"] as? [[String: Any]]))
            dns:
            \(Self.dnsSummary(dns))
            self-test:
            \(Self.probeLines(label: "domain", result: domain))
            \(Self.probeLines(label: "ip", result: ip))
            \(Self.exitIPLine(exitIP))
              conclusion: \(result.title)
              detail: \(result.detail)
            logs (last \(logs.count) lines):
            \(safeLogs)
            """
            let url = FilePath.sharedDirectory.appendingPathComponent(diagnosticPath)
            do {
                try await BlockingIO.run {
                    try FileManager.default.createDirectory(
                        at: url.deletingLastPathComponent(),
                        withIntermediateDirectories: true
                    )
                    try content.write(to: url, atomically: true, encoding: .utf8)
                }
                diagnosticError = nil
            } catch {
                diagnosticError = "诊断写入失败：\(SubscriptionManager.redact(error.localizedDescription))"
            }
        }

        private func loadConfig(_ profile: Profile?) async -> [String: Any]? {
            guard let profile,
                  let text = try? await profile.readAsync(),
                  let data = text.data(using: .utf8)
            else {
                return nil
            }
            return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        }

        private nonisolated static func inboundsSummary(_ inbounds: [[String: Any]]?) -> String {
            guard let inbounds, !inbounds.isEmpty else { return "  (none)" }
            return inbounds.map { inbound in
                let tag = inbound["tag"] as? String ?? "?"
                let type = inbound["type"] as? String ?? "?"
                var line = "  \(tag): type=\(type)"
                if let autoRoute = inbound["auto_route"] as? Bool {
                    line += " auto_route=\(autoRoute)"
                }
                if let strictRoute = inbound["strict_route"] as? Bool {
                    line += " strict_route=\(strictRoute)"
                }
                if let stack = inbound["stack"] as? String {
                    line += " stack=\(stack)"
                }
                if let addresses = inbound["address"] as? [String] {
                    line += " address=[\(addresses.joined(separator: ","))]"
                }
                return line
            }.joined(separator: "\n")
        }

        private nonisolated static func dnsSummary(_ dns: [String: Any]?) -> String {
            guard let dns else { return "  (none)" }
            var lines = ["  final: \(dns["final"] as? String ?? "unknown")"]
            for server in dns["servers"] as? [[String: Any]] ?? [] {
                let tag = server["tag"] as? String ?? "?"
                let type = server["type"] as? String ?? "?"
                let address = server["server"] as? String ?? ""
                let path = server["path"] as? String ?? ""
                let detour = server["detour"] as? String ?? ""
                var line = "  server \(tag): \(type) \(address)"
                if let port = server["server_port"] as? Int {
                    line += ":\(port)"
                }
                if !path.isEmpty {
                    line += path
                }
                if !detour.isEmpty {
                    line += " detour=\(detour)"
                }
                lines.append(line)
            }
            for rule in dns["rules"] as? [[String: Any]] ?? [] {
                let action = rule["action"] as? String ?? "?"
                let server = rule["server"] as? String ?? "?"
                let suffix = (rule["domain_suffix"] as? [String])?.joined(separator: ",") ?? ""
                let domain = (rule["domain"] as? [String])?.joined(separator: ",") ?? ""
                if !suffix.isEmpty {
                    lines.append("  rule \(action) domain_suffix=[\(suffix)] -> \(server)")
                } else if !domain.isEmpty {
                    lines.append("  rule \(action) domain=[\(domain)] -> \(server)")
                }
            }
            return lines.joined(separator: "\n")
        }

        private nonisolated static func probeLines(label: String, result: M4SelfTestProbeResult) -> String {
            switch result.outcome {
            case let .success(statusCode, latencyMilliseconds):
                return "  \(label): success status=\(statusCode) latency_ms=\(latencyMilliseconds) target=\(result.target)"
            case let .failure(message):
                return "  \(label): failure error=\(message) target=\(result.target)"
            }
        }

        private nonisolated static func exitIPLine(_ result: M4SelfTestExitIPResult) -> String {
            if let ip = result.ip {
                return "  exit-ip: success ip=\(ip) latency_ms=\(result.latencyMilliseconds) target=\(exitIPTarget)"
            }
            return "  exit-ip: failure error=\(result.error ?? "未知错误") latency_ms=\(result.latencyMilliseconds) target=\(exitIPTarget)"
        }
    }
#endif
