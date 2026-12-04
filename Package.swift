// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "KeySwitch",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "KeySwitch", targets: ["KeySwitch"])],
    targets: [
        .target(name: "KeySwitchCore"),
        .target(name: "HIDBridge", publicHeadersPath: "include",
                linkerSettings: [.linkedFramework("IOKit"), .linkedFramework("Foundation")]),
        .executableTarget(name: "KeySwitch", dependencies: ["KeySwitchCore", "HIDBridge"],
                          linkerSettings: [.linkedFramework("Carbon"), .linkedFramework("AppKit")]),
        .testTarget(name: "KeySwitchCoreTests", dependencies: ["KeySwitchCore"])
    ]
)
