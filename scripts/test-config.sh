#!/bin/bash
# Config Codable tests on macOS. The native tunnel engine is not started;
# its unrelated conversion/port symbols are deterministic test stubs.
set -euo pipefail
cd "$(dirname "$0")/.."
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
cat > "$tmp/Xray.swift" <<'SWIFT'
public func XrayGetFreePort() -> Int { 1080 }
public func XrayConvertXrayJsonToShareLinks(_ value: String) -> String { "" }
public func XrayConvertShareLinksToXrayJson(_ value: String) -> String { "" }
SWIFT
swiftc -emit-library -emit-module -module-name Xray "$tmp/Xray.swift" -o "$tmp/libXray.dylib"
swiftc -I "$tmp" -L "$tmp" -lXray \
  Common/Common.swift Common/Config.swift Common/DNS.swift Common/Inbound*.swift \
  Common/Outbound*.swift Common/Routing.swift Tests/ConfigRoundTripTests.swift -o "$tmp/config-tests"
DYLD_LIBRARY_PATH="$tmp" "$tmp/config-tests"
