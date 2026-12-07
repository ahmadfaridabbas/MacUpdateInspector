// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "MacUpdateInspector",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(
            name: "MacUpdateInspector",
            path: "Sources/MacUpdateInspector"
        )
    ]
)
