import Foundation

// MARK: - Subscription Body Parser

public enum SubscriptionParser {
    public static func parse(_ rawBody: String) -> [ServerProfile] {
        let decoded = decodeBody(rawBody)
        let text = decoded
            .components(separatedBy: .newlines)
            .filter { SubscriptionHeaders.bodyParameter(from: $0) == nil }
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard !text.isEmpty else { return [] }

        // WireGuard .conf file
        if let firstNonComment = text.components(separatedBy: .newlines)
            .first(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty && !$0.trimmingCharacters(in: .whitespaces).hasPrefix("#") }),
           firstNonComment.trimmingCharacters(in: .whitespaces).lowercased() == "[interface]" {
            if let wg = LinkParsers.parseWireGuardConf(text) {
                return [wg]
            }
        }

        // Raw Xray JSON config (single object or array of configs)
        if let jsonProfiles = parseRawXrayJSON(text), !jsonProfiles.isEmpty {
            return deduplicate(jsonProfiles)
        }

        // Share links (optionally mixed with one-JSON-object-per-line records)
        let lines = text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") }

        var profiles: [ServerProfile] = []
        let hasJSONLines = lines.contains { $0.hasPrefix("{") && $0.hasSuffix("}") }
            && !lines.contains { $0 == "{" || $0 == "[" }

        for line in lines {
            if hasJSONLines && line.hasPrefix("{") && line.hasSuffix("}"),
               let parsed = parseRawXrayJSON(line) {
                profiles.append(contentsOf: parsed)
            } else if let http = LinkParsers.parseHTTPProxy(line) {
                profiles.append(http)
            } else if let link = LinkParsers.parse(line) {
                profiles.append(link)
            }
        }
        return deduplicate(profiles)
    }

    public static func nestedSubscriptionURL(in rawBody: String) -> String? {
        let decoded = decodeBody(rawBody)
        let lines = decoded.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") }
        guard lines.count == 1 else { return nil }
        let single = lines[0]
        let lower = single.lowercased()
        guard lower.hasPrefix("http://") || lower.hasPrefix("https://") else { return nil }
        if single.contains("@"), let proxy = LinkParsers.parseHTTPProxy(single), !proxy.username.isEmpty {
            return nil
        }
        return single
    }

    public static func decodeBody(_ body: String) -> String {
        var trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("\u{FEFF}") {
            trimmed.removeFirst()
            trimmed = trimmed.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard !trimmed.isEmpty else { return "" }

        let allLines = trimmed.components(separatedBy: .newlines)
        let headerLines: [String]
        let payload: String
        if trimmed.hasPrefix("#") {
            let leading = allLines.prefix { $0.trimmingCharacters(in: .whitespaces).isEmpty || $0.trimmingCharacters(in: .whitespaces).hasPrefix("#") }
            headerLines = leading.filter { SubscriptionHeaders.bodyParameter(from: $0) != nil }
            payload = allLines.dropFirst(leading.count).joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            headerLines = []
            payload = trimmed
        }

        if payload.isEmpty
            || payload.hasPrefix("//")
            || payload.hasPrefix("/*")
            || payload.hasPrefix("{")
            || payload.hasPrefix("[")
            || payload.contains("://")
            || payload.contains(":") {
            return trimmed
        }
        guard let decoded = LinkUtils.decodeBase64(payload)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !decoded.isEmpty else {
            return trimmed
        }
        if headerLines.isEmpty { return decoded }
        return headerLines.joined(separator: "\n") + "\n" + decoded
    }

    // MARK: Raw Xray JSON Config Parser

    private static func parseRawXrayJSON(_ text: String) -> [ServerProfile]? {
        guard let data = text.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) else {
            return nil
        }

        if let dict = json as? [String: Any] {
            return parseConfigObject(dict)
        } else if let array = json as? [[String: Any]] {
            let collected = array.compactMap(parseConfigObject).flatMap { $0 }
            return collected.isEmpty ? nil : collected
        }
        return nil
    }

    private static func parseConfigObject(_ config: [String: Any]) -> [ServerProfile]? {
        guard let outbounds = config["outbounds"] as? [[String: Any]] else { return nil }
        let remarks = (config["remarks"] as? String) ?? ""
        let routingRulesJSON: String
        if let routing = config["routing"] as? [String: Any],
           let rules = routing["rules"] as? [[String: Any]],
           let rulesData = try? JSONSerialization.data(withJSONObject: rules),
           let rulesString = String(data: rulesData, encoding: .utf8) {
            routingRulesJSON = rulesString
        } else {
            routingRulesJSON = ""
        }

        var profiles: [ServerProfile] = []
        var tagToKey: [String: String] = [:]

        for outbound in outbounds {
            guard var profile = parseOutbound(outbound, defaultRemarks: remarks, routingRulesJSON: routingRulesJSON) else {
                continue
            }
            profile.linkKey = profile.computeLinkKey()
            if let tag = outbound["tag"] as? String, !tag.isEmpty {
                tagToKey[tag] = profile.linkKey
            }
            profiles.append(profile)
        }

        // Preserve balancers if the config defines one
        if let routing = config["routing"] as? [String: Any],
           let balancers = routing["balancers"] as? [[String: Any]],
           !profiles.isEmpty {
            for balancer in balancers {
                let selectors = (balancer["selector"] as? [String]) ?? []
                let memberKeys = tagToKey
                    .filter { tag, _ in selectors.contains { tag.hasPrefix($0) } }
                    .map(\.value)
                let strategyObj = balancer["strategy"] as? [String: Any]
                let strategy = (strategyObj?["type"] as? String) ?? "random"
                let tag = (balancer["tag"] as? String) ?? "balancer"
                var b = ServerProfile(
                    type: .balancer,
                    remarks: remarks.isEmpty ? tag : remarks,
                    balancerStrategy: strategy,
                    balancerMemberKeys: memberKeys.isEmpty ? profiles.map(\.linkKey) : memberKeys,
                    routingRulesJSON: routingRulesJSON
                )
                b.linkKey = b.computeLinkKey()
                profiles.insert(b, at: 0)
            }
        }

        return profiles.isEmpty ? nil : profiles
    }

    private static func parseOutbound(_ outbound: [String: Any], defaultRemarks: String, routingRulesJSON: String) -> ServerProfile? {
        guard let protocolName = (outbound["protocol"] as? String)?.lowercased() else { return nil }
        guard let settings = outbound["settings"] as? [String: Any] else { return nil }

        let tag = (outbound["tag"] as? String) ?? ""
        let remarks = defaultRemarks.isEmpty ? tag : defaultRemarks
        var profile: ServerProfile

        switch protocolName {
        case "vless":
            if let vnext = (settings["vnext"] as? [[String: Any]])?.first,
               let address = vnext["address"] as? String,
               let port = vnext["port"] as? Int,
               let user = (vnext["users"] as? [[String: Any]])?.first,
               let id = user["id"] as? String {
                profile = ServerProfile(
                    type: .vless, remarks: remarks, server: LinkUtils.stripBrackets(address),
                    serverPort: port, password: id,
                    method: (user["encryption"] as? String) ?? "none",
                    flow: (user["flow"] as? String) ?? "",
                    routingRulesJSON: routingRulesJSON
                )
            } else if let address = settings["address"] as? String,
                      let port = settings["port"] as? Int,
                      let id = settings["id"] as? String {
                profile = ServerProfile(
                    type: .vless, remarks: remarks, server: LinkUtils.stripBrackets(address),
                    serverPort: port, password: id,
                    method: (settings["encryption"] as? String) ?? "none",
                    flow: (settings["flow"] as? String) ?? "",
                    routingRulesJSON: routingRulesJSON
                )
            } else { return nil }

        case "vmess":
            if let vnext = (settings["vnext"] as? [[String: Any]])?.first,
               let address = vnext["address"] as? String,
               let port = vnext["port"] as? Int,
               let user = (vnext["users"] as? [[String: Any]])?.first,
               let id = user["id"] as? String {
                profile = ServerProfile(
                    type: .vmess, remarks: remarks, server: LinkUtils.stripBrackets(address),
                    serverPort: port, password: id,
                    method: (user["security"] as? String) ?? "auto",
                    routingRulesJSON: routingRulesJSON
                )
            } else if let address = settings["address"] as? String,
                      let port = settings["port"] as? Int,
                      let id = settings["id"] as? String {
                profile = ServerProfile(
                    type: .vmess, remarks: remarks, server: LinkUtils.stripBrackets(address),
                    serverPort: port, password: id,
                    method: (settings["security"] as? String) ?? "auto",
                    routingRulesJSON: routingRulesJSON
                )
            } else { return nil }

        case "trojan":
            if let srv = (settings["servers"] as? [[String: Any]])?.first,
               let address = srv["address"] as? String,
               let port = srv["port"] as? Int,
               let password = srv["password"] as? String {
                profile = ServerProfile(
                    type: .trojan, remarks: remarks, server: LinkUtils.stripBrackets(address),
                    serverPort: port, password: password,
                    flow: (srv["flow"] as? String) ?? "",
                    routingRulesJSON: routingRulesJSON
                )
            } else if let address = settings["address"] as? String,
                      let port = settings["port"] as? Int,
                      let password = settings["password"] as? String {
                profile = ServerProfile(
                    type: .trojan, remarks: remarks, server: LinkUtils.stripBrackets(address),
                    serverPort: port, password: password,
                    flow: (settings["flow"] as? String) ?? "",
                    routingRulesJSON: routingRulesJSON
                )
            } else { return nil }

        case "shadowsocks":
            let srv = (settings["servers"] as? [[String: Any]])?.first ?? settings
            guard let address = srv["address"] as? String,
                  let port = srv["port"] as? Int,
                  let method = srv["method"] as? String,
                  let password = srv["password"] as? String else { return nil }
            profile = ServerProfile(
                type: .shadowsocks, remarks: remarks, server: LinkUtils.stripBrackets(address),
                serverPort: port, password: password, method: method,
                routingRulesJSON: routingRulesJSON
            )

        case "socks", "http":
            let srv = (settings["servers"] as? [[String: Any]])?.first ?? settings
            guard let address = srv["address"] as? String,
                  let port = srv["port"] as? Int else { return nil }
            let user = (srv["users"] as? [[String: Any]])?.first ?? srv
            profile = ServerProfile(
                type: protocolName == "socks" ? .socks : .http,
                remarks: remarks, server: LinkUtils.stripBrackets(address),
                serverPort: port,
                password: (user["pass"] as? String) ?? "",
                username: (user["user"] as? String) ?? "",
                routingRulesJSON: routingRulesJSON
            )

        case "hysteria":
            guard let address = settings["address"] as? String,
                  let port = settings["port"] as? Int else { return nil }
            profile = ServerProfile(
                type: .hysteria2, remarks: remarks, server: LinkUtils.stripBrackets(address),
                serverPort: port, network: "hysteria", security: "tls",
                routingRulesJSON: routingRulesJSON
            )

        case "wireguard":
            guard let secret = settings["secretKey"] as? String,
                  let peer = (settings["peers"] as? [[String: Any]])?.first,
                  let pubKey = peer["publicKey"] as? String,
                  let endpoint = peer["endpoint"] as? String,
                  let colon = endpoint.lastIndex(of: ":") else { return nil }
            let host = LinkUtils.stripBrackets(String(endpoint[..<colon]))
            let port = LinkUtils.parsePort(String(endpoint[endpoint.index(after: colon)...]))
            let addresses = (settings["address"] as? [String])?.joined(separator: ",") ?? "172.16.0.2/32"
            let reserved = (settings["reserved"] as? [Int])?.map(String.init).joined(separator: ",") ?? "0,0,0"
            profile = ServerProfile(
                type: .wireguard, remarks: remarks, server: host, serverPort: port,
                publicKey: pubKey,
                wgSecretKey: secret,
                wgPresharedKey: (peer["preSharedKey"] as? String) ?? "",
                wgLocalAddress: addresses,
                wgMtu: (settings["mtu"] as? Int) ?? 1420,
                wgReserved: reserved,
                routingRulesJSON: routingRulesJSON
            )

        default:
            return nil
        }

        if let stream = outbound["streamSettings"] as? [String: Any] {
            applyStreamSettings(stream, to: &profile)
        }
        return profile
    }

    private static func applyStreamSettings(_ stream: [String: Any], to profile: inout ServerProfile) {
        if let network = stream["network"] as? String {
            profile.network = network
        }
        if let security = stream["security"] as? String {
            profile.security = security
        }
        if let tls = stream["tlsSettings"] as? [String: Any] {
            profile.sni = (tls["serverName"] as? String) ?? profile.sni
            profile.fingerprint = (tls["fingerprint"] as? String) ?? profile.fingerprint
            profile.allowInsecure = (tls["allowInsecure"] as? Bool) ?? profile.allowInsecure
            if let alpn = tls["alpn"] as? [String] {
                profile.alpn = alpn.joined(separator: ",")
            }
        }
        if let reality = stream["realitySettings"] as? [String: Any] {
            profile.sni = (reality["serverName"] as? String) ?? profile.sni
            profile.fingerprint = (reality["fingerprint"] as? String) ?? profile.fingerprint
            profile.publicKey = (reality["publicKey"] as? String) ?? profile.publicKey
            profile.shortId = (reality["shortId"] as? String) ?? profile.shortId
            profile.spiderX = (reality["spiderX"] as? String) ?? profile.spiderX
        }
        if let ws = stream["wsSettings"] as? [String: Any] {
            profile.path = (ws["path"] as? String) ?? profile.path
            profile.host = (ws["host"] as? String) ?? ((ws["headers"] as? [String: Any])?["Host"] as? String) ?? profile.host
        }
        if let hu = stream["httpupgradeSettings"] as? [String: Any] {
            profile.path = (hu["path"] as? String) ?? profile.path
            profile.host = (hu["host"] as? String) ?? profile.host
        }
        if let grpc = stream["grpcSettings"] as? [String: Any] {
            profile.serviceName = (grpc["serviceName"] as? String) ?? profile.serviceName
            profile.authority = (grpc["authority"] as? String) ?? profile.authority
            if (grpc["multiMode"] as? Bool) == true { profile.mode = "multi" }
        }
        if let xhttp = (stream["xhttpSettings"] ?? stream["splithttpSettings"]) as? [String: Any] {
            profile.path = (xhttp["path"] as? String) ?? profile.path
            profile.host = (xhttp["host"] as? String) ?? profile.host
            profile.mode = (xhttp["mode"] as? String) ?? profile.mode
            if let extra = xhttp["extra"],
               let data = try? JSONSerialization.data(withJSONObject: extra),
               let str = String(data: data, encoding: .utf8) {
                profile.xhttpExtra = str
            }
        }
        if let hy = stream["hysteriaSettings"] as? [String: Any],
           let auth = hy["auth"] as? String {
            profile.password = auth
        }
        if let kcp = stream["kcpSettings"] as? [String: Any] {
            profile.seed = (kcp["seed"] as? String) ?? profile.seed
            if let header = kcp["header"] as? [String: Any],
               let type = header["type"] as? String {
                profile.headerType = type
            }
        }
    }

    private static func deduplicate(_ profiles: [ServerProfile]) -> [ServerProfile] {
        var seen = Set<String>()
        var result: [ServerProfile] = []
        for var p in profiles {
            if p.linkKey.isEmpty { p.linkKey = p.computeLinkKey() }
            if seen.insert(p.linkKey).inserted {
                result.append(p)
            }
        }
        return result
    }
}
