// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AppDeck",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "AppDeck", targets: ["AppDeck"])],
    targets: [
        .binaryTarget(
            name: "Sparkle",
            url: "https://github.com/sparkle-project/Sparkle/releases/download/2.11.0/Sparkle-for-Swift-Package-Manager.zip",
            checksum: "f5328479d1cc4474e22ee872b4bba05f1db736490aedf9edfa50cf07f98a6c15"
        ),
        .executableTarget(
            name: "AppDeck", dependencies: ["DeckGlass", "Sparkle"], path: "src/AppDeck",
            linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]
        ),
        .target(name: "DeckGlass", path: "src/DeckGlass", cSettings: [.unsafeFlags(["-fobjc-arc"])])
    ]
)
