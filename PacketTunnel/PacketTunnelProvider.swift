import Foundation
@preconcurrency import NetworkExtension
import os
import Tun2SocksKit

private let logger = Logger(subsystem: AppBrand.loggingSubsystem, category: "PacketTunnel")

private enum TunnelError: LocalizedError {
    case missingConfiguration
    case xrayNotRunning
    case tunStartFailed(Int32)

    var errorDescription: String? {
        switch self {
        case .missingConfiguration:
            return "Не найдена конфигурация Xray для запуска туннеля."
        case .xrayNotRunning:
            return "Ядро Xray не перешло в активное состояние."
        case .tunStartFailed(let code):
            return "Не удалось запустить Tun2Socks (код \(code))."
        }
    }
}

/// Bridges Apple's `NEPacketTunnelProvider` utun interface to `LibXray`
/// via `Tun2SocksKit` (`HevSocks5Tunnel`) over loopback SOCKS5.
final class PacketTunnelProvider: NEPacketTunnelProvider, @unchecked Sendable {
    private let lifecycleQueue = DispatchQueue(label: "tunnel.lifecycle")
    private let tunnelMTU = 1500
    private var socks5Running = false

    override func startTunnel(
        options: [String: NSObject]?,
        completionHandler: @escaping (Error?) -> Void
    ) {
        let configJSON = Self.resolveConfigJSON(from: options)
        guard let configJSON, !configJSON.isEmpty else {
            completionHandler(TunnelError.missingConfiguration)
            return
        }

        let bypassLAN = (options?[AppBrand.bypassLANOptionKey] as? NSNumber)?.boolValue ?? true

        Task {
            do {
                self.reasserting = true
                // 1. Apply system virtual interface settings (utun + routes + DNS).
                try await applyNetworkSettings(bypassLAN: bypassLAN)

                // 2. Start LibXray core with local SOCKS5 inbound.
                try startXrayCore(configJSON: configJSON)

                // 3. Start Tun2SocksKit (hev-socks5-tunnel) pointing to local SOCKS5.
                startSocks5Tunnel()

                self.reasserting = false
                logger.info("VPN tunnel started successfully")
                completionHandler(nil)
            } catch {
                self.stopAll()
                self.reasserting = false
                logger.error("Failed to start VPN tunnel: \(error.localizedDescription)")
                completionHandler(error)
            }
        }
    }

    override func stopTunnel(
        with reason: NEProviderStopReason,
        completionHandler: @escaping () -> Void
    ) {
        stopAll()
        logger.info("VPN tunnel stopped (reason: \(reason.rawValue))")
        completionHandler()
    }

    override func handleAppMessage(
        _ messageData: Data,
        completionHandler: ((Data?) -> Void)?
    ) {
        guard let message = String(data: messageData, encoding: .utf8) else {
            completionHandler?(nil)
            return
        }

        if message == "stats" {
            let stats = Socks5Tunnel.stats
            let payload: [String: Int64] = [
                "upBytes": Int64(max(0, stats.up.bytes)),
                "downBytes": Int64(max(0, stats.down.bytes)),
                "upPackets": Int64(max(0, stats.up.packets)),
                "downPackets": Int64(max(0, stats.down.packets)),
            ]
            completionHandler?(try? JSONSerialization.data(withJSONObject: payload))
            return
        }

        completionHandler?(nil)
    }

    override func sleep(completionHandler: @escaping () -> Void) {
        completionHandler()
    }

    override func wake() {
        // HevSocks5Tunnel & Xray automatically resume over active utun.
    }

    // MARK: - Helpers

    private static func resolveConfigJSON(from options: [String: NSObject]?) -> String? {
        if let data = options?[AppBrand.configOptionKey] as? Data,
           let str = String(data: data, encoding: .utf8),
           !str.isEmpty {
            return str
        }
        // Fallback for On-Demand / system-initiated reconnects without options.
        return try? String(contentsOf: AppBrand.lastConfigFileURL(), encoding: .utf8)
    }

    private func applyNetworkSettings(bypassLAN: Bool) async throws {
        let settings = NEPacketTunnelNetworkSettings(tunnelRemoteAddress: "127.0.0.1")
        settings.mtu = NSNumber(value: tunnelMTU)

        let ipv4 = NEIPv4Settings(
            addresses: ["198.18.0.1"],
            subnetMasks: ["255.255.254.0"]
        )
        ipv4.includedRoutes = [NEIPv4Route.default()]
        if bypassLAN {
            ipv4.excludedRoutes = [
                NEIPv4Route(destinationAddress: "10.0.0.0", subnetMask: "255.0.0.0"),
                NEIPv4Route(destinationAddress: "127.0.0.0", subnetMask: "255.0.0.0"),
                NEIPv4Route(destinationAddress: "169.254.0.0", subnetMask: "255.255.0.0"),
                NEIPv4Route(destinationAddress: "172.16.0.0", subnetMask: "255.240.0.0"),
                NEIPv4Route(destinationAddress: "192.168.0.0", subnetMask: "255.255.0.0"),
                NEIPv4Route(destinationAddress: "224.0.0.0", subnetMask: "240.0.0.0"),
            ]
        }
        settings.ipv4Settings = ipv4

        let ipv6 = NEIPv6Settings(
            addresses: ["fd00:198::1"],
            networkPrefixLengths: [126]
        )
        ipv6.includedRoutes = [NEIPv6Route.default()]
        if bypassLAN {
            ipv6.excludedRoutes = [
                NEIPv6Route(destinationAddress: "fc00::", networkPrefixLength: 7),
                NEIPv6Route(destinationAddress: "fe80::", networkPrefixLength: 10),
            ]
        }
        settings.ipv6Settings = ipv6

        let dns = NEDNSSettings(servers: ["1.1.1.1", "8.8.8.8", "2606:4700:4700::1111"])
        dns.matchDomains = [""]
        settings.dnsSettings = dns

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            setTunnelNetworkSettings(settings) { error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume()
                }
            }
        }
    }

    private func startXrayCore(configJSON: String) throws {
        try? LibXrayRuntime.stop()
        try LibXrayRuntime.start(configJSON: configJSON)
        guard (try? LibXrayRuntime.isRunning()) == true else {
            throw TunnelError.xrayNotRunning
        }
    }

    private func startSocks5Tunnel() {
        let yaml = """
        tunnel:
          mtu: \(tunnelMTU)

        socks5:
          port: \(AppBrand.localSocksPort)
          address: 127.0.0.1
          udp: 'udp'

        misc:
          task-stack-size: 20480
          tcp-buffer-size: 4096
          max-session-count: 512
          connect-timeout: 5000
          read-write-timeout: 60000
          log-file: stderr
          log-level: error
          limit-nofile: 65535
        """
        lifecycleQueue.sync {
            socks5Running = true
        }
        Socks5Tunnel.run(withConfig: .string(content: yaml)) { [weak self] code in
            logger.info("Tun2SocksKit exited with code \(code)")
            self?.lifecycleQueue.sync {
                self?.socks5Running = false
            }
        }
    }

    private func stopAll() {
        let shouldQuit = lifecycleQueue.sync { () -> Bool in
            let was = socks5Running
            socks5Running = false
            return was
        }
        if shouldQuit {
            Socks5Tunnel.quit()
        }
        try? LibXrayRuntime.stop()
    }
}
