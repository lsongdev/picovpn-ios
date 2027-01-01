import NetworkExtension
import Network
import Tun2SocksKit
import Xray
import os

class PacketTunnelProvider: NEPacketTunnelProvider {
    private enum Phase { case idle, starting, running, stopping }
    private enum TunnelError: LocalizedError {
        case busy, invalidPort, cancelled, xray(String), socksExit(Int32)
        var errorDescription: String? {
            switch self {
            case .busy: return "Tunnel is already active"
            case .invalidPort: return "Invalid tunnel entry port"
            case .cancelled: return "Tunnel startup was cancelled"
            case .xray(let message): return "Xray startup failed: \(message)"
            case .socksExit(let code): return "Packet forwarding ended (code \(code))"
            }
        }
    }

    @MainActor private var phase: Phase = .idle
    @MainActor private var stopRequested = false
    @MainActor private var xrayAttempted = false
    @MainActor private var forwarding = false

    private func recordEvent(_ event: String) {
        let defaults = UserDefaults(suiteName: Common.groupName)
        defaults?.set(event, forKey: "lastTunnelEvent")
        defaults?.set(Date(), forKey: "lastTunnelEventTime")
        if event == "starting" {
            defaults?.removeObject(forKey: "lastTunnelFailure")
            defaults?.removeObject(forKey: "lastTunnelStopReason")
        } else if event.hasPrefix("system-stop:") {
            defaults?.set(event, forKey: "lastTunnelStopReason")
        } else if event == "xray-start-failed" || event.hasPrefix("forwarding-exit:") {
            defaults?.set(event, forKey: "lastTunnelFailure")
        }
    }

    override func startTunnel(options: [String : NSObject]? = nil) async throws {
        try await startManagedTunnel()
    }

    @MainActor
    private func startManagedTunnel() async throws {
        guard phase == .idle, !forwarding else { throw TunnelError.busy }
        let port = UserDefaults(suiteName: Common.groupName)?.integer(forKey: "port") ?? 0
        guard (1...65535).contains(port) else { throw TunnelError.invalidPort }
        phase = .starting
        stopRequested = false
        recordEvent("starting")
        os_log("Starting packet tunnel")
        do {
            // Set up the tunnel configuration
            let networkSettings = NEPacketTunnelNetworkSettings(tunnelRemoteAddress: "254.1.1.1")
            networkSettings.mtu = 9000
        
            // Configure IPv4 settings
            let ipv4Settings = NEIPv4Settings(addresses: ["10.0.0.2"], subnetMasks: ["255.255.255.0"])
            // ipv4Settings.excludedRoutes = [NEIPv4Route(destinationAddress: "0.0.0.0", subnetMask: "255.0.0.0")]
            ipv4Settings.includedRoutes = [NEIPv4Route.default()]
            networkSettings.ipv4Settings = ipv4Settings
        
            let ipv6Settings = NEIPv6Settings(addresses: ["fd6e:a81b:704f:1211::1"], networkPrefixLengths: [64])
            // ipv6Settings.excludedRoutes = [NEIPv6Route(destinationAddress: "::", networkPrefixLength: 64)]
            ipv6Settings.includedRoutes = [NEIPv6Route.default()]
            networkSettings.ipv6Settings = ipv6Settings
        
            // Configure DNS settings
            let dnsSettings = NEDNSSettings(servers: ["8.8.8.8", "114.114.114.114"])
            dnsSettings.matchDomains = [""]
            networkSettings.dnsSettings = dnsSettings
    
            try await setTunnelNetworkSettings(networkSettings)
            guard !stopRequested else { throw TunnelError.cancelled }
            XraySetEnv("xray.location.asset", Common.datasetsPath.path)
            xrayAttempted = true
            // iOS limits the entire extension, not just the Go heap. Request a
            // soft runtime budget with headroom for Swift, HEV and kernel buffers.
            // Keep explicit user policies; otherwise expire inactive sessions after 60s.
            let result = XrayStartWithLimits(Common.configPath.path, 32 * 1024 * 1024, 60)
            guard result == "ok" else {
                // Do not record configuration contents or endpoint credentials.
                recordEvent("xray-start-failed")
                os_log("Xray startup failed")
                throw TunnelError.xray(result)
            }
            guard !stopRequested else { throw TunnelError.cancelled }
            phase = .running
            startSocks5Tunnel(port: port)
            recordEvent("components-launched")
            os_log("Packet tunnel components launched")
        } catch {
            await shutdown()
            throw error
        }
    }

    @MainActor
    private func startSocks5Tunnel(port: Int) {
        let config = """
        tunnel:
          mtu: 9000
        socks5:
          udp: 'udp'
          port: \(port)
          address: 127.0.0.1
          # username: ''
          # password: ''
          # mark: 0
          # pipeline: false
        misc:
          task-stack-size: 20480
          connect-timeout: 5000
          read-write-timeout: 60000
          log-file: stderr
          log-level: error
          limit-nofile: 65535
        """
        forwarding = true
        Socks5Tunnel.run(withConfig: .string(content: config)) { [weak self] code in
            Task { @MainActor in
                guard let self else { return }
                self.forwarding = false
                os_log("Packet forwarding exited: %d", code)
                if self.phase == .running {
                    self.recordEvent("forwarding-exit:\(code)")
                    self.cancelTunnelWithError(TunnelError.socksExit(code))
                }
            }
        }
    }

    @MainActor
    private func shutdown() async {
        if phase == .stopping {
            while phase == .stopping {
                try? await Task.sleep(nanoseconds: 50_000_000)
            }
            return
        }
        guard phase != .idle else { return }
        phase = .stopping
        if forwarding {
            Socks5Tunnel.quit()
            let deadline = Date().addingTimeInterval(3)
            while forwarding && Date() < deadline {
                try? await Task.sleep(nanoseconds: 50_000_000)
            }
            if forwarding {
                os_log("Packet forwarding did not stop within deadline")
            }
        }
        if xrayAttempted {
            if XrayStop() != "ok" {
                os_log("Xray stop returned an error")
            }
            xrayAttempted = false
        }
        do {
            try await setTunnelNetworkSettings(nil)
        } catch {
            os_log("Failed to clear tunnel network settings")
        }
        phase = .idle
    }

    override func stopTunnel(with reason: NEProviderStopReason, completionHandler: @escaping () -> Void) {
        os_log("Stopping packet tunnel: %d", reason.rawValue)
        Task { @MainActor in
            stopRequested = true
            recordEvent("system-stop:\(reason.rawValue)")
            while phase == .starting {
                try? await Task.sleep(nanoseconds: 50_000_000)
            }
            await shutdown()
            completionHandler()
        }
    }
}
