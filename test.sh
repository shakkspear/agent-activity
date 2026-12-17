#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p build
swiftc -D APP_TEST -swift-version 5 -target "$(uname -m)-apple-macos26.0" Sources/*.swift Tests/AdapterTests.swift Tests/DebugUI.swift Tests/DebugData.swift Tests/Integration.swift Tests/DisplayTests.swift -o build/adapter-tests
ACTIVITY_RESOURCES="$PWD/Resources" build/adapter-tests -AppleLanguages '(en)' "$@"
