#if os(iOS)
    import Foundation
    import Libbox
    import Library
    import Perception
    import SwiftUI

    @MainActor
    public struct M4HomeView: View {
        @EnvironmentModel private var environments: ExtensionEnvironments
        @Environment(\.selection) private var selection
        @Environment(\.scenePhase) private var scenePhase
        @State private var model = M4HomeViewModel()
        @State private var selfTest = M4TunnelSelfTestModel()
        @State private var showNodePicker = false
        @State private var qrProfile: Profile?
        @State private var didAutoStart = false

        public init() {}

        public var body: some View {
            WithPerceptionTracking {
                @Bindable var model = model
                Group {
                    if model.isLoading {
                        ProgressView()
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if model.profiles.isEmpty || M4Debug.forceOnboarding {
                        onboarding
                    } else {
                        dashboard
                    }
                }
                .alert($model.alert)
                .sheet(item: $qrProfile) { profile in
                    if let remoteURL = profile.remoteURL, !remoteURL.isEmpty {
                        SubscriptionQRCodeSheet(profileName: profile.name, remoteURL: remoteURL)
                    }
                }
                .task {
                    await model.reload(environments: environments)
                    #if DEBUG
                        if !didAutoStart, M4Debug.takeAutoStart() {
                            didAutoStart = true
                            await model.startTunnel(environments: environments)
                        }
                    #endif
                    if environments.extensionProfile?.status.isConnectedStrict == true {
                        await selfTest.run(
                            profile: model.selectedProfile,
                            metadata: model.metadata,
                            environments: environments
                        )
                    }
                }
                .onChangeCompat(of: scenePhase) { phase in
                    guard phase == .active else { return }
                    Task { await model.reload(environments: environments, force: true) }
                }
                .onReceive(environments.profileUpdate) { _ in
                    Task { await model.reload(environments: environments, force: true) }
                }
                .onReceive(environments.selectedProfileUpdate) { _ in
                    Task { await model.reload(environments: environments, force: true) }
                }
                .onReceive(NotificationCenter.default.publisher(for: .profileUpdated)) { _ in
                    Task { await model.reload(environments: environments, force: true) }
                }
                .onChangeCompat(of: environments.extensionProfile?.status) { status in
                    if status?.isConnectedStrict == true {
                        environments.connect()
                        Task {
                            await selfTest.run(
                                profile: model.selectedProfile,
                                metadata: model.metadata,
                                environments: environments
                            )
                        }
                    }
                }
            }
        }

        private var onboarding: some View {
            ScrollView {
                M4ImportView { profile in
                    await model.didImport(profile, environments: environments)
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 32)
            }
        }

        private var dashboard: some View {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    header
                    subscriptionCard
                    nodeCard
                    M4RouteModeCard(profile: model.selectedProfile)
                    connectButton
                    selfTestCard
                    Button {
                        selection.wrappedValue = .subscriptions
                    } label: {
                        Label("Manage Subscriptions", systemImage: "link")
                            .font(.subheadline.weight(.medium))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 4)
                }
                .padding(20)
                .padding(.bottom, 28)
            }
        }

        private var header: some View {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: "Cairnet")
                        .font(.system(size: 32, weight: .bold))
                    Text(statusText)
                        .font(.subheadline)
                        .foregroundStyle(statusColor)
                }
                Spacer()
                if model.isConnecting {
                    ProgressView()
                        .controlSize(.small)
                }
            }
        }

        private var subscriptionCard: some View {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "link.circle.fill")
                        .font(.system(size: 22))
                        .foregroundStyle(.tint)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(model.selectedProfile?.name ?? String(localized: "My Subscription"))
                            .font(.headline)
                            .lineLimit(1)
                        if let host = model.selectedProfile?.remoteURL.flatMap(URL.init(string:))?.host {
                            Text(host)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 8)
                    Button {
                        Task { await model.refresh(environments: environments) }
                    } label: {
                        if model.isRefreshing {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 16, weight: .semibold))
                        }
                    }
                    .buttonStyle(.plain)
                    .disabled(model.isRefreshing || model.selectedProfile == nil)
                    .accessibilityIdentifier("M4RefreshSubscription")

                    Button {
                        qrProfile = model.selectedProfile
                    } label: {
                        Image(systemName: "qrcode")
                            .font(.system(size: 16, weight: .semibold))
                    }
                    .buttonStyle(.plain)
                    .disabled(model.selectedProfile?.remoteURL?.isEmpty != false)
                    .accessibilityLabel("Share Subscription QR Code")
                    .accessibilityIdentifier("M4SubscriptionQRCodeButton")
                }

                if let metadata = model.metadata {
                    trafficRows(metadata)
                    if let hint = skippedNodeHint(metadata) {
                        Text(hint)
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                    if let updated = metadata.updatedAt {
                        Text("Updated \(updated.formatted(date: .abbreviated, time: .shortened))")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Text("Reading subscription information…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(16)
            .background(cardBackground)
        }

        private func skippedNodeHint(_ metadata: SubscriptionMetadata) -> String? {
            let info = metadata.skippedInfoNodeCount ?? 0
            let plugin = metadata.skippedPluginNodeCount ?? 0
            switch (info > 0, plugin > 0) {
            case (true, true):
                return String(localized: "Skipped \(info) informational nodes and \(plugin) nodes that require obfs plugins")
            case (true, false):
                return String(localized: "Skipped \(info) informational nodes")
            case (false, true):
                return String(localized: "Skipped \(plugin) nodes that require obfs plugins")
            case (false, false):
                return nil
            }
        }

        @ViewBuilder
        private func trafficRows(_ metadata: SubscriptionMetadata) -> some View {
            if let traffic = metadata.traffic, !traffic.isEmpty {
                HStack(spacing: 16) {
                    if traffic.total > 0 {
                        Text("Used \(LibboxFormatBytes(traffic.used)) / \(LibboxFormatBytes(traffic.total))")
                    } else {
                        Text("Used \(LibboxFormatBytes(traffic.used))")
                    }
                    if let expire = traffic.expire {
                        Text("Expires \(expire.formatted(date: .abbreviated, time: .omitted))")
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }

        private var nodeCard: some View {
            Button {
                showNodePicker = true
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "point.3.connected.trianglepath.dotted")
                        .font(.system(size: 20))
                        .foregroundStyle(.tint)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Current Node")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(model.selectedNode?.name ?? String(localized: "Choose Node"))
                            .font(.headline)
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        if let node = model.selectedNode {
                            Text([node.type.uppercased(), node.server, node.port.map(String.init)].compactMap { $0 }.joined(separator: " · "))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    Spacer()
                    Image(systemName: "chevron.forward")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                .padding(16)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(model.selectedProfile == nil)
            .accessibilityIdentifier("M4NodePicker")
            .background(cardBackground)
            .sheet(isPresented: $showNodePicker, onDismiss: {
                Task { await model.reload(environments: environments, force: true) }
            }) {
                if let profile = model.selectedProfile {
                    NavigationSheet(title: String(localized: "Choose Node")) {
                        M4NodePickerView(profile: profile)
                    }
                }
            }
        }

        private var connectButton: some View {
            let status = environments.extensionProfile?.status
            let connected = status?.isConnectedStrict == true
            let busy = model.isConnecting || status == .connecting || status == .disconnecting
            return Button {
                Task { await model.toggleConnection(environments: environments) }
            } label: {
                HStack(spacing: 10) {
                    if busy {
                        ProgressView()
                            .controlSize(.small)
                            .tint(.white)
                    } else {
                        Image(systemName: connected ? "stop.fill" : "play.fill")
                    }
                    Text(connected ? String(localized: "Disconnect") : (busy ? String(localized: "Connecting…") : String(localized: "Connect")))
                        .font(.headline)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 58)
                .foregroundStyle(.white)
                .background(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(connected ? Color.red : Color.accentColor)
                )
            }
            .buttonStyle(.plain)
            .disabled(busy || model.selectedProfile == nil)
            .accessibilityIdentifier("M4ConnectButton")
            .padding(.top, 4)
        }

        private var isConnected: Bool {
            environments.extensionProfile?.status.isConnectedStrict == true
        }

        private var selfTestCard: some View {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Network Self-Test")
                        .font(.headline)
                    Spacer()
                    Button {
                        Task {
                            await selfTest.run(
                                profile: model.selectedProfile,
                                metadata: model.metadata,
                                environments: environments
                            )
                        }
                    } label: {
                        if selfTest.isRunning {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 16, weight: .semibold))
                        }
                    }
                    .buttonStyle(.plain)
                    .disabled(selfTest.isRunning || !isConnected)
                    .accessibilityIdentifier("M4SelfTestRefresh")
                }

                if selfTest.isRunning {
                    Text("Testing domain, IP, and exit…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else if let domain = selfTest.domainResult, let ip = selfTest.ipResult {
                    selfTestRow(label: "Domain Name", result: domain)
                    selfTestRow(label: "IP", result: ip)
                    if let exitIP = selfTest.exitIPResult {
                        selfTestExitIPRow(result: exitIP)
                    }
                    if let conclusion = selfTest.conclusion {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(conclusion.title)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(conclusion.isSuccess ? .green : .orange)
                            Text(conclusion.detail)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                } else {
                    Text(isConnected ? String(localized: "Tap refresh to start the test") : String(localized: "Runs automatically after connecting"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if selfTest.lastRun != nil {
                    Text("Diagnostics: \(selfTest.diagnosticPath)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                if let diagnosticError = selfTest.diagnosticError {
                    Text(diagnosticError)
                        .font(.caption2)
                        .foregroundStyle(.red)
                }
            }
            .padding(16)
            .background(cardBackground)
            .accessibilityIdentifier("M4SelfTestCard")
        }

        private func selfTestRow(label: String, result: M4SelfTestProbeResult) -> some View {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(label)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(width: 34, alignment: .leading)
                Text(result.displayText)
                    .font(.caption)
                    .foregroundStyle(result.succeeded ? .green : .red)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
        }

        private func selfTestExitIPRow(result: M4SelfTestExitIPResult) -> some View {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("Exit")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(width: 34, alignment: .leading)
                Text(result.displayText)
                    .font(.caption)
                    .foregroundStyle(result.succeeded ? .green : .red)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
        }

        private var cardBackground: some View {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(uiColor: .secondarySystemGroupedBackground))
        }

        private var statusText: String {
            guard let status = environments.extensionProfile?.status else {
                return String(localized: "Not Connected")
            }
            switch status {
            case .connected:
                return String(localized: "Connected")
            case .connecting:
                return String(localized: "Connecting…")
            case .reasserting:
                return String(localized: "Restoring connection…")
            case .disconnecting:
                return String(localized: "Disconnecting…")
            case .invalid:
                return String(localized: "VPN Configuration Not Installed")
            default:
                return String(localized: "Not Connected")
            }
        }

        private var statusColor: Color {
            environments.extensionProfile?.status.isConnectedStrict == true ? .green : .secondary
        }
    }

    @MainActor
    @Perceptible
    final class M4HomeViewModel: BaseViewModel {
        var profiles: [Profile] = []
        var selectedID: Int64 = -1
        var metadata: SubscriptionMetadata?
        var isRefreshing = false
        var isConnecting = false

        var selectedProfile: Profile? {
            profiles.first { $0.id == selectedID }
        }

        var selectedNode: SubscriptionNode? {
            guard let metadata, let tag = metadata.selectedNodeTag else { return nil }
            return metadata.nodes.first { $0.tag == tag }
        }

        func reload(environments: ExtensionEnvironments, force: Bool = false) async {
            if isLoading && !profiles.isEmpty && !force {
                return
            }
            isLoading = profiles.isEmpty
            defer { isLoading = false }
            #if DEBUG
                if M4Debug.resetSubscriptions {
                    await removeAllRemoteProfiles()
                }
            #endif
            do {
                var loaded = try await ProfileManager.listRemote()
                loaded.removeAll(where: ProfileManager.isLegacyM0DebugProfile)
                profiles = loaded
                if loaded.isEmpty {
                    selectedID = -1
                    metadata = nil
                    return
                }
                let stored = await SharedPreferences.selectedProfileID.get()
                if let selected = loaded.first(where: { $0.id == stored }) {
                    selectedID = selected.id!
                } else {
                    selectedID = loaded[0].id!
                    await SharedPreferences.selectedProfileID.set(selectedID)
                }
                if let profile = selectedProfile {
                    metadata = try? SubscriptionManager.loadMetadata(for: profile)
                    if metadata?.selectedNodeTag == nil, let first = metadata?.nodes.first {
                        try? await SubscriptionManager.setSelectedNode(profile: profile, nodeTag: first.tag)
                        metadata = try? SubscriptionManager.loadMetadata(for: profile)
                    }
                }
            } catch {
                alert = AlertState(
                    title: String(localized: "Failed to Load Subscription"),
                    message: SubscriptionManager.redact(error.localizedDescription)
                )
            }
        }

        func didImport(_ profile: Profile, environments: ExtensionEnvironments) async {
            await SharedPreferences.selectedProfileID.set(profile.mustID)
            environments.selectedProfileUpdate.send()
            environments.profileUpdate.send()
            try? await ProfileUpdateTask.configure()
            await reload(environments: environments)
            await startTunnel(environments: environments)
        }

        func toggleConnection(environments: ExtensionEnvironments) async {
            if let profile = environments.extensionProfile, profile.status.isConnected {
                do {
                    try await profile.stop()
                } catch {
                    alert = AlertState(
                        title: String(localized: "Disconnect Failed"),
                        message: SubscriptionManager.redact(error.localizedDescription)
                    )
                }
            } else {
                await startTunnel(environments: environments)
            }
        }

        func startTunnel(environments: ExtensionEnvironments) async {
            M4Debug.log("startTunnel selectedID=\(selectedID) envProfile=\(String(describing: environments.extensionProfile?.status))")
            guard selectedID > 0 else {
                M4Debug.log("startTunnel aborted: selectedID <= 0")
                return
            }
            guard !isConnecting else {
                M4Debug.log("startTunnel aborted: already connecting")
                return
            }
            isConnecting = true
            defer { isConnecting = false }
            do {
                await SubscriptionManager.syncSelectedProfileRouteMode()
                let profile = try await extensionProfile(environments: environments)
                M4Debug.log("startTunnel using profile status=\(profile.status)")
                try await profile.start()
                M4Debug.log("startTunnel returned status=\(profile.status)")
            } catch {
                M4Debug.log("startTunnel failed: \(error)")
                alert = AlertState(
                    title: String(localized: "Connection Failed"),
                    message: M4ErrorText.connectionMessage(error)
                )
            }
        }

        func refresh(environments: ExtensionEnvironments) async {
            guard let profile = selectedProfile, !isRefreshing else { return }
            isRefreshing = true
            defer { isRefreshing = false }
            do {
                let changed = try await SubscriptionManager.update(profile: profile)
                if changed, let extensionProfile = environments.extensionProfile,
                   extensionProfile.status.isConnectedStrict
                {
                    try? await extensionProfile.reloadService()
                }
                environments.profileUpdate.send()
                await reload(environments: environments)
            } catch {
                alert = AlertState(
                    title: String(localized: "Failed to Update Subscription"),
                    message: SubscriptionManager.redact(error.localizedDescription)
                )
            }
        }

        private func extensionProfile(environments: ExtensionEnvironments) async throws -> ExtensionProfile {
            if let profile = environments.extensionProfile {
                M4Debug.log("extensionProfile from environment")
                return profile
            }
            if let profile = try await ExtensionProfile.load() {
                M4Debug.log("extensionProfile loaded")
                environments.extensionProfile = profile
                environments.extensionProfileLoading = false
                return profile
            }
            M4Debug.log("extensionProfile installing")
            try await ExtensionProfile.install()
            await environments.reload()
            if let profile = environments.extensionProfile {
                return profile
            }
            if let profile = try await ExtensionProfile.load() {
                environments.extensionProfile = profile
                environments.extensionProfileLoading = false
                return profile
            }
            throw NSError(domain: "M4Connection", code: -1, userInfo: [
                NSLocalizedDescriptionKey: String(localized: "Could not install the VPN configuration. Restart the app and try again."),
            ])
        }

        #if DEBUG
            private func removeAllRemoteProfiles() async {
                guard let existing = try? await ProfileManager.listRemote(), !existing.isEmpty else { return }
                if let extensionProfile = try? await ExtensionProfile.load(),
                   await extensionProfile.status.isConnected
                {
                    try? await extensionProfile.stop()
                }
                await SharedPreferences.selectedProfileID.set(-1)
                _ = try? await ProfileManager.delete(existing)
            }
        #endif
    }

    @MainActor
    private struct M4RouteModeCard: View {
        @EnvironmentModel private var environments: ExtensionEnvironments
        let profile: Profile?
        @State private var mode: RouteMode = .config
        @State private var isApplying = false
        @State private var alert: AlertState?

        var body: some View {
            VStack(alignment: .leading, spacing: 12) {
                Text("Routing Mode")
                    .font(.headline)
                HStack(spacing: 0) {
                    ForEach(RouteMode.allCases) { item in
                        Button {
                            select(item)
                        } label: {
                            Text(item.title)
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(item == mode ? .primary : .secondary)
                                .lineLimit(1)
                                .frame(maxWidth: .infinity)
                                .frame(height: 40)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .background {
                            if item == mode {
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(Color.primary.opacity(0.09))
                            }
                        }
                    }
                }
                .padding(4)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Color(uiColor: .tertiarySystemGroupedBackground))
                )
                Text(mode.detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            .padding(16)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color(uiColor: .secondarySystemGroupedBackground))
            )
            .task { mode = RouteModeStore.appGroup.load() }
            .alert($alert)
        }

        private func select(_ newMode: RouteMode) {
            guard newMode != mode else { return }
            mode = newMode
            RouteModeStore.appGroup.save(newMode)
            guard let profile, SubscriptionManager.isSubscription(profile) else { return }
            isApplying = true
            Task {
                defer { isApplying = false }
                do {
                    try await SubscriptionManager.setRouteMode(profile: profile, mode: newMode)
                    environments.profileUpdate.send()
                } catch {
                    alert = AlertState(
                        title: String(localized: "Failed to Apply Routing Mode"),
                        message: SubscriptionManager.redact(error.localizedDescription)
                    )
                }
            }
        }
    }
#endif
