// swift-tools-version: 5.9
import Foundation
import PackageDescription

let environment = ProcessInfo.processInfo.environment
let isAppStoreBuild = environment["WINDOWSNAP_APP_STORE"] == "1"
let enableSparkle = !isAppStoreBuild && environment["WINDOWSNAP_SPARKLE"] == "1"
let strict: [SwiftSetting] = [.enableUpcomingFeature("StrictConcurrency")]
let modules: [Target.Dependency] = [
    "WindowSnapCore", "WindowSnapClipboard", "WindowSnapCapture", "WindowSnapExpansion"
]
var appDependencies = modules
var appSettings: [SwiftSetting] = []
var dependencies: [Package.Dependency] = []
if isAppStoreBuild {
    appSettings.append(.define("APP_STORE"))
} else {
    appDependencies.append("CVirtualDisplay")
}
if enableSparkle {
    dependencies.append(.package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.11.0"))
    appDependencies.append(.product(name: "Sparkle", package: "Sparkle"))
    appSettings.append(.define("ENABLE_SPARKLE"))
}

let package = Package(
    name: "WindowSnap",
    platforms: [.macOS(.v13)],
    products: [.executable(name: "WindowSnap", targets: ["WindowSnap"])],
    dependencies: dependencies,
    targets: [
        .target(name: "CVirtualDisplay", path: "CVirtualDisplay", publicHeadersPath: "include"),
        .target(name: "WindowSnapCore", swiftSettings: strict),
        .target(name: "WindowSnapClipboard", swiftSettings: strict),
        .target(name: "WindowSnapCapture", swiftSettings: strict),
        .target(name: "WindowSnapExpansion", swiftSettings: strict),
        .executableTarget(
            name: "WindowSnap",
            dependencies: appDependencies,
            path: "WindowSnap",
            exclude: ["App/Info.plist", "App/Assets.xcassets"],
            sources: ["App", "Core", "UI", "Models", "Utils"],
            swiftSettings: appSettings,
            linkerSettings: enableSparkle ? [
                .unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])
            ] : []
        ),
        .testTarget(name: "WindowSnapCoreTests", dependencies: ["WindowSnapCore"]),
        .testTarget(name: "WindowSnapClipboardTests", dependencies: ["WindowSnapClipboard"]),
        .testTarget(name: "WindowSnapCaptureTests", dependencies: ["WindowSnapCapture"]),
        .testTarget(name: "WindowSnapExpansionTests", dependencies: ["WindowSnapExpansion"]),
        .testTarget(name: "WindowSnapTests", dependencies: ["WindowSnap"] + modules)
    ]
)
