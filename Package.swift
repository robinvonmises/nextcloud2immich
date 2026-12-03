// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Nextcloud2Immich",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(
            name: "Nextcloud2Immich",
            path: "Sources/Nextcloud2Immich"
        )
    ]
)
