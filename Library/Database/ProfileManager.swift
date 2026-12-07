import Foundation
import GRDB

public enum ProfileManager {
    public nonisolated static func create(_ profile: Profile) async throws {
        profile.order = try await nextOrder()
        try await Database.sharedWriter.write { db in
            try profile.insert(db, onConflict: .fail)
        }
    }

    public nonisolated static func get(_ profileID: Int64) async throws -> Profile? {
        try await Database.sharedWriter.read { db in
            try Profile.fetchOne(db, id: profileID)
        }
    }

    public nonisolated static func get(by profileName: String) async throws -> Profile? {
        try await Database.sharedWriter.read { db in
            try Profile.filter(Column("name") == profileName).fetchOne(db)
        }
    }

    public nonisolated static func delete(_ profile: Profile) async throws {
        try await ensureDeletable([profile])
        _ = try await Database.sharedWriter.write { db in
            try profile.delete(db)
        }
        SubscriptionManager.removeFiles(for: profile)
        if await SharedPreferences.selectedProfileID.get() == profile.id {
            await SharedPreferences.selectedProfileID.set(-1)
        }
    }

    public nonisolated static func delete(by id: Int64) async throws {
        _ = try await Database.sharedWriter.write { db in
            try Profile.deleteOne(db, id: id)
        }
    }

    public nonisolated static func delete(_ profileList: [Profile]) async throws -> Int {
        try await ensureDeletable(profileList)
        let deleted = try await Database.sharedWriter.write { db in
            try Profile.deleteAll(db, keys: profileList.map {
                ["id": $0.id!]
            })
        }
        for profile in profileList {
            SubscriptionManager.removeFiles(for: profile)
        }
        let selected = await SharedPreferences.selectedProfileID.get()
        if profileList.contains(where: { $0.id == selected }) {
            await SharedPreferences.selectedProfileID.set(-1)
        }
        return deleted
    }

    public nonisolated static func delete(by id: [Int64]) async throws -> Int {
        try await Database.sharedWriter.write { db in
            try Profile.deleteAll(db, ids: id)
        }
    }

    /// Refuses to delete the selected profile while its tunnel is connected.
    /// This covers every delete entry point, including swipe-to-delete.
    private nonisolated static func ensureDeletable(_ profileList: [Profile]) async throws {
        let selected = await SharedPreferences.selectedProfileID.get()
        guard profileList.contains(where: { $0.id == selected }) else { return }
        if let extensionProfile = try? await ExtensionProfile.load(),
           await extensionProfile.status == .connected
        {
            throw NSError(domain: "ProfileManager", code: 409, userInfo: [
                NSLocalizedDescriptionKey: String(localized: "Disconnect the VPN before deleting the selected subscription."),
            ])
        }
    }

    /// M0 used a DEBUG-only profile called "M0 Direct". It must never appear in
    /// the personal build after an upgrade.
    public nonisolated static func isLegacyM0DebugProfile(_ profile: Profile) -> Bool {
        profile.name == "M0 Direct" || profile.path == "Library/m0-direct.json"
    }

    public nonisolated static func removeLegacyM0DebugProfile() async {
        guard let profiles = try? await list() else { return }
        let legacy = profiles.filter(isLegacyM0DebugProfile)
        guard !legacy.isEmpty else {
            try? FileManager.default.removeItem(
                at: FilePath.sharedDirectory.appendingPathComponent("Library/m0-direct.json")
            )
            return
        }
        let selected = await SharedPreferences.selectedProfileID.get()
        if legacy.contains(where: { $0.id == selected }) {
            if let extensionProfile = try? await ExtensionProfile.load(),
               await extensionProfile.status.isConnected
            {
                try? await extensionProfile.stop()
            }
            await SharedPreferences.selectedProfileID.set(-1)
        }
        for profile in legacy {
            _ = try? await Database.sharedWriter.write { db in
                try profile.delete(db)
            }
            try? FileManager.default.removeItem(
                at: FilePath.sharedDirectory.appendingPathComponent(profile.path)
            )
        }
        try? FileManager.default.removeItem(
            at: FilePath.sharedDirectory.appendingPathComponent("Library/m0-direct.json")
        )
    }

    public nonisolated static func update(_ profile: Profile) async throws {
        _ = try await Database.sharedWriter.write { db in
            try profile.updateChanges(db)
        }
    }

    public nonisolated static func updateLastUpdated(_ profileID: Int64, _ lastUpdated: Date) async throws {
        _ = try await Database.sharedWriter.write { db in
            try Profile.filter(id: profileID).updateAll(db, Column("lastUpdated").set(to: lastUpdated))
        }
    }

    public nonisolated static func update(_ profileList: [Profile]) async throws {
        // TODO: batch update
        try await Database.sharedWriter.write { db in
            for profile in profileList {
                try profile.updateChanges(db)
            }
        }
    }

    public nonisolated static func list() async throws -> [Profile] {
        try await Database.sharedWriter.read { db in
            try Profile.all().order(Column("order").asc).fetchAll(db)
        }
    }

    public nonisolated static func listRemote() async throws -> [Profile] {
        try await Database.sharedWriter.read { db in
            try Profile.filter(Column("type") == ProfileType.remote.rawValue).order(Column("order").asc).fetchAll(db)
        }
    }

    public nonisolated static func listAutoUpdateEnabled() async throws -> [Profile] {
        try await Database.sharedWriter.read { db in
            try Profile.filter(Column("autoUpdate") == true).order(Column("order").asc).fetchAll(db)
        }
    }

    public nonisolated static func nextID() async throws -> Int64 {
        try await Database.sharedWriter.read { db in
            if let lastProfile = try Profile.select(Column("id")).order(Column("id").desc).fetchOne(db) {
                return lastProfile.id! + 1
            } else {
                return 1
            }
        }
    }

    private nonisolated static func nextOrder() async throws -> UInt32 {
        try await Database.sharedWriter.read { db in
            try UInt32(Profile.fetchCount(db))
        }
    }

    public nonisolated static func uniqueName(_ baseName: String) async throws -> String {
        let profiles = try await list()
        let existingNames = Set(profiles.map(\.name))
        if !existingNames.contains(baseName) {
            return baseName
        }
        var counter = 1
        while true {
            let candidate = "\(baseName) (\(counter))"
            if !existingNames.contains(candidate) {
                return candidate
            }
            counter += 1
        }
    }
}
