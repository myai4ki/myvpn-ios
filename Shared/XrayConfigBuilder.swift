import Foundation

// MARK: - Xray Config Builder (ported from Chumpy's OutboundBuilder + XrayConfigBuilder)

public enum XrayConfigError: LocalizedError {
    case emptyBalancer
    case unsupportedProtocol(String)
    case encodingFailed

    public var errorDescription: String? {
        switch self {
        case .emptyBalancer:
            return "У балансировщика нет доступных серверов"
        case .unsupportedProtocol(let msg):
            return msg
        case .encodingFailed:
            return "Не удалось сформировать JSON-конфигурацию Xray"
        }
    }
}

public enum XrayConfigBuilder {
    public static let proxyTag = "proxy"
    public static let directTag = "direct"
    public static let blockTag = "block"
    public static let socksTag = "socks-in"
    public static let balancerTag = "balancer"

    private static let observingStrategies: Set<String> = ["leastping", "leastload"]

    /// Builds a complete Xray JSON configuration for the PacketTunnel extension
    /// with a local SOCKS5 inbound bridged by `Tun2SocksKit` (`HevSocks5Tunnel`).
    public static func buildFull(
        profile: ServerProfile,
        members: [ServerProfile] = [],
        settings: AppSettings,
        socksPort: Int = AppBrand.localSocksPort,
        geoDataDirectory: URL = AppBrand.geoDataDirectoryURL()
    ) throws -> String {
        let isBalancer = profile.type == .balancer
        if isBalancer && members.isEmpty {
            throw XrayConfigError.emptyBalancer
        }
        let balancerMembers = isBalancer ? members : []
        let strategy = profile.balancerStrategy.isEmpty ? "random" : profile.balancerStrategy
        let hasGeo = AppBrand.hasGeoAssets(in: geoDataDirectory)

        var outbounds: [[String: Any]] = []
        if balancerMembers.isEmpty {
            outbounds.append(try buildOutbound(for: profile, tag: proxyTag))
        } else {
            for (idx, member) in balancerMembers.enumerated() {
                let tag = idx == 0 ? proxyTag : "\(proxyTag)-\(idx + 1)"
                outbounds.append(try buildOutbound(for: member, tag: tag))
            }
        }
        outbounds.append([
            "tag": directTag,
            "protocol": "freedom",
            "settings": ["domainStrategy": "UseIP"],
        ])
        outbounds.append([
            "tag": blockTag,
            "protocol": "blackhole",
            "settings": ["response": ["type": "http"]],
        ])

        let socksInbound: [String: Any] = [
            "tag": socksTag,
            "listen": "127.0.0.1",
            "port": socksPort,
            "protocol": "socks",
            "settings": [
                "auth": "noauth",
                "udp": true,
                "userLevel": 8,
            ],
            "sniffing": [
                "enabled": true,
                "destOverride": ["http", "tls", "quic"],
            ],
        ]

        var config: [String: Any] = [
            "log": [
                "access": "none",
                "loglevel": "warning",
            ],
            "policy": [
                "levels": [
                    "8": [
                        "handshake": 4,
                        "connIdle": 120,
                        "uplinkOnly": 1,
                        "downlinkOnly": 1,
                    ],
                ],
                "system": [
                    "statsOutboundUplink": true,
                    "statsOutboundDownlink": true,
                ],
            ],
            "inbounds": [socksInbound],
            "outbounds": outbounds,
            "routing": buildRouting(
                mode: settings.routingMode,
                balanced: !balancerMembers.isEmpty,
                strategy: strategy,
                profileRulesJSON: settings.routingMode == .global ? profile.routingRulesJSON : "",
                customRouting: settings.customRouting,
                blockQUIC: settings.blockQUIC,
                hasGeoAssets: hasGeo
            ),
            "dns": [
                "hosts": [:],
                "servers": settings.dnsServers.isEmpty ? ["1.1.1.1", "8.8.8.8"] : settings.dnsServers,
            ],
        ]

        if hasGeo {
            config["env"] = ["xray.location.asset": geoDataDirectory.path]
        }

        if !balancerMembers.isEmpty && observingStrategies.contains(strategy.lowercased()) {
            config["observatory"] = [
                "subjectSelector": [proxyTag],
                "probeURL": settings.testURL.isEmpty ? AppBrand.defaultTestURL : settings.testURL,
                "probeInterval": "1m",
                "enableConcurrency": true,
            ]
        }

        return try serialize(config)
    }

    /// Bare single-outbound config used by `LibXrayRuntime.pingBatch`.
    public static func buildTest(profile: ServerProfile) throws -> String {
        let config: [String: Any] = [
            "log": ["loglevel": "warning"],
            "inbounds": [],
            "outbounds": [try buildOutbound(for: profile, tag: proxyTag)],
            "routing": [
                "domainStrategy": "AsIs",
                "rules": [],
            ],
        ]
        return try serialize(config)
    }

    // MARK: Outbound Builder

    public static func buildOutbound(for profile: ServerProfile, tag: String = proxyTag) throws -> [String: Any] {
        let host = LinkUtils.ipv6Brackets(profile.server)
        var settings: [String: Any] = [:]
        let protocolName: String

        switch profile.type {
        case .balancer:
            throw XrayConfigError.unsupportedProtocol("Балансировщик не может быть отдельным outbound")

        case .vmess:
            protocolName = "vmess"
            settings = [
                "address": host,
                "port": profile.serverPort,
                "id": profile.password,
                "security": profile.method.isEmpty ? "auto" : profile.method,
                "level": 8,
            ]

        case .vless:
            protocolName = "vless"
            settings = [
                "address": host,
                "port": profile.serverPort,
                "id": profile.password,
                "encryption": profile.method.isEmpty ? "none" : profile.method,
                "level": 8,
            ]
            if !profile.flow.isEmpty { settings["flow"] = profile.flow }

        case .trojan:
            protocolName = "trojan"
            settings = [
                "address": host,
                "port": profile.serverPort,
                "password": profile.password,
                "level": 8,
            ]
            if !profile.flow.isEmpty { settings["flow"] = profile.flow }

        case .shadowsocks:
            protocolName = "shadowsocks"
            settings = [
                "address": host,
                "port": profile.serverPort,
                "method": profile.method,
                "password": profile.password,
                "level": 8,
            ]

        case .socks, .http:
            protocolName = profile.type.rawValue
            settings = [
                "address": host,
                "port": profile.serverPort,
                "level": 8,
            ]
            if !profile.username.isEmpty { settings["user"] = profile.username }
            if !profile.password.isEmpty { settings["pass"] = profile.password }

        case .hysteria2:
            protocolName = "hysteria"
            settings = [
                "version": 2,
                "address": host,
                "port": profile.serverPort,
            ]

        case .wireguard:
            protocolName = "wireguard"
            let addresses = profile.wgLocalAddress
                .split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            var peer: [String: Any] = [
                "publicKey": profile.publicKey,
                "endpoint": "\(host):\(profile.serverPort)",
                "keepAlive": 0,
            ]
            if !profile.wgPresharedKey.isEmpty {
                peer["preSharedKey"] = profile.wgPresharedKey
            }
            settings = [
                "secretKey": profile.wgSecretKey,
                "address": addresses.isEmpty ? ["172.16.0.2/32"] : addresses,
                "peers": [peer],
                "mtu": profile.wgMtu > 0 ? profile.wgMtu : 1420,
                "remoteDNS": ["1.1.1.1", "8.8.8.8"],
            ]
            let reserved = profile.wgReserved
                .split(separator: ",")
                .compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
            if reserved.count == 3 {
                settings["reserved"] = reserved
            }
        }

        var outbound: [String: Any] = [
            "tag": tag,
            "protocol": protocolName,
            "settings": settings,
            "mux": ["enabled": false],
        ]

        if profile.type != .wireguard, let stream = try buildStreamSettings(for: profile) {
            outbound["streamSettings"] = stream
        }
        return outbound
    }

    private static func buildStreamSettings(for profile: ServerProfile) throws -> [String: Any]? {
        let network = profile.type == .hysteria2
            ? "hysteria"
            : (profile.network.isEmpty ? "tcp" : profile.network.lowercased())

        if network == "http" || network == "h2" {
            throw XrayConfigError.unsupportedProtocol("Устаревший транспорт HTTP/2 (h2) удалён из Xray-core")
        }

        var stream: [String: Any] = ["network": network]

        switch profile.security.lowercased() {
        case "tls":
            stream["security"] = "tls"
            stream["tlsSettings"] = buildTLSSettings(for: profile)
        case "reality":
            stream["security"] = "reality"
            stream["realitySettings"] = buildRealitySettings(for: profile)
        default:
            break
        }

        if let (key, val) = buildTransportSettings(for: profile, network: network) {
            stream[key] = val
        }

        if profile.type == .hysteria2 || network == "hysteria" {
            stream["hysteriaSettings"] = [
                "version": 2,
                "auth": profile.password,
            ]
            if let mask = buildFinalMask(for: profile) {
                stream["finalmask"] = mask
            }
        }

        if stream.count > 1 || (network != "tcp" && network != "raw") {
            return stream
        }
        return nil
    }

    private static func buildTLSSettings(for profile: ServerProfile) -> [String: Any] {
        var tls: [String: Any] = [:]
        let effectiveSNI = profile.sni.isEmpty
            ? (profile.host.split(separator: ",").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? "")
            : profile.sni
        if !effectiveSNI.isEmpty { tls["serverName"] = effectiveSNI }
        if profile.allowInsecure { tls["allowInsecure"] = true }
        if !profile.fingerprint.isEmpty { tls["fingerprint"] = profile.fingerprint }

        var alpn = profile.alpn
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        if alpn.isEmpty && (profile.type == .hysteria2 || profile.network == "hysteria") {
            alpn = ["h3"]
        }
        if !alpn.isEmpty { tls["alpn"] = alpn }
        return tls
    }

    private static func buildRealitySettings(for profile: ServerProfile) -> [String: Any] {
        var reality: [String: Any] = [
            "publicKey": profile.publicKey,
            "show": false,
        ]
        if !profile.sni.isEmpty { reality["serverName"] = profile.sni }
        if !profile.fingerprint.isEmpty { reality["fingerprint"] = profile.fingerprint }
        if !profile.shortId.isEmpty { reality["shortId"] = profile.shortId }
        if !profile.spiderX.isEmpty { reality["spiderX"] = profile.spiderX }
        return reality
    }

    private static func buildTransportSettings(for profile: ServerProfile, network: String) -> (String, [String: Any])? {
        switch network {
        case "tcp", "raw":
            guard profile.headerType == "http" else { return nil }
            let hostHeader = profile.host
                .split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            var request: [String: Any] = [
                "path": [profile.path.isEmpty ? "/" : profile.path],
            ]
            if !hostHeader.isEmpty {
                request["headers"] = ["Host": hostHeader]
            }
            return ("tcpSettings", [
                "header": [
                    "type": "http",
                    "request": request,
                ],
            ])

        case "kcp", "mkcp":
            var kcp: [String: Any] = [
                "header": ["type": profile.headerType.isEmpty ? "none" : profile.headerType],
            ]
            if !profile.seed.isEmpty { kcp["seed"] = profile.seed }
            return ("kcpSettings", kcp)

        case "ws", "websocket":
            var ws: [String: Any] = ["path": profile.path]
            if !profile.host.isEmpty { ws["host"] = profile.host }
            return ("wsSettings", ws)

        case "httpupgrade":
            var hu: [String: Any] = ["path": profile.path]
            if !profile.host.isEmpty { hu["host"] = profile.host }
            return ("httpupgradeSettings", hu)

        case "grpc":
            var grpc: [String: Any] = ["serviceName": profile.serviceName]
            if !profile.authority.isEmpty { grpc["authority"] = profile.authority }
            if profile.mode == "multi" { grpc["multiMode"] = true }
            return ("grpcSettings", grpc)

        case "xhttp", "splithttp":
            var xhttp: [String: Any] = [
                "path": profile.path,
                "mode": profile.mode.isEmpty ? "auto" : profile.mode,
            ]
            if !profile.host.isEmpty { xhttp["host"] = profile.host }
            if let extraStr = profile.xhttpExtra,
               let data = extraStr.data(using: .utf8),
               let extraObj = try? JSONSerialization.jsonObject(with: data) {
                xhttp["extra"] = extraObj
            }
            return ("xhttpSettings", xhttp)

        default:
            return nil
        }
    }

    private static func buildFinalMask(for profile: ServerProfile) -> [String: Any]? {
        var udp: [[String: Any]] = []
        if !profile.obfsPassword.isEmpty {
            udp.append([
                "type": "salamander",
                "settings": ["password": profile.obfsPassword],
            ])
        }
        if !profile.portHopping.isEmpty {
            udp.append([
                "type": "udphop",
                "settings": [
                    "mode": "intervalremote",
                    "interval": profile.portHoppingInterval.isEmpty ? "30" : profile.portHoppingInterval,
                    "remotePorts": profile.portHopping,
                ],
            ])
        }
        var mask: [String: Any] = [:]
        if !udp.isEmpty { mask["udp"] = udp }
        if profile.hysteriaUpMbps != nil || profile.hysteriaDownMbps != nil {
            var quic: [String: Any] = ["congestion": "brutal"]
            if let up = profile.hysteriaUpMbps { quic["brutalUp"] = "\(up) mbps" }
            if let down = profile.hysteriaDownMbps { quic["brutalDown"] = "\(down) mbps" }
            mask["quicParams"] = quic
        }
        return mask.isEmpty ? nil : mask
    }

    // MARK: Routing Builder

    private static func buildRouting(
        mode: RoutingMode,
        balanced: Bool,
        strategy: String,
        profileRulesJSON: String,
        customRouting: CustomRoutingConfig,
        blockQUIC: Bool,
        hasGeoAssets: Bool
    ) -> [String: Any] {
        var routing: [String: Any] = ["domainStrategy": "AsIs"]
        var rules: [[String: Any]] = []

        if balanced {
            var balancer: [String: Any] = [
                "tag": balancerTag,
                "selector": [proxyTag],
                "strategy": ["type": strategy],
            ]
            if observingStrategies.contains(strategy.lowercased()) {
                balancer["fallbackTag"] = proxyTag
            }
            routing["balancers"] = [balancer]
        }

        if customRouting.enabled {
            for stage in customRouting.stageOrder {
                let entries = customRouting.entries(for: stage)
                let outbound: String? = switch stage {
                case .blocked: blockTag
                case .direct: directTag
                case .proxy: balanced ? nil : proxyTag
                }
                let balancer = (balanced && stage == .proxy) ? balancerTag : nil
                rules.append(contentsOf: customRules(entries: entries, outbound: outbound, balancer: balancer, hasGeoAssets: hasGeoAssets))
            }
            rules.append(catchAllRule(balanced: balanced))
        } else {
            let effectiveMode: RoutingMode = (mode == .global && profileRulesJSON.isEmpty) ? .disabled : mode

            if let region = effectiveMode.regionCode {
                rules.append([
                    "type": "field",
                    "protocol": ["bittorrent"],
                    "outboundTag": directTag,
                ])
                var domains = ["domain:\(region)"]
                if hasGeoAssets {
                    switch region {
                    case "ru": domains.insert("geosite:category-ru", at: 0)
                    case "ir": domains.insert("geosite:category-ir", at: 0)
                    case "cn": domains.insert("geosite:cn", at: 0)
                    default: break
                    }
                }
                rules.append([
                    "type": "field",
                    "domain": domains,
                    "outboundTag": directTag,
                ])
                if hasGeoAssets {
                    rules.append([
                        "type": "field",
                        "ip": ["geoip:\(region)"],
                        "outboundTag": directTag,
                    ])
                }
            }

            if effectiveMode != .disabled {
                if blockQUIC {
                    rules.append([
                        "type": "field",
                        "port": "443",
                        "network": "udp",
                        "outboundTag": blockTag,
                    ])
                }
                if hasGeoAssets {
                    rules.append([
                        "type": "field",
                        "ip": ["geoip:private"],
                        "outboundTag": directTag,
                    ])
                    rules.append([
                        "type": "field",
                        "domain": ["geosite:private"],
                        "outboundTag": directTag,
                    ])
                } else {
                    rules.append([
                        "type": "field",
                        "ip": ["10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16", "127.0.0.0/8", "fc00::/7", "fe80::/10"],
                        "outboundTag": directTag,
                    ])
                }
                rules.append(contentsOf: rewritePanelRules(profileRulesJSON, balanced: balanced, hasGeoAssets: hasGeoAssets))
            }

            if balanced {
                rules.append(catchAllRule(balanced: true))
            }
        }

        routing["rules"] = rules
        return routing
    }

    private static func catchAllRule(balanced: Bool) -> [String: Any] {
        var rule: [String: Any] = ["type": "field", "network": "tcp,udp"]
        if balanced {
            rule["balancerTag"] = balancerTag
        } else {
            rule["outboundTag"] = proxyTag
        }
        return rule
    }

    private static func customRules(
        entries: [String],
        outbound: String?,
        balancer: String?,
        hasGeoAssets: Bool
    ) -> [[String: Any]] {
        var domains: [String] = []
        var ips: [String] = []

        for raw in entries {
            let entry = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !entry.isEmpty else { continue }
            let lower = entry.lowercased()
            if lower.hasPrefix("geoip:") {
                if hasGeoAssets { ips.append("geoip:" + entry.dropFirst(6)) }
            } else if lower.hasPrefix("geosite:") {
                if hasGeoAssets { domains.append("geosite:" + entry.dropFirst(8)) }
            } else if lower.hasPrefix("domain:") || lower.hasPrefix("full:") || lower.hasPrefix("regexp:") || lower.hasPrefix("keyword:") {
                domains.append(entry)
            } else if isIPEntry(entry) {
                ips.append(entry)
            } else {
                domains.append("domain:\(entry)")
            }
        }

        var result: [[String: Any]] = []
        if !domains.isEmpty {
            var rule: [String: Any] = ["type": "field", "domain": Array(Set(domains)).sorted()]
            if let b = balancer { rule["balancerTag"] = b } else if let o = outbound { rule["outboundTag"] = o }
            result.append(rule)
        }
        if !ips.isEmpty {
            var rule: [String: Any] = ["type": "field", "ip": Array(Set(ips)).sorted()]
            if let b = balancer { rule["balancerTag"] = b } else if let o = outbound { rule["outboundTag"] = o }
            result.append(rule)
        }
        return result
    }

    private static func rewritePanelRules(_ json: String, balanced: Bool, hasGeoAssets: Bool) -> [[String: Any]] {
        guard !json.isEmpty,
              let data = json.data(using: .utf8),
              let rules = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            return []
        }
        return rules.compactMap { rule in
            var copy = rule
            // Drop rules requiring missing geodata files to avoid startup crash.
            if !hasGeoAssets {
                let domains = (copy["domain"] as? [String]) ?? []
                let ips = (copy["ip"] as? [String]) ?? []
                if domains.contains(where: { $0.hasPrefix("geosite:") || $0.hasPrefix("ext:") }) ||
                   ips.contains(where: { $0.hasPrefix("geoip:") || $0.hasPrefix("ext:") }) {
                    return nil
                }
            }
            let target = ((copy["outboundTag"] as? String) ?? (copy["balancerTag"] as? String) ?? "")
                .trimmingCharacters(in: .whitespaces)
                .lowercased()
            copy.removeValue(forKey: "outboundTag")
            copy.removeValue(forKey: "balancerTag")
            switch target {
            case "direct", "freedom", "bypass":
                copy["outboundTag"] = directTag
            case "block", "blackhole":
                copy["outboundTag"] = blockTag
            default:
                if balanced {
                    copy["balancerTag"] = balancerTag
                } else {
                    copy["outboundTag"] = proxyTag
                }
            }
            return copy
        }
    }

    private static func isIPEntry(_ s: String) -> Bool {
        let ipv4 = #"^(\d{1,3}\.){3}\d{1,3}(/\d{1,2})?$"#
        let ipv6 = #"^[0-9A-Fa-f:.]+(/\d{1,3})?$"#
        if s.range(of: ipv4, options: .regularExpression) != nil { return true }
        return s.contains(":") && s.range(of: ipv6, options: .regularExpression) != nil
    }

    private static func serialize(_ object: [String: Any]) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        guard let str = String(data: data, encoding: .utf8) else {
            throw XrayConfigError.encodingFailed
        }
        return str
    }
}
