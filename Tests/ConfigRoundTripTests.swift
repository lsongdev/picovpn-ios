import Foundation

@main
struct ConfigRoundTripTests {
    static func roundTrip<T: Codable>(_ value: T) throws -> T {
        try JSONDecoder().decode(T.self, from: JSONEncoder().encode(value))
    }

    static func main() throws {
        var stream = StreamSettings()
        stream.network = "httpupgrade"
        stream.httpUpgradeSettings.path = "/example"
        stream.httpUpgradeSettings.headers = ["X-Test": "fixture"]
        stream.security = "tls"
        stream.tlsSettings.minVersion = "1.2"
        stream.tlsSettings.maxVersion = "1.3"
        stream.tlsSettings.enableSessionResumption = true
        stream.tlsSettings.curvePreferences = ["X25519"]
        let restored = try roundTrip(stream)
        precondition(restored.httpUpgradeSettings.path == "/example")
        precondition(restored.httpUpgradeSettings.headers == ["X-Test": "fixture"])
        precondition(restored.tlsSettings.minVersion == "1.2")
        precondition(restored.tlsSettings.maxVersion == "1.3")
        precondition(restored.tlsSettings.enableSessionResumption)
        precondition(restored.tlsSettings.curvePreferences == ["X25519"])
        print("PASS transport and TLS round-trip")

        var outbound = Outbound.direct
        outbound.sendThrough = "127.0.0.1"
        var mux = MuxSettings()
        mux.enable = true
        mux.concurrency = 3
        outbound.mux = mux
        let output = try roundTrip(outbound)
        precondition(output.mux?.enable == true && output.mux?.concurrency == 3)
        precondition(output.sendThrough == "127.0.0.1")
        let object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(outbound)) as! [String: Any]
        precondition((object["mux"] as? [String: Any])?["enabled"] as? Bool == true)
        print("PASS outbound binding and Mux round-trip")

        var inbound = Inbound()
        inbound.protocol = "http"
        inbound.tag = "local"
        inbound.settings = .http(InboundHTTPSettings())
        var sniffing = SniffingSettings()
        sniffing.enabled = true
        sniffing.destOverride = ["http"]
        inbound.sniffing = sniffing
        let input = try roundTrip(inbound)
        guard case .http = input.settings else { fatalError("HTTP inbound decoding failed") }
        precondition(input.sniffing?.enabled == true)
        precondition(input.sniffing?.destOverride == ["http"])
        print("PASS HTTP inbound and sniffing round-trip")

        var ss = Outbound()
        ss.protocol = "shadowsocks"
        ss.tag = "fixture"
        ss.settings = .shadowsocks(OutboundShadowsocksSettings())
        let ssResult = try roundTrip(ss)
        guard case .shadowsocks = ssResult.settings else { fatalError("Shadowsocks decoding failed") }
        print("PASS existing outbound model decodes")

        let minimal = Data(#"{"network":"raw","security":"none"}"#.utf8)
        _ = try JSONDecoder().decode(StreamSettings.self, from: minimal)
        let partial = Data(#"{"network":"httpupgrade","httpUpgradeSettings":{"path":"/test"}}"#.utf8)
        let partialStream = try JSONDecoder().decode(StreamSettings.self, from: partial)
        precondition(partialStream.httpUpgradeSettings.path == "/test")
        let partialSniffing = try JSONDecoder().decode(SniffingSettings.self, from: Data(#"{"enabled":false}"#.utf8))
        precondition(!partialSniffing.enabled)
        print("PASS older omitted transport and sniffing settings")
    }
}
