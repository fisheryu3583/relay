import Libbox
import Library
import Perception
import SwiftUI

@MainActor
public struct DashboardView: View {
    @EnvironmentModel private var environments: ExtensionEnvironments
    @State private var coordinator = DashboardViewModel()
    @State private var cardConfiguration = DashboardCardConfiguration()

    #if os(macOS)
        @Environment(\.controlActiveState) private var controlActiveState
        @Environment(\.cardConfigurationVersion) private var cardConfigurationVersion
    #endif

    public init() {}

    public var body: some View {
        WithPerceptionTracking {
            @Bindable var environments = environments
            @Bindable var coordinator = coordinator
            content
                .alert($coordinator.alert)
                .onAppear {
                    coordinator.setEnvironments(environments)
                    if cardConfiguration.isLoading {
                        Task { await cardConfiguration.reload() }
                    }
                    #if os(macOS)
                        Task { await coordinator.reload() }
                    #endif
                }
            #if os(tvOS)
                .navigationDestination(item: $environments.pendingImportRemoteProfile) { request in
                    NewProfileView(.init(name: request.name, url: request.url))
                        .environmentModel(environments)
                        .onDisappear {
                            environments.profileUpdate.send()
                        }
                        .toolbar {
                            ToolbarItemGroup(placement: .topBarLeading) {
                                BackButton()
                            }
                        }
            }
            #else
            .sheet(item: $environments.pendingImportRemoteProfile) { request in
                #if os(iOS)
                    importRemoteProfileSheet(for: request)
                        .environment(\.tabBottomInset, 0)
                #else
                    importRemoteProfileSheet(for: request)
                #endif
            }
            #endif
            #if os(macOS)
                .onChangeCompat(of: controlActiveState) { state in
                    guard state != .inactive, Variant.useSystemExtension, !coordinator.isLoading else { return }
                    Task { await coordinator.reload() }
            }
            .onChangeCompat(of: cardConfigurationVersion) { _ in
                Task { await cardConfiguration.reload() }
            }
            #endif
        }
    }

    private func importRemoteProfileSheet(for request: ImportRemoteProfileRequest) -> some View {
        NavigationSheet(title: "Import Profile", onDismiss: {
            environments.profileUpdate.send()
        }, content: {
            NewProfileView(.init(name: request.name, url: request.url))
                .environmentModel(environments)
        })
    }

    @ViewBuilder
    private var content: some View {
        #if os(macOS)
            if Variant.useSystemExtension, !coordinator.systemExtensionInstalled {
                FormView {
                    InstallSystemExtensionButton {
                        await coordinator.reload()
                    }
                }
            } else {
                mainContent
            }
        #else
            mainContent
        #endif
    }

    @ViewBuilder
    private var mainContent: some View {
        #if os(iOS)
            if environments.remoteServer != nil {
                RemoteDashboardView(commandClient: environments.commandClient, cardConfiguration: cardConfiguration)
            } else {
                M4HomeView()
            }
        #else
            if environments.remoteServer != nil {
                RemoteDashboardView(commandClient: environments.commandClient, cardConfiguration: cardConfiguration)
            } else if environments.extensionProfileLoading {
                ProgressView()
            } else if let profile = environments.extensionProfile {
                activeDashboardView
                    .environmentModel(profile)
                    .onChangeCompat(of: profile.status) { status in
                        if Variant.useSystemExtension, status == .connected {
                            UserServiceEndpointPublisher.shared.refreshEndpointRegistration()
                            UserServiceEndpointPublisher.shared.checkExtensionRequirements()
                        }
                    }
            } else {
                FormView {
                    InstallProfileButton {
                        await environments.reload()
                    }
                }
            }
        #endif
    }

    private var activeDashboardView: some View {
        ActiveDashboardView(coordinator: coordinator, cardConfiguration: cardConfiguration)
    }
}
