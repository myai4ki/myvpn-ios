import Foundation
import SwiftUI

// MARK: - Persistent App Store (JSON inside App Group Container)

@MainActor
public final class DataStore: ObservableObject {
    @Published public var subscriptions: [Subscription] = []
    @Published public var profiles: [ServerProfile] = []
    @Published public var selectedProfileID: String?
    @Published public var selectedSubscriptionFilterID: String? // nil = all, Subscription.standaloneID = manual
    @Published public var settings: AppSettings = AppSettings()
    @Published public var dailyTraffic: [DailyTrafficRecord] = []

    @Published public var isRefreshingSubscription = false
    @Published public var isPinging = false
    @Published public var geoDownloadProgress: Double?
    @Published public var geoAssetsReady: Bool = false
    @Published public var statusBanner: String?

    private var lastTrafficSaveAt: Date = .distantPast

    private struct Snapshot: Codable {
        var subscriptions: [Subscription]
        var profiles: [ServerProfile]
        var selectedProfileID: String?
        var settings: AppSettings
        var dailyTraffic: [DailyTrafficRecord]
    }

    private var storeURL: URL {
        AppBrand.sharedContainerURL().appendingPathComponent("app-state-v1.json")
    }

    public init() {
        load()
        ensureSpoofIdentity()
        refreshGeoAssetStatus()
    }

    // MARK: Computed

    public var selectedProfile: ServerProfile? {
        guard let id = selectedProfileID else { return visibleProfiles.first }
        return profiles.first(where: { $0.id == id }) ?? visibleProfiles.first
    }

    public var activeSubscription: Subscription? {
        if let selected = selectedProfile, let subId = selected.subscriptionId {
            return subscriptions.first(where: { $0.id == subId })
        }
        if let filter = selectedSubscriptionFilterID, filter != Subscription.standaloneID {
            return subscriptions.first(where: { $0.id == filter })
        }
        return subscriptions.first
    }

    public var visibleProfiles: [ServerProfile] {
        profiles.filter { !$0.hidden }
    }

    public func profiles(for subscriptionID: String?, search: String = "", includeConcealed: Bool = false) -> [ServerProfile] {
        var list = profiles.filter { !$0.hidden }
        if !includeConcealed {
            list = list.filter { !$0.concealed }
        }
        if let subID = subscriptionID {
            if subID == Subscription.standaloneID {
                list = list.filter { $0.subscriptionId == nil }
            } else {
                list = list.filter { $0.subscriptionId == subID }
            }
        }
        let q = search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !q.isEmpty {
            list = list.filter {
                $0.remarks.lowercased().contains(q) ||
                $0.server.lowercased().contains(q) ||
                $0.type.displayName.lowercased().contains(q)
            }
        }
        return sortProfiles(list)
    }

    private func sortProfiles(_ list: [ServerProfile]) -> [ServerProfile] {
        list.sorted { a, b in
            if a.pinned != b.pinned { return a.pinned && !b.pinned }
            switch settings.serverSort {
            case .config:
                return a.order < b.order
            case .name:
                return a.displayLabel(maskAddresses: false).localizedCaseInsensitiveCompare(b.displayLabel(maskAddresses: false)) == .orderedAscending
            case .ping:
                let pa = a.testDelayMillis ?? Int.max
                let pb = b.testDelayMillis ?? Int.max
                if pa != pb { return pa < pb }
                return a.order < b.order
            case .lastUsed:
                let da = a.lastUsedAt ?? .distantPast
                let db = b.lastUsedAt ?? .distantPast
                if da != db { return da > db }
                return a.order < b.order
            }
        }
    }

    // MARK: Persistence

    public func load() {
        guard let data = try? Data(contentsOf: storeURL),
              let snap = try? JSONDecoder().decode(Snapshot.self, from: data) else {
            return
        }
        subscriptions = snap.subscriptions
        profiles = snap.profiles
        selectedProfileID = snap.selectedProfileID
        settings = snap.settings
        dailyTraffic = snap.dailyTraffic
    }

    public func save() {
        let snap = Snapshot(
            subscriptions: subscriptions,
            profiles: profiles,
            selectedProfileID: selectedProfileID,
            settings: settings,
            dailyTraffic: dailyTraffic
        )
        guard let data = try? JSONEncoder().encode(snap) else { return }
        try? data.write(to: storeURL, options: .atomic)
    }

    private func ensureSpoofIdentity() {
        var changed = false
        if settings.happUserId.isEmpty {
            settings.happUserId = HappSpoof.randomUserId()
            changed = true
        }
        if settings.happHwid.isEmpty {
            settings.happHwid = HappSpoof.randomHwid()
            changed = true
        }
        if changed { save() }
    }

    public func refreshGeoAssetStatus() {
        geoAssetsReady = AppBrand.hasGeoAssets()
    }

    // MARK: Selection & Profile Actions

    public func selectProfile(_ id: String) {
        selectedProfileID = id
        save()
    }

    public func markProfileUsed(_ id: String) {
        if let idx = profiles.firstIndex(where: { $0.id == id }) {
            profiles[idx].lastUsedAt = Date()
            save()
        }
    }

    public func togglePinProfile(_ id: String) {
        if let idx = profiles.firstIndex(where: { $0.id == id }) {
            profiles[idx].pinned.toggle()
            save()
        }
    }

    public func toggleConcealProfile(_ id: String) {
        if let idx = profiles.firstIndex(where: { $0.id == id }) {
            profiles[idx].concealed.toggle()
            save()
        }
    }

    public func deleteProfile(_ id: String) {
        profiles.removeAll { $0.id == id }
        if selectedProfileID == id {
            selectedProfileID = visibleProfiles.first?.id
        }
        save()
    }

    public func deleteSubscription(_ id: String) {
        subscriptions.removeAll { $0.id == id }
        profiles.removeAll { $0.subscriptionId == id }
        if selectedSubscriptionFilterID == id {
            selectedSubscriptionFilterID = nil
        }
        if let sel = selectedProfileID, !profiles.contains(where: { $0.id == sel }) {
            selectedProfileID = visibleProfiles.first?.id
        }
        save()
    }

    public func updateSettings(_ transform: (inout AppSettings) -> Void) {
        transform(&settings)
        save()
    }

    // MARK: Import (Links / Subscription URL / Raw Config / Deep Link)

    /// Accepts:
    /// - `<scheme>://add/https://...`
    /// - `http(s)://...` subscription URL
    /// - share links (`vless://`, `vmess://`, `trojan://`, `ss://`, `hy2://`, `wireguard://`, `socks://`)
    /// - WireGuard `.conf` or raw Xray JSON
    @discardableResult
    public func importInput(_ rawInput: String) async -> Result<String, Error> {
        var input = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty else {
            return .failure(ImportError.empty)
        }

        // Handle custom app scheme: myvpn://add/https://...
        let customPrefix = "\(AppBrand.urlScheme.lowercased())://add/"
        if input.lowercased().hasPrefix(customPrefix) {
            input = String(input.dropFirst(customPrefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
        } else if input.lowercased().hasPrefix("chumpy://add/") {
            input = String(input.dropFirst("chumpy://add/".count)).trimmingCharacters(in: .whitespacesAndNewlines)
        }

        // Check if it's a subscription URL (single http/https line that isn't an HTTP proxy with credentials)
        if !input.contains("\n"),
           let nested = SubscriptionParser.nestedSubscriptionURL(in: input) {
            return await addSubscription(urlString: nested)
        }

        // Otherwise parse as direct links / JSON / WireGuard config
        let parsed = SubscriptionParser.parse(input)
        guard !parsed.isEmpty else {
            return .failure(ImportError.nothingParsed)
        }

        var added = 0
        var nextOrder = (profiles.map(\.order).max() ?? -1) + 1
        let existingKeys = Set(profiles.filter { $0.subscriptionId == nil }.map(\.linkKey))

        for var p in parsed {
            if p.linkKey.isEmpty { p.linkKey = p.computeLinkKey() }
            if existingKeys.contains(p.linkKey) { continue }
            p.subscriptionId = nil
            p.order = nextOrder
            nextOrder += 1
            profiles.append(p)
            added += 1
            if selectedProfileID == nil {
                selectedProfileID = p.id
            }
        }
        save()
        let msg = added > 0 ? "Добавлено серверов: \(added)" : "Такие серверы уже есть в списке"
        showBanner(msg)
        return .success(msg)
    }

    public func addSubscription(urlString: String) async -> Result<String, Error> {
        guard let url = URL(string: urlString),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            return .failure(ImportError.invalidURL)
        }
        let sub = Subscription(name: url.host ?? "Подписка", url: url.absoluteString)
        subscriptions.insert(sub, at: 0)
        selectedSubscriptionFilterID = sub.id
        save()
        return await refreshSubscription(id: sub.id)
    }

    @discardableResult
    public func refreshSubscription(id: String) async -> Result<String, Error> {
        guard let subIdx = subscriptions.firstIndex(where: { $0.id == id }) else {
            return .failure(ImportError.invalidURL)
        }
        isRefreshingSubscription = true
        defer { isRefreshingSubscription = false }

        let sub = subscriptions[subIdx]
        subscriptions[subIdx].lastUpdateAttempt = Date()

        do {
            let (meta, parsed) = try await fetchSubscriptionBody(urlString: sub.url, depth: 0)
            guard !parsed.isEmpty else {
                throw ImportError.nothingParsed
            }

            // Preserve existing identity, pin, conceal, ping & lastUsed across updates.
            let existingByKey = Dictionary(
                profiles.filter { $0.subscriptionId == id }.map { ($0.linkKey, $0) },
                uniquingKeysWith: { first, _ in first }
            )

            var updatedProfiles: [ServerProfile] = []
            for (index, var item) in parsed.enumerated() {
                if item.linkKey.isEmpty { item.linkKey = item.computeLinkKey() }
                item.subscriptionId = id
                item.order = index
                if let old = existingByKey[item.linkKey] {
                    item.id = old.id
                    item.pinned = old.pinned
                    item.concealed = old.concealed
                    item.testDelayMillis = old.testDelayMillis
                    item.lastTestAt = old.lastTestAt
                    item.lastUsedAt = old.lastUsedAt
                }
                updatedProfiles.append(item)
            }

            profiles.removeAll { $0.subscriptionId == id }
            profiles.append(contentsOf: updatedProfiles)

            // Update subscription metadata
            if let freshIdx = subscriptions.firstIndex(where: { $0.id == id }) {
                if let title = meta.title { subscriptions[freshIdx].name = title }
                if meta.totalBytes > 0 || meta.uploadBytes > 0 || meta.downloadBytes > 0 {
                    subscriptions[freshIdx].uploadBytes = meta.uploadBytes
                    subscriptions[freshIdx].downloadBytes = meta.downloadBytes
                    subscriptions[freshIdx].totalBytes = meta.totalBytes
                }
                if meta.expireEpochSeconds > 0 {
                    subscriptions[freshIdx].expireEpochSeconds = meta.expireEpochSeconds
                }
                subscriptions[freshIdx].updateIntervalHours = meta.updateIntervalHours
                subscriptions[freshIdx].logoURL = meta.logoURL
                subscriptions[freshIdx].supportURL = meta.supportURL
                subscriptions[freshIdx].webPageURL = meta.webPageURL
                subscriptions[freshIdx].announcement = meta.announcement
                subscriptions[freshIdx].lastUpdateSuccess = Date()
                subscriptions[freshIdx].lastError = nil
            }
            if let geoip = meta.geoipURL { settings.geoipURL = geoip }
            if let geosite = meta.geositeURL { settings.geositeURL = geosite }

            if selectedProfileID == nil || !profiles.contains(where: { $0.id == selectedProfileID }) {
                selectedProfileID = updatedProfiles.first?.id
            }
            save()
            let msg = "Обновлено серверов: \(updatedProfiles.count)"
            showBanner(msg)
            return .success(msg)
        } catch {
            if let freshIdx = subscriptions.firstIndex(where: { $0.id == id }) {
                subscriptions[freshIdx].lastError = error.localizedDescription
            }
            save()
            return .failure(error)
        }
    }

    private func fetchSubscriptionBody(urlString: String, depth: Int) async throws -> (SubscriptionMetadata, [ServerProfile]) {
        guard depth <= 2, let url = URL(string: urlString) else {
            throw ImportError.invalidURL
        }
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        for (key, value) in HappSpoof.headers(for: settings) {
            request.setValue(value, forHTTPHeaderField: key)
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw ImportError.network("Некорректный ответ сервера")
        }
        guard (200...299).contains(http.statusCode) else {
            throw ImportError.network("HTTP \(http.statusCode)")
        }
        let body = String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
        let meta = SubscriptionHeaders.parseResponse(headers: http.allHeaderFields, body: body)

        if let nested = SubscriptionParser.nestedSubscriptionURL(in: body) {
            let (nestedMeta, nestedProfiles) = try await fetchSubscriptionBody(urlString: nested, depth: depth + 1)
            return (meta.title != nil ? meta : nestedMeta, nestedProfiles)
        }
        return (meta, SubscriptionParser.parse(body))
    }

    // MARK: Latency Ping (Real Xray outbound delay via LibXray pingBatch)

    public func pingProfile(_ id: String) async {
        guard let profile = profiles.first(where: { $0.id == id }), profile.type != .balancer else { return }
        let testURL = settings.testURL.isEmpty ? AppBrand.defaultTestURL : settings.testURL
        guard let config = try? XrayConfigBuilder.buildTest(profile: profile) else { return }

        let result = await Task.detached(priority: .userInitiated) { () -> Int? in
            let res = try? LibXrayRuntime.pingBatch(
                items: [LibXrayPingItem(xrayJson: config, outboundTag: XrayConfigBuilder.proxyTag)],
                timeoutSeconds: 5,
                url: testURL
            ).first
            guard let res, res.success, res.delay >= 0 else { return nil }
            return res.delay
        }.value

        if let idx = profiles.firstIndex(where: { $0.id == id }) {
            profiles[idx].testDelayMillis = result
            profiles[idx].lastTestAt = Date()
            save()
        }
    }

    public func pingAll(subscriptionID: String? = nil) async {
        guard !isPinging else { return }
        isPinging = true
        defer { isPinging = false }

        let targets = profiles(for: subscriptionID).filter { $0.type != .balancer }
        guard !targets.isEmpty else { return }

        let testURL = settings.testURL.isEmpty ? AppBrand.defaultTestURL : settings.testURL
        var items: [LibXrayPingItem] = []
        var ids: [String] = []

        for profile in targets {
            if let config = try? XrayConfigBuilder.buildTest(profile: profile) {
                items.append(LibXrayPingItem(xrayJson: config, outboundTag: XrayConfigBuilder.proxyTag))
                ids.append(profile.id)
            }
        }
        guard !items.isEmpty else { return }

        let results = await Task.detached(priority: .userInitiated) { () -> [LibXrayPingResult] in
            (try? LibXrayRuntime.pingBatch(items: items, timeoutSeconds: 5, url: testURL)) ?? []
        }.value

        let now = Date()
        for (idx, result) in results.enumerated() where idx < ids.count {
            if let pIdx = profiles.firstIndex(where: { $0.id == ids[idx] }) {
                profiles[pIdx].testDelayMillis = (result.success && result.delay >= 0) ? result.delay : nil
                profiles[pIdx].lastTestAt = now
            }
        }
        save()
    }

    // MARK: GeoIP / GeoSite Assets Downloader

    public func downloadGeoAssets() async {
        guard geoDownloadProgress == nil else { return }
        geoDownloadProgress = 0.05
        defer { geoDownloadProgress = nil }

        let dir = AppBrand.geoDataDirectoryURL()
        let pairs: [(String, String)] = [
            ("geoip.dat", settings.geoipURL),
            ("geosite.dat", settings.geositeURL),
        ]

        do {
            for (index, (filename, rawURL)) in pairs.enumerated() {
                guard let url = URL(string: rawURL) else { throw ImportError.invalidURL }
                let (tmpURL, response) = try await URLSession.shared.download(from: url)
                guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                    throw ImportError.network("Не удалось скачать \(filename)")
                }
                let destination = dir.appendingPathComponent(filename)
                if FileManager.default.fileExists(atPath: destination.path) {
                    try FileManager.default.removeItem(at: destination)
                }
                try FileManager.default.moveItem(at: tmpURL, to: destination)
                geoDownloadProgress = Double(index + 1) / Double(pairs.count)
            }
            refreshGeoAssetStatus()
            showBanner("Базы geoip и geosite обновлены")
        } catch {
            showBanner("Ошибка загрузки баз: \(error.localizedDescription)")
        }
    }

    // MARK: Traffic History

    public func recordTraffic(uploadDelta: Int64, downloadDelta: Int64) {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        let key = formatter.string(from: Date())
        if let idx = dailyTraffic.firstIndex(where: { $0.id == key }) {
            dailyTraffic[idx].uploadBytes += uploadDelta
            dailyTraffic[idx].downloadBytes += downloadDelta
        } else {
            dailyTraffic.append(DailyTrafficRecord(id: key, date: Date(), uploadBytes: uploadDelta, downloadBytes: downloadDelta))
            if dailyTraffic.count > 60 {
                dailyTraffic.sort { $0.date < $1.date }
                dailyTraffic.removeFirst(dailyTraffic.count - 60)
            }
        }
        if Date().timeIntervalSince(lastTrafficSaveAt) >= 5.0 {
            lastTrafficSaveAt = Date()
            save()
        }
    }

    public func clearTrafficStats() {
        dailyTraffic.removeAll()
        save()
    }

    public func showBanner(_ text: String) {
        statusBanner = text
        Task {
            try? await Task.sleep(nanoseconds: 2_800_000_000)
            if statusBanner == text {
                statusBanner = nil
            }
        }
    }
}

public enum ImportError: LocalizedError {
    case empty
    case invalidURL
    case nothingParsed
    case network(String)

    public var errorDescription: String? {
        switch self {
        case .empty: return "Поле ввода пустое"
        case .invalidURL: return "Некорректная ссылка"
        case .nothingParsed: return "Не найдено ни одного подходящего сервера или конфига"
        case .network(let msg): return msg
        }
    }
}
