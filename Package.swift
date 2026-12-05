// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Lume",
    platforms: [.macOS(.v14)],
    targets: [.executableTarget(name: "Lume")],
    swiftLanguageModes: [.v5]
)
