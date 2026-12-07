#if os(iOS)
    import Foundation
    import Libbox
    import Library
    import Perception
    import SwiftUI

    @MainActor
    public struct M4SubscriptionListView: View {
        @EnvironmentModel private var environments: ExtensionEnvironments
        @Environment(\.selection) private var selection
        @State private var model = M4SubscriptionListViewModel()
        @State private var showImporter = false
        @State private var qrProfile: Profile?

        public init() {}

        public var body: some View {
            WithPerceptionTracking {
                @Bindable var model = model
                Group {
                    if model.isLoading && model.profiles.isEmpty {
                        ProgressView()
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if model.profiles.isEmpty {
                        emptyState
                    } else {
                        list
                    }
                }
                .navigationTitle("Subscriptions")
                .toolbar {
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Button {
                            showImporter = true
                        } label: {
                            Image(systemName: "plus")
                        }
                        .accessibilityIdentifier("M4AddSubscription")
                    }
                }
                .sheet(isPresented: $showImporter, onDismiss: {
                    Task { await model.reload() }
                }) {
                    NavigationSheet(title: String(localized: "Add Subscription")) {
                        M4ImportView(primaryTitle: String(localized: "Import Subscription"), showsHeader: false) { profile in
                            await model.select(profile, environments: environments)
                            showImporter = false
                            selection.wrappedValue = .dashboard
                        }
                    }
                }
                .sheet(item: $model.detailProfile) { profile in
                    NavigationSheet(title: String(localized: "Subscription Details")) {
                        SubscriptionDetailView(profile: profile)
                            .environmentModel(environments)
                    }
                }
                .sheet(item: $qrProfile) { profile in
                    if let remoteURL = profile.remoteURL, !remoteURL.isEmpty {
                        SubscriptionQRCodeSheet(profileName: profile.name, remoteURL: remoteURL)
                    }
                }
                .alert($model.alert)
                .task {
                    await model.reload()
                }
                .onReceive(environments.profileUpdate) { _ in
                    Task { await model.reload() }
                }
                .onReceive(NotificationCenter.default.publisher(for: .profileUpdated)) { _ in
                    Task { await model.reload() }
                }
            }
        }

        private var emptyState: some View {
            VStack(spacing: 16) {
                Image(systemName: "link.badge.plus")
                    .font(.system(size: 38))
                    .foregroundStyle(.secondary)
                Text("No Subscriptions Yet")
                    .font(.title3.weight(.semibold))
                Text("Add a subscription URL and Cairnet will import it and choose a node automatically.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button {
                    showImporter = true
                } label: {
                    Label("Add Subscription", systemImage: "plus")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .frame(height: 50)
                        .foregroundStyle(.white)
                        .background(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(Color.accentColor)
                        )
                }
                .buttonStyle(.plain)
                .padding(.top, 4)
                .accessibilityIdentifier("M4EmptyAddSubscription")
            }
            .padding(.horizontal, 32)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }

        private var list: some View {
            List {
                Section {
                    ForEach(model.profiles) { profile in
                        row(profile)
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                Button(role: .destructive) {
                                    Task { await model.delete(profile, environments: environments) }
                                } label: {
                                    Label("Delete", systemImage: "trash")
                                }
                                Button {
                                    Task { await model.update(profile, environments: environments) }
                                } label: {
                                    Label("Update", systemImage: "arrow.clockwise")
                                }
                                .tint(.blue)
                            }
                    }
                } footer: {
                    Text("Tap a subscription to switch to it; swipe left to update or delete.")
                }
            }
            .listStyle(.insetGrouped)
        }

        private func row(_ profile: Profile) -> some View {
            HStack(spacing: 10) {
                Button {
                    Task {
                        await model.select(profile, environments: environments)
                        selection.wrappedValue = .dashboard
                    }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: profile.id == model.selectedID ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(profile.id == model.selectedID ? Color.accentColor : Color.secondary)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(profile.name)
                                .font(.headline)
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Text(profile.remoteURL.flatMap(URL.init(string:))?.host ?? profile.remoteURL ?? "")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            if let metadata = model.metadata[profile.mustID] {
                                Text(trafficLine(metadata))
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                        Spacer(minLength: 8)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Menu {
                    Button {
                        qrProfile = profile
                    } label: {
                        Label("Share / QR Code", systemImage: "qrcode")
                    }
                    .disabled(profile.remoteURL?.isEmpty != false)
                    Button {
                        model.detailProfile = profile
                    } label: {
                        Label("Subscription Details and Nodes", systemImage: "list.bullet.rectangle")
                    }
                    Button {
                        Task { await model.update(profile, environments: environments) }
                    } label: {
                        Label("Update Subscription", systemImage: "arrow.clockwise")
                    }
                    Divider()
                    Button(role: .destructive) {
                        Task { await model.delete(profile, environments: environments) }
                    } label: {
                        Label("Delete Subscription", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.system(size: 18))
                        .foregroundStyle(.secondary)
                        .frame(width: 32, height: 32)
                        .contentShape(Rectangle())
                }
                .menuIndicator(.hidden)
            }
            .padding(.vertical, 2)
        }

        private func trafficLine(_ metadata: SubscriptionMetadata) -> String {
            var parts: [String] = []
            if let traffic = metadata.traffic, !traffic.isEmpty {
                if traffic.total > 0 {
                    parts.append(String(localized: "Used \(LibboxFormatBytes(traffic.used)) / \(LibboxFormatBytes(traffic.total))"))
                } else {
                    parts.append(String(localized: "Used \(LibboxFormatBytes(traffic.used))"))
                }
                if let expire = traffic.expire {
                    parts.append(String(localized: "Expires \(expire.formatted(date: .abbreviated, time: .omitted))"))
                }
            }
            if let updated = metadata.updatedAt {
                parts.append(String(localized: "Updated \(updated.formatted(date: .abbreviated, time: .shortened))"))
            }
            return parts.joined(separator: " · ")
        }
    }

    @MainActor
    @Perceptible
    final class M4SubscriptionListViewModel: BaseViewModel {
        var profiles: [Profile] = []
        var selectedID: Int64 = -1
        var metadata: [Int64: SubscriptionMetadata] = [:]
        var detailProfile: Profile?

        func reload() async {
            if profiles.isEmpty {
                isLoading = true
            }
            defer { isLoading = false }
            do {
                var loaded = try await ProfileManager.listRemote()
                loaded.removeAll(where: ProfileManager.isLegacyM0DebugProfile)
                profiles = loaded
                selectedID = await SharedPreferences.selectedProfileID.get()
                var loadedMetadata: [Int64: SubscriptionMetadata] = [:]
                for profile in loaded {
                    if let item = try? SubscriptionManager.loadMetadata(for: profile) {
                        loadedMetadata[profile.mustID] = item
                    }
                }
                metadata = loadedMetadata
            } catch {
                alert = AlertState(
                    title: String(localized: "Failed to Load Subscription"),
                    message: SubscriptionManager.redact(error.localizedDescription)
                )
            }
        }

        func select(_ profile: Profile, environments: ExtensionEnvironments) async {
            await SharedPreferences.selectedProfileID.set(profile.mustID)
            selectedID = profile.mustID
            environments.selectedProfileUpdate.send()
            environments.profileUpdate.send()
            if let extensionProfile = environments.extensionProfile,
               extensionProfile.status.isConnectedStrict
            {
                do {
                    try await extensionProfile.reloadService()
                } catch {
                    alert = AlertState(
                        title: String(localized: "Failed to Switch Subscription"),
                        message: SubscriptionManager.redact(error.localizedDescription)
                    )
                }
            }
        }

        func update(_ profile: Profile, environments: ExtensionEnvironments) async {
            do {
                let changed = try await SubscriptionManager.update(profile: profile)
                if changed, let extensionProfile = environments.extensionProfile,
                   extensionProfile.status.isConnectedStrict
                {
                    try? await extensionProfile.reloadService()
                }
                environments.profileUpdate.send()
                await reload()
            } catch {
                alert = AlertState(
                    title: String(localized: "Failed to Update Subscription"),
                    message: SubscriptionManager.redact(error.localizedDescription)
                )
            }
        }

        func delete(_ profile: Profile, environments: ExtensionEnvironments) async {
            do {
                try await SubscriptionManager.delete(profile: profile)
                try? await ProfileUpdateTask.configure()
                environments.profileUpdate.send()
                environments.selectedProfileUpdate.send()
                await reload()
            } catch {
                alert = AlertState(
                    title: String(localized: "Failed to Delete Subscription"),
                    message: SubscriptionManager.redact(error.localizedDescription)
                )
            }
        }
    }
#endif
