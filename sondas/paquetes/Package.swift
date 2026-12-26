// swift-tools-version:6.1
import PackageDescription

let package = Package(
    name: "Paquetes",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [.library(name: "Paquetes", targets: ["Paquetes"])],
    dependencies: [
        .package(url: "https://github.com/apple/swift-nio", exact: "2.106.1"),
        .package(url: "https://github.com/apple/swift-nio-transport-services", exact: "1.28.1"),
        .package(url: "https://github.com/apple/swift-nio-ssl", exact: "2.39.1"),
        .package(url: "https://github.com/apple/swift-certificates", exact: "1.23.1"),
        .package(url: "https://github.com/apple/swift-crypto", exact: "5.4.0"),
        .package(url: "https://github.com/groue/GRDB.swift", exact: "7.12.1"),
        .package(url: "https://github.com/weichsel/ZIPFoundation", exact: "0.9.21"),
    ],
    targets: [
        .target(name: "Paquetes", dependencies: [
            .product(name: "NIOCore", package: "swift-nio"),
            .product(name: "NIOPosix", package: "swift-nio"),
            .product(name: "NIOHTTP1", package: "swift-nio"),
            .product(name: "NIOWebSocket", package: "swift-nio"),
            .product(name: "NIOTransportServices", package: "swift-nio-transport-services"),
            .product(name: "NIOSSL", package: "swift-nio-ssl"),
            .product(name: "X509", package: "swift-certificates"),
            .product(name: "Crypto", package: "swift-crypto"),
            .product(name: "GRDB", package: "GRDB.swift"),
            .product(name: "ZIPFoundation", package: "ZIPFoundation"),
        ])
    ],
    swiftLanguageModes: [.v5]
)
