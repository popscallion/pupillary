// swift-tools-version:5.9
// pupillary: one remembered brightness per power source, and a battery cap that trains its user (README.md).
// Depends on stroma (https://github.com/popscallion/stroma).
import PackageDescription

let package = Package(
    name: "pupillary",
    platforms: [.macOS(.v13)],
    dependencies: [.package(url: "https://github.com/popscallion/stroma", from: "0.1.0")],
    targets: [
        .target(name: "PowerPolicy"),   // the dimming rule, with no AppKit, so it can be tested
        .executableTarget(name: "pupillary",
                          dependencies: ["PowerPolicy", .product(name: "Stroma", package: "stroma")]),
        .testTarget(name: "PowerPolicyTests", dependencies: ["PowerPolicy"]),
    ]
)
