import Foundation

// MARK: - Link Helpers

public enum LinkUtils {
    /// Decodes standard or URL-safe Base64 (with or without `=` padding).
    public static func decodeBase64(_ input: String) -> String? {
        var cleaned = input
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\r", with: "")
            .replacingOccurrences(of: "\n", with: "")
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        guard !cleaned.isEmpty else { return nil }
        let remainder = cleaned.count % 4
        if remainder > 0 {
            cleaned += String(repeating: "=", count: 4 - remainder)
        }
        guard let data = Data(base64Encoded: cleaned, options: .ignoreUnknownCharacters) else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    /// Decodes base64 or returns the original string if decoding fails.
    public static func decode(_ input: String) -> String {
        decodeBase64(input) ?? input
    }

    public static func decodeURIComponent(_ value: String) -> String {
        value
            .replacingOccurrences(of: "+", with: " ")
            .removingPercentEncoding ?? value
    }

    public static func ipv6Brackets(_ host: String) -> String {
        let trimmed = host.trimmingCharacters(in: .whitespaces)
        if trimmed.contains(":") && !trimmed.hasPrefix("[") && !trimmed.hasSuffix("]") {
            return "[\(trimmed)]"
        }
        return trimmed
    }

    public static func stripBrackets(_ host: String) -> String {
        var s = host.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("[") && s.hasSuffix("]") {
            s.removeFirst()
            s.removeLast()
        }
        return s
    }

    public static func parsePort(_ value: String?) -> Int {
        guard let v = value?.trimmingCharacters(in: .whitespaces), let p = Int(v), (1...65535).contains(p) else {
            return 0
        }
        return p
    }

    public static func queryParams(_ components: URLComponents) -> [String: String] {
        var result: [String: String] = [:]
        for item in components.queryItems ?? [] {
            result[item.name] = item.value ?? ""
        }
        return result
    }

    public static func sanitizeURLString(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: " ", with: "%20")
    }
}

// MARK: - Share Link Parsers (ported from Chumpy / v2rayNG)

public enum LinkParsers {
    private static let defaultVMessSecurity = "auto"
    private static let defaultWGAddress = "172.16.0.2/32"
    private static let defaultWGMtu = 1420

    public static func parse(_ rawLink: String) -> ServerProfile? {
        var raw = rawLink.trimmingCharacters(in: .whitespacesAndNewlines)
        if raw.hasPrefix("\u{FEFF}") {
            raw.removeFirst()
            raw = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard let schemeRange = raw.range(of: "://") else { return nil }
        let scheme = raw[..<schemeRange.lowerBound].lowercased()
        let normalized = scheme + String(raw[schemeRange.lowerBound...])

        let parsed: ServerProfile?
        switch scheme {
        case "vmess": parsed = parseVMess(normalized)
        case "vless": parsed = parseVLESS(normalized)
        case "trojan": parsed = parseTrojan(normalized)
        case "ss": parsed = parseShadowsocks(normalized)
        case "socks", "socks5": parsed = parseSocks(normalized)
        case "hy2", "hysteria2": parsed = parseHysteria2(normalized)
        case "wireguard", "wg": parsed = parseWireGuardURI(normalized)
        default: parsed = nil
        }

        guard var profile = parsed, !profile.server.isEmpty, (1...65535).contains(profile.serverPort) else {
            return nil
        }
        switch profile.type {
        case .vmess, .vless, .trojan:
            guard !profile.password.isEmpty else { return nil }
        case .wireguard:
            guard !profile.wgSecretKey.isEmpty, !profile.publicKey.isEmpty else { return nil }
        case .shadowsocks:
            guard !profile.method.isEmpty, !profile.password.isEmpty else { return nil }
        default:
            break
        }
        profile.sourceLink = raw
        profile.linkKey = profile.computeLinkKey()
        return profile
    }

    public static func parseHTTPProxy(_ line: String) -> ServerProfile? {
        let raw = line.trimmingCharacters(in: .whitespacesAndNewlines)
        let isHTTPS = raw.lowercased().hasPrefix("https://")
        guard isHTTPS || raw.lowercased().hasPrefix("http://"),
              let components = URLComponents(string: LinkUtils.sanitizeURLString(raw)),
              let host = components.host, !host.isEmpty,
              let port = components.port, (1...65535).contains(port),
              components.path.isEmpty || components.path == "/",
              components.query == nil else {
            return nil
        }
        let user = components.user.map(LinkUtils.decodeURIComponent) ?? ""
        let pass = components.password.map(LinkUtils.decodeURIComponent) ?? ""
        if user.isEmpty && !pass.isEmpty { return nil }
        var profile = ServerProfile(
            type: .http,
            remarks: components.fragment.map(LinkUtils.decodeURIComponent) ?? "",
            sourceLink: raw,
            server: LinkUtils.stripBrackets(host),
            serverPort: port,
            password: pass,
            username: user,
            security: isHTTPS ? "tls" : ""
        )
        profile.linkKey = profile.computeLinkKey()
        return profile
    }

    /// Parses a WireGuard `.conf` INI file.
    public static func parseWireGuardConf(_ text: String) -> ServerProfile? {
        var interfaceParams: [String: String] = [:]
        var peerParams: [String: String] = [:]
        var section: String?
        var peerCount = 0

        for line in text.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
            let lower = trimmed.lowercased()
            if lower.hasPrefix("[interface]") {
                section = "interface"
            } else if lower.hasPrefix("[peer]") {
                peerCount += 1
                if peerCount > 1 { return nil }
                section = "peer"
            } else if trimmed.hasPrefix("[") {
                section = nil
            } else if let sec = section, let eq = trimmed.firstIndex(of: "=") {
                let key = trimmed[..<eq].trimmingCharacters(in: .whitespaces).lowercased()
                let val = trimmed[trimmed.index(after: eq)...].trimmingCharacters(in: .whitespaces)
                if sec == "interface" {
                    interfaceParams[key] = val
                } else {
                    peerParams[key] = val
                }
            }
        }

        guard let endpoint = peerParams["endpoint"], !endpoint.isEmpty,
              let privKey = interfaceParams["privatekey"], !privKey.isEmpty,
              let pubKey = peerParams["publickey"], !pubKey.isEmpty,
              let colon = endpoint.lastIndex(of: ":") else {
            return nil
        }

        let host = LinkUtils.stripBrackets(String(endpoint[..<colon]))
        let port = LinkUtils.parsePort(String(endpoint[endpoint.index(after: colon)...]))
        guard !host.isEmpty, (1...65535).contains(port) else { return nil }

        var profile = ServerProfile(
            type: .wireguard,
            server: host,
            serverPort: port,
            publicKey: pubKey,
            wgSecretKey: privKey,
            wgPresharedKey: peerParams["presharedkey"] ?? "",
            wgLocalAddress: interfaceParams["address"] ?? defaultWGAddress,
            wgMtu: interfaceParams["mtu"].flatMap(Int.init) ?? defaultWGMtu,
            wgReserved: peerParams["reserved"] ?? "0,0,0"
        )
        profile.linkKey = profile.computeLinkKey()
        return profile
    }

    // MARK: VMess

    private static func parseVMess(_ str: String) -> ServerProfile? {
        let afterScheme = String(str.dropFirst("vmess://".count))
        let beforeFragment = afterScheme.split(separator: "#", maxSplits: 1).first.map(String.init) ?? afterScheme
        if beforeFragment.contains("@") {
            return parseVMessURI(str)
        }

        guard let jsonStr = LinkUtils.decodeBase64(afterScheme),
              let data = jsonStr.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }

        func field(_ key: String) -> String {
            guard let val = obj[key] else { return "" }
            if let s = val as? String { return s }
            if let n = val as? NSNumber { return n.stringValue }
            return ""
        }

        let add = field("add")
        let id = field("id")
        guard !add.isEmpty, !id.isEmpty else { return nil }

        let security = field("tls") == "tls" ? "tls" : ""
        let host = field("host")
        let fallbackSNI = security == "tls" ? (host.split(separator: ",").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? "") : ""
        let net = field("net").isEmpty ? "tcp" : field("net")

        var profile = ServerProfile(
            type: .vmess,
            remarks: field("ps"),
            server: LinkUtils.stripBrackets(add),
            serverPort: LinkUtils.parsePort(field("port")),
            password: id,
            method: field("scy").isEmpty ? defaultVMessSecurity : field("scy"),
            network: net,
            headerType: field("type"),
            host: host,
            path: field("path"),
            security: security,
            sni: field("sni").isEmpty ? fallbackSNI : field("sni"),
            alpn: field("alpn"),
            fingerprint: field("fp"),
            allowInsecure: isTruthy(field("insecure")) || isTruthy(field("allowInsecure"))
        )
        if net == "kcp" || net == "mkcp" {
            profile.seed = field("path")
        } else if net == "grpc" {
            profile.mode = field("type")
            profile.serviceName = field("path")
            profile.authority = field("host")
        }
        return profile
    }

    private static func parseVMessURI(_ str: String) -> ServerProfile? {
        guard let components = URLComponents(string: LinkUtils.sanitizeURLString(str)),
              let host = components.host, let port = components.port else { return nil }
        var profile = ServerProfile(
            type: .vmess,
            remarks: components.fragment.map(LinkUtils.decodeURIComponent) ?? "",
            server: LinkUtils.stripBrackets(host),
            serverPort: port,
            password: components.user.map(LinkUtils.decodeURIComponent) ?? "",
            method: defaultVMessSecurity
        )
        applyQueryParams(&profile, query: LinkUtils.queryParams(components))
        return profile
    }

    // MARK: VLESS

    private static func parseVLESS(_ str: String) -> ServerProfile? {
        guard let components = URLComponents(string: LinkUtils.sanitizeURLString(str)),
              let host = components.host, let port = components.port else { return nil }
        let query = LinkUtils.queryParams(components)
        var profile = ServerProfile(
            type: .vless,
            remarks: components.fragment.map(LinkUtils.decodeURIComponent) ?? "",
            server: LinkUtils.stripBrackets(host),
            serverPort: port,
            password: components.user.map(LinkUtils.decodeURIComponent) ?? "",
            method: query["encryption"]?.isEmpty == false ? query["encryption"]! : "none"
        )
        applyQueryParams(&profile, query: query)
        return profile
    }

    // MARK: Trojan

    private static func parseTrojan(_ str: String) -> ServerProfile? {
        guard let components = URLComponents(string: LinkUtils.sanitizeURLString(str)),
              let host = components.host, let port = components.port else { return nil }
        var profile = ServerProfile(
            type: .trojan,
            remarks: components.fragment.map(LinkUtils.decodeURIComponent) ?? "",
            server: LinkUtils.stripBrackets(host),
            serverPort: port,
            password: components.user.map(LinkUtils.decodeURIComponent) ?? "",
            network: "tcp",
            security: "tls"
        )
        let query = LinkUtils.queryParams(components)
        if !query.isEmpty {
            applyQueryParams(&profile, query: query)
            profile.security = query["security"]?.isEmpty == false ? query["security"]! : "tls"
        }
        return profile
    }

    // MARK: Shadowsocks

    private static func parseShadowsocks(_ str: String) -> ServerProfile? {
        parseShadowsocksSIP002(str) ?? parseShadowsocksLegacy(str)
    }

    private static func parseShadowsocksSIP002(_ str: String) -> ServerProfile? {
        guard let components = URLComponents(string: LinkUtils.sanitizeURLString(str)),
              let host = components.host, !host.isEmpty,
              let port = components.port, port > 0,
              let rawUser = components.percentEncodedUser, !rawUser.isEmpty else {
            return nil
        }

        let parts: [String]
        if let rawPass = components.percentEncodedPassword {
            parts = [LinkUtils.decodeURIComponent(rawUser), LinkUtils.decodeURIComponent(rawPass)]
        } else {
            let decoded = LinkUtils.decode(LinkUtils.decodeURIComponent(rawUser))
            let split = decoded.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            guard split.count == 2 else { return nil }
            parts = split
        }
        guard parts.count == 2, !parts[0].isEmpty else { return nil }

        var profile = ServerProfile(
            type: .shadowsocks,
            remarks: components.fragment.map(LinkUtils.decodeURIComponent) ?? "",
            server: LinkUtils.stripBrackets(host),
            serverPort: port,
            password: parts[1],
            method: parts[0].lowercased()
        )
        let query = LinkUtils.queryParams(components)
        if let plugin = query["plugin"], plugin.contains("obfs=http") {
            var pairs: [String: String] = [:]
            for piece in plugin.split(separator: ";") {
                if let eq = piece.firstIndex(of: "=") {
                    pairs[String(piece[..<eq])] = String(piece[piece.index(after: eq)...])
                }
            }
            profile.network = "tcp"
            profile.headerType = "http"
            profile.host = pairs["obfs-host"] ?? ""
        }
        return profile
    }

    private static func parseShadowsocksLegacy(_ str: String) -> ServerProfile? {
        var body = String(str.dropFirst("ss://".count))
        var remarks = ""
        if let hash = body.firstIndex(of: "#") {
            remarks = LinkUtils.decodeURIComponent(String(body[body.index(after: hash)...]))
            body = String(body[..<hash])
        }
        if let at = body.firstIndex(of: "@") {
            let decoded = LinkUtils.decode(String(body[..<at]))
            body = decoded + String(body[at...])
        } else {
            body = LinkUtils.decode(body)
        }
        guard let at = body.lastIndex(of: "@"),
              let colonUser = body[..<at].firstIndex(of: ":") else {
            return nil
        }
        let method = String(body[..<colonUser]).lowercased()
        let password = String(body[body.index(after: colonUser)..<at])
        var hostPort = String(body[body.index(after: at)...])
        if hostPort.hasSuffix("/") { hostPort.removeLast() }
        guard let colonHost = hostPort.lastIndex(of: ":") else { return nil }
        let host = LinkUtils.stripBrackets(String(hostPort[..<colonHost]))
        let port = LinkUtils.parsePort(String(hostPort[hostPort.index(after: colonHost)...]))
        guard !host.isEmpty, port > 0 else { return nil }
        return ServerProfile(
            type: .shadowsocks,
            remarks: remarks,
            server: host,
            serverPort: port,
            password: password,
            method: method
        )
    }

    // MARK: SOCKS

    private static func parseSocks(_ str: String) -> ServerProfile? {
        guard let components = URLComponents(string: LinkUtils.sanitizeURLString(str)),
              let host = components.host, !host.isEmpty,
              let port = components.port, port > 0 else { return nil }
        var profile = ServerProfile(
            type: .socks,
            remarks: components.fragment.map(LinkUtils.decodeURIComponent) ?? "",
            server: LinkUtils.stripBrackets(host),
            serverPort: port
        )
        guard let rawUser = components.percentEncodedUser else { return profile }
        if let rawPass = components.percentEncodedPassword {
            let username = LinkUtils.decodeURIComponent(rawUser)
            guard !username.isEmpty else { return nil }
            profile.username = username
            profile.password = LinkUtils.decodeURIComponent(rawPass)
            return profile
        }
        let literal = LinkUtils.decodeURIComponent(rawUser)
        if let decoded = LinkUtils.decodeBase64(literal),
           decoded.contains(":"), !decoded.hasPrefix(":"),
           let colon = decoded.firstIndex(of: ":") {
            profile.username = String(decoded[..<colon])
            profile.password = String(decoded[decoded.index(after: colon)...])
        } else {
            profile.username = literal
        }
        return profile
    }

    // MARK: Hysteria2

    private static func parseHysteria2(_ str: String) -> ServerProfile? {
        guard let components = URLComponents(string: LinkUtils.sanitizeURLString(str)),
              let host = components.host, !host.isEmpty else { return nil }
        var password = components.user.map(LinkUtils.decodeURIComponent) ?? ""
        if let pass = components.password.map(LinkUtils.decodeURIComponent), !pass.isEmpty {
            password += ":\(pass)"
        }
        var profile = ServerProfile(
            type: .hysteria2,
            remarks: components.fragment.map(LinkUtils.decodeURIComponent) ?? "",
            server: LinkUtils.stripBrackets(host),
            serverPort: components.port ?? 443,
            password: password,
            network: "hysteria",
            security: "tls"
        )
        let query = LinkUtils.queryParams(components)
        if !query.isEmpty {
            applyQueryParams(&profile, query: query)
            profile.network = "hysteria"
            profile.security = query["security"]?.isEmpty == false ? query["security"]! : "tls"
            profile.obfsPassword = query["obfs-password"] ?? ""
            profile.portHopping = query["mport"] ?? ""
            profile.portHoppingInterval = query["mportinterval"] ?? ""
        }
        return profile
    }

    // MARK: WireGuard URI

    private static func parseWireGuardURI(_ str: String) -> ServerProfile? {
        guard let components = URLComponents(string: LinkUtils.sanitizeURLString(str)),
              let host = components.host, !host.isEmpty,
              let port = components.port, port > 0 else { return nil }
        let query = LinkUtils.queryParams(components)
        guard !query.isEmpty else { return nil }
        return ServerProfile(
            type: .wireguard,
            remarks: components.fragment.map(LinkUtils.decodeURIComponent) ?? "",
            server: LinkUtils.stripBrackets(host),
            serverPort: port,
            publicKey: query["publickey"] ?? "",
            wgSecretKey: components.user.map(LinkUtils.decodeURIComponent) ?? "",
            wgPresharedKey: query["presharedkey"] ?? "",
            wgLocalAddress: query["address"] ?? defaultWGAddress,
            wgMtu: query["mtu"].flatMap(Int.init) ?? defaultWGMtu,
            wgReserved: query["reserved"] ?? "0,0,0"
        )
    }

    // MARK: Shared Query Params

    private static func applyQueryParams(_ profile: inout ServerProfile, query: [String: String]) {
        profile.network = query["type"]?.isEmpty == false ? query["type"]! : "tcp"
        profile.headerType = query["headerType"] ?? ""
        profile.host = query["host"] ?? ""
        profile.path = query["path"] ?? ""
        profile.seed = query["seed"] ?? ""
        profile.mode = query["mode"] ?? ""
        profile.serviceName = query["serviceName"] ?? ""
        profile.authority = query["authority"] ?? ""
        profile.xhttpExtra = query["extra"]

        let sec = (query["security"] ?? "").lowercased()
        profile.security = (sec == "tls" || sec == "reality") ? sec : ""
        profile.allowInsecure = ["insecure", "allowInsecure", "allow_insecure"].contains { isTruthy(query[$0]) }
        let fallbackSNI = profile.security == "tls"
            ? (profile.host.split(separator: ",").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? "")
            : ""
        profile.sni = (query["sni"] ?? "").isEmpty ? fallbackSNI : (query["sni"] ?? "")
        profile.fingerprint = query["fp"] ?? ""
        profile.alpn = query["alpn"] ?? ""
        profile.publicKey = query["pbk"] ?? ""
        profile.shortId = query["sid"] ?? ""
        profile.spiderX = query["spx"] ?? ""
        profile.flow = query["flow"] ?? ""
    }

    private static func isTruthy(_ value: String?) -> Bool {
        guard let v = value else { return false }
        return v == "1" || v.lowercased() == "true"
    }
}
