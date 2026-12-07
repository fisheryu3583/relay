#if os(iOS)
    import SwiftUI
    import UIKit

    @MainActor
    public struct SubscriptionQRCodeSheet: View {
        private let profileName: String
        private let remoteURL: String

        @Environment(\.dismiss) private var dismiss
        @State private var qrImage: UIImage?
        @State private var copied = false

        public init(profileName: String, remoteURL: String) {
            self.profileName = profileName
            self.remoteURL = remoteURL
        }

        public var body: some View {
            NavigationStackCompat {
                ScrollView {
                    VStack(spacing: 18) {
                        qrCard
                        urlBlock
                        actionRow
                        warningCard
                    }
                    .padding(20)
                }
                .navigationTitle("Share Subscription")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Done") { dismiss() }
                    }
                }
            }
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
            .task {
                guard qrImage == nil else { return }
                if let cgImage = SubscriptionQRCode.makeCGImage(for: remoteURL) {
                    qrImage = UIImage(cgImage: cgImage)
                }
            }
        }

        private var qrCard: some View {
            VStack(spacing: 10) {
                if let qrImage {
                    Image(uiImage: qrImage)
                        .interpolation(.none)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: 280, maxHeight: 280)
                        .accessibilityLabel("Subscription QR Code")
                } else {
                    Image(systemName: "qrcode")
                        .font(.system(size: 90))
                        .foregroundStyle(.secondary)
                        .frame(width: 280, height: 280)
                }
            }
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color.white)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(Color.primary.opacity(0.08), lineWidth: 1)
            )
            .accessibilityIdentifier("M4SubscriptionQRCode")
        }

        private var urlBlock: some View {
            VStack(spacing: 5) {
                Text(profileName)
                    .font(.headline)
                    .lineLimit(1)
                Text(remoteURL)
                    .font(.footnote.monospaced())
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity)
        }

        private var actionRow: some View {
            HStack(spacing: 12) {
                Button {
                    copyURL()
                } label: {
                    Label(copied ? String(localized: "Copied") : String(localized: "Copy Link"), systemImage: copied ? "checkmark.circle.fill" : "doc.on.doc")
                        .font(.subheadline.weight(.medium))
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                }
                .buttonStyle(.plain)
                .foregroundStyle(copied ? Color.green : Color.accentColor)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color(uiColor: .secondarySystemGroupedBackground))
                )
                .accessibilityIdentifier("M4CopySubscriptionURL")

                if let url = URL(string: remoteURL) {
                    ShareLink(item: url) {
                        Label("Share", systemImage: "square.and.arrow.up")
                            .font(.subheadline.weight(.medium))
                            .frame(maxWidth: .infinity)
                            .frame(height: 44)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.tint)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Color(uiColor: .secondarySystemGroupedBackground))
                    )
                    .accessibilityIdentifier("M4ShareSubscriptionURL")
                }
            }
        }

        private var warningCard: some View {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "exclamationmark.shield.fill")
                    .foregroundStyle(.orange)
                    .padding(.top, 1)
                Text("The QR code contains subscription credentials. Anyone who has it can use them, so do not share it publicly.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.orange.opacity(0.1))
            )
        }

        private func copyURL() {
            UIPasteboard.general.string = remoteURL
            withAnimation {
                copied = true
            }
            Task {
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                await MainActor.run {
                    withAnimation {
                        copied = false
                    }
                }
            }
        }
    }
#endif
