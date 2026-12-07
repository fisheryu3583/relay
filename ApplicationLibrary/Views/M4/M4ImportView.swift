#if os(iOS)
    import Foundation
    import Library
    import Perception
    import SwiftUI
    import UIKit

    @MainActor
    public struct M4ImportView: View {
        @State private var viewModel = M4ImportViewModel()
        @State private var didAutoImport = false
        @State private var showScanner = false

        private let primaryTitle: String
        private let showsHeader: Bool
        private let onImported: (Profile) async -> Void

        public init(
            primaryTitle: String = String(localized: "导入并连接"),
            showsHeader: Bool = true,
            onImported: @escaping (Profile) async -> Void
        ) {
            self.primaryTitle = primaryTitle
            self.showsHeader = showsHeader
            self.onImported = onImported
        }

        public var body: some View {
            WithPerceptionTracking {
                @Bindable var viewModel = viewModel
                VStack(alignment: .leading, spacing: 20) {
                    if showsHeader {
                        header
                    }
                    importCard
                    disclosure
                }
                .task {
                    #if DEBUG
                        if !didAutoImport, let url = M4Debug.takeAutoImportURL() {
                            didAutoImport = true
                            viewModel.url = url
                            submit()
                        }
                    #endif
                }
                .alert($viewModel.alert)
                .fullScreenCover(isPresented: $showScanner) {
                    QRScannerView { result in
                        handleScanResult(result)
                    }
                }
            }
        }

        private var header: some View {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    Image(systemName: "link.circle.fill")
                        .font(.system(size: 32, weight: .semibold))
                        .foregroundStyle(.tint)
                    Text("连接你的订阅")
                        .font(.system(size: 28, weight: .bold))
                }
                Text("粘贴订阅链接，自动导入并连接。名称、UA 和更新间隔都可以直接用默认值。")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, 12)
        }

        private var importCard: some View {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "link")
                        .foregroundStyle(.secondary)
                        .padding(.top, 4)
                    TextField("https://example.com/sub", text: $viewModel.url)
                        .font(.system(size: 17))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .lineLimit(3)
                        .accessibilityIdentifier("M4SubscriptionURL")
                }
                .padding(16)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Color(uiColor: .secondarySystemGroupedBackground))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(Color.primary.opacity(0.08), lineWidth: 1)
                )

                HStack(spacing: 20) {
                    Button {
                        pasteFromClipboard()
                    } label: {
                        Label("从剪贴板粘贴", systemImage: "doc.on.clipboard")
                            .font(.subheadline.weight(.medium))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.tint)
                    .accessibilityIdentifier("M4PasteButton")

                    Button {
                        showScanner = true
                    } label: {
                        Label("扫描二维码", systemImage: "qrcode.viewfinder")
                            .font(.subheadline.weight(.medium))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.tint)
                    .accessibilityIdentifier("M4ScanQRCodeButton")
                }

                if let errorMessage = viewModel.errorMessage {
                    Text(errorMessage)
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("M4ImportError")
                }

                Button {
                    submit()
                } label: {
                    HStack(spacing: 8) {
                        if viewModel.isImporting {
                            ProgressView()
                                .controlSize(.small)
                                .tint(.white)
                        }
                        Text(viewModel.isImporting ? String(localized: "正在导入并连接…") : primaryTitle)
                            .font(.headline)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 54)
                    .foregroundStyle(.white)
                    .background(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(SubscriptionManager.normalizeURLInput(viewModel.url).isEmpty ? Color.secondary : Color.accentColor)
                    )
                }
                .buttonStyle(.plain)
                .disabled(viewModel.isImporting || SubscriptionManager.normalizeURLInput(viewModel.url).isEmpty)
                .accessibilityIdentifier("M4ImportAndConnect")
            }
            .padding(18)
            .background(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(Color(uiColor: .systemGroupedBackground))
            )
        }

        private var disclosure: some View {
            DisclosureGroup(isExpanded: $viewModel.showAdvanced) {
                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("名称")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        TextField("留空自动使用网址或“我的订阅”", text: $viewModel.name)
                            .textFieldStyle(.roundedBorder)
                            .autocorrectionDisabled()
                            .accessibilityIdentifier("M4SubscriptionName")
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text("User-Agent")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Picker("User-Agent", selection: $viewModel.userAgentChoice) {
                            ForEach(M4ImportViewModel.userAgentChoices, id: \.self) { choice in
                                Text(choice.title).tag(choice)
                            }
                        }
                        .pickerStyle(.segmented)
                        .accessibilityIdentifier("M4SubscriptionUA")
                        Text("默认 Shadowrocket；服务器拒绝或解析失败时会自动换用 Clash、Safari 等 UA 重试。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Toggle("自动更新", isOn: $viewModel.autoUpdate)
                    if viewModel.autoUpdate {
                        HStack {
                            Text("更新间隔")
                            Spacer()
                            TextField("60", text: $viewModel.updateInterval)
                                .keyboardType(.numberPad)
                                .multilineTextAlignment(.trailing)
                                .frame(width: 70)
                            Text("分钟")
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(.top, 12)
            } label: {
                Text("高级（名称 / UA / 自动更新）")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 4)
        }

        private func pasteFromClipboard() {
            guard let clipboard = UIPasteboard.general.string else {
                viewModel.errorMessage = M4ErrorText.clipboardEmpty()
                return
            }
            let value = SubscriptionManager.normalizeURLInput(clipboard)
            guard !value.isEmpty else {
                viewModel.errorMessage = M4ErrorText.clipboardEmpty()
                return
            }
            viewModel.url = value
            viewModel.errorMessage = nil
        }

        private func handleScanResult(_ result: QRScanResult) {
            showScanner = false
            guard let payload = result.string else {
                viewModel.errorMessage = "这个二维码不是订阅链接。请扫描包含 http(s) 订阅地址的二维码。"
                return
            }
            guard let url = SubscriptionQRCode.extractSubscriptionURL(from: payload) else {
                viewModel.errorMessage = "二维码里没有有效的 http(s) 订阅链接。请换一个二维码，或从剪贴板粘贴。"
                return
            }
            viewModel.url = url
            viewModel.errorMessage = nil
        }

        private func submit() {
            guard !viewModel.isImporting else { return }
            viewModel.isImporting = true
            Task {
                defer { viewModel.isImporting = false }
                guard let profile = await viewModel.createSubscription() else { return }
                await onImported(profile)
            }
        }
    }

    @MainActor
    @Perceptible
    final class M4ImportViewModel {
        static let userAgentChoices: [UAChoice] = [.shadowrocket, .clash, .singBox]

        var url = ""
        var name = ""
        var userAgentChoice: UAChoice = .shadowrocket
        var autoUpdate = true
        var updateInterval = "60"
        var showAdvanced = false
        var isImporting = false
        var errorMessage: String?
        var alert: AlertState?

        func createSubscription() async -> Profile? {
            errorMessage = nil
            guard let normalizedURL = Self.normalize(url) else {
                errorMessage = M4ErrorText.invalidURL()
                return nil
            }
            let minutes = max(Int(updateInterval.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 60, 15)
            let userAgents = Self.userAgents(startingWith: userAgentChoice)
            do {
                return try await SubscriptionManager.createWithFallback(
                    name: resolvedName(for: normalizedURL),
                    url: normalizedURL.absoluteString,
                    userAgents: userAgents,
                    autoUpdate: autoUpdate,
                    autoUpdateInterval: Int32(minutes)
                )
            } catch {
                errorMessage = M4ErrorText.importMessage(error)
                return nil
            }
        }

        private func resolvedName(for url: URL) -> String {
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                return trimmed
            }
            guard var host = url.host, !host.isEmpty else {
                return String(localized: "我的订阅")
            }
            if host.hasPrefix("www.") {
                host.removeFirst(4)
            }
            return host
        }

        static func normalize(_ raw: String) -> URL? {
            let trimmed = SubscriptionManager.normalizeURLInput(raw)
            guard !trimmed.isEmpty else { return nil }
            let candidate = trimmed.contains("://") ? trimmed : "https://\(trimmed)"
            guard let url = URL(string: candidate),
                  let scheme = url.scheme?.lowercased(),
                  scheme == "http" || scheme == "https",
                  let host = url.host,
                  !host.isEmpty
            else {
                return nil
            }
            return url
        }

        static func userAgents(startingWith choice: UAChoice) -> [String] {
            let defaults: [UAChoice] = [.shadowrocket, .clash, .safari]
            var result: [String] = []
            for item in [choice] + defaults where !result.contains(item.userAgent) {
                result.append(item.userAgent)
            }
            return result
        }
    }
#endif
