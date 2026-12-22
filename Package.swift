// swift-tools-version: 6.2
import PackageDescription

var products: [Product] = [
    .library(name: "OverglossCore", targets: ["OverglossCore"])
]

// Core and the test helpers use Foundation only, so they build on Linux too.
var targets: [Target] = [
    .target(name: "OverglossCore"),
    .target(name: "OverglossTestSupport", dependencies: ["OverglossCore"]),
    // The only code that may use the network.
    .target(name: "Egress"),
    .testTarget(name: "EgressTests", dependencies: ["Egress"]),
    .testTarget(name: "CoreTests", dependencies: ["OverglossCore", "OverglossTestSupport"]),
    .testTarget(
        name: "EngineContractTests",
        dependencies: ["OverglossCore", "OverglossTestSupport"]
            + macOnly(["EngineApple"])),
]

func macOnly(_ names: [String]) -> [Target.Dependency] {
    #if os(macOS)
    names.map { .byName(name: $0) }
    #else
    []
    #endif
}

#if os(macOS)
products.append(.executable(name: "Overgloss", targets: ["OverglossApp"]))
targets += [
    .target(name: "EngineApple", dependencies: ["OverglossCore"]),
    .target(name: "OverglossMac", dependencies: ["OverglossCore"]),
    .executableTarget(
        name: "OverglossApp",
        dependencies: ["OverglossCore", "OverglossMac", "EngineApple"]),
    .testTarget(
        name: "MacTests",
        dependencies: [
            "OverglossCore", "OverglossMac", "EngineApple", "OverglossApp", "OverglossTestSupport",
        ]),
]
#endif

let package = Package(
    name: "Overgloss",
    platforms: [.macOS("26.0")],
    products: products,
    targets: targets
)
