// swift-tools-version: 5.9
// The swift-tools-version declares the minimum version of Swift required to build this package.
//
// ios14-compat patch: `platforms:` lowered from `.iOS(.v15)` to `.iOS(.v13)`.
// The only iOS 15 API in the package was in
// Sources/Anthropic/Private/Networking/URLSessionHTTPClientAdapter.swift
// (`URLSession.data(for:)`, `URLSession.bytes(for:)` + `AsyncBytes.lines`);
// `patches/spm/SwiftAnthropic/URLSessionHTTPClientAdapter.swift` in the Minis
// repo replaces that file for the vendored copy. Nothing else needs 15 — the
// async `HTTPClient` protocol back-deploys to iOS 13 with the concurrency
// runtime, and `AsyncThrowingStream` is iOS 13 too.
//
// Upstream: jamesrochabrun/SwiftAnthropic @ 2.2.0 (exact version pinned in
// Minis.xcodeproj). Do not push this upstream; it lives only in the vendored
// copy under deps/spm/SwiftAnthropic (see tools/ios14_vendor_spm.sh).

import PackageDescription

let package = Package(
    name: "SwiftAnthropic",
    platforms: [
         // [ios14-compat] .v13 made os.Logger (iOS 14+) unavailable inside the
         // vendored AIProxy sources ("'Logger' is only available in iOS 14.0 or
         // newer"). The app targets 14.0, so declare 14 here too.
         .iOS(.v14),
         .macOS(.v12)
    ],
    products: [
        // Products define the executables and libraries a package produces, making them visible to other packages.
        .library(
            name: "SwiftAnthropic",
            targets: ["SwiftAnthropic"]),
    ],
    dependencies: [
        .package(url: "https://github.com/swift-server/async-http-client.git", from: "1.25.2"),
        .package(url: "https://github.com/apple/swift-nio.git", from: "2.81.0"),
    ],
    targets: [
        // Targets are the basic building blocks of a package, defining a module or a test suite.
        // Targets can depend on other targets in this package and products from dependencies.
        .target(
            name: "SwiftAnthropic",
            dependencies: [
                .product(name: "AsyncHTTPClient", package: "async-http-client", condition: .when(platforms: [.linux])),
                .product(name: "NIOFoundationCompat", package: "swift-nio", condition: .when(platforms: [.linux])),
            ],
            path: "Sources/Anthropic"),
        .testTarget(
            name: "SwiftAnthropicTests",
            dependencies: ["SwiftAnthropic"]),
    ]
)
