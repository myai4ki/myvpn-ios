import CryptoKit
import Foundation
import SwiftUI

// MARK: - Protocol & Profile

public enum ProfileType: String, Codable, CaseIterable, Sendable {
    case vmess
    case vless
    case trojan
    case shadowsocks
    case socks
    case http
    case wireguard
    case hysteria2
    case balancer

    public var displayName: String {
        switch self {
        case .vmess: return "VMess"
        case .vless: return "VLESS"
        case .trojan: return "Trojan"
        case .shadowsocks: return "Shadowsocks"
        case .socks: return "SOCKS"
        case .http: return "HTTP"
        case .wireguard: return "WireGuard"
        case .hysteria2: return "Hysteria2"
        case .balancer: return "Balancer"
        }
    }

    public var shortBadge: String {
        switch self {
        case .vmess: return "VMESS"
        case .vless: return "VLESS"
        case .trojan: return "TROJAN"
        case .shadowsocks: return "SS"
        case .socks: return "SOCKS"
        case .http: return "HTTP"
        case .wireguard: return "WG"
        case .hysteria2: return "HY2"
        case .balancer: return "AUTO"
        }
    }
}

public struct ServerProfile: Identifiable, Codable, Hashable, Sendable {
    public var id: String
    /// Owning subscription ID, or `nil` for standalone/manual configs.
    public var subscriptionId: String?
    public var type: ProfileType
    public var remarks: String
    public var order: Int
    public var sourceLink: String?

    // Endpoint & Auth
    public var server: String
    public var serverPort: Int
    public var password: String
    public var method: String
    public var username: String

    // Transport
    public var network: String
    public var headerType: String
    public var host: String
    public var path: String
    public var seed: String
    public var serviceName: String
    public var authority: String
    public var mode: String
    public var xhttpExtra: String?

    // TLS / REALITY
    public var security: String
    public var sni: String
    public var alpn: String
    public var fingerprint: String
    public var flow: String
    public var allowInsecure: Bool
    public var tlsTrustCertificate: String?
    public var publicKey: String
    public var shortId: String
    public var spiderX: String

    // Hysteria2
    public var obfsPassword: String
    public var portHopping: String
    public var portHoppingInterval: String
    public var hysteriaUpMbps: Int?
    public var hysteriaDownMbps: Int?

    // WireGuard
    public var wgSecretKey: String
    public var wgPresharedKey: String
    public var wgLocalAddress: String
    public var wgMtu: Int
    public var wgReserved: String

    // Balancer
    public var balancerStrategy: String
    public var balancerMemberKeys: [String]

    // Routing carried by raw configs
    public var routingRulesJSON: String
    public var hidden: Bool

    // User state (preserved across subscription updates)
    public var testDelayMillis: Int?
    public var lastTestAt: Date?
    public var lastUsedAt: Date?
    public var pinned: Bool
    public var concealed: Bool
    public var linkKey: String

    public init(
        id: String = UUID().uuidString,
        subscriptionId: String? = nil,
        type: ProfileType,
        remarks: String = "",
        order: Int = 0,
        sourceLink: String? = nil,
        server: String = "",
        serverPort: Int = 0,
        password: String = "",
        method: String = "",
        username: String = "",
        network: String = "tcp",
        headerType: String = "",
        host: String = "",
        path: String = "",
        seed: String = "",
        serviceName: String = "",
        authority: String = "",
        mode: String = "",
        xhttpExtra: String? = nil,
        security: String = "",
        sni: String = "",
        alpn: String = "",
        fingerprint: String = "",
        flow: String = "",
        allowInsecure: Bool = false,
        tlsTrustCertificate: String? = nil,
        publicKey: String = "",
        shortId: String = "",
        spiderX: String = "",
        obfsPassword: String = "",
        portHopping: String = "",
        portHoppingInterval: String = "",
        hysteriaUpMbps: Int? = nil,
        hysteriaDownMbps: Int? = nil,
        wgSecretKey: String = "",
        wgPresharedKey: String = "",
        wgLocalAddress: String = "",
        wgMtu: Int = 0,
        wgReserved: String = "",
        balancerStrategy: String = "",
        balancerMemberKeys: [String] = [],
        routingRulesJSON: String = "",
        hidden: Bool = false,
        testDelayMillis: Int? = nil,
        lastTestAt: Date? = nil,
        lastUsedAt: Date? = nil,
        pinned: Bool = false,
        concealed: Bool = false,
        linkKey: String = ""
    ) {
        self.id = id
        self.subscriptionId = subscriptionId
        self.type = type
        self.remarks = remarks
        self.order = order
        self.sourceLink = sourceLink
        self.server = server
        self.serverPort = serverPort
        self.password = password
        self.method = method
        self.username = username
        self.network = network
        self.headerType = headerType
        self.host = host
        self.path = path
        self.seed = seed
        self.serviceName = serviceName
        self.authority = authority
        self.mode = mode
        self.xhttpExtra = xhttpExtra
        self.security = security
        self.sni = sni
        self.alpn = alpn
        self.fingerprint = fingerprint
        self.flow = flow
        self.allowInsecure = allowInsecure
        self.tlsTrustCertificate = tlsTrustCertificate
        self.publicKey = publicKey
        self.shortId = shortId
        self.spiderX = spiderX
        self.obfsPassword = obfsPassword
        self.portHopping = portHopping
        self.portHoppingInterval = portHoppingInterval
        self.hysteriaUpMbps = hysteriaUpMbps
        self.hysteriaDownMbps = hysteriaDownMbps
        self.wgSecretKey = wgSecretKey
        self.wgPresharedKey = wgPresharedKey
        self.wgLocalAddress = wgLocalAddress
        self.wgMtu = wgMtu
        self.wgReserved = wgReserved
        self.balancerStrategy = balancerStrategy
        self.balancerMemberKeys = balancerMemberKeys
        self.routingRulesJSON = routingRulesJSON
        self.hidden = hidden
        self.testDelayMillis = testDelayMillis
        self.lastTestAt = lastTestAt
        self.lastUsedAt = lastUsedAt
        self.pinned = pinned
        self.concealed = concealed
        self.linkKey = linkKey
    }

    public func computeLinkKey() -> String {
        let parts: [String]
        if type == .balancer {
            parts = [type.rawValue, remarks, balancerStrategy]
        } else {
            var base = [
                type.rawValue,
                server,
                String(serverPort),
                password,
                method,
                username,
                network,
                headerType,
                host,
                path,
                seed,
                serviceName,
                authority,
                mode,
                xhttpExtra ?? "",
                security,
                sni,
                alpn,
                fingerprint,
                flow,
                String(allowInsecure),
                publicKey,
                shortId,
                spiderX,
                obfsPassword,
                portHopping,
                portHoppingInterval,
                wgSecretKey,
                wgPresharedKey,
                wgLocalAddress,
                String(wgMtu),
                wgReserved,
            ]
            if let cert = tlsTrustCertificate { base.append("tlsTrustCertificate:\(cert)") }
            if let up = hysteriaUpMbps { base.append("hysteriaUpMbps:\(up)") }
            if let down = hysteriaDownMbps { base.append("hysteriaDownMbps:\(down)") }
            parts = base
        }
        let data = Data(parts.joined(separator: "\u{0001}").utf8)
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    public func displayLabel(maskAddresses: Bool) -> String {
        if !remarks.isEmpty { return remarks }
        return maskAddresses ? "••••••••" : server
    }

    public func endpointLabel(maskAddresses: Bool) -> String {
        if type == .balancer {
            let strategyName: String
            switch balancerStrategy.lowercased() {
            case "roundrobin": strategyName = "по кругу"
            case "leastping": strategyName = "мин. пинг"
            case "leastload": strategyName = "мин. нагрузка"
            default: strategyName = "случайный"
            }
            return "Балансировщик · \(strategyName)"
        }
        if maskAddresses { return "•••• : ••••" }
        let host = LinkUtils.ipv6Brackets(server)
        return serverPort > 0 ? "\(host):\(serverPort)" : host
    }

    public var securityBadge: String? {
        switch security.lowercased() {
        case "reality": return "REALITY"
        case "tls": return "TLS"
        default: return nil
        }
    }

    public var transportBadge: String? {
        let net = network.lowercased()
        if net.isEmpty || net == "tcp" || net == "raw" { return headerType == "http" ? "HTTP" : nil }
        if net == "hysteria" { return nil }
        return net.uppercased()
    }

    public var leadingFlag: String? {
        guard let firstScalar = remarks.unicodeScalars.first,
              (0x1F1E6...0x1F1FF).contains(firstScalar.value) else {
            return nil
        }
        let scalars = Array(remarks.unicodeScalars)
        guard scalars.count >= 2, (0x1F1E6...0x1F1FF).contains(scalars[1].value) else {
            return nil
        }
        return String(String.UnicodeScalarView([scalars[0], scalars[1]]))
    }

    public var remarksWithoutLeadingFlag: String {
        guard let flag = leadingFlag else { return remarks }
        return remarks.dropFirst(flag.count).trimmingCharacters(in: .whitespaces)
    }

    public func resolveBalancerMembers(in allProfiles: [ServerProfile]) -> [ServerProfile] {
        let keys = Set(balancerMemberKeys)
        return allProfiles.filter {
            $0.subscriptionId == subscriptionId &&
            $0.type != .balancer &&
            $0.network.lowercased() != "http" &&
            $0.network.lowercased() != "h2" &&
            (keys.isEmpty || keys.contains($0.linkKey))
        }
    }
}

// MARK: - Subscription

public struct Subscription: Identifiable, Codable, Hashable, Sendable {
    public static let standaloneID = "standalone"

    public var id: String
    public var name: String
    public var url: String
    public var createdAt: Date
    public var lastUpdateAttempt: Date?
    public var lastUpdateSuccess: Date?
    public var updateIntervalHours: Int?
    public var autoUpdate: Bool

    public var uploadBytes: Int64
    public var downloadBytes: Int64
    public var totalBytes: Int64
    public var expireEpochSeconds: Int64

    public var lastError: String?
    public var logoURL: String?
    public var supportURL: String?
    public var webPageURL: String?
    public var announcement: String?
    public var pinned: Bool

    public init(
        id: String = UUID().uuidString,
        name: String = "",
        url: String = "",
        createdAt: Date = Date(),
        lastUpdateAttempt: Date? = nil,
        lastUpdateSuccess: Date? = nil,
        updateIntervalHours: Int? = nil,
        autoUpdate: Bool = true,
        uploadBytes: Int64 = 0,
        downloadBytes: Int64 = 0,
        totalBytes: Int64 = 0,
        expireEpochSeconds: Int64 = 0,
        lastError: String? = nil,
        logoURL: String? = nil,
        supportURL: String? = nil,
        webPageURL: String? = nil,
        announcement: String? = nil,
        pinned: Bool = false
    ) {
        self.id = id
        self.name = name
        self.url = url
        self.createdAt = createdAt
        self.lastUpdateAttempt = lastUpdateAttempt
        self.lastUpdateSuccess = lastUpdateSuccess
        self.updateIntervalHours = updateIntervalHours
        self.autoUpdate = autoUpdate
        self.uploadBytes = uploadBytes
        self.downloadBytes = downloadBytes
        self.totalBytes = totalBytes
        self.expireEpochSeconds = expireEpochSeconds
        self.lastError = lastError
        self.logoURL = logoURL
        self.supportURL = supportURL
        self.webPageURL = webPageURL
        self.announcement = announcement
        self.pinned = pinned
    }

    public var usedBytes: Int64 { max(0, uploadBytes + downloadBytes) }

    public var usageFraction: Double? {
        guard totalBytes > 0 else { return nil }
        return min(1.0, max(0.0, Double(usedBytes) / Double(totalBytes)))
    }

    public var isExpired: Bool {
        guard expireEpochSeconds > 0 else { return false }
        return Date().timeIntervalSince1970 > Double(expireEpochSeconds)
    }

    public var daysRemaining: Int? {
        guard expireEpochSeconds > 0 else { return nil }
        let seconds = Double(expireEpochSeconds) - Date().timeIntervalSince1970
        if seconds <= 0 { return 0 }
        return Int(ceil(seconds / 86_400))
    }

    public var displayName: String {
        if !name.isEmpty { return name }
        if let host = URL(string: url)?.host, !host.isEmpty { return host }
        return "Подписка"
    }
}

// MARK: - Routing

public enum RoutingMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case disabled
    case global
    case bypassRU
    case bypassCN
    case bypassIR
    case bypassTR
    case bypassID
    case bypassAF
    case bypassBR

    public var id: String { rawValue }

    public var regionCode: String? {
        switch self {
        case .bypassRU: return "ru"
        case .bypassCN: return "cn"
        case .bypassIR: return "ir"
        case .bypassTR: return "tr"
        case .bypassID: return "id"
        case .bypassAF: return "af"
        case .bypassBR: return "br"
        case .disabled, .global: return nil
        }
    }

    public var title: String {
        switch self {
        case .disabled: return "Весь трафик (VPN)"
        case .global: return "Правила подписки"
        case .bypassRU: return "Обход РФ (.ru)"
        case .bypassCN: return "Обход Китая (.cn)"
        case .bypassIR: return "Обход Ирана (.ir)"
        case .bypassTR: return "Обход Турции (.tr)"
        case .bypassID: return "Обход Индонезии (.id)"
        case .bypassAF: return "Обход Афганистана (.af)"
        case .bypassBR: return "Обход Бразилии (.br)"
        }
    }

    public var subtitle: String {
        switch self {
        case .disabled: return "Весь трафик идёт напрямую через туннель"
        case .global: return "Использует правила, переданные панелью подписки"
        case .bypassRU: return "Российские сайты и IP идут напрямую"
        case .bypassCN: return "Китайские сайты и IP идут напрямую"
        case .bypassIR: return "Иранские сайты и IP идут напрямую"
        case .bypassTR: return "Турецкие сайты и IP идут напрямую"
        case .bypassID: return "Индонезийские сайты и IP идут напрямую"
        case .bypassAF: return "Афганские сайты и IP идут напрямую"
        case .bypassBR: return "Бразильские сайты и IP идут напрямую"
        }
    }

    public var flag: String {
        switch self {
        case .disabled: return "🌐"
        case .global: return "📋"
        case .bypassRU: return "🇷🇺"
        case .bypassCN: return "🇨🇳"
        case .bypassIR: return "🇮🇷"
        case .bypassTR: return "🇹🇷"
        case .bypassID: return "🇮🇩"
        case .bypassAF: return "🇦🇫"
        case .bypassBR: return "🇧🇷"
        }
    }

    public var usesGeoAssets: Bool {
        self != .disabled
    }
}

public enum CustomRouteStage: String, Codable, CaseIterable, Identifiable, Sendable {
    case blocked
    case direct
    case proxy

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .blocked: return "Блокировать"
        case .direct: return "Напрямую"
        case .proxy: return "Через прокси"
        }
    }

    public var icon: String {
        switch self {
        case .blocked: return "nosign"
        case .direct: return "arrow.up.right"
        case .proxy: return "shield.lefthalf.filled"
        }
    }
}

public struct CustomRoutingConfig: Codable, Equatable, Sendable {
    public var enabled: Bool = false
    public var stageOrder: [CustomRouteStage] = [.blocked, .direct, .proxy]
    public var blocked: [String] = []
    public var direct: [String] = []
    public var proxy: [String] = []

    public init(
        enabled: Bool = false,
        stageOrder: [CustomRouteStage] = [.blocked, .direct, .proxy],
        blocked: [String] = [],
        direct: [String] = [],
        proxy: [String] = []
    ) {
        self.enabled = enabled
        self.stageOrder = stageOrder
        self.blocked = blocked
        self.direct = direct
        self.proxy = proxy
    }

    public mutating func setEntries(_ entries: [String], for stage: CustomRouteStage) {
        let cleaned = entries
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        switch stage {
        case .blocked: blocked = cleaned
        case .direct: direct = cleaned
        case .proxy: proxy = cleaned
        }
    }

    public func entries(for stage: CustomRouteStage) -> [String] {
        switch stage {
        case .blocked: return blocked
        case .direct: return direct
        case .proxy: return proxy
        }
    }
}

// MARK: - Settings & Theme

public enum ThemeMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case system
    case light
    case dark
    case amoled

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .system: return "Системная"
        case .light: return "Светлая"
        case .dark: return "Тёмная"
        case .amoled: return "AMOLED"
        }
    }

    public var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark, .amoled: return .dark
        }
    }
}

public enum AccentPreset: String, Codable, CaseIterable, Identifiable, Sendable {
    case sky
    case blue
    case indigo
    case violet
    case green
    case orange
    case red
    case mono

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .sky: return "Небо"
        case .blue: return "Синий"
        case .indigo: return "Индиго"
        case .violet: return "Фиолетовый"
        case .green: return "Зелёный"
        case .orange: return "Оранжевый"
        case .red: return "Красный"
        case .mono: return "Моно"
        }
    }

    /// Sky defaults to Chumpy's signature `#6FACED`.
    public var color: Color {
        switch self {
        case .sky: return Color(red: 0x6F / 255, green: 0xAC / 255, blue: 0xED / 255)
        case .blue: return Color(red: 0x3B / 255, green: 0x82 / 255, blue: 0xF6 / 255)
        case .indigo: return Color(red: 0x63 / 255, green: 0x66 / 255, blue: 0xF1 / 255)
        case .violet: return Color(red: 0xA8 / 255, green: 0x55 / 255, blue: 0xF7 / 255)
        case .green: return Color(red: 0x22 / 255, green: 0xC5 / 255, blue: 0x5E / 255)
        case .orange: return Color(red: 0xF9 / 255, green: 0x73 / 255, blue: 0x16 / 255)
        case .red: return Color(red: 0xEF / 255, green: 0x44 / 255, blue: 0x44 / 255)
        case .mono: return Color.primary
        }
    }
}

public enum SpoofMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case happ
    case incy
    case off

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .happ: return "Happ"
        case .incy: return "INCY"
        case .off: return "Выкл (нативный)"
        }
    }
}

public enum ServerSortOption: String, Codable, CaseIterable, Identifiable, Sendable {
    case config
    case name
    case ping
    case lastUsed

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .config: return "по Конфигу"
        case .name: return "по Имени"
        case .ping: return "по Пингу"
        case .lastUsed: return "по Использованию"
        }
    }
}

public struct AppSettings: Codable, Equatable, Sendable {
    public var themeMode: ThemeMode = .system
    public var accent: AccentPreset = .sky
    public var routingMode: RoutingMode = .bypassRU
    public var customRouting: CustomRoutingConfig = CustomRoutingConfig()
    public var bypassLAN: Bool = true
    public var enableIPv6: Bool = true
    public var blockQUIC: Bool = true
    public var dnsServers: [String] = ["1.1.1.1", "8.8.8.8"]
    public var testURL: String = AppBrand.defaultTestURL
    public var hapticFeedback: Bool = true
    public var hideIP: Bool = false
    public var maskAddresses: Bool = false
    public var compactServerList: Bool = false
    public var serverSort: ServerSortOption = .config

    // Subscription identity / Happ spoof
    public var spoofMode: SpoofMode = .happ
    public var sendHwid: Bool = true
    public var happUserId: String = ""
    public var happHwid: String = ""

    // Geodata update sources
    public var geoipURL: String = "https://github.com/Loyalsoldier/v2ray-rules-dat/releases/latest/download/geoip.dat"
    public var geositeURL: String = "https://github.com/Loyalsoldier/v2ray-rules-dat/releases/latest/download/geosite.dat"

    public init() {}
}

// MARK: - Traffic Stats

public struct DailyTrafficRecord: Codable, Identifiable, Hashable, Sendable {
    /// Day key formatted as `yyyy-MM-dd`.
    public var id: String
    public var date: Date
    public var uploadBytes: Int64
    public var downloadBytes: Int64

    public var totalBytes: Int64 { uploadBytes + downloadBytes }

    public init(id: String, date: Date, uploadBytes: Int64 = 0, downloadBytes: Int64 = 0) {
        self.id = id
        self.date = date
        self.uploadBytes = uploadBytes
        self.downloadBytes = downloadBytes
    }
}

public enum TrafficFormat {
    public static func bytes(_ count: Int64) -> String {
        let value = max(0, Double(count))
        let units = ["Б", "КБ", "МБ", "ГБ", "ТБ"]
        var scaled = value
        var idx = 0
        while scaled >= 1024 && idx < units.count - 1 {
            scaled /= 1024
            idx += 1
        }
        if idx == 0 {
            return "\(Int(scaled)) \(units[idx])"
        }
        return String(format: scaled >= 100 ? "%.0f %@" : scaled >= 10 ? "%.1f %@" : "%.2f %@", scaled, units[idx])
    }

    public static func speed(_ bytesPerSec: Double) -> String {
        "\(bytes(Int64(max(0, bytesPerSec))))/с"
    }

    public static func duration(_ interval: TimeInterval) -> String {
        let total = max(0, Int(interval))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%02d:%02d", m, s)
    }
}
