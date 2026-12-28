// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "ComalitoKit",
    platforms: [.iOS(.v26), .macOS(.v26)],
    products: [
        .library(name: "ComalitoKit", targets: ["ComalitoKit"])
    ],
    targets: [
        .target(
            name: "ComalitoKit",
            resources: [.copy("Import/ReadPage.js")],
            swiftSettings: [
                .treatAllWarnings(as: .error),
                .enableUpcomingFeature("MemberImportVisibility"),
                .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
            ]
        ),
        .testTarget(name: "ComalitoKitTests", dependencies: ["ComalitoKit"], resources: [.copy("Fixtures")]),
    ]
)
