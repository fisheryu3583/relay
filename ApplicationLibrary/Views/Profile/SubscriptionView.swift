import Foundation
import Library
import Perception
import SwiftUI

@MainActor
public struct SubscriptionView: View {
    @EnvironmentModel private var environments: ExtensionEnvironments
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var url = ""
    @State private var userAgentPreset = UAChoice.singBox
    @State private var customUserAgent = ""
    @State private var autoUpdate = true
    @State private var interval = "60"
    @State private var isSaving = false
    @State private var alert: AlertState?

    private let onSuccess: ((Profile) async -> Void)?

    public init(onSuccess: ((Profile) async -> Void)? = nil) {
        self.onSuccess = onSuccess
    }

    public var body: some View {
        FormView {
            Section {
                FormItem("Name") {
                    TextField("Name", text: $name, prompt: Text("Required"))
                        .multilineTextAlignment(.trailing)
                        .accessibilityIdentifier("M1SubscriptionName")
                }
                FormItem("URL") {
                    TextField("URL", text: $url, prompt: Text("https://example.com/sub"))
                        .multilineTextAlignment(.trailing)
                        .accessibilityIdentifier("M1SubscriptionURL")
                        #if os(iOS)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        #endif
                }
                FormPicker("User-Agent", options: UAChoice.allCases.map { FormPickerOption($0, $0.title) }, selection: $userAgentPreset)
                if userAgentPreset == .custom {
                    FormItem("Custom UA") {
                        TextField("Custom UA", text: $customUserAgent, prompt: Text("Required"))
                            .multilineTextAlignment(.trailing)
                            .accessibilityIdentifier("M1SubscriptionCustomUA")
                            #if os(iOS)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                            #endif
                    }
                }
                Toggle("Auto Update", isOn: $autoUpdate)
                FormItem("Update Interval") {
                    TextField("Update Interval", text: $interval, prompt: Text("In Minutes"))
                        .multilineTextAlignment(.trailing)
                        #if os(iOS)
                            .keyboardType(.numberPad)
                        #endif
                }
            } footer: {
                Text("Supports Base64 / URI lists, Clash YAML, SIP008 and sing-box JSON. HTTPS is required; HTTP is allowed for local test servers.")
            }

            Section {
                if isSaving {
                    HStack {
                        Spacer()
                        ProgressView()
                        Spacer()
                    }
                } else {
                    FormButton {
                        create()
                    } label: {
                        Label("Add Subscription", systemImage: "link.badge.plus")
                    }
                    .accessibilityIdentifier("M1SubscriptionCreate")
                }
            }
        }
        .alert($alert)
        .navigationTitle("Add Subscription")
        #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
        #endif
    }

    private func create() {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedURL = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            alert = AlertState(errorMessage: String(localized: "Missing subscription name"))
            return
        }
        guard !trimmedURL.isEmpty else {
            alert = AlertState(errorMessage: String(localized: "Missing subscription URL"))
            return
        }
        let userAgent = userAgentPreset == .custom ? customUserAgent.trimmingCharacters(in: .whitespacesAndNewlines) : userAgentPreset.userAgent
        guard !userAgent.isEmpty else {
            alert = AlertState(errorMessage: String(localized: "Missing User-Agent"))
            return
        }
        let minutes = Int32(interval.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 60
        isSaving = true
        Task {
            defer { isSaving = false }
            do {
                let profile = try await SubscriptionManager.create(
                    name: trimmedName,
                    url: trimmedURL,
                    userAgent: userAgent,
                    autoUpdate: autoUpdate,
                    autoUpdateInterval: max(minutes, 15)
                )
                await SharedPreferences.selectedProfileID.set(profile.mustID)
                try await ProfileUpdateTask.configure()
                environments.profileUpdate.send()
                if let onSuccess {
                    await onSuccess(profile)
                }
                dismiss()
            } catch {
                alert = AlertState(
                    title: String(localized: "Add Subscription Failed"),
                    message: SubscriptionManager.redact(error.localizedDescription)
                )
            }
        }
    }
}

public enum UAChoice: String, CaseIterable, Identifiable {
    case singBox
    case clash
    case safari
    case v2ray
    case shadowrocket
    case custom

    public var id: String {
        rawValue
    }

    var title: String {
        switch self {
        case .singBox:
            return "Cairnet"
        case .clash:
            return "Clash"
        case .safari:
            return "Safari"
        case .v2ray:
            return "V2Ray"
        case .shadowrocket:
            return "Shadowrocket"
        case .custom:
            return "Custom"
        }
    }

    var userAgent: String {
        switch self {
        case .singBox:
            return SubscriptionManager.defaultUserAgent
        case .clash:
            return "Clash/1.18.0"
        case .safari:
            return "Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Mobile/15E148 Safari/604.1"
        case .v2ray:
            return "v2rayN/6.31"
        case .shadowrocket:
            return "Shadowrocket/2.2.10"
        case .custom:
            return ""
        }
    }
}
