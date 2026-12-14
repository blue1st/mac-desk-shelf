// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "DeskShelf",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(name: "DeskShelf", targets: ["DeskShelf"])
    ],
    targets: [
        .executableTarget(
            name: "DeskShelf",
            path: "Sources/DeskShelf"
        )
    ]
)
