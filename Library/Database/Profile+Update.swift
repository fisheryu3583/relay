import Foundation
import GRDB
import Libbox

public extension Notification.Name {
    /// Posted after a background auto-update writes a profile. UI views reload
    /// from this instead of waiting for the next scene activation.
    static let profileUpdated = Notification.Name("io.nekohasekai.sing-box.profile-updated")
}

public extension Profile {
    nonisolated func updateRemoteProfile() async throws {
        if type != .remote {
            return
        }
        if SubscriptionManager.isSubscription(self) {
            _ = try await SubscriptionManager.update(profile: self)
            try await onProfileUpdated()
            return
        }
        let url = remoteURL
        let remoteContent = try await HTTPClient.getStringAsync(url)
        try await BlockingIO.run {
            var error: NSError?
            LibboxCheckConfig(remoteContent, &error)
            if let error {
                throw error
            }
        }
        await MainActor.run {
            lastUpdated = Date()
        }
        try await ProfileManager.update(self)
        do {
            let oldContent = try await readAsync()
            if oldContent == remoteContent {
                return
            }
        } catch {}
        try await writeAsync(remoteContent)
        try await onProfileUpdated()
    }

    nonisolated func onProfileUpdated() async throws {
        if await SharedPreferences.selectedProfileID.get() == id {
            if let profile = try? await ExtensionProfile.load() {
                if await profile.status.isConnectedStrict {
                    try await profile.reloadService()
                }
            }
        }
    }
}

public extension Profile {
    static let minAutoUpdateInterval: TimeInterval = 15 * 60
    static let defaultAutoUpdateInterval: TimeInterval = 60 * 60

    var autoUpdateIntervalOrDefault: TimeInterval {
        if autoUpdateInterval > 0 {
            return max(TimeInterval(autoUpdateInterval) * 60, Profile.minAutoUpdateInterval)
        } else {
            return Profile.defaultAutoUpdateInterval
        }
    }
}
