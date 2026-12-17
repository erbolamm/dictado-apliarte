// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "DictadoApliArte",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(
            name: "DictadoApliArte",
            targets: ["DictadoApliArte"]
        )
    ],
    targets: [
        .executableTarget(
            name: "DictadoApliArte",
            path: "Sources/DictadoApliArte"
        ),
        .testTarget(
            name: "DictadoApliArteTests",
            dependencies: ["DictadoApliArte"],
            path: "Tests/DictadoApliArteTests"
        )
    ]
)
