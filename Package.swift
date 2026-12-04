// swift-tools-version: 5.9
import PackageDescription
let package = Package(
    name: "KeySwitch",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "KeySwitch", targets: ["KeySwitch"])],
    targets: [
        .target(name: "KeySwitchCore"),
        .executableTarget(name: "KeySwitch", dependencies: ["KeySwitchCore"],
            linkerSettings: [.linkedFramework("AppKit"), .linkedFramework("Carbon"),
                             .linkedFramework("CoreGraphics"), .linkedFramework("ApplicationServices")]),
        .testTarget(name: "KeySwitchCoreTests", dependencies: ["KeySwitchCore"])
    ]
)
