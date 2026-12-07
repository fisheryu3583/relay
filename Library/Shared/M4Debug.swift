import Foundation

/// Debug-only launch switches used by the M4 acceptance flow. They are compiled
/// out of Release builds so a normal user can never trigger them.
@MainActor
public enum M4Debug {
    #if DEBUG
        private static var autoImportConsumed = false
        private static var autoStartConsumed = false
    #endif

    public static func takeAutoImportURL() -> String? {
        #if DEBUG
            guard !autoImportConsumed else { return nil }
            guard let value = autoImportURL else { return nil }
            autoImportConsumed = true
            return value
        #else
            return nil
        #endif
    }

    public static var wantsAutoStart: Bool {
        #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-M4AutoStart") {
                return true
            }
            return ProcessInfo.processInfo.environment["M4_AUTO_START"] == "1"
        #else
            return false
        #endif
    }

    public static func takeAutoStart() -> Bool {
        #if DEBUG
            guard !autoStartConsumed, wantsAutoStart else { return false }
            autoStartConsumed = true
            return true
        #else
            return false
        #endif
    }

    public static func log(_ message: String) {
        #if DEBUG
            let url = FilePath.sharedDirectory
                .appendingPathComponent("Library/Caches/Working", isDirectory: true)
                .appendingPathComponent("M4-connect.log")
            try? FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let line = "\(Date().ISO8601Format()) \(message)\n"
            if let data = line.data(using: .utf8) {
                if FileManager.default.fileExists(atPath: url.path) {
                    if let handle = try? FileHandle(forWritingTo: url) {
                        try? handle.seekToEnd()
                        try? handle.write(contentsOf: data)
                        try? handle.close()
                    }
                } else {
                    try? data.write(to: url)
                }
            }
        #endif
    }

    public static var autoImportURL: String? {
        #if DEBUG
            let arguments = ProcessInfo.processInfo.arguments
            if let index = arguments.firstIndex(of: "-M4AutoImportURL"),
               index + 1 < arguments.count
            {
                let value = arguments[index + 1].trimmingCharacters(in: .whitespacesAndNewlines)
                if !value.isEmpty {
                    return value
                }
            }
            return ProcessInfo.processInfo.environment["M4_AUTO_IMPORT_URL"]
        #else
            return nil
        #endif
    }

    public static var forceOnboarding: Bool {
        #if DEBUG
            return ProcessInfo.processInfo.arguments.contains("-M4ForceOnboarding")
        #else
            return false
        #endif
    }

    public static var resetSubscriptions: Bool {
        #if DEBUG
            return ProcessInfo.processInfo.arguments.contains("-M4ResetSubscriptions")
        #else
            return false
        #endif
    }
}
