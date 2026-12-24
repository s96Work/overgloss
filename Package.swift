// swift-tools-version: 6.2
import Foundation
import PackageDescription

// llama.cpp and Tesseract are built by scripts/deps/build-llama.sh and build-tesseract.sh. Without them
// everything but the helper still builds.
let libraries = Context.environment["OVERGLOSS_DEPS"] ?? Context.packageDirectory + "/.build/deps"
let hasLlama = FileManager.default.fileExists(atPath: libraries + "/llama/lib/libllama-all.a")
let hasTesseract = FileManager.default.fileExists(atPath: libraries + "/tesseract/lib/libtesseract-all.a")

var products: [Product] = [
    .library(name: "OverglossCore", targets: ["OverglossCore"])
]

// Core and the test helpers use Foundation only, so they build on Linux too.
var targets: [Target] = [
    .target(name: "OverglossCore"),
    .target(name: "OverglossTestSupport", dependencies: ["OverglossCore"]),
    // The only code that may use the network.
    .target(name: "Egress"),
    .testTarget(name: "EgressTests", dependencies: ["Egress", "EngineCloud", "OverglossTestSupport"]),
    // What the app and its helper process say to each other, and the helper's work without the model.
    .target(name: "HelperCore"),
    // Reads what Vision can't. The app's side: language data, and the lines that go to the helper.
    .target(name: "OCRTesseract", dependencies: ["OverglossCore", "HelperCore"]),
    .target(name: "EngineLlama", dependencies: ["OverglossCore", "HelperCore"]),
    // Claude, with the user's own key. It builds requests and reads answers; the app gives it the way out.
    .target(name: "EngineCloud", dependencies: ["OverglossCore"]),
    .testTarget(name: "EngineCloudTests", dependencies: ["EngineCloud", "OverglossTestSupport"]),
    .testTarget(
        name: "EngineLlamaTests",
        dependencies: ["EngineLlama", "Egress", "OverglossTestSupport"] + (hasLlama ? ["LlamaRuntime"] : [])),
    .testTarget(name: "HelperTests", dependencies: ["HelperCore"] + (hasLlama ? ["LlamaRuntime"] : [])),
    .testTarget(name: "CoreTests", dependencies: ["OverglossCore", "OverglossTestSupport"]),
    .testTarget(
        name: "ReadingTests",
        dependencies: ["OverglossCore", "HelperCore", "OCRTesseract", "Egress", "OverglossTestSupport"] + (hasTesseract ? ["TesseractRuntime"] : []) + macOnly(["OverglossMac"])),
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
        dependencies: ["OverglossCore", "OverglossMac", "EngineApple", "EngineCloud", "EngineLlama", "HelperCore", "Egress", "OCRTesseract"]),
    // Shows subtitles for the tests of live mode. Not part of the app.
    .executableTarget(name: "SubtitlePlayer", path: "Tests/SubtitlePlayer"),
    .testTarget(
        name: "MacTests",
        dependencies: [
            "SubtitlePlayer",
            "OverglossCore", "OverglossMac", "EngineApple", "EngineCloud", "EngineLlama", "HelperCore", "OverglossApp",
            "OCRTesseract", "OverglossTestSupport",
        ],
        exclude: ["Approved"]),
]
#endif

if hasTesseract {
    #if os(macOS)
    let system: [LinkerSetting] = [.linkedLibrary("c++")]
    #else
    let system: [LinkerSetting] = [.linkedLibrary("stdc++"), .linkedLibrary("m"), .linkedLibrary("pthread")]
    #endif
    targets += [
        .target(
            name: "TesseractNative",
            cxxSettings: [.unsafeFlags(["-I\(libraries)/tesseract/include"])],
            linkerSettings: [.unsafeFlags(["-L\(libraries)/tesseract/lib"]), .linkedLibrary("tesseract-all")] + system),
        .target(name: "TesseractRuntime", dependencies: ["HelperCore", "TesseractNative"]),
    ]
}

if hasLlama {
    var system: [LinkerSetting] = [.linkedLibrary("stdc++"), .linkedLibrary("m"), .linkedLibrary("pthread")]
    #if os(macOS)
    system = [.linkedLibrary("c++")] + ["Foundation", "Metal", "MetalKit", "Accelerate"].map { .linkedFramework($0) }
    #endif
    targets += [
        .target(
            name: "LlamaNative",
            cxxSettings: [.unsafeFlags(["-I\(libraries)/llama/include"])],
            linkerSettings: [.unsafeFlags(["-L\(libraries)/llama/lib"]), .linkedLibrary("llama-all")] + system),
        .target(name: "LlamaRuntime", dependencies: ["HelperCore", "LlamaNative"]),
    ]
    #if os(macOS)
    if hasTesseract {
        products.append(.executable(name: "OverglossHelper", targets: ["Helper"]))
        targets.append(.executableTarget(name: "Helper", dependencies: ["HelperCore", "LlamaRuntime", "TesseractRuntime"]))
    }
    #endif
}

let package = Package(
    name: "Overgloss",
    platforms: [.macOS("26.0")],
    products: products,
    targets: targets,
    cxxLanguageStandard: .cxx17
)
