import Foundation

enum AppConstants {
    /// Resolves the active App Group identifier reliably across Xcode builds,
    /// AltStore/SideStore (`ALTAppGroups` rewriting), and Sideloadly bundle ID rewriting.
    static let appGroupID: String = {
        var candidates: [String] = []

        // 1. AltStore / SideStore rewritten App Groups list
        if let altGroups = Bundle.main.object(forInfoDictionaryKey: "ALTAppGroups") as? [String] {
            for g in altGroups where !g.isEmpty && !g.contains("$(") {
                candidates.append(g)
            }
        }

        // 2. Derived from current signed bundle ID (strip .broadcast suffix if inside extension)
        if let bundleID = Bundle.main.bundleIdentifier, !bundleID.isEmpty {
            let mainID: String
            if bundleID.hasSuffix(".broadcast") {
                mainID = String(bundleID.dropLast(".broadcast".count))
            } else {
                mainID = bundleID
            }
            candidates.append("group.\(mainID)")
        }

        // 3. Explicit Info.plist value injected at build time
        if let configured = Bundle.main.object(forInfoDictionaryKey: "AppGroupIdentifier") as? String,
           !configured.isEmpty,
           !configured.contains("$(") {
            candidates.append(configured)
        }

        candidates.append("group.com.gametranslate.app")

        // Pick the first candidate that actually resolves to a valid container on this device
        for candidate in candidates {
            if FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: candidate) != nil {
                return candidate
            }
        }

        return candidates.first ?? "group.com.gametranslate.app"
    }()

    /// Resolves the Broadcast Upload Extension bundle ID automatically by inspecting
    /// the embedded `.appex` inside PlugIns/ first (survives AltStore/Sideloadly re-signing!).
    static let broadcastExtensionBundleID: String = {
        if let plugInsURL = Bundle.main.builtInPlugInsURL,
           let items = try? FileManager.default.contentsOfDirectory(
               at: plugInsURL,
               includingPropertiesForKeys: nil
           ) {
            for item in items where item.pathExtension == "appex" {
                if let extBundle = Bundle(url: item),
                   let extID = extBundle.bundleIdentifier,
                   !extID.isEmpty {
                    return extID
                }
            }
        }

        if let mainID = Bundle.main.bundleIdentifier, !mainID.isEmpty {
            return "\(mainID).broadcast"
        }

        if let configured = Bundle.main.object(forInfoDictionaryKey: "BroadcastExtensionBundleID") as? String,
           !configured.isEmpty,
           !configured.contains("$(") {
            return configured
        }

        return "com.gametranslate.app.broadcast"
    }()

    /// Shared container directory accessible by both Main App and Broadcast Extension.
    static var sharedContainerURL: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID)
    }

    /// Shared UserDefaults backed by App Group.
    static var sharedDefaults: UserDefaults {
        UserDefaults(suiteName: appGroupID) ?? .standard
    }

    /// File URL where Broadcast Extension writes the latest cropped JPEG frame.
    static var latestFrameURL: URL? {
        sharedContainerURL?.appendingPathComponent("latest_frame.jpg")
    }

    /// File URL where Broadcast Extension writes metadata about the latest frame / status.
    static var latestFrameMetaURL: URL? {
        sharedContainerURL?.appendingPathComponent("latest_frame_meta.json")
    }

    /// Darwin notification names used for lightweight cross-process signaling.
    enum Notifications {
        static let newFrameAvailable = "com.gametranslate.notification.newFrame"
        static let broadcastStarted = "com.gametranslate.notification.broadcastStarted"
        static let broadcastFinished = "com.gametranslate.notification.broadcastFinished"
        static let settingsUpdated = "com.gametranslate.notification.settingsUpdated"
    }
}
