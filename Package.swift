// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AppDeck",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "AppDeck", targets: ["AppDeck"])],
    targets: [.executableTarget(name: "AppDeck")]
)
