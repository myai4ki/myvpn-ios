import Foundation
import Security

// MARK: - Subscription Metadata & Headers (Chumpy / Hiddify / Remnawave)

public struct SubscriptionMetadata: Sendable {
    public var title: String?
    public var uploadBytes: Int64 = 0
    public var downloadBytes: Int64 = 0
    public var totalBytes: Int64 = 0
    public var expireEpochSeconds: Int64 = 0
    public var updateIntervalHours: Int?
    public var logoURL: String?
    public var supportURL: String?
    public var webPageURL: String?
    public var announcement: String?
    public var geoipURL: String?
    public var geositeURL: String?
}

public enum SubscriptionHeaders {
    private static let bodyKeys: Set<String> = [
        "subscription-userinfo",
        "profile-title",
        "profile-update-interval",
        "routing",
        "profile-logo",
        "support-url",
        "profile-web-page-url",
        "announce",
    ]

    public static func bodyParameter(from line: String) -> (key: String, value: String)? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("#"), let colon = trimmed.firstIndex(of: ":") else { return nil }
        let key = trimmed[trimmed.index(after: trimmed.startIndex)..<colon]
            .trimmingCharacters(in: .whitespaces)
            .lowercased()
        guard bodyKeys.contains(key) else { return nil }
        let value = trimmed[trimmed.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        return (key, value)
    }

    public static func parseResponse(headers: [AnyHashable: Any], body: String) -> SubscriptionMetadata {
        var map: [String: String] = [:]
        // 1. Body comments first (lower priority than HTTP headers).
        for line in body.components(separatedBy: .newlines) {
            if let (k, v) = bodyParameter(from: line), !v.isEmpty, map[k] == nil {
                map[k] = v
            }
        }
        // 2. HTTP headers override body comments.
        for (rawKey, rawValue) in headers {
            let key = String(describing: rawKey).lowercased()
            let value = String(describing: rawValue).trimmingCharacters(in: .whitespacesAndNewlines)
            if !value.isEmpty {
                map[key] = value
            }
        }

        var meta = SubscriptionMetadata()
        if let userinfo = map["subscription-userinfo"] {
            parseUserinfo(userinfo, into: &meta)
        }
        if let title = map["profile-title"] {
            meta.title = parseTitle(title)
        }
        if meta.title == nil, let cd = map["content-disposition"] {
            meta.title = parseFilename(cd)
        }
        if let interval = map["profile-update-interval"] {
            let first = interval.split(separator: ";").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
            if let hours = Double(first), hours > 0 {
                meta.updateIntervalHours = max(1, Int(hours))
            }
        }
        if let logo = map["profile-logo"], let clean = safeWebURL(logo) {
            meta.logoURL = clean
        }
        if let support = map["support-url"], let clean = safeWebURL(support) {
            meta.supportURL = clean
        }
        if let web = map["profile-web-page-url"], let clean = safeWebURL(web) {
            meta.webPageURL = clean
        }
        if let announce = map["announce"] {
            meta.announcement = parseAnnouncement(announce)
        }
        if let routing = map["routing"] {
            let urls = parseHappGeoURLs(routing)
            meta.geoipURL = urls.geoip
            meta.geositeURL = urls.geosite
        }
        return meta
    }

    private static func parseUserinfo(_ value: String, into meta: inout SubscriptionMetadata) {
        for part in value.split(separator: ";") {
            let pair = part.split(separator: "=", maxSplits: 1)
            guard pair.count == 2 else { continue }
            let key = pair[0].trimmingCharacters(in: .whitespaces).lowercased()
            guard let num = Int64(pair[1].trimmingCharacters(in: .whitespaces)) else { continue }
            switch key {
            case "upload": meta.uploadBytes = num
            case "download": meta.downloadBytes = num
            case "total": meta.totalBytes = num
            case "expire": meta.expireEpochSeconds = num
            default: break
            }
        }
    }

    public static func parseTitle(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.lowercased().hasPrefix("base64:") {
            let payload = String(trimmed.dropFirst("base64:".count))
            return LinkUtils.decodeBase64(payload)?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty
        }
        return LinkUtils.decodeURIComponent(trimmed).trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty
    }

    private static func parseAnnouncement(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let text: String
        if trimmed.lowercased().hasPrefix("base64:") {
            guard let decoded = LinkUtils.decodeBase64(String(trimmed.dropFirst("base64:".count))) else {
                return nil
            }
            text = decoded
        } else {
            text = trimmed
        }
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }
        return String(cleaned.prefix(4096))
    }

    private static func parseFilename(_ header: String) -> String? {
        let parts = header.split(separator: ";")
        var fallback: String?
        for part in parts {
            let p = part.trimmingCharacters(in: .whitespaces)
            let lower = p.lowercased()
            if lower.hasPrefix("filename*=") {
                let raw = String(p.dropFirst("filename*=".count)).trimmingCharacters(in: CharacterSet(charactersIn: "\""))
                let pieces = raw.split(separator: "'", maxSplits: 2).map(String.init)
                if pieces.count == 3, pieces[0].lowercased() == "utf-8" {
                    return stripExtensions(LinkUtils.decodeURIComponent(pieces[2]))
                }
            } else if lower.hasPrefix("filename=") {
                let raw = String(p.dropFirst("filename=".count)).trimmingCharacters(in: CharacterSet(charactersIn: "\""))
                fallback = stripExtensions(raw)
            }
        }
        return fallback
    }

    private static func stripExtensions(_ name: String) -> String? {
        var result = name
        for ext in [".txt", ".list", ".json", ".yaml"] where result.lowercased().hasSuffix(ext) {
            result = String(result.dropLast(ext.count))
        }
        return result.nonEmpty
    }

    private static func safeWebURL(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count <= 8192,
              let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              url.user == nil, url.password == nil else {
            return nil
        }
        return url.absoluteString
    }

    private static func parseHappGeoURLs(_ header: String) -> (geoip: String?, geosite: String?) {
        var payload = header.trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["happ://routing/onadd/", "happ://routing/add/", "incy://routing/onadd/", "incy://routing/add/"] {
            if payload.lowercased().hasPrefix(prefix) {
                payload = LinkUtils.decodeURIComponent(String(payload.dropFirst(prefix.count)))
                break
            }
        }
        let jsonText = payload.hasPrefix("{") ? payload : (LinkUtils.decodeBase64(payload) ?? "")
        guard let data = jsonText.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return (nil, nil)
        }
        var geoip: String?
        var geosite: String?
        for (k, v) in obj {
            guard let s = v as? String, let clean = safeWebURL(s) else { continue }
            if k.lowercased() == "geoipurl" { geoip = clean }
            if k.lowercased() == "geositeurl" { geosite = clean }
        }
        return (geoip, geosite)
    }
}

// MARK: - Happ / INCY Client Fingerprint Headers

public enum HappSpoof {
    public static let defaultHappVersion = "4.11.2"
    public static let defaultIncyVersion = "4.0.1"

    public static func randomUserId() -> String {
        var digits = String(Int.random(in: 1...9))
        for _ in 0..<19 {
            digits.append(String(Int.random(in: 0...9)))
        }
        return digits
    }

    public static func randomHwid() -> String {
        var bytes = [UInt8](repeating: 0, count: 8)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    public static func headers(for settings: AppSettings) -> [String: String] {
        let appName = AppBrand.displayName
        let appVersion = AppBrand.version
        guard settings.spoofMode != .off else {
            return [
                "User-Agent": "\(appName)/\(appVersion) (iOS) v2rayNG/1.10"
            ]
        }

        let isIncy = settings.spoofMode == .incy
        let clientName = isIncy ? "INCY" : "Happ"
        let clientVersion = isIncy ? defaultIncyVersion : defaultHappVersion
        let v = ProcessInfo.processInfo.operatingSystemVersion
        let osVersion = v.patchVersion > 0 ? "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)" : "\(v.majorVersion).\(v.minorVersion)"
        let deviceModel = hardwareModelIdentifier()
        let locale = Locale.current.language.languageCode?.identifier ?? "en"
        let userId = settings.happUserId.isEmpty ? randomUserId() : settings.happUserId
        let hwid = settings.happHwid.isEmpty ? randomHwid() : settings.happHwid

        var headers: [String: String] = [
            "User-Agent": "\(clientName)/\(clientVersion)/iOS/\(appName)/\(appVersion)/\(userId)",
            "x-device-locale": locale,
            "x-device-os": "iOS",
            "x-ver-os": osVersion,
            "x-device-model": deviceModel,
        ]
        if settings.sendHwid {
            headers["x-hwid"] = hwid
            if isIncy {
                headers["X-Device-ID"] = hwid
            }
        }
        return headers
    }

    private static func hardwareModelIdentifier() -> String {
        var systemInfo = utsname()
        uname(&systemInfo)
        let mirror = Mirror(reflecting: systemInfo.machine)
        let id = mirror.children.reduce("") { result, element in
            guard let value = element.value as? Int8, value != 0 else { return result }
            return result + String(UnicodeScalar(UInt8(value)))
        }
        return id.isEmpty ? "iPhone15,2" : id
    }
}

private extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}
