import Foundation

/// Centralized branding & configuration constants.
/// Values are automatically read from `Config.xcconfig` via `Info.plist`.
public enum AppBrand {
    public static let displayName: String =
        string(forKey: "AppDisplayName") ?? "MyVPN"

    public static let appGroupID: String =
        string(forKey: "AppGroupID") ?? "group.com.example.myvpn"

    public static let tunnelBundleID: String =
        string(forKey: "TunnelBundleID") ?? "com.example.myvpn.tunnel"

    public static let urlScheme: String =
        string(forKey: "AppURLScheme") ?? "myvpn"

    public static let version: String =
        string(forKey: "CFBundleShortVersionString") ?? "1.0.0"

    public static let buildNumber: String =
        string(forKey: "CFBundleVersion") ?? "1"

    public static let loggingSubsystem: String =
        Bundle.main.bundleIdentifier ?? "com.example.myvpn"

    /// Local loopback SOCKS5 port shared between LibXray and Tun2SocksKit.
    public static let localSocksPort: Int = 10808

    /// Key used in `startVPNTunnel(options:)` to pass Xray JSON configuration to the extension.
    public static let configOptionKey = "xrayConfigData"

    /// Key used in `startVPNTunnel(options:)` for tunnel network settings flags.
    public static let bypassLANOptionKey = "bypassLAN"

    /// Default URL for latency/ping checks.
    public static let defaultTestURL = "https://www.gstatic.com/generate_204"

    /// Shared directory inside the App Group container (accessible from both app & extension).
    public static func sharedContainerURL() -> URL {
        if let url = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID) {
            return url
        }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
    }

    public static func geoDataDirectoryURL() -> URL {
        let dir = sharedContainerURL().appendingPathComponent("GeoData", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    public static func lastConfigFileURL() -> URL {
        sharedContainerURL().appendingPathComponent("active-xray-config.json")
    }

    public static func hasGeoAssets(in directory: URL = geoDataDirectoryURL()) -> Bool {
        ["geoip.dat", "geosite.dat"].allSatisfy { name in
            let url = directory.appendingPathComponent(name)
            guard
                let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                values.isRegularFile == true,
                let size = values.fileSize
            else {
                return false
            }
            return size > 0
        }
    }

    private static func string(forKey key: String) -> String? {
        guard let value = Bundle.main.object(forInfoDictionaryKey: key) as? String else {
            return nil
        }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.hasPrefix("$(") else { return nil }
        return trimmed
    }
}
