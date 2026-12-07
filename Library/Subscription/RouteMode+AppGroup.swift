import Foundation

public extension RouteModeStore {
    /// App Group-backed store shared by the app and the network extension.
    static var appGroup: RouteModeStore {
        if let store = RouteModeStore(suiteName: AppConfiguration.appGroupID) {
            return store
        }
        NSLog("[M2] App Group defaults unavailable; route mode uses the local defaults domain")
        return RouteModeStore(defaults: .standard)
    }
}
