#if os(iOS)
    import Foundation
    import Libbox
    import Library
    import Perception
    import SwiftUI

    @MainActor
    public struct M4NodePickerView: View {
        @Environment(\.dismiss) private var dismiss
        @State private var viewModel: M4NodePickerViewModel

        public init(profile: Profile) {
            _viewModel = State(initialValue: M4NodePickerViewModel(profile: profile))
        }

        public var body: some View {
            WithPerceptionTracking {
                @Bindable var viewModel = viewModel
                List {
                    if viewModel.isLoading {
                        HStack {
                            Spacer()
                            ProgressView()
                            Spacer()
                        }
                        .listRowBackground(Color.clear)
                    } else if viewModel.nodes.isEmpty {
                        Text("No Nodes")
                            .foregroundStyle(.secondary)
                    } else {
                        Section {
                            ForEach(viewModel.nodes) { node in
                                row(node, selected: viewModel.metadata?.selectedNodeTag == node.tag)
                            }
                        } footer: {
                            Text("Takes effect immediately; if the VPN is connected, it reloads automatically.")
                        }
                    }
                }
                .navigationTitle("Choose Node")
                .navigationBarTitleDisplayMode(.inline)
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
                        Button {
                            Task { await viewModel.testAll() }
                        } label: {
                            Image(systemName: "bolt.horizontal.circle")
                        }
                        .disabled(viewModel.nodes.isEmpty || !viewModel.testing.isEmpty)
                    }
                }
                .alert($viewModel.alert)
                .task {
                    await viewModel.reload()
                }
            }
        }

        private func row(_ node: SubscriptionNode, selected: Bool) -> some View {
            HStack(spacing: 10) {
                Button {
                    Task {
                        if await viewModel.select(node) {
                            dismiss()
                        }
                    }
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
                .accessibilityIdentifier("M4Node-\(node.tag)")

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
    final class M4NodePickerViewModel: BaseViewModel {
        let profile: Profile
        var metadata: SubscriptionMetadata?
        var latency: [String: Int] = [:]
        var testing: Set<String> = []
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
                    let lhs = latency[$0.tag] ?? Int.max
                    let rhs = latency[$1.tag] ?? Int.max
                    if lhs == rhs {
                        return $0.name.localizedStandardCompare($1.name) == .orderedAscending
                    }
                    return lhs < rhs
                }
            }
        }

        func reload() async {
            defer { isLoading = false }
            do {
                metadata = try SubscriptionManager.loadMetadata(for: profile)
            } catch {
                alert = AlertState(
                    title: String(localized: "Failed to Load Nodes"),
                    message: SubscriptionManager.redact(error.localizedDescription)
                )
            }
        }

        func select(_ node: SubscriptionNode) async -> Bool {
            do {
                try await SubscriptionManager.setSelectedNode(profile: profile, nodeTag: node.tag)
                metadata?.selectedNodeTag = node.tag
                return true
            } catch {
                alert = AlertState(
                    title: String(localized: "Failed to Select Node"),
                    message: SubscriptionManager.redact(error.localizedDescription)
                )
                return false
            }
        }

        func test(_ node: SubscriptionNode) async {
            guard testing.insert(node.tag).inserted else { return }
            defer { testing.remove(node.tag) }
            guard let server = node.server, let port = node.port else { return }
            latency[node.tag] = await SubscriptionManager.tcpLatency(host: server, port: port)
        }

        func testAll() async {
            let candidates = nodes.filter { $0.server != nil && $0.port != nil }
            await withTaskGroup(of: (String, Int?).self) { group in
                var iterator = candidates.makeIterator()
                var inFlight = 0
                while inFlight < 5, let node = iterator.next() {
                    group.addTask {
                        (node.tag, await SubscriptionManager.tcpLatency(host: node.server!, port: node.port!))
                    }
                    inFlight += 1
                }
                for await (tag, value) in group {
                    latency[tag] = value
                    if let node = iterator.next() {
                        group.addTask {
                            (node.tag, await SubscriptionManager.tcpLatency(host: node.server!, port: node.port!))
                        }
                    }
                }
            }
        }
    }
#endif
