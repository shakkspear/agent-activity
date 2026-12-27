#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p build
target="$(uname -m)-apple-macos26.0"
# Two programs, each with its own entry point. EngineTests.swift is empty without ENGINE_TEST.
swiftc -D APP_TEST -swift-version 5 -target "$target" Sources/*.swift Tests/*.swift -o build/adapter-tests &
adapter=$!
swiftc -D APP_TEST -D ENGINE_TEST -swift-version 5 -target "$target" Sources/*.swift Tests/EngineTests.swift -o build/engine-tests &
engine=$!
failed=0
wait "$adapter" || failed=1
wait "$engine" || failed=1
[[ "$failed" == 0 ]] || { echo 'Tests did not compile' >&2; exit 1; }
export ACTIVITY_RESOURCES="$PWD/Resources"
build/adapter-tests -AppleLanguages '(en)' "$@"
build/engine-tests -AppleLanguages '(en)'
