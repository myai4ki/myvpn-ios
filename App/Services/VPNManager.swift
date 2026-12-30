import Foundation
import NetworkExtension
import SwiftUI
import UIKit

public enum TunnelPhase: Equatable {
    case disconnected
    case connecting
    case connected
    case disconnecting

    public var title: String {
        switch self {
        case .disconnected: return "Не подключено"
        case .connecting: return "Подключение…"
        case .connected: return "Подключено"
        case .disconnecting: return "Отключение…"
        }
    }

    public var isActive: Bool {
        self == .connected
    }

    public var isBusy: Bool {
        self == .connecting || self == .disconnecting
    }
}

@MainActor
public final class VPNManager: ObservableObject {
    @Published public private(set) var phase: TunnelPhase = .disconnected
    @Published public private(set) var lastError: String?
    @Published public private(set) var connectedAt: Date?
    @Published public private(set) var sessionUploadBytes: Int64 = 0
    @Published public private(set) var sessionDownloadBytes: Int64 = 0
    @Published public private(set) var uploadSpeedBytesPerSec: Double = 0
    @Published public private(set) var downloadSpeedBytesPerSec: Double = 0
    @Published public private(set) var exitIP: String?
    @Published public private(set) var exitCountry: String?
    @Published public private(set) var coreVersion: String = "—"

    private var manager: NETunnelProviderManager?
    private var statusObserver: NSObjectProtocol?
    private var statsTimer: Timer?
    private var lastSampleDate: Date?
    private var lastUpSample: Int64 = 0
    private var lastDownSample: Int64 = 0
    private weak var dataStore: DataStore?

    public init() {
        Task {
            await loadManager()
            await loadCoreVersion()
        }
        statusObserver = NotificationCenter.default.addObserver(
            forName: .NEVPNStatusDidChange,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let connection = notification.object as? NEVPNConnection else { return }
            Task { @MainActor in
                self?.syncStatus(from: connection)
            }
        }
    }

    deinit {
        if let statusObserver {
            NotificationCenter.default.removeObserver(statusObserver)
        }
        statsTimer?.invalidate()
    }

    public func bind(store: DataStore) {
        self.dataStore = store
    }

    public func clearError() {
        lastError = nil
    }

    public func loadManager() async {
        do {
            let managers = try await NETunnelProviderManager.loadAllFromPreferences()
            if let existing = managers.first(where: {
                ($0.protocolConfiguration as? NETunnelProviderProtocol)?.providerBundleIdentifier == AppBrand.tunnelBundleID
            }) {
                self.manager = existing
                syncStatus(from: existing.connection)
            } else {
                self.manager = managers.first
                if let m = self.manager {
                    syncStatus(from: m.connection)
                }
            }
        } catch {
            // Silently ignore on simulator or before first profile save.
            self.lastError = nil
        }
    }

    public func loadCoreVersion() async {
        let version = await Task.detached(priority: .utility) {
            (try? LibXrayRuntime.coreVersion()) ?? "Xray"
        }.value
        self.coreVersion = version
    }

    public func toggleConnection(
        profile: ServerProfile?,
        allProfiles: [ServerProfile],
        settings: AppSettings
    ) async {
        if phase == .connected || phase == .connecting {
            disconnect()
            return
        }
        guard let profile else {
            lastError = "Выберите сервер или добавьте подписку"
            haptic(.error)
            return
        }
        await connect(profile: profile, allProfiles: allProfiles, settings: settings)
    }

    public func connect(
        profile: ServerProfile,
        allProfiles: [ServerProfile],
        settings: AppSettings
    ) async {
        lastError = nil
        phase = .connecting
        do {
            let members = profile.type == .balancer ? profile.resolveBalancerMembers(in: allProfiles) : []
            let configJSON = try XrayConfigBuilder.buildFull(
                profile: profile,
                members: members,
                settings: settings
            )

            // Save to shared container as fallback for system auto-reconnect.
            try configJSON.write(to: AppBrand.lastConfigFileURL(), atomically: true, encoding: .utf8)

            let mgr = try await ensureManager(serverLabel: profile.displayLabel(maskAddresses: false))
            let options: [String: NSObject] = [
                AppBrand.configOptionKey: Data(configJSON.utf8) as NSData,
                AppBrand.bypassLANOptionKey: NSNumber(value: settings.bypassLAN),
            ]
            try mgr.connection.startVPNTunnel(options: options)
            dataStore?.markProfileUsed(profile.id)
            haptic(.success, enabled: settings.hapticFeedback)
        } catch {
            phase = .disconnected
            lastError = error.localizedDescription
            haptic(.error, enabled: settings.hapticFeedback)
        }
    }

    public func disconnect() {
        phase = .disconnecting
        manager?.connection.stopVPNTunnel()
        stopStatsPolling()
    }

    public func refreshExitIP() async {
        guard let url = URL(string: "https://ipwho.is/") else { return }
        var req = URLRequest(url: url, timeoutInterval: 8)
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        do {
            let (data, _) = try await URLSession.shared.data(for: req)
            if let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] {
                if let ip = obj["ip"] as? String {
                    self.exitIP = ip
                }
                if let country = obj["country_code"] as? String {
                    self.exitCountry = country
                }
            }
        } catch {
            // Leave previous IP untouched.
        }
    }

    // MARK: Private

    private func ensureManager(serverLabel: String) async throws -> NETunnelProviderManager {
        let mgr = self.manager ?? NETunnelProviderManager()
        let proto = (mgr.protocolConfiguration as? NETunnelProviderProtocol) ?? NETunnelProviderProtocol()
        proto.providerBundleIdentifier = AppBrand.tunnelBundleID
        proto.serverAddress = serverLabel.isEmpty ? AppBrand.displayName : serverLabel
        mgr.protocolConfiguration = proto
        mgr.localizedDescription = AppBrand.displayName
        mgr.isEnabled = true

        try await mgr.saveToPreferences()
        try await mgr.loadFromPreferences()
        self.manager = mgr
        return mgr
    }

    private func syncStatus(from connection: NEVPNConnection) {
        switch connection.status {
        case .connected:
            phase = .connected
            connectedAt = connection.connectedDate ?? Date()
            startStatsPolling()
            Task { await refreshExitIP() }
        case .connecting, .reasserting:
            phase = .connecting
        case .disconnecting:
            phase = .disconnecting
            stopStatsPolling()
        case .disconnected, .invalid:
            phase = .disconnected
            connectedAt = nil
            uploadSpeedBytesPerSec = 0
            downloadSpeedBytesPerSec = 0
            stopStatsPolling()
        @unknown default:
            phase = .disconnected
        }
    }

    private func startStatsPolling() {
        stopStatsPolling()
        lastSampleDate = Date()
        lastUpSample = 0
        lastDownSample = 0
        sessionUploadBytes = 0
        sessionDownloadBytes = 0

        statsTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.pollStatsOnce()
            }
        }
    }

    private func stopStatsPolling() {
        statsTimer?.invalidate()
        statsTimer = nil
    }

    private func pollStatsOnce() {
        guard let session = manager?.connection as? NETunnelProviderSession,
              phase == .connected,
              let message = "stats".data(using: .utf8) else {
            return
        }
        try? session.sendProviderMessage(message) { [weak self] response in
            guard let response,
                  let obj = try? JSONSerialization.jsonObject(with: response) as? [String: NSNumber] else {
                return
            }
            let up = obj["upBytes"]?.int64Value ?? 0
            let down = obj["downBytes"]?.int64Value ?? 0
            Task { @MainActor in
                guard let self else { return }
                let now = Date()
                let dt = max(0.25, now.timeIntervalSince(self.lastSampleDate ?? now))
                let deltaUp = max(0, up - self.lastUpSample)
                let deltaDown = max(0, down - self.lastDownSample)

                self.uploadSpeedBytesPerSec = Double(deltaUp) / dt
                self.downloadSpeedBytesPerSec = Double(deltaDown) / dt
                self.sessionUploadBytes = up
                self.sessionDownloadBytes = down
                self.lastUpSample = up
                self.lastDownSample = down
                self.lastSampleDate = now

                if deltaUp > 0 || deltaDown > 0 {
                    self.dataStore?.recordTraffic(uploadDelta: deltaUp, downloadDelta: deltaDown)
                }
            }
        }
    }

    private func haptic(_ type: UINotificationFeedbackGenerator.FeedbackType, enabled: Bool = true) {
        guard enabled else { return }
        UINotificationFeedbackGenerator().notificationOccurred(type)
    }
}
