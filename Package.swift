// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "mailcat",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "mailcat", targets: ["Mailcat"])],
    targets: [
        .executableTarget(name: "Mailcat", path: "Sources/Mailcat"),
        .testTarget(name: "MailcatTests", dependencies: ["Mailcat"])
    ],
    swiftLanguageModes: [.v5]
)
