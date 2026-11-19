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
                // Embed Info.plist in the binary (bundle ID + permission prompt text).
                // Debug builds get their own ID (local.dynamicisland.dev) so testing
                // never resets the installed app's Calendar / Accessibility approval.
                .unsafeFlags(["-Xlinker", "-sectcreate", "-Xlinker", "__TEXT",
                              "-Xlinker", "__info_plist",
                              "-Xlinker", Context.packageDirectory + "/Support/Info.plist"],
                             .when(configuration: .release)),
                .unsafeFlags(["-Xlinker", "-sectcreate", "-Xlinker", "__TEXT",
                              "-Xlinker", "__info_plist",
                              "-Xlinker", Context.packageDirectory + "/Support/Info-dev.plist"],
                             .when(configuration: .debug)),
            ]
        )
    ],
    swiftLanguageModes: [.v5]
)
