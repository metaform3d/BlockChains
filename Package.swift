// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "BlockChains",
    dependencies: [
        .package(name: "LCommon", path: "../LCommon"),
        .package(name: "Jynx", path: "../Jynx"),
        .package(url: "https://github.com/swiftwasm/JavaScriptKit", exact: "0.65.0"),
    ],
    targets: [
        .executableTarget(
            name: "BlockChains",
            dependencies: [
                .product(name: "LCommon", package: "LCommon"),
                .product(name: "Jynx", package: "Jynx"),
                .product(name: "JynxUI", package: "Jynx"),
            ],
            swiftSettings: [
                .enableUpcomingFeature("ApproachableConcurrency"),
            ],
        ),
    ],
)
