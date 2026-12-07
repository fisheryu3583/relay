import Foundation
import Library
import SwiftUI

public enum NavigationPage: Int, CaseIterable, Identifiable {
    public var id: Self {
        self
    }

    case dashboard
    #if !os(tvOS)
        case groups
        case connections
    #endif
    case subscriptions
    case logs
    case tools
    case settings
}

public extension NavigationPage {
    init?(snapshotValue: String) {
        switch snapshotValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "dashboard":
            self = .dashboard
        case "subscriptions":
            self = .subscriptions
        case "logs":
            self = .logs
        case "tools":
            self = .tools
        case "settings":
            self = .settings
        #if !os(tvOS)
            case "groups":
                self = .groups
            case "connections":
                self = .connections
        #endif
        default:
            return nil
        }
    }

    #if !os(tvOS)
        static var sidebarDefaultPages: [NavigationPage] {
            #if os(iOS)
                [.subscriptions, .logs, .settings]
            #else
                [.logs, .settings]
            #endif
        }
    #endif

    #if os(iOS)
        static var tabPages: [NavigationPage] {
            [.dashboard, .subscriptions, .logs, .settings]
        }
    #endif

    var label: some View {
        Label(title, systemImage: iconImage)
            .tint(.textColor)
    }

    var title: String {
        switch self {
        case .dashboard:
            #if os(iOS)
                return String(localized: "Home")
            #else
                return String(localized: "Dashboard")
            #endif
        #if !os(tvOS)
            case .groups:
                return String(localized: "Groups")
            case .connections:
                return String(localized: "Connections")
        #endif
        case .subscriptions:
            return String(localized: "Subscriptions")
        case .logs:
            return String(localized: "Logs")
        case .tools:
            return String(localized: "Tools")
        case .settings:
            return String(localized: "Settings")
        }
    }

    private var iconImage: String {
        switch self {
        case .dashboard:
            #if os(iOS)
                return "house.fill"
            #else
                return "text.and.command.macwindow"
            #endif
        #if !os(tvOS)
            case .groups:
                return "rectangle.3.group.fill"
            case .connections:
                return "list.bullet.rectangle.portrait.fill"
        #endif
        case .subscriptions:
            return "link"
        case .logs:
            return "list.bullet.rectangle"
        case .tools:
            return "terminal.fill"
        case .settings:
            return "gear.circle.fill"
        }
    }

    @MainActor
    var contentView: some View {
        Group {
            switch self {
            case .dashboard:
                DashboardView()
            #if !os(tvOS)
                case .groups:
                    GroupListView()
                case .connections:
                    ConnectionListView()
            #endif
            case .subscriptions:
                #if os(iOS)
                    M4SubscriptionListView()
                #else
                    DashboardView()
                #endif
            case .logs:
                LogView()
            case .tools:
                ToolsView()
            case .settings:
                SettingView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        #if os(iOS)
            .background(Color(uiColor: .systemGroupedBackground))
        #endif
    }

    #if !os(tvOS)
        @MainActor
        func visible(_ profile: ExtensionProfile?) -> Bool {
            switch self {
            case .groups, .connections:
                return profile?.status.isConnectedStrict == true
            case .tools:
                // M3 personal build hides the toolbox (Tailscale, terminal,
                // remote control, OpenVPN/OpenConnect, USB/IP, network tests).
                return false
            default:
                return true
            }
        }
    #endif
}
