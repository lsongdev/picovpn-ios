//
//  PicoVPNManager.swift
//  PicoVPN
//
//  Created by Lsong on 1/20/25.
//
import SwiftUI
import NetworkExtension

@MainActor
class PicoAppManager: ObservableObject {
    static var shared = PicoAppManager()
    
    private var providerManagerObserver: NSObjectProtocol?
    private let defaults = UserDefaults(suiteName: Common.groupName)!
    
    @AppStorage("colorScheme") var colorSchemeMode: ColorSchemeMode = .system
    @AppStorage("appTintColor") var appTintColor: AppTintColor = .red
    @AppStorage("appFontDesign") var appFontDesign: AppFontDesign = .standard
    @AppStorage("appFontSize") var appFontSize: AppFontSize = .xlarge
    @AppStorage("appFontWidth") var appFontWidth: AppFontWidth = .expanded
    @AppStorage("autoDeleteLogs") var autoDeleteLogs: Bool = true
    @AppStorage("deleteLogAfterDays") var deleteLogAfterDays: Int = 7
    
    
    @Published var tunnelManager = NETunnelProviderManager()
    @Published var tunnelProvider: NEVPNProtocol = NETunnelProviderProtocol()
    
    @Published private(set) var isBusy = true
    @Published var isConnected = false
    private var stopRequested = false
    @Published var status = "Ready"
    @Published var selectedProfile: Profile?
    @Published var profiles: [Profile] = []

    
    init() {
        setupObservers()
        loadProfiles()
        Task { await loadVPNConfiguration() }
    }
    
    deinit {
        if let observer = providerManagerObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }
    
    private func setupObservers() {
        providerManagerObserver = NotificationCenter.default.addObserver(
            forName: .NEVPNStatusDidChange,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let connection = notification.object as? NEVPNConnection else { return }
            Task { @MainActor [weak self] in
                guard let self, connection === self.tunnelManager.connection else { return }
                self.handleVPNStatusChange(connection.status)
            }
        }
    }

    private func handleVPNStatusChange(_ state: NEVPNStatus) {
        isConnected = state == .connected || state == .reasserting
        switch state {
        case .connected: status = "Connected to \(selectedProfile?.name ?? "VPN")"
        case .disconnected: status = "Disconnected"
        case .connecting: status = "Connecting..."
        case .disconnecting: status = "Disconnecting..."
        case .invalid: status = "Invalid Configuration"
        case .reasserting: status = "Reconnecting..."
        @unknown default: status = "Unknown Status"
        }
    }

    private func loadVPNConfiguration() async {
        defer { isBusy = false }
        do {
            let managers = try await NETunnelProviderManager.loadAllFromPreferences()
            if let manager = managers.first(where: {
                ($0.protocolConfiguration as? NETunnelProviderProtocol)?.providerBundleIdentifier == Common.tunnelName
            }) ?? managers.first(where: {
                $0.localizedDescription == "PicoVPN" &&
                ($0.protocolConfiguration as? NETunnelProviderProtocol)?.providerBundleIdentifier == nil
            }) {
                tunnelManager = manager
                if let config = manager.protocolConfiguration { tunnelProvider = config }
                handleVPNStatusChange(manager.connection.status)
            }
        } catch {
            status = "Configuration load failed: \(error.localizedDescription)"
        }
    }

    func setupVPNConfiguration() async throws {
        guard let provider = tunnelProvider as? NETunnelProviderProtocol else {
            throw ConnectionError.invalidConfiguration
        }
        provider.providerBundleIdentifier = Common.tunnelName
        provider.serverAddress = "picovpn"
        tunnelManager.isEnabled = true
        tunnelManager.localizedDescription = "PicoVPN"
        tunnelManager.protocolConfiguration = provider
        try await tunnelManager.saveToPreferences()
        try await tunnelManager.loadFromPreferences()
        if let config = tunnelManager.protocolConfiguration { tunnelProvider = config }
    }

    private enum ConnectionError: LocalizedError {
        case invalidConfiguration, stopTimeout
        var errorDescription: String? {
            switch self {
            case .invalidConfiguration: return "Invalid VPN configuration"
            case .stopTimeout: return "Previous VPN connection did not stop in time"
            }
        }
    }

    private var isStopped: Bool {
        let state = tunnelManager.connection.status
        return state == .disconnected || state == .invalid
    }

    var isTransitioning: Bool {
        isBusy || tunnelManager.connection.status == .connecting ||
        tunnelManager.connection.status == .disconnecting ||
        tunnelManager.connection.status == .reasserting
    }

    private func startSelectedProfile() async throws {
        guard let profile = selectedProfile else {
            status = "No profile selected"
            return
        }
        guard DatasetsManager.shared.validateRequiredDatasets() else {
            status = "Missing required datasets"
            return
        }
        guard let entry = profile.config.findSocksProxy(),
              (1...65535).contains(entry.port) else {
            throw ConnectionError.invalidConfiguration
        }
        status = "Preparing..."
        if profile.config.log != nil { LogManager.archiveLogs() }
        try profile.config.writeConfig()
        defaults.set(entry.port, forKey: "port")
        try await setupVPNConfiguration()
        guard !stopRequested, selectedProfile?.id == profile.id else { return }
        status = "Connecting..."
        try tunnelManager.connection.startVPNTunnel()
    }

    private func runConnectionChange(reconnect: Bool) {
        guard !isBusy else { return }
        isBusy = true
        stopRequested = false
        Task { @MainActor in
            defer {
                if stopRequested && !isStopped {
                    tunnelManager.connection.stopVPNTunnel()
                    status = "Disconnecting..."
                }
                stopRequested = false
                isBusy = false
            }
            do {
                if reconnect && !isStopped {
                    status = "Disconnecting..."
                    tunnelManager.connection.stopVPNTunnel()
                    let deadline = Date().addingTimeInterval(15)
                    while !isStopped {
                        guard Date() < deadline else { throw ConnectionError.stopTimeout }
                        try await Task.sleep(nanoseconds: 100_000_000)
                    }
                }
                guard !stopRequested, isStopped else { return }
                try await startSelectedProfile()
            } catch {
                status = "Connection failed: \(error.localizedDescription)"
            }
        }
    }

    func start() { runConnectionChange(reconnect: false) }

    func stop() {
        if isBusy {
            stopRequested = true
            return
        }
        guard !isStopped else { return }
        status = "Disconnecting..."
        tunnelManager.connection.stopVPNTunnel()
    }

    func restart() {
        if isConnected { runConnectionChange(reconnect: true) }
    }

    private func loadProfiles() {
        guard let data = UserDefaults.standard.data(forKey: "profiles") else {
            print("No data found in UserDefaults")
            return
        }
        
        print("Raw data length:", data.count)
        
        do {
            let decodedProfiles = try JSONDecoder().decode([Profile].self, from: data)
            print("Successfully decoded \(decodedProfiles.count) profiles")
            profiles = decodedProfiles
            selectedProfile = profiles.first
        } catch {
            print("Decoding error:", error)
            if let decodingError = error as? DecodingError {
                switch decodingError {
                case .keyNotFound(let key, let context):
                    print("Key '\(key.stringValue)' not found:", context.debugDescription)
                case .typeMismatch(let type, let context):
                    print("Type '\(type)' mismatch:", context.debugDescription)
                case .valueNotFound(let type, let context):
                    print("Value of type '\(type)' not found:", context.debugDescription)
                default:
                    print("Other decoding error:", decodingError)
                }
            }
        }
    }
    
    func saveProfiles() {
        // print("profiles", profiles)
        if let encoded = try? JSONEncoder().encode(profiles) {
            UserDefaults.standard.set(encoded, forKey: "profiles")
        }
    }
    
    func addProfile(_ profile: Profile) {
        profiles.append(profile)
        saveProfiles()
    }
    
    func updateProfile(_ profile: Profile) {
        if let index = profiles.firstIndex(where: { $0.id == profile.id }) {
            profiles[index] = profile
            if selectedProfile?.id == profile.id {
                selectedProfile = profile
                if isConnected {
                    restart()
                }
            }
            saveProfiles()
        }
    }
    
    func deleteProfile(_ profile: Profile) {
        profiles.removeAll { $0.id == profile.id }
        if selectedProfile?.id == profile.id {
            selectedProfile = nil
            stop()
        }
        saveProfiles()
    }
    
    func deleteProfile(_ atOffsets: IndexSet) {
        atOffsets.forEach { index in
            deleteProfile(profiles[index])
        }
    }
    
    func selectProfile(_ profile: Profile) {
        if isBusy && selectedProfile != nil { return }
        if selectedProfile?.id == profile.id {
            return
        }
        selectedProfile = profile
        if isConnected {
            restart()
        }
    }
    func updateSubscription(_ index: Int) async throws {
        let proxies = try await profiles[index].fetchProxies()
        let proxyNames = proxies.map { $0.tag }
        await MainActor.run {
            profiles[index].config.outbounds.removeAll(where: {
                profiles[index].subscription_proxy_names.contains($0.tag)
            })
            profiles[index].subscription_proxy_names = proxyNames
            profiles[index].config.outbounds.append(contentsOf: proxies)
            saveProfiles()
        }
    }
}

extension PicoAppManager {
    var appName: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
            ?? Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String
            ?? "PicoVPN"
    }
    var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.0"
    }
}

extension PicoAppManager {
    var currentConnectionDuration: TimeInterval {
        return Date().timeIntervalSince(tunnelManager.connection.connectedDate ?? Date())
    }
    var formattedDuration: String {
        let hours = Int(currentConnectionDuration) / 3600
        let minutes = Int(currentConnectionDuration) / 60 % 60
        let seconds = Int(currentConnectionDuration) % 60
        
        if hours > 0 {
            return String(format: "%02d:%02d:%02d", hours, minutes, seconds)
        } else {
            return String(format: "%02d:%02d", minutes, seconds)
        }
    }
}
