// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "apple-mail-mcp",
    platforms: [.macOS("27.0")],
    targets: [
        .target(name: "MailMCPCore"),
        .executableTarget(
            name: "apple-mail-mcp",
            dependencies: ["MailMCPCore"],
            linkerSettings: [
                .unsafeFlags([
                    "-Xlinker", "-sectcreate",
                    "-Xlinker", "__TEXT",
                    "-Xlinker", "__info_plist",
                    "-Xlinker", "Resources/Info.plist",
                ])
            ]
        ),
        .testTarget(name: "MailMCPCoreTests", dependencies: ["MailMCPCore"]),
    ]
)
