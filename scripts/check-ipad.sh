#!/bin/bash
# SwiftPM tests build the host libraries, but do not compile the SwiftUI app.
set -euo pipefail
cd "$(dirname "$0")/.."

sdk="$(xcrun --sdk iphonesimulator --show-sdk-path)"
platform="$(xcrun --sdk iphonesimulator --show-sdk-platform-path)"
triple="$(uname -m)-apple-ios16.0-simulator"
package=(--package-path ios/HarnessApp --scratch-path "$PWD/build/ipad-check" --sdk "$sdk" --triple "$triple")
swift build "${package[@]}" --target HarnessCore
products="$(swift build "${package[@]}" --show-bin-path)"
check=(xcrun --sdk iphonesimulator swiftc -typecheck -parse-as-library -swift-version 5 -sdk "$sdk" -target "$triple")
# Swift Build and the older SwiftPM backend lay out modules differently.
"${check[@]}" -I "$products" -I "$products/Modules" ios/HarnessApp/App/Sources/*.swift
"${check[@]}" -F "$platform/Developer/Library/Frameworks" -I "$platform/Developer/usr/lib" \
    runtime/acceptance/ipad/AcceptanceUITests.swift
