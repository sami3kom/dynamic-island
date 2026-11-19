// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "DynamicIsland",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "DynamicIsland",
            path: "Sources/DynamicIsland",
            linkerSettings: [
                // Embed Info.plist in the binary (bundle ID + Automation prompt text).
                .unsafeFlags(["-Xlinker", "-sectcreate", "-Xlinker", "__TEXT",
                              "-Xlinker", "__info_plist",
                              "-Xlinker", Context.packageDirectory + "/Support/Info.plist"]),
            ]
        )
    ],
    swiftLanguageModes: [.v5]
)
