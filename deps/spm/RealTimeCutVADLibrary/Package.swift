// swift-tools-version:5.7
//
// ios14-compat patch: `platforms:` lowered from `.iOS(.v15)` to `.iOS(.v14)`.
//
// THIS PATCH IS NECESSARY BUT NOT SUFFICIENT.
// The package's C++ half is a *prebuilt* binary target:
//   RealTimeCutVADCXXLibrary.xcframework (v1.0.3)
// and its iOS slice declares, verified by reading the shipped Info.plist:
//   MinimumOSVersion = 15.6      (built with iphoneos18.4)
// Lowering `platforms:` only satisfies SwiftPM/Xcode's platform check; dyld on
// iOS 14 will still refuse to load an embedded framework whose LC_BUILD_VERSION
// minos is 15.6. To actually ship VAD on iOS 14 the xcframework must be rebuilt
// with IPHONEOS_DEPLOYMENT_TARGET=14.0 — see docs/IOS14_COMPAT.md §SPM for the
// two viable routes (rebuild, or drop VAD below iOS 15 and gate the feature).
//
// Upstream: helloooideeeeea/RealTimeCutVADLibrary. Do not push this upstream.

import PackageDescription

let package = Package(
    name: "RealTimeCutVADLibrary",
    platforms: [
        .iOS(.v14),
        .macOS(.v11)
    ],
    products: [
        .library(
            name: "RealTimeCutVADLibrary",
            targets: ["RealTimeCutVADLibrary"]
        ),
    ],
    dependencies: [],
    targets: [
        .target(
            name: "RealTimeCutVADLibrary",
            dependencies: [
                .target(name: "RealTimeCutVADCXXLibrary"),
            ],
            path: "RealTimeCutVADLibrary/src",
            sources: nil,
            resources: [
                .process("Resources")
            ],
            publicHeadersPath: "include"
        ),
        .binaryTarget(
            name: "RealTimeCutVADCXXLibrary",
            url: "https://github.com/helloooideeeeea/RealTimeCutVADLibraryForXCFramework/releases/download/v1.0.3/RealTimeCutVADCXXLibrary.xcframework.zip",
            checksum: "00c4a8cd5a22e634f34d744eb06aa88a4494e12a5f9d4573989129a1f4c7e76d"
        ),
    ]
)
