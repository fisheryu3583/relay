import Foundation
import Libbox
import Library
import Perception
import SwiftUI

@MainActor
public struct SubscriptionDetailView: View {
    @EnvironmentModel private var environments: ExtensionEnvironments
    @Environment(\.dismiss) private var dismiss
    @State private var viewModel: SubscriptionDetailViewModel
    @State private var showDeleteConfirmation = false

    public init(profile: Profile) {
        _viewModel = State(initialValue: SubscriptionDetailViewModel(profile: profile))
    }

    public var body: some View {
        WithPerceptionTracking {
            @Bindable var viewModel = viewModel
            content
                .alert($viewModel.alert)
                .confirmationDialog("Delete Subscription?", isPresented: $showDeleteConfirmation, titleVisibility: .visible) {
                    Button("Delete", role: .destructive) {
                        Task { await deleteSubscription() }
                    }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("This removes the subscription, generated config, and node list. This cannot be undone.")
                }
                .task {
                    await viewModel.reload()
                }
                .toolbar {
                    ToolbarItemGroup(placement: .navigationBarTrailing) {
                        Menu {
                            Picker("Sort", selection: $viewModel.sort) {
                                ForEach(SubscriptionNodeSort.allCases, id: \.self) { sort in
                                    Text(sort.title).tag(sort)
                                }
                            }
                        } label: {
                            Image(systemName: "arrow.up.arrow.down")
                        }
                        .accessibilityIdentifier("M1NodeSort")
                        Button {
                            Task { await viewModel.testAll() }
                        } label: {
                            Image(systemName: "bolt.horizontal.circle")
                        }
                        .disabled(viewModel.nodes.isEmpty || !viewModel.testing.isEmpty)
                        .accessibilityIdentifier("M1TestAllNodes")
                        Button {
                            Task { await viewModel.refresh(environments: environments) }
                        } label: {
                            if viewModel.isRefreshing {
                                ProgressView()
                            } else {
                                Image(systemName: "arrow.clockwise")
                            }
                        }
                        .disabled(viewModel.isRefreshing)
                        .accessibilityIdentifier("M1RefreshSubscription")
                    }
                }
        }
    }

    private var content: some View {
        FormView {
            if viewModel.isLoading {
                Section {
                    HStack {
                        Spacer()
                        ProgressView()
                        Spacer()
                    }
                }
            } else if let metadata = viewModel.metadata {
                Section("Subscription") {
                    FormTextItem("Subscription Format", metadata.format.displayName)
                    FormTextItem("Nodes", "\(metadata.nodes.count)")
                    if metadata.groupCount > 0 {
                        FormTextItem("Groups", "\(metadata.groupCount)")
                    }
                    if metadata.ruleCount > 0 {
                        FormTextItem("Rules", "\(metadata.ruleCount)")
                    }
                    FormTextItem("Route Mode", RouteMode(rawValue: metadata.routeMode ?? RouteMode.config.rawValue)?.title ?? RouteMode.config.title)
                    if let skipped = metadata.skippedRules, !skipped.isEmpty {
                        FormTextItem("Skipped Rules", "\(skipped.count)")
                    }
                    if let updatedAt = metadata.updatedAt {
                        FormTextItem("Last Updated", updatedAt.relativeFormat)
                    }
                    if let traffic = metadata.traffic {
                        if traffic.total > 0 {
                            FormTextItem("Used", LibboxFormatBytes(traffic.used))
                            FormTextItem("Total", LibboxFormatBytes(traffic.total))
                            if let remaining = traffic.remaining {
                                FormTextItem("Remaining", LibboxFormatBytes(remaining))
                            }
                        } else {
                            FormTextItem("Used", LibboxFormatBytes(traffic.used))
                        }
                        if let expire = traffic.expire {
                            FormTextItem("Expires", expire.formatted(date: .abbreviated, time: .omitted))
                        }
                    }
                    if let error = metadata.lastError {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Last Error")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text(SubscriptionManager.redact(error))
                                .font(.caption.monospaced())
                                .foregroundStyle(.red)
                        }
                    }
                }
                Section("Nodes") {
                    if viewModel.nodes.isEmpty {
                        Text("No nodes")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(viewModel.nodes) { node in
                            nodeRow(node, selected: metadata.selectedNodeTag == node.tag)
                        }
                    }
                }
            } else {
                Section {
                    Text("Subscription metadata unavailable")
                        .foregroundStyle(.secondary)
                }
            }
            Section {
                FormButton(role: .destructive) {
                    showDeleteConfirmation = true
                } label: {
                    Label("Delete Subscription", systemImage: "trash")
                        .foregroundStyle(.red)
                }
            }
        }
        .navigationTitle("Subscription")
        #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
        #endif
    }

    private func nodeRow(_ node: SubscriptionNode, selected: Bool) -> some View {
        HStack(spacing: 10) {
            Button {
                Task { await viewModel.select(node, environments: environments) }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(node.name)
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        HStack(spacing: 6) {
                            Text(node.type.uppercased())
                            if let server = node.server, let port = node.port {
                                Text(verbatim: "\(server):\(port)")
                            }
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    }
                    Spacer(minLength: 8)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("M1Node-\(node.tag)")

            if let latency = viewModel.latency[node.tag] {
                Text("\(latency) ms")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(latencyColor(latency))
            }

            Button {
                Task { await viewModel.test(node) }
            } label: {
                if viewModel.testing.contains(node.tag) {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Image(systemName: "bolt.fill")
                }
            }
            .buttonStyle(.borderless)
            .disabled(viewModel.testing.contains(node.tag))
            .accessibilityIdentifier("M1TestNode-\(node.tag)")
        }
    }

    private func deleteSubscription() async {
        do {
            try await SubscriptionManager.delete(profile: viewModel.profile)
            try? await ProfileUpdateTask.configure()
            environments.profileUpdate.send()
            environments.selectedProfileUpdate.send()
            dismiss()
        } catch {
            viewModel.alert = AlertState(
                title: String(localized: "Delete Subscription Failed"),
                message: SubscriptionManager.redact(error.localizedDescription)
            )
        }
    }

    private func latencyColor(_ latency: Int) -> Color {
        if latency < 100 {
            return .green
        } else if latency < 300 {
            return .orange
        } else {
            return .red
        }
    }
}

@MainActor
@Perceptible
public final class SubscriptionDetailViewModel: BaseViewModel {
    let profile: Profile
    var metadata: SubscriptionMetadata?
    var latency: [String: Int] = [:]
    var testing: Set<String> = []
    var isRefreshing = false
    var sort: SubscriptionNodeSort = .name

    init(profile: Profile) {
        self.profile = profile
        super.init()
        isLoading = true
    }

    var nodes: [SubscriptionNode] {
        let nodes = metadata?.nodes ?? []
        switch sort {
        case .name:
            return nodes.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        case .protocolName:
            return nodes.sorted {
                if $0.type == $1.type {
                    return $0.name.localizedStandardCompare($1.name) == .orderedAscending
                }
                return $0.type < $1.type
            }
        case .latency:
            return nodes.sorted {
                let left = latency[$0.tag] ?? Int.max
                let right = latency[$1.tag] ?? Int.max
                if left == right {
                    return $0.name.localizedStandardCompare($1.name) == .orderedAscending
                }
                return left < right
            }
        }
    }

    func reload() async {
        do {
            metadata = try SubscriptionManager.loadMetadata(for: profile)
        } catch {
            alert = AlertState(title: String(localized: "Load Subscription Failed"), message: SubscriptionManager.redact(error.localizedDescription))
        }
        isLoading = false
    }

    func refresh(environments: ExtensionEnvironments) async {
        isRefreshing = true
        defer { isRefreshing = false }
        do {
            try await profile.updateRemoteProfile()
            metadata = try SubscriptionManager.loadMetadata(for: profile)
            latency = [:]
            environments.profileUpdate.send()
        } catch {
            alert = AlertState(title: String(localized: "Refresh Subscription Failed"), message: SubscriptionManager.redact(error.localizedDescription))
            metadata = try? SubscriptionManager.loadMetadata(for: profile)
        }
    }

    func select(_ node: SubscriptionNode, environments: ExtensionEnvironments) async {
        do {
            try await SubscriptionManager.setSelectedNode(profile: profile, nodeTag: node.tag)
            metadata?.selectedNodeTag = node.tag
            environments.profileUpdate.send()
        } catch {
            alert = AlertState(title: String(localized: "Select Node Failed"), message: SubscriptionManager.redact(error.localizedDescription))
        }
    }

    func test(_ node: SubscriptionNode) async {
        guard testing.insert(node.tag).inserted else { return }
        defer { testing.remove(node.tag) }
        guard let server = node.server, let port = node.port else { return }
        latency[node.tag] = await SubscriptionManager.tcpLatency(host: server, port: port)
    }

    func testAll() async {
        let nodes = nodes.filter { $0.server != nil && $0.port != nil }
        await withTaskGroup(of: (String, Int?).self) { group in
            var iterator = nodes.makeIterator()
            var inFlight = 0
            while inFlight < 5, let node = iterator.next() {
                group.addTask { (node.tag, await SubscriptionManager.tcpLatency(host: node.server!, port: node.port!)) }
                inFlight += 1
            }
            for await (tag, value) in group {
                latency[tag] = value
                if let node = iterator.next() {
                    group.addTask { (node.tag, await SubscriptionManager.tcpLatency(host: node.server!, port: node.port!)) }
                }
            }
        }
    }
}

public enum SubscriptionNodeSort: String, CaseIterable {
    case name
    case protocolName
    case latency

    var title: String {
        switch self {
        case .name:
            return String(localized: "Name")
        case .protocolName:
            return String(localized: "Protocol")
        case .latency:
            return String(localized: "Latency")
        }
    }
}
