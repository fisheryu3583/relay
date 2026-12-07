import Foundation

public enum SubscriptionStorage {
    /// Profile paths are relative to `FilePath.sharedDirectory`. Keep the
    /// sidecar path relative too: `URL(fileURLWithPath:)` would resolve it
    /// against the process working directory.
    public static func metadataPath(forProfilePath path: String) -> String {
        (path as NSString).deletingPathExtension + ".subscription.json"
    }
}
