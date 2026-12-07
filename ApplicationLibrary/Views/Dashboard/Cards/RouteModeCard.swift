import Library
import Perception
import SwiftUI

@MainActor
public struct RouteModeCard: View {
    @EnvironmentModel private var environments: ExtensionEnvironments
    @State private var mode: RouteMode = .config
    @State private var isLoading = true
    @State private var isApplying = false
    @State private var alert: AlertState?

    public init() {}

    public var body: some View {
        WithPerceptionTracking {
            DashboardCardView(title: "") {
                VStack(alignment: .leading, spacing: 12) {
                    DashboardCardHeader(icon: "arrow.triangle.branch", title: "Global Route")
                    modeSelector
                    HStack(spacing: 6) {
                        if isApplying {
                            ProgressView()
                                .controlSize(.small)
                        }
                        Text(mode.detail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                }
            }
            .task {
                await load()
            }
            .alert($alert)
        }
    }

    private var modeSelector: some View {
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
                        RoundedRectangle(cornerRadius: 10)
                            .fill(Color.primary.opacity(0.1))
                    }
                }
                .disabled(isLoading || isApplying)
                .accessibilityIdentifier("M2RouteMode-\(item.rawValue)")
            }
        }
        .selectorBackground()
    }

    private func load() async {
        mode = RouteModeStore.appGroup.load()
        isLoading = false
    }

    private func select(_ newMode: RouteMode) {
        guard newMode != mode else { return }
        mode = newMode
        isApplying = true
        Task {
            defer { isApplying = false }
            RouteModeStore.appGroup.save(newMode)
            do {
                let profileID = await SharedPreferences.selectedProfileID.get()
                if profileID > 0,
                   let profile = try? await ProfileManager.get(profileID),
                   SubscriptionManager.isSubscription(profile)
                {
                    try await SubscriptionManager.setRouteMode(profile: profile, mode: newMode)
                    environments.profileUpdate.send()
                }
            } catch {
                alert = AlertState(
                    title: String(localized: "Apply Global Route Mode Failed"),
                    message: SubscriptionManager.redact(error.localizedDescription)
                )
            }
        }
    }
}
